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
- ค่าเก็บในโปรไฟล์ NetworkManager ชื่อ `Hotspot` (ตัวเดียวกับ GNOME Settings → Wi-Fi) และตั้ง `autoconnect=no` เสมอ จึงไม่ขึ้นเองตอนบูต
- CLI: `hotspotctl status | get ssid|psk|band | set --ssid S --psk P --band bg|a | up [--ssid … --psk … --band …] | down`
  (`up` พร้อม option = override ชั่วคราว, `down` คืนค่าเดิม — tinytv ใช้ส่วนนี้)

## Hotspot กับ Wi-Fi ทำงานแยกกันอย่างไร
- **hotspot ไม่ต้องรอให้ต่อ Wi-Fi ก่อน** — เปิดได้ตอนไม่ต่ออะไรเลย (ถ้าวิทยุ Wi-Fi ปิดอยู่ จะเปิดให้) เป็นเครือข่ายวงในที่ให้อุปกรณ์เชื่อมได้ แต่ไม่มีเน็ตให้แชร์
- Wi-Fi ต่ออยู่ + เปิด hotspot = ใช้พร้อมกันบนการ์ดตัวเดียว ด้วยอินเทอร์เฟซเสมือน `ttvap0` (ต้องไดรเวอร์รองรับ, สองฝั่งต้อง **ย่านเดียวกัน**, ถามรหัสผ่านผ่านหน้าต่างกราฟิก, หายเองตอนรีบูต)
- ข้อจำกัด: ปุ่ม Wi-Fi ดั้งเดิมของ GNOME คือ "สวิตช์วิทยุ" ปิดมันแล้ว hotspot ที่ใช้วิทยุตัวเดียวกันจะดับด้วย

## สถานะการทดสอบ
ทดสอบตรรกะของ `hotspotctl` กับ nmcli จำลองแล้ว (ตั้งค่า → เปิด → override → คืนค่า) ส่วนเสริม GNOME และ NetworkManager จริงยังไม่ได้ทดสอบ
