# Rollback snapshot (ก่อน patch rtw89)

ทำไว้ **ก่อน** แตะไดรเวอร์ครับ เป้าหมายคือถ้าผิดพลาดให้กลับมาที่สภาพเดิมได้โดยไม่ต้องรีบูต/ reinstall

## ของที่ก็อปไว้

- ตำแหน่ง: `~/.local/state/hotspotctl/rollback/`
- `stock-modules/rtw89_*.ko.zst` — โมดูลของเคอร์เนล `$(uname -r)` ทั้ง 20 ตัว (2.0 MB) ที่ก็อปมาจาก `/lib/modules` ต้นฉบับ
- `snapshot.txt` — kernel version, `lsmod`, `modinfo`, `iw list` combinations, firmware message, `nmcli device status`, `sha256sum` ของโมดูลทุกตัว
- git ตอนนี้: `cbf21be` (commit ล่าสุดก่อน patch)

**ไม่ได้สำรอง** firmware (`/lib/firmware/rtw89/`) เพราะเราไม่แตะมัน, และ **ไม่ได้แก้** `/lib/modules/...` แต่อย่างใด

## กฎเหล็กสำหรับการ patch

1. **ห้าม** `sudo make install`, ห้าม DKMS, ห้ามเขียนทับ `/lib/modules/...` — เพราะผิดกฎ "nothing persists across reboot"
2. Build ไว้ใน `~/Downloads/rtw89-patched` (หรือคล้ายๆ) แล้วโหลดด้วย `insmod` ตอนsession เดียวเท่านั้น
3. **ห้าม** สร้าง `/etc/modprobe.d/*.conf` หรือ blacklist ถาวร — ถ้าจำเป็นให้ทำแค่ใน session แล้วลบ
4. ทุกครั้งที่โหลด/ถอดโมดูล **Wi-Fi จะหลุดชั่วคราว** — ให้ผู้ใช้เป็นคนรันคำสั่งเหล่านี้เอง

## ถอยกลับแบบ session (ปกติ)

รันสคริปต์นี้ (ต้องใช้ sudo ของผู้ใช้):

```bash
~/Documents/VScode\ project/hotspot-tile/rollback/restore.sh
```

หรือทำเองทีละบรรทัด:

```bash
sudo modprobe -r rtw89_8852be rtw89_8852b rtw89_8852b_common rtw89_pci rtw89_core
sudo modprobe rtw89_8852be
```

ถ้าโมดูลที่โหลดอยู่เป็นตัว patch (อยู่ใน `~/Downloads/...`) ให้ถอดตัวนั้นก่อนตามชื่อที่ `lsmod` แสดง

## ถอยกลับแบบไฟล์ (เผื่อมีคนเผลอ `make install`)

```bash
K=/lib/modules/$(uname -r)/kernel/drivers/net/wireless/realtek/rtw89
sudo cp ~/.local/state/hotspotctl/rollback/stock-modules/rtw89_*.ko.zst "$K/"
sudo depmod -a
sudo modprobe -r rtw89_8852be rtw89_8852b rtw89_8852b_common rtw89_pci rtw89_core
sudo modprobe rtw89_8852be
```

(หรือ `rollback/restore.sh --files` ที่ทำให้คำสั่งข้างบน)

## ตรวจว่ากลับมาแล้ว

```bash
lsmod | grep rtw89
modinfo rtw89_core | grep -E '^filename|^version'
iw list | sed -n '/valid interface combinations/,+4p'
nmcli -t -f DEVICE,TYPE,STATE device status
ping -c 3 -W 2 8.8.8.8
hotspotctl status
```

ค่าที่ควรเห็น: `filename: /lib/modules/7.0.0-38-generic/.../rtw89_core.ko.zst`, combination มี `#channels <= 1`, Wi-Fi connected, ping ผ่าน

## จุดที่ต้องเตือนตอนจบโปรเจกต์

`/etc/sudoers.d/opencode` ยังอยู่ตามที่เจ้าของขอไว้ช่วงทำงาน — ต้องลบตอนจบครับ
