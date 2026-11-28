#!/usr/bin/env bash
# Non-persistent probe: can rtw89 run a P2P Group Owner on 2.4 GHz while the
# Wi-Fi client stays connected on 5 GHz? This is the MCC path that Linux's
# rtw89 driver implements (STA + P2P-GO), unlike STA + AP.
#
# Result on this machine (2026-11-28): PASS after enabling the 2-channel combo
# with `hotspotctl mcc on` (firmware 0.29.29.15 in XDG state, /sys path override,
# rtw89 reloaded). wpa_supplicant then reports "shared radio frequencies
# (max len 2)" and P2P-GROUP-STARTED ... GO ssid="DIRECT-ZT" freq=2437 while the
# STA stays on 5745 MHz. With stock firmware 0.29.29.5 it FAILS ("max len 1",
# "Cannot force GO on freq (2437 MHz) as all the channels are in use").
# Kept as a reproducible probe. It never touches `nmcli radio`, never
# disconnects the client, and removes the group on exit unless --keep is given.
# Nothing is installed or enabled; the sysfs override dies with the boot.
set -uo pipefail

DEV="${1:-wlp4s0}"
KEEP=0
[ "${2:-}" = "--keep" ] && KEEP=1

die() { echo "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

have iw || die "iw not found"
have wpa_cli || die "wpa_cli not found (sudo apt install wpasupplicant)"
have ip || die "ip not found"

# Must already be on 5 GHz; we do not change the uplink ourselves.
info="$(iw dev "$DEV" info 2>/dev/null)" || die "$DEV not found"
freq="$(awk '/channel/{gsub(/\(/,"",$3); print $3; exit}' <<<"$info")"
[ -n "$freq" ] || die "Could not read the channel of $DEV"
[ "$freq" -ge 5000 ] 2>/dev/null || die "Wi-Fi is on ${freq} MHz (2.4 GHz). Connect to a 5 GHz network first."

if [ -t 0 ] || [ -t 1 ]; then ELEV="sudo"; else ELEV="pkexec"; fi
GO="p2p-${DEV}-0"
cli() { $ELEV wpa_cli -p /run/wpa_supplicant -i "$DEV" "$@"; }

cleanup() {
    # The group number is dynamic (p2p-<dev>-N), and p2p_group_remove sometimes
    # leaves the interface behind — remove every leftover explicitly.
    local iface
    for iface in $(ip -o link show | awk -F: -v d="$DEV" '$2 ~ " p2p-"d"-" {gsub(/^ +/,"",$2); print $2}'); do
        echo "Removing P2P group $iface ..."
        cli p2p_group_remove "$iface" >/dev/null 2>&1 || true
        $ELEV iw dev "$iface" del >/dev/null 2>&1 || true
    done
}
[ "$KEEP" = 0 ] && trap cleanup EXIT

echo "Uplink: $DEV @ ${freq} MHz; creating GO on 2437 MHz (channel 6)"
cli p2p_set go_intent 10 >/dev/null || die "p2p_set go_intent failed"
cli p2p_group_add freq=2437 || die "p2p_group_add failed"

for _ in $(seq 1 50); do
    GO="$(ip -o link show | awk -F: -v d="$DEV" '$2 ~ " p2p-"d"-" {gsub(/^ +/,"",$2); print $2; exit}')"
    [ -n "$GO" ] && iw dev "$GO" info 2>/dev/null | grep -q 'type P2P-GO' && break
    GO=""; sleep 0.2
done
[ -n "$GO" ] || die "P2P-GO interface did not appear"

echo "--- GO interface"
iw dev "$GO" info | grep -E 'addr|type|channel'
echo "--- uplink (must stay 5 GHz)"
iw dev "$DEV" info | grep -E 'addr|type|channel'
echo "--- link"
ip -o link show dev "$GO"
echo "--- recent kernel messages"
journalctl -k -n 80 --no-pager 2>/dev/null | grep -iE 'rtw89|p2p|cfg80211' | tail -n 15 || true

if [ "$KEEP" = 1 ]; then
    echo "GO left running. Remove it later with:"
    echo "  cli p2p_group_remove $GO"
fi
