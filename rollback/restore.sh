#!/usr/bin/env bash
# Restore the stock rtw89 driver stack. Run this yourself — Wi-Fi will drop
# briefly while the modules are unloaded/reloaded.
set -euo pipefail

BACKUP="$HOME/.local/state/hotspotctl/rollback"
KDIR="/lib/modules/$(uname -r)/kernel/drivers/net/wireless/realtek/rtw89"
MODS=(rtw89_8852be rtw89_8852b rtw89_8852b_common rtw89_pci rtw89_core)

if [ ! -d "$BACKUP/stock-modules" ]; then
    echo "Backup not found: $BACKUP/stock-modules" >&2
    exit 1
fi

if [ "${1:-}" = "--files" ]; then
    echo "Restoring stock .ko.zst files into $KDIR ..."
    sudo cp "$BACKUP"/stock-modules/rtw89_*.ko.zst "$KDIR/"
    sudo depmod -a
fi

echo "Modules currently loaded (check for any patched one first):"
lsmod | grep rtw89 || true
echo
echo "Reloading stock rtw89 stack — Wi-Fi will drop briefly."
sudo modprobe -r "${MODS[@]}" 2>/dev/null || true
sudo modprobe rtw89_8852be

echo
echo "--- verify ---"
lsmod | grep rtw89 || true
modinfo rtw89_core | grep -E '^filename|^version'
iw list 2>/dev/null | sed -n '/valid interface combinations/,+4p'
nmcli -t -f DEVICE,TYPE,STATE device status
ping -c 3 -W 2 8.8.8.8 || true
