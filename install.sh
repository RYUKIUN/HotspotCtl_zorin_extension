#!/usr/bin/env bash
# Installs the Quick Settings hotspot tile (GNOME Shell 46) and the hotspotctl helper.
# User-level only: no sudo, no system files. Remove with: ./install.sh --uninstall
# (--purge also deletes the cached firmware and saved state in ~/.local/state/hotspotctl)
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UUID="hotspot-tile@local"
EXT_DST="$HOME/.local/share/gnome-shell/extensions/$UUID"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/hotspotctl"

case "${1:-}" in
  --uninstall|--purge)
    gnome-extensions disable "$UUID" 2>/dev/null || true
    rm -rf "$EXT_DST"
    rm -f "$HOME/.local/bin/hotspotctl"
    [ "$1" = --purge ] && rm -rf "$STATE"
    echo "Removed."; exit 0;;
  "") ;;
  *) echo "Usage: $0 [--uninstall|--purge]" >&2; exit 2;;
esac

ver="$(gnome-shell --version 2>/dev/null | grep -o '[0-9]\+' | head -n1 || true)"
[ "$ver" = 46 ] || echo "WARNING: this extension targets GNOME Shell 46, you have '${ver:-unknown}'. It may refuse to load."

# Tools the CLI needs; only nmcli is required for the basic hotspot.
command -v nmcli >/dev/null 2>&1 || echo "WARNING: nmcli (NetworkManager) not found; hotspotctl will not work."
missing=""
for t in iw hostapd dnsmasq wpa_cli curl flock; do
  command -v "$t" >/dev/null 2>&1 || missing="$missing $t"
done
[ -z "$missing" ] || echo "Note: not installed:$missing  (needed for Wi-Fi + hotspot at the same time; see README, Requirements)"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "Note: $HOME/.local/bin is not in PATH; call hotspotctl by full path or add it to PATH." ;; esac

chmod +x "$DIR/hotspotctl" "$DIR/tools/latency_probe.py"
mkdir -p "$HOME/.local/bin" "$EXT_DST"
ln -sfn "$DIR/hotspotctl" "$HOME/.local/bin/hotspotctl"
rm -rf "${EXT_DST:?}"/*            # no stale files from older versions
cp -r "$DIR/gnome-extension/$UUID/." "$EXT_DST/"

echo "Installed. Now reload GNOME Shell once so it notices the new extension:"
echo "  X11:      press Alt+F2, type  r  and press Enter"
echo "  Wayland:  log out and back in"
echo "Then enable it:   gnome-extensions enable $UUID"
echo "(If it says the extension does not exist yet, reload the shell again and retry.)"
