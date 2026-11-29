# hotspot-tile

ปุ่ม Wi-Fi Hotspot ใน Quick Settings ของ GNOME Shell 46 (Zorin OS 18) + คำสั่ง `hotspotctl`
เป็นโปรเจกต์อิสระ ไม่เกี่ยวกับ S3-tinyTV (tinytv อยู่ฝั่ง Windows แค่เรียก `hotspotctl` ถ้าติดตั้งไว้)
เครื่อง Linux นี้เก็บแค่โปรเจกต์นี้ (`~/Documents/VScode project/hotspot-tile` + symlink `~/.local/bin/hotspotctl`);
`~/Documents/tv` เป็นแค่ working copy ของสคริปต์ streamer ที่จะไปอัปเดตฝั่ง Windows ไม่ใช่ส่วนของโปรเจกต์นี้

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
- CLI เพิ่มสำหรับกรณีคนละย่าน: `hotspotctl mcc status|on|off` (ดู/เปิด/รีเซ็ต firmware override; ปกติ `up` ทำให้เอง)

## Hotspot กับ Wi-Fi ทำงานแยกกันอย่างไร
- **hotspot ไม่ต้องรอให้ต่อ Wi-Fi ก่อน** — เปิดได้ตอนไม่ต่ออะไรเลย (ถ้าวิทยุ Wi-Fi ปิดอยู่ จะเปิดให้) เป็นเครือข่ายวงในที่ให้อุปกรณ์เชื่อมได้ แต่ไม่มีเน็ตให้แชร์
- Wi-Fi ต่ออยู่ + เปิด hotspot = ใช้พร้อมกันบนการ์ดตัวเดียว ด้วยอินเทอร์เฟซเสมือน `ttvap0` (ต้องไดรเวอร์รองรับ, สองฝั่งต้อง **ย่านเดียวกัน**, ถามรหัสผ่านผ่านหน้าต่าง `pkexec`, หายเองตอนรีบูต)
- ลำดับสำคัญ: `hostapd` ต้องสตาร์ท**ก่อน** `ip link set ttvap0 up` — hostapd จะเปลี่ยน interface เป็น type `AP` แล้ว bring up เอง ถ้า `ip link up` ก่อนจะโดน `EBUSY` เพราะ driver อนุญาต `managed` ได้แค่ 1 ตัว (client ก็เป็น managed อยู่แล้ว)
- บนการ์ดนี้ NetworkManager/wpa_supplicant **ไม่สามารถ grab `ttvap0` ได้** จึงใช้ `hostapd` + `dnsmasq` เลี้ยง AP แทน (ต้องมีแพ็กเกจ `hostapd`; service ถูก mask ไว้ไม่ติดบูต) ได้ IP `10.42.0.1/24` และ DHCP `10.42.0.2–30`
- **คนละย่าน (Wi-Fi 5 GHz + hotspot 2.4 GHz) ทำได้แล้ว** ด้วย P2P-GO + เปลี่ยน firmware ชั่วคราว: firmware เดิม `rtw8852b_fw-1.bin` คือ 0.29.29.5 ต่ำกว่าเกณฑ์ `BEACON_FILTER` ของ kernel (0.29.29.7) เลยประกาศ only `#channels <= 1`. `hotspotctl up` จะก็อป firmware 0.29.29.15 ไปไว้ใน `~/.local/state/hotspotctl/firmware/`, ตั้ง `/sys/module/firmware_class/parameters/path` แล้ว reload `rtw89` **ครั้งเดียวต่อการเปิดเครื่อง** ก่อน reload โปรแกรมจะจำ connection/SSID ที่ใช้อยู่ แล้วสั่ง `nmcli connection up <connection เดิม> ifname <dev>` ทันทีที่ adapter กลับมา (ไม่รอ ~20 วิแล้วไปยิง `wifi connect` ซ้ำตอน NM กำลัง associate — จุดที่เคยทำให้หลุดแล้วต้องกด reconnect เอง) วัดบนเครื่องจริง 29 พ.ย.: reload `20:12:43–44` → Wi-Fi กลับเอง `20:12:50–51` → GO ขึ้น `20:12:57` หลังจากนั้น `iw list` มี combo ที่สอง `#channels <= 2` → เปิด **P2P-GO** ด้วย SSID/รหัสที่ต้องการบน channel 6 (2437 MHz) ขณะ client ยังอยู่ channel 149 (5745 MHz) ได้ IP `10.42.0.1/24` + DHCP เหมือนเดิม
- ถ้าต้องการตรวจ/รีเซ็ตส่วนนี้ใช้ `hotspotctl mcc status|on|off` — ค่าที่ `/sys` หายไปตอน reboot เอง (ไม่มี systemd/sudoers/iptables/`autoconnect=yes`) มีแค่ไฟล์ firmware ใน state dir ที่เก็บไว้
- ⚠️ ครั้งแรกที่เปิดโหมดคนละย่าน Wi-Fi จะหลุดชั่วคราวจากการ reload ไดรเวอร์ — ในเครื่องนี้ USB tethering ยังใช้ได้ระหว่างนั้น แต่ยังควรเช็ค `nmcli device status` และ `ping 8.8.8.8` หลังเปิด/ปิดทุกครั้ง อย่าถือว่าเน็ตยังอยู่โดยไม่ได้เช็ค
- ปุ่ม Wi-Fi ดั้งเดิมของ GNOME ยังเป็น "สวิตช์วิทยุ" เหมือนเดิม: ปิดมันแล้ว hotspot ที่ใช้วิทยุตัวเดียวกันจะดับด้วย → ถ้าต้องการตัด client แบบแยกวิทยุให้ใช้ `hotspotctl wifi down` จาก CLI
- `hotspotctl down` ไม่ได้เชื่อม Wi-Fi กลับให้เองแล้ว (เดิมเคยทำและอาจไปติดเน็ตเวิร์กอื่นที่ไม่ตั้งใจ) ให้ใช้ `hotspotctl wifi up` หรือ tile Wi-Fi ของ GNOME แทน

## สถานะการทดสอบ
ทดสอบตรรกะกับ nmcli จำลองแล้ว (ตั้งค่า → เปิด → override → คืนค่า → Wi-Fi link) และทดสอบกับเครื่องจริงแล้ว: เปิด/ปิด hotspot แบบไม่พร้อม Wi-Fi, tile โผล่ใน Quick Settings (Enabled/ACTIVE), prefs เปลี่ยน SSID/รหัสผ่านจน ESP เชื่อมได้, concurrent mode ด้วย hostapd แบบ**ย่านเดียวกัน** (`ttvap0` type AP, client ยังติด Wi-Fi เดิม, `down` ลบ AP ได้โดยไม่กระทบ client), `hotspotctl wifi up|down` ไม่ตัดเน็ต, และ concurrent **คนละย่าน** ด้วย P2P-GO (GO อยู่ channel 6 / client อยู่ channel 149, ping 3/3, ESP32 join ได้และ stream ทำงานหลัง reboot)
ยังไม่ได้ทดสอบ: ตำแหน่ง tile ด้วยตา และเสถียรภาพของ USB tethering หลังสลับโหมดหลายรอบ
