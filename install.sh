#!/usr/bin/env bash
# Installs the Quick Settings hotspot tile (GNOME Shell 46) and the hotspotctl helper.
# User-level only: no sudo, no system files. Remove with: ./install.sh --uninstall
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UUID="hotspot-tile@local"
EXT_DST="$HOME/.local/share/gnome-shell/extensions/$UUID"

if [ "${1:-}" = "--uninstall" ]; then
  gnome-extensions disable "$UUID" 2>/dev/null || true
  rm -rf "$EXT_DST"
  rm -f "$HOME/.local/bin/hotspotctl"
  echo "Removed."; exit 0
fi

ver="$(gnome-shell --version 2>/dev/null | grep -o '[0-9]\+' | head -n1 || true)"
[ "$ver" = 46 ] || echo "WARNING: this extension targets GNOME Shell 46, you have '${ver:-unknown}'. It may refuse to load."

chmod +x "$DIR/hotspotctl"
mkdir -p "$HOME/.local/bin" "$EXT_DST"
ln -sfn "$DIR/hotspotctl" "$HOME/.local/bin/hotspotctl"
cp -r "$DIR/gnome-extension/$UUID/." "$EXT_DST/"

echo "Installed. Now reload GNOME Shell once so it notices the new extension:"
echo "  X11:      press Alt+F2, type  r  and press Enter"
echo "  Wayland:  log out and back in"
echo "Then enable it:   gnome-extensions enable $UUID"
echo "(If it says the extension does not exist yet, reload the shell again and retry.)"
