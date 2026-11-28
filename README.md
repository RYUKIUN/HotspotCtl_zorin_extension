# hotspot-tile

ปุ่ม Wi-Fi Hotspot ใน Quick Settings ของ GNOME Shell 46 (Zorin OS 18) + คำสั่ง `hotspotctl`
เป็นโปรเจกต์อิสระ ไม่เกี่ยวกับ S3-tinyTV (tinytv แค่เรียก `hotspotctl` ถ้าติดตั้งไว้)

## ติดตั้ง (ระดับ user ไม่ใช้ sudo)
```bash
./install.sh
# X11: กด Alt+F2 พิมพ์ r Enter (Wayland: logout/login)
gnome-extensions enable hotspot-tile@local
```
ถอนการติดตั้ง: `./install.sh --uninstall`

## ใช้งาน
- กดปุ่ม **Hotspot** ใน Quick Settings = เปิด/ปิด ลูกศรข้างปุ่ม → "Hotspot settings…" ตั้ง SSID / รหัสผ่าน / ย่าน (2.4 หรือ 5 GHz)
- ใช้ tile Wi-Fi ดั้งเดิมของ GNOME ตามปกติ (คำสั่ง `hotspotctl wifi status|up|down` ยังมีอยู่สำหรับใช้งานจาก CLI แต่ไม่แสดงเป็น tile)
- ค่าเก็บในโปรไฟล์ NetworkManager ชื่อ `Hotspot` (ตัวเดียวกับ GNOME Settings → Wi-Fi) และตั้ง `autoconnect=no` เสมอ จึงไม่ขึ้นเองตอนบูต
- CLI: `hotspotctl status | get ssid|psk|band | set --ssid S --psk P --band bg|a | up [--ssid … --psk … --band …] | down`
  (`up` พร้อม option = override ชั่วคราว, `down` คืนค่าเดิม — tinytv ใช้ส่วนนี้)

## Hotspot กับ Wi-Fi ทำงานแยกกันอย่างไร
- **hotspot ไม่ต้องรอให้ต่อ Wi-Fi ก่อน** — เปิดได้ตอนไม่ต่ออะไรเลย (ถ้าวิทยุ Wi-Fi ปิดอยู่ จะเปิดให้) เป็นเครือข่ายวงในที่ให้อุปกรณ์เชื่อมได้ แต่ไม่มีเน็ตให้แชร์
- Wi-Fi ต่ออยู่ + เปิด hotspot = ใช้พร้อมกันบนการ์ดตัวเดียว ด้วยอินเทอร์เฟซเสมือน `ttvap0` (ต้องไดรเวอร์รองรับ, สองฝั่งต้อง **ย่านเดียวกัน**, ถามรหัสผ่านผ่านหน้าต่าง `pkexec`, หายเองตอนรีบูต)
- ลำดับสำคัญ: `hostapd` ต้องสตาร์ท**ก่อน** `ip link set ttvap0 up` — hostapd จะเปลี่ยน interface เป็น type `AP` แล้ว bring up เอง ถ้า `ip link up` ก่อนจะโดน `EBUSY` เพราะ driver อนุญาต `managed` ได้แค่ 1 ตัว (client ก็เป็น managed อยู่แล้ว)
- บนการ์ดนี้ NetworkManager/wpa_supplicant **ไม่สามารถ grab `ttvap0` ได้** จึงใช้ `hostapd` + `dnsmasq` เลี้ยง AP แทน (ต้องมีแพ็กเกจ `hostapd`; service ถูก mask ไว้ไม่ติดบูต) ได้ IP `10.42.0.1/24` และ DHCP `10.42.0.2–30`
- **คนละย่าน (Wi-Fi 5 GHz + hotspot 2.4 GHz) ทำไม่ได้บนไดรเวอร์ชุดนี้**: `iw list` มีแค่ `#channels <= 1`; wpa_supplicant log บอก `shared radio frequencies (max len 1)` → `Cannot force GO on freq (2437 MHz) as all the channels are in use`; การบังคับ AP channel 6 ขณะ client อยู่ channel 149 ถูก kernel ปฏิเสธ (`Failed to set beacon parameters / Could not connect to kernel driver`) Windows ทำได้เพราะ driver/firmware ของ Realtek ฝั่ง Windows ประกาศ MCC 2-channel — Linux `rtw89` ของเครื่องนี้ไม่ประกาศ มีทางเดียวที่ไม่ผิดกฎ "ไม่ persist": ใช้ adapter Wi-Fi ตัวที่สอง (USB dongle) เป็น AP 2.4 GHz แยกจาก client
- ⚠️ โหมด concurrent เคยทำให้การแชร์เน็ตผ่าน USB ของมือถือหลุดหลังรันคำสั่ง — หลังเปิด/ปิด hotspot แบบนี้ ให้เช็ค `nmcli device status` และ `ping 8.8.8.8` ทุกครั้ง อย่าถือว่าเน็ตยังอยู่
- ปุ่ม Wi-Fi ดั้งเดิมของ GNOME ยังเป็น "สวิตช์วิทยุ" เหมือนเดิม: ปิดมันแล้ว hotspot ที่ใช้วิทยุตัวเดียวกันจะดับด้วย → ถ้าต้องการตัด client แบบแยกวิทยุให้ใช้ `hotspotctl wifi down` จาก CLI
- `hotspotctl down` ไม่ได้เชื่อม Wi-Fi กลับให้เองแล้ว (เดิมเคยทำและอาจไปติดเน็ตเวิร์กอื่นที่ไม่ตั้งใจ) ให้ใช้ `hotspotctl wifi up` หรือ tile Wi-Fi ของ GNOME แทน

## สถานะการทดสอบ
ทดสอบตรรกะกับ nmcli จำลองแล้ว (ตั้งค่า → เปิด → override → คืนค่า → Wi-Fi link) และทดสอบกับเครื่องจริงแล้ว: เปิด/ปิด hotspot แบบไม่พร้อม Wi-Fi, tile โผล่ใน Quick Settings (Enabled/ACTIVE), prefs เปลี่ยน SSID/รหัสผ่านจน ESP เชื่อมได้, concurrent mode ด้วย hostapd แบบ**ย่านเดียวกัน** (`ttvap0` type AP, client ยังติด Wi-Fi เดิม, `down` ลบ AP ได้โดยไม่กระทบ client), `hotspotctl wifi up|down` ไม่ตัดเน็ต และ P2P-GO/AP คนละย่านถูกปฏิเสธจริง (ดูข้างบน)
ยังไม่ได้ทดสอบ: ESP join ขณะ concurrent, ตำแหน่ง tile ด้วยตา, และเสถียรภาพของ USB tethering หลังสลับโหมด
