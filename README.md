# hotspotCtl

**Run a Wi-Fi hotspot on a different band than your own Wi-Fi connection, on one Realtek card, from a single GNOME Quick Settings tile.**

Normally a laptop with a Realtek RTL8852BE (`rtw89`) can run a hotspot and a Wi-Fi client together only if both use the same channel. `hotspot-tile` removes that limit: stay online on 5 GHz and host a 2.4 GHz hotspot at the same time. Without Wi-Fi, or with the same band, it falls back to simpler modes automatically. The tile is a thin front end for `hotspotctl`, a small command-line tool that does the actual work.

> **Target:** GNOME Shell 46 (developed on Zorin OS 18) · NetworkManager · user-level install, no `sudo` for setup

It is a standalone project. It was originally built because [S3-tinyTV](https://github.com/RYUKIUN/S3-tinyTV) (an ESP32-S3 wireless extended monitor) needs a 2.4 GHz network that the PC can host while staying online on 5 GHz, and tinyTV can call `hotspotctl` for that. Nothing here depends on tinyTV, and you can use it for anything that needs a hotspot.


---

## Features

- **Quick Settings tile** to turn the hotspot on or off, showing the current SSID as its subtitle.
- **Settings dialog** (arrow on the tile → *Hotspot settings…*) for SSID, password and band.
- **Works without Wi-Fi.** The hotspot does not need an existing connection; it only needs the radio on (it switches the radio on if needed).
- **Wi-Fi + hotspot at the same time** on a single adapter, using a virtual interface (`ttvap0`).
- **Different-band mode** (e.g. client on 5 GHz, hotspot on 2.4 GHz) for Realtek `rtw89` cards such as the RTL8852BE. See [Different-band mode](#different-band-mode-realtek-rtw89).
- **Temporary overrides.** `hotspotctl up --ssid … --psk … --band …` applies settings for one session, and `down` restores your saved ones.
- **Nothing sticks around.** No systemd units, no sudoers edits, no firewall rules, and `autoconnect` is always off, so the hotspot never starts on boot.

## Install

```bash
./install.sh
```

Then reload GNOME Shell so it notices the new extension and enable it:

```bash
# X11:     press Alt+F2, type  r  and press Enter
# Wayland: log out and back in
gnome-extensions enable hotspot-tile@local
```

If it reports that the extension does not exist, reload the shell once more and retry.

The installer copies the extension to `~/.local/share/gnome-shell/extensions/` and symlinks `hotspotctl` to `~/.local/bin/`, so keep the cloned folder where it is. To remove everything:

```bash
./install.sh --uninstall   # extension + symlink
./install.sh --purge       # also deletes cached firmware and saved state
```

### Requirements

| Needed for | Packages |
|---|---|
| Basic hotspot (no Wi-Fi client) | `network-manager` (`nmcli`) |
| Wi-Fi + hotspot together | `iw`, `hostapd`, `dnsmasq` |
| Different-band mode | `wpa_supplicant` (`wpa_cli`), `curl` (used once to fetch firmware) |
| Privileged steps | `sudo` in a terminal, or `pkexec` (a graphical password prompt) otherwise |

```bash
sudo apt install iw hostapd dnsmasq wpasupplicant
sudo systemctl mask hostapd   # optional: stops the package's own service from starting on boot
```

## Usage

### The tile

- **Click** the *Hotspot* tile to switch it on or off.
- Open the arrow next to it → **Hotspot settings…** to set the SSID (1–32 bytes), password (8–63 printable ASCII characters) and band (2.4 or 5 GHz). Changes apply the next time the hotspot starts.
- GNOME's own Wi-Fi tile is unchanged and still controls the Wi-Fi radio.

Settings live in the NetworkManager profile named `Hotspot`, the same one GNOME Settings → Wi-Fi uses, so everything stays in sync.

### The CLI

```text
hotspotctl status                          # prints "up" or "down"
hotspotctl get ssid|psk|band               # band: bg = 2.4 GHz, a = 5 GHz
hotspotctl set [--ssid S] [--psk P] [--band bg|a]    # permanent change
hotspotctl up  [--ssid S] [--psk P] [--band bg|a] [--channel N] [--solo]
                                           # start; ssid/psk/band are a TEMPORARY override
                                           # restored by down. --channel picks the channel;
                                           # --solo disconnects the client first (lowest jitter).
hotspotctl down                            # stop, remove ttvap0, restore saved values
hotspotctl wifi status|up|down             # control only the Wi-Fi client (never touches the radio)
hotspotctl mcc status|on|off|hash          # inspect/enable/reset two-channel mode; hash prints sha256
hotspotctl diag                            # read-only channels / power save / stations / channel load
```

Example: start a throwaway 2.4 GHz network, then go back to your normal settings.

```bash
hotspotctl up --ssid LabNet --psk correcthorse --band bg
# ...use it...
hotspotctl down      # your original SSID / password / band are put back
```

Environment variable: `HOTSPOT_CON` selects a different NetworkManager profile name (default `Hotspot`).

## How it works

`hotspotctl` picks one of three modes each time you run `up`:

| Situation | Mode | How the AP is run |
|---|---|---|
| Wi-Fi not connected | `nm` | Plain NetworkManager hotspot profile (`ipv4.method shared`) |
| Wi-Fi connected, **same band** as the hotspot | `hostapd` | Virtual interface `ttvap0` + `hostapd` + `dnsmasq` |
| Wi-Fi connected, **different band** | `p2p` | Wi-Fi P2P Group Owner via `wpa_supplicant` + `dnsmasq` (needs two-channel support) |

In the concurrent modes the hotspot network is `10.42.0.1/24` with DHCP leases from `10.42.0.2` to `10.42.0.30`. It is a local network for connected devices; `hotspotctl` does not set up NAT or internet forwarding in these modes.

Notes on the same-band mode, in case you are debugging your own card:

- The driver must support a `managed` + `AP` interface combination (check `iw list | grep -A4 "valid interface combinations"`), and both must share one channel.
- `hostapd` has to start **before** the interface is brought up. It switches the interface to AP mode itself, and an earlier `ip link set up` fails with `EBUSY` because the driver allows only one `managed` interface.
- On the development machine NetworkManager/wpa_supplicant could not take over the second interface, hence `hostapd` + `dnsmasq` instead.

Everything privileged goes through one generated helper script (in `~/.local/state/hotspotctl/`), so a full start or stop needs only a single password prompt. Its arguments — including the password — travel in a `0600` file rather than on the `sudo`/`pkexec` command line. A `flock` lock prevents two tile clicks (or a CLI call and a tile click) from racing each other.

An optional polkit rule can be installed outside this repository to allow the helper without a graphical prompt; the installer does **not** touch system files.

### Different-band mode (Realtek `rtw89`)

Running Wi-Fi on one band and a hotspot on another needs the driver's two-channel (MCC) combination. On the RTL8852B, the stock firmware `0.29.29.5` is just below the kernel's `BEACON_FILTER` threshold (`0.29.29.7`), so the driver only advertises one channel.

When you ask for a different-band hotspot, `hotspotctl up` will:

1. Copy a newer firmware (0.29.29.15) from `linux-firmware` into `~/.local/state/hotspotctl/firmware/` (one-time download, needs `curl`).
2. Point `/sys/module/firmware_class/parameters/path` at it and reload `rtw89`. This happens **once per boot**.
3. Reconnect the Wi-Fi connection that was active before the reload.
4. Start a P2P Group Owner on the hotspot's band with your SSID and password.

Measured on the development machine (29 Nov 2026): Wi-Fi client on channel 149 (5 GHz) with the hotspot on channel 6 (2.4 GHz) at the same time, with an ESP32 joining and streaming.

`hotspotctl mcc status|on|off|hash` lets you check, enable or reset step 2 manually, or print the sha256 of the cached firmware. Set `HOTSPOTCTL_FW_SHA256` to that value to pin it: a download or a load that does not match is refused. The `/sys` setting disappears at reboot; only the firmware file stays in the state directory. `mcc off` also reloads the driver, so the old firmware is really active again.

> **Heads-up:** the first time you use this mode in a session, Wi-Fi drops briefly while the driver reloads. After enabling or disabling it, check `nmcli device status` (and e.g. `ping 8.8.8.8`) rather than assuming you are still online.

This mode is specific to hardware that exposes the same limitation. On other adapters, same-band concurrent mode (or a hotspot without Wi-Fi) is what you get.

## Performance: latency and jitter

If packets to an ESP show 10–60 ms of swinging latency, first find out **which** problem it is. They leave different fingerprints:

| Cause | Fingerprint | Fix |
| --- | --- | --- |
| **Radio time-slicing (MCC).** In different-band mode one radio alternates between the client channel and the hotspot channel; the hotspot is off-air for part of every ~100 ms cycle. | Delays repeat every ~100 ms, at the same phase of each cycle. | `hotspotctl up --solo` (client off, one channel), or keep client and hotspot on the same band. |
| **Device power save / DTIM.** An ESP in modem sleep only wakes at beacons, so downlink frames wait for the next one. | Also periodic (beacon interval × DTIM). | On the ESP: `esp_wifi_set_ps(WIFI_PS_NONE)`. `hotspotctl` requests DTIM 1. |
| **Interference / congestion / weak signal.** | Random, no period; `diag` shows high channel busy %, low signal or many retries. | Move the channel (`up --channel 1\|6\|11`), move the ESP closer. |
| **Multicast or broadcast.** Sent after the DTIM beacon at the lowest basic rate. | Large, regular delays on those packets only. | Always send **unicast** to the ESP's IP (`10.42.0.x`). |

Measure before changing anything:

```bash
tools/latency_probe.py 10.42.0.2 -d 30        # ICMP, 5 ms interval; --udp PORT if the ESP echoes UDP
hotspotctl diag > diag.txt
tools/latency_probe.py --selftest             # checks the analysis on a simulated link
```

The probe prints percentiles, jitter, a histogram and whether the delays repeat. Compare three runs on the same spot: current setup, `hotspotctl up --solo`, and same-band.

`hotspotctl` already does the low-risk things: HT/WMM, DTIM 1 and OFDM-only rates on 2.4 GHz in same-band mode (with automatic fallback to the old minimal config), DTIM 1 for the P2P group, and it turns the PC's client power save off while the hotspot is up, restoring it on `down`. None of these removes MCC time-slicing — if the probe shows a ~100 ms period in different-band mode, `--solo` or same-band is the fix, not tuning. Kernel parameters such as `rtw89_core.disable_ps_mode=1` or `rtw89_pci.disable_aspm_l1=1` are persistent system changes and are left to you; on the development machine they did not remove the MCC jitter.

## Good to know

- **GNOME's Wi-Fi tile is still the radio switch.** Turning it off also turns off a hotspot that shares the radio. To disconnect only the client, run `hotspotctl wifi down`.
- **`hotspotctl down` does not reconnect Wi-Fi.** It used to, and that could join an unintended network. Use `hotspotctl wifi up` or the GNOME tile.
- **Reboot clears the temporary parts** (virtual interfaces, the firmware path override). The hotspot never autostarts.
- **ESP32 and many IoT boards are 2.4 GHz only.** Keep the band on 2.4 GHz for them.
- The extension targets GNOME Shell 46 only; other versions may refuse to load it.

## Testing

`tests/run_test.sh` runs `hotspotctl` against stub `nmcli`, `iw`, `ip`, `wpa_cli`, `hostapd`, `dnsmasq`, `modprobe` and `curl`. It covers all three modes, `--solo`, `--channel`, validation, firmware pinning, the lock, `diag` and the privileged helper. It checks logic, not the driver or the radio:

```bash
tests/run_test.sh ./hotspotctl
```

`tests/p2p_probe.sh` is a non-persistent probe that checks whether your card can run a P2P Group Owner on one band while the client stays on another.

Verified on real hardware: hotspot without Wi-Fi, tile and settings dialog, same-band concurrent mode, different-band concurrent mode (ping and ESP32 join), and `wifi up|down` without dropping the connection. The newer latency tweaks, `--solo`, `--channel`, firmware pinning and `diag` are covered by stub tests but have not yet been tried on the real card. Also not yet verified: the tile's exact position by eye, and USB-tethering stability after many mode switches.

## Project layout

```text
hotspotctl                              CLI that does all the work
install.sh                              user-level installer / uninstaller
gnome-extension/hotspot-tile@local/     Quick Settings tile (extension.js) and settings dialog (prefs.js)
tools/latency_probe.py                  RTT / jitter probe that detects periodic delay (MCC, beacons)
tests/                                  stub-based tests (tests/stubs) and the P2P probe
```

## License

[MIT](LICENSE)
