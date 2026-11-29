#!/usr/bin/env bash
# Exercise hotspotctl with the stub: user's own hotspot -> tinytv override -> restore.
export STUB_DIR; STUB_DIR="$(mktemp -d)"
export XDG_STATE_HOME="$STUB_DIR/state"
export PATH="$(dirname "$0"):$PATH"
chmod +x "$(dirname "$0")/nmcli"
C="$1"
echo "1) user sets own hotspot";        "$C" set --ssid MyOwnNet --psk mypassword1 --band bg
echo "2) user turns it on (tray)";      "$C" up
echo "   status: $("$C" status)  ssid: $("$C" get ssid)"
echo "3) tinytv wants TinyNet";          "$C" up --ssid TinyNet --psk testpass123 --band bg
echo "   status: $("$C" status)  ssid: $("$C" get ssid)  saved-original: $(grep -c o_ssid "$XDG_STATE_HOME/hotspotctl/original")"
echo "4) tinytv again with same values -> no change"; "$C" up --ssid TinyNet --psk testpass123 --band bg
echo "5) tinytv exits -> down + restore"; "$C" down
echo "   status: $("$C" status)  ssid: $("$C" get ssid)  psk: $("$C" get psk)  original-file-left: $([ -f "$XDG_STATE_HOME/hotspotctl/original" ] && echo yes || echo no)"
echo "6) Wi-Fi link tile: client-only"; "$C" wifi up
echo "   wifi: $("$C" wifi status)"; "$C" wifi down
echo "   wifi: $("$C" wifi status)"
echo "7) bad inputs"; "$C" set --psk short; "$C" up --band zz
