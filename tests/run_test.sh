#!/usr/bin/env bash
# Behavioural tests for hotspotctl against stub nmcli/iw/ip/wpa_cli/hostapd/dnsmasq/modprobe.
# They exercise every control-flow path (nm, same-band hostapd, two-band p2p,
# --solo, validation, firmware handling, lock, diag, privileged helper). They do
# NOT exercise the driver or the real radio.
#   tests/run_test.sh [path/to/hotspotctl]
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
C="${1:-$HERE/../hotspotctl}"
STUBS="$HERE/stubs"
PASS=0; FAIL=0
ROOT="$(mktemp -d)"
trap 'pkill -f "sleep 4321" 2>/dev/null; rm -rf "$ROOT"' EXIT

ok()   { PASS=$((PASS + 1)); echo "  ok   $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && echo "       $2"; }
check() { # description command...
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi
}
eq() { [ "$2" = "$3" ] && ok "$1" || bad "$1" "expected '$3', got '$2'"; }

new_env() { # name [VAR=VALUE ...]  -> fresh state; extra vars are exported for ctl
  T="$ROOT/$1"; shift
  rm -rf "$T"; mkdir -p "$T"
  export STUB_DIR="$T" XDG_STATE_HOME="$T/state"
  export HOTSPOTCTL_TESTING=1 HOTSPOTCTL_ELEVATE="$STUBS/elevate" HOTSPOTCTL_TEST_BINDIR="$STUBS" HOTSPOTCTL_TEST_FWPATH="$T/fwpath"
  export HOTSPOTCTL_LOCK_WAIT=2 PATH="$STUBS:$BASE_PATH"
  unset STUB_DNSMASQ_FAIL STUB_HOSTAPD_FAIL STUB_CLIENT STUB_STA_FREQ STUB_MCC STUB_HOSTAPD_FAIL_TUNED STUB_CURL_FAIL STUB_CURL_HTML HOTSPOTCTL_FW_SHA256 HOTSPOTCTL_FW_URL
  local kv; for kv in "$@"; do export "${kv?}"; done
  : > "$T/fwpath"
}
BASE_PATH="$PATH"
ctl() { "$C" "$@"; }
calls() { cat "$STUB_DIR/calls.log" 2>/dev/null; }
hex() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n'; }
run() { printf '%s\n' "$XDG_STATE_HOME/hotspotctl/$1"; }

echo "== profile / nm mode =="
new_env nm
ctl set --ssid MyOwnNet --psk mypassword1 --band bg >/dev/null
eq "set stores ssid" "$(ctl get ssid)" MyOwnNet
ctl up >/dev/null; eq "up -> up (nm)" "$(ctl status)" up
ctl up --ssid TinyNet --psk testpass123 --band bg >/dev/null
eq "override applied" "$(ctl get ssid)" TinyNet
check "original saved once" grep -q o_ssid "$XDG_STATE_HOME/hotspotctl/original"
eq "same override again is a no-op" "$(ctl up --ssid TinyNet --psk testpass123 --band bg)" "already up"
ctl down >/dev/null
eq "down -> down" "$(ctl status)" down
eq "ssid restored" "$(ctl get ssid)" MyOwnNet
eq "psk restored" "$(ctl get psk)" mypassword1
check "original file removed" test ! -e "$XDG_STATE_HOME/hotspotctl/original"
check "no password embedded in the helper script" bash -c '! grep -q testpass123 "$0"' "$(run priv)"

echo "== wifi client control =="
ctl wifi up >/dev/null; eq "wifi up" "$(ctl wifi status)" up
ctl wifi down >/dev/null; eq "wifi down" "$(ctl wifi status)" down

echo "== input validation =="
new_env val
check "psk too short rejected"  bash -c '! "$0" set --psk short' "$C"
check "psk too long rejected"   bash -c '! "$0" set --psk "$(printf x%.0s {1..64})"' "$C"
check "psk with newline rejected" bash -c '! "$0" set --psk "$(printf "abcdefgh\nij=1")"' "$C"
check "psk with non-ASCII rejected" bash -c '! "$0" set --psk "ภาษาไทยภาษาไทย"' "$C"
check "ssid with newline rejected" bash -c '! "$0" set --ssid "$(printf "a\nb")"' "$C"
check "ssid over 32 bytes rejected" bash -c '! "$0" set --ssid "$(printf x%.0s {1..33})"' "$C"
check "thai ssid 33 bytes rejected" bash -c '! "$0" set --ssid "ภาษาไทยภาษา"' "$C"
check "thai ssid 21 bytes accepted" ctl set --ssid "ภาษาไทย" --psk 'p@ss"w:o\rd1'
eq "psk with quote colon backslash round-trips" "$(ctl get psk)" 'p@ss"w:o\rd1'
check "bad band rejected" bash -c '! "$0" up --band zz' "$C"
check "bad channel rejected for 2.4 GHz" bash -c '! "$0" up --band bg --channel 14' "$C"
check "unknown option rejected" bash -c '! "$0" up --bogus' "$C"

echo "== nm mode: --channel =="
new_env chan
ctl set --ssid Net24 --psk password12 --band bg >/dev/null
ctl up --channel 11 >/dev/null
check "channel 11 passed to NetworkManager" grep -q '802-11-wireless.channel 11' "$STUB_DIR/calls.log"
ctl down >/dev/null

echo "== same band: hostapd path =="
new_env same STUB_CLIENT=connected STUB_STA_FREQ=2437
ctl set --ssid LabNet --psk correcthorse --band bg >/dev/null
out="$(ctl up 2>&1)"
eq "up reports up" "$(printf '%s\n' "$out" | tail -n1)" up
eq "status up" "$(ctl status)" up
eq "mode is hostapd" "$(cat "$XDG_STATE_HOME/hotspotctl/mode")" hostapd
conf="$STUB_DIR/hostapd.conf.last"
check "ssid written as hex (ssid2)"  grep -qx "ssid2=$(hex LabNet)" "$conf"
check "follows client channel 6"      grep -qx "channel=6" "$conf"
check "HT enabled"                    grep -qx "ieee80211n=1" "$conf"
check "WMM enabled"                   grep -qx "wmm_enabled=1" "$conf"
check "DTIM 1"                        grep -qx "dtim_period=1" "$conf"
check "OFDM-only rates on 2.4 GHz"    grep -q "^basic_rates=60 120 240" "$conf"
check "hostapd.conf is mode 600"      test "$(stat -c %a "$(run hostapd.conf)")" = 600
check "client power save turned off"  grep -q 'iw dev wlp4s0 set power_save off' "$STUB_DIR/calls.log"
check "privileged command line has no credentials" bash -c '! grep "^elevate " "$0" | grep -q correcthorse' "$STUB_DIR/calls.log"
check "password not in the helper script" bash -c '! grep -q correcthorse "$0"' "$(run priv)"
check "dnsmasq started"               grep -q '^dnsmasq ' "$STUB_DIR/calls.log"
ctl down >/dev/null
eq "down -> down" "$(ctl status)" down
check "ttvap0 removed" test ! -e "$STUB_DIR/ap"
check "power save restored to previous value" grep -q 'iw dev wlp4s0 set power_save on' "$STUB_DIR/calls.log"

new_env fallback STUB_CLIENT=connected STUB_STA_FREQ=2437 STUB_HOSTAPD_FAIL_TUNED=1
ctl set --ssid LabNet --psk correcthorse --band bg >/dev/null
out="$(ctl up 2>&1)"
eq "tuned config failure falls back to minimal" "$(printf '%s\n' "$out" | tail -n1)" up
check "fallback conf has no HT line" bash -c '! grep -q ieee80211n "$0"' "$STUB_DIR/hostapd.conf.last"
ctl down >/dev/null

new_env same5 STUB_CLIENT=connected STUB_STA_FREQ=5745
ctl set --ssid Lab5 --psk correcthorse --band a >/dev/null
ctl up >/dev/null 2>&1
check "5 GHz: hw_mode a, channel 149" bash -c 'grep -qx hw_mode=a "$0" && grep -qx channel=149 "$0" && ! grep -q basic_rates "$0"' "$STUB_DIR/hostapd.conf.last"
ctl down >/dev/null

echo "== two bands: P2P path =="
new_env p2p STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_MCC=1
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
out="$(ctl up 2>&1)"
eq "up reports up" "$(printf '%s\n' "$out" | tail -n1)" up
printf '%s\n' "$out" | grep -qi 'time-slices' && ok "warns about time-slicing" || bad "warns about time-slicing"
eq "status up" "$(ctl status)" up
check "GO on 2437 MHz"        grep -q 'p2p_group_add persistent=0 freq=2437' "$STUB_DIR/calls.log"
check "ssid sent as hex"      grep -q "set_network 0 ssid $(hex TinyNet)" "$STUB_DIR/calls.log"
check "dtim_period requested" grep -q 'set_network 0 dtim_period 1' "$STUB_DIR/calls.log"
check "client power save off" grep -q 'iw dev wlp4s0 set power_save off' "$STUB_DIR/calls.log"
check "goif readable by users" test "$(stat -c %a "$(run goif)")" = 644
ctl down >/dev/null
eq "down -> down" "$(ctl status)" down
check "GO removed" test ! -e "$STUB_DIR/go"
check "wpa network removed" grep -q 'remove_network 0' "$STUB_DIR/calls.log"

new_env p2pch STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_MCC=1
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
ctl up --channel 11 >/dev/null 2>&1
check "--channel 11 -> 2462 MHz" grep -q 'freq=2462' "$STUB_DIR/calls.log"
ctl down >/dev/null

echo "== firmware / mcc =="
new_env fw STUB_CLIENT=connected STUB_STA_FREQ=5745
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
eq "mcc off at start" "$(ctl mcc status)" off
out="$(ctl up 2>&1)"
eq "up enables mcc, then starts P2P" "$(printf '%s\n' "$out" | tail -n1)" up
eq "mcc on after up" "$(ctl mcc status)" on
check "firmware cached atomically (no .part left)" test ! -e "$XDG_STATE_HOME/hotspotctl/firmware/rtw89/rtw8852b_fw-1.bin.part"
check "root-owned copy made in state dir" test -f "$(run fw)/rtw89/rtw8852b_fw-1.bin"
check "kernel path points at the verified copy" grep -qx "$(run fw)" "$HOTSPOTCTL_TEST_FWPATH"
printf '%s\n' "$out" | grep -q 'not pinned' && ok "tells how to pin" || bad "tells how to pin"
sum="$(ctl mcc hash)"
eq "mcc hash is 64 hex chars" "$(printf '%s' "$sum" | grep -cE '^[0-9a-f]{64}$')" 1
ctl down >/dev/null
out="$(ctl mcc off 2>&1)"
eq "mcc off reloads the driver and reports off" "$(printf '%s\n' "$out" | tail -n1)" off
eq "mcc status off afterwards" "$(ctl mcc status)" off
check "firmware path cleared" test -z "$(tr -d '\n' < "$HOTSPOTCTL_TEST_FWPATH")"
check "verified copy removed" test ! -e "$(run fw)"

new_env fwpin STUB_CLIENT=connected STUB_STA_FREQ=5745 HOTSPOTCTL_FW_SHA256="$(printf 'F%.0s' {1..60000} | sha256sum | awk '{print $1}')"
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
out="$(ctl up 2>&1)"
eq "correct pin accepted" "$(printf '%s\n' "$out" | tail -n1)" up
ctl down >/dev/null
new_env fwbad STUB_CLIENT=connected STUB_STA_FREQ=5745 HOTSPOTCTL_FW_SHA256=0000000000000000000000000000000000000000000000000000000000000000
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
check "wrong pin refuses the download" bash -c '! "$0" up --ssid Temp --psk temppass123' "$C"
check "bad firmware not kept" test ! -e "$XDG_STATE_HOME/hotspotctl/firmware/rtw89/rtw8852b_fw-1.bin"
eq "temporary override rolled back after failure" "$(ctl get ssid)" TinyNet
eq "...and the saved password too" "$(ctl get psk)" correcthorse
check "...and no original file left" test ! -e "$XDG_STATE_HOME/hotspotctl/original"
new_env fwhtml STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_CURL_HTML=1
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
check "HTML error page rejected as firmware" bash -c '! "$0" up' "$C"
new_env fwfail STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_CURL_FAIL=1
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
check "download failure reported" bash -c '! "$0" up' "$C"

echo "== --solo =="
new_env solo STUB_CLIENT=connected STUB_STA_FREQ=5745
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
out="$(ctl up --solo 2>&1)"
eq "solo up" "$(printf '%s\n' "$out" | tail -n1)" up
eq "mode nm (single channel)" "$(cat "$XDG_STATE_HOME/hotspotctl/mode")" nm
eq "wifi client disconnected" "$(ctl wifi status)" down
check "no P2P, no firmware reload" bash -c '! grep -qE "p2p_group_add|modprobe" "$0"' "$STUB_DIR/calls.log"
ctl down >/dev/null

echo "== failure paths leave nothing behind =="
new_env dnsfail STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_MCC=1 STUB_DNSMASQ_FAIL=1
ctl set --ssid Keep --psk keeppass123 --band bg >/dev/null
check "up fails when dnsmasq fails" bash -c '! "$0" up --ssid Temp --psk temppass123' "$C"
eq "status down" "$(ctl status)" down
check "no mode file left" test ! -e "$XDG_STATE_HOME/hotspotctl/mode"
check "P2P group removed" test ! -e "$STUB_DIR/go"
check "wpa network removed" grep -q 'remove_network 0' "$STUB_DIR/calls.log"
eq "override rolled back (ssid)" "$(ctl get ssid)" Keep
new_env hpfail STUB_CLIENT=connected STUB_STA_FREQ=2437 STUB_HOSTAPD_FAIL=1
ctl set --ssid Keep --psk keeppass123 --band bg >/dev/null
check "up fails when hostapd fails twice" bash -c '! "$0" up' "$C"
check "ttvap0 cleaned up" test ! -e "$STUB_DIR/ap"
check "no mode file left" test ! -e "$XDG_STATE_HOME/hotspotctl/mode"

echo "== overrides, restarts and set =="
new_env restart STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_MCC=1
ctl set --ssid Base --psk basepass123 --band bg >/dev/null
ctl up --ssid Temp --psk temppass123 >/dev/null 2>&1
ctl up --channel 11 >/dev/null 2>&1
eq "restart keeps the temporary ssid" "$(ctl get ssid)" Temp
check "restart used the temporary ssid" grep -q "set_network 0 ssid $(hex Temp)" "$STUB_DIR/calls.log"
ctl set --ssid Permanent >/dev/null
ctl down >/dev/null
eq "permanent set during an override survives down" "$(ctl get ssid)" Permanent
eq "untouched fields return to the originals" "$(ctl get psk)" basepass123

new_env zero STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_MCC=1
ctl set --ssid TinyNet --psk correcthorse --band bg >/dev/null
ctl up --channel 09 >/dev/null 2>&1
check "channel 09 is decimal 9 (2452 MHz)" grep -q 'freq=2452' "$STUB_DIR/calls.log"
ctl down >/dev/null

new_env mccrun STUB_CLIENT=connected STUB_STA_FREQ=2437 STUB_MCC=1
ctl set --ssid LabNet --psk correcthorse --band bg >/dev/null
ctl up >/dev/null 2>&1
ctl mcc off >/dev/null 2>&1
eq "mcc off stops a running hotspot first" "$(ctl status)" down
check "no stale mode file" test ! -e "$XDG_STATE_HOME/hotspotctl/mode"

echo "== concurrency =="
new_env lock
ctl set --ssid LabNet --psk correcthorse --band bg >/dev/null
mkdir -p "$XDG_STATE_HOME/hotspotctl"
( flock 9; sleep 4 ) 9>"$XDG_STATE_HOME/hotspotctl/lock" &
sleep 0.5
out="$(ctl up 2>&1)"; rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'still running' && ok "second command waits then fails cleanly" || bad "second command waits then fails cleanly" "$out"
wait

echo "== diag =="
new_env diag STUB_CLIENT=connected STUB_STA_FREQ=5745 STUB_MCC=1
ctl set --ssid TinyNet --psk topsecret123 --band bg >/dev/null
ctl up >/dev/null 2>&1
out="$(ctl diag 2>&1)"
printf '%s' "$out" | grep -q 'different channels' && ok "diag flags time-slicing" || bad "diag flags time-slicing"
printf '%s' "$out" | grep -q 'tx retries' && ok "diag shows station stats" || bad "diag shows station stats"
printf '%s' "$out" | grep -q 'busy 25%' && ok "diag shows channel load" || bad "diag shows channel load" "$out"
printf '%s' "$out" | grep -q topsecret123 && bad "diag leaks the password" || ok "diag never prints the password"
ctl down >/dev/null

echo "== privileged helper =="
new_env helper
"$C" _helper start phy0 aa:bb:cc:dd:ee:ff wlp4s0 g 6 'a b' 'pw pw pw pw' > "$T/helper.sh"
check "helper script parses"  bash -n "$T/helper.sh"
check "no passphrase embedded in the helper" bash -c '! grep -q "pw pw pw pw" "$0"' "$T/helper.sh"
mkdir -p "$XDG_STATE_HOME/hotspotctl"
printf 'wlp4s0\n2437\n%s\npw pw pw pw\n' "$(printf 'x%.0s' {1..33})" > "$(run priv.args)"
HOTSPOTCTL_TESTING=1 HOTSPOTCTL_TEST_BINDIR="$STUBS" "$C" _helper p2p-start | /bin/bash -s "$XDG_STATE_HOME/hotspotctl" p2p-start; rc=$?
[ "$rc" -ne 0 ] && grep -q 'bad ssid' "$(run priv.log)" && ok "helper rejects a bad ssid itself" || bad "helper rejects a bad ssid itself" "rc=$rc log=$(cat "$(run priv.log)" 2>&1)"
printf 'wlp4s0\n2437\nok-ssid\n%s\n' "$(printf 'abcdefgh\tij')" > "$(run priv.args)"
HOTSPOTCTL_TESTING=1 HOTSPOTCTL_TEST_BINDIR="$STUBS" "$C" _helper p2p-start | /bin/bash -s "$XDG_STATE_HOME/hotspotctl" p2p-start; rc=$?
[ "$rc" -ne 0 ] && grep -q 'bad passphrase' "$(run priv.log)" && ok "helper rejects a bad passphrase itself" || bad "helper rejects a bad passphrase itself" "rc=$rc"

echo "== test hooks are inert in production =="
got="$(env HOTSPOTCTL_ELEVATE=/bin/false HOTSPOTCTL_TEST_BINDIR=/tmp/evil HOTSPOTCTL_TEST_FWPATH=/tmp/evil HOTSPOTCTL_TESTING=0 "$C" _helper stop wlp4s0 | grep -E '^HS_(TEST|BINDIR|FWPATH)=' | tr '\n' ' ')"
eq "test hooks stay fixed without HOTSPOTCTL_TESTING=1" "$got" "HS_TEST=0 HS_BINDIR='' HS_FWPATH=/sys/module/firmware_class/parameters/path "

echo
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ]
