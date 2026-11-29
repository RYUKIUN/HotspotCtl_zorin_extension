# AGENTS.md — hotspot-tile (handoff brief)

You are continuing a small project started in another session. Read this whole file first.
The owner is **RYU**. **Reply to them in Thai** (technical terms/commands stay in English). Explain things
from underlying principles in an easy-to-follow way, without dropping real data or details.

## 1. Goal

A GNOME Shell **Quick Settings tile** for a Wi-Fi hotspot, plus a CLI (`hotspotctl`), that feels like the
native Wi-Fi tile:

- Tap to turn the hotspot on/off, from the same Quick Settings menu as Wi-Fi.
- A settings page to change **SSID, password, band** (2.4/5 GHz).
- **Wi-Fi and hotspot are managed separately**: the user can turn on either one, or both.
- Another project (an ESP32 "tinyTV" streamer, maintained by the owner on the **Windows** machine) calls
  `hotspotctl` to run a hotspot with a specific SSID/password/band and then **put the user's original
  SSID/password/band back**. Keep the CLI contract in §5 stable.
- Scope of this Linux machine: **only this hotspot-tile project** lives in `~/Documents/VScode project/hotspot-tile`
  (with `~/.local/bin/hotspotctl` symlinked here). `~/Documents/tv` is only a scratch copy of the Linux
  streamer script that the owner will update on Windows; do not treat it as part of this project.

Hard requirement from the owner (they were burned by a persistent Windows virtual-display driver that hijacked
their real screen after reboot): **nothing may persist across reboot in a way that can surprise them.**
No systemd units, no sudoers rules, no iptables rules, no `/etc` edits, no `autoconnect=yes`.

## 2. Environment (verified from the owner's own command output)

- Zorin OS 18 (Ubuntu 24.04 base), **GNOME Shell 46.0**, session type **X11**
  (so `Alt+F2` → `r` reloads the shell without logging out).
- Wi-Fi adapter interface: **`wlp4s0`** (MAC 9c:c7:d3:a2:a7:4a), Realtek **rtw89** driver
  (the owner has an out-of-tree `~/Downloads/rtw89` checkout). Wired NIC: `enp3s0`.
- `iw list` reports:
  ```
  valid interface combinations:
      * #{ managed } <= 1, #{ AP, P2P-client, P2P-GO } <= 1, total <= 2, #channels <= 1
  ```
  → hardware supports **managed + AP at the same time**, but both must share **one channel**.
- `sudo iw dev wlp4s0 interface add ap0 type __ap addr 9c:c7:d3:a2:a7:4b` **succeeded** (a virtual AP
  interface can be created). Simultaneous operation itself has **not** been proven yet.
- The owner's internet is currently a **phone hotspot named "syn"**. At test time it was on **channel 161
  (5 GHz)** even though the owner believed it was 2.4 GHz. ESP32 devices (the consumer of the hotspot) only
  do **2.4 GHz**, so the Wi-Fi uplink must be moved to 2.4 GHz for concurrent mode to be useful.
  Note: a NetworkManager connection profile named "syn" also exists for Ethernet (`enp3s0`), so
  `nmcli connection up "syn"` picks the wrong one. Use `nmcli device wifi connect` / the device name,
  never assume profile name == SSID.
- No shell access to the owner's machine from the previous session: everything below that touches real
  NetworkManager / GNOME Shell is **untested**.

## 3. Why the design looks like this (principles)

1. **Windows needs a Wi-Fi connection before it will start Mobile Hotspot** because that feature is Internet
   Connection Sharing (it needs an upstream to share). That is policy, not hardware. NetworkManager's
   `ipv4.method shared` has no such requirement: an AP with no uplink still works as a local network.
   → `hotspotctl up` must **not** require Wi-Fi to be connected (it only turns the radio on if needed).
2. **NetworkManager binds one active connection per device.** If you activate an AP profile on `wlp4s0`
   while it is a Wi-Fi client, the client connection is dropped, even though the hardware could do both.
   → For concurrent mode, create a second virtual interface (`ttvap0`, type `__ap`) and activate the
   hotspot profile on *that*. Creating it needs root (`sudo` in a TTY, `pkexec` from the GUI). It vanishes
   at reboot, which is the desired "nothing persistent" behavior.
3. **`#channels <= 1`**: the hotspot must use the Wi-Fi client's channel/band. `hotspotctl` reads the channel
   from `iw dev <dev> info`, and refuses with a clear message if the hotspot band ≠ the Wi-Fi band.
4. **The native GNOME Wi-Fi tile is a radio switch** (`nmcli radio wifi`). Turning it off kills the hotspot
   because they share the radio. Independent control of "Wi-Fi client" vs "hotspot" therefore needs a control
   that only connects/disconnects the client side (`nmcli device disconnect/connect`) and leaves the radio on.
   (See open decision in §6.)
5. Settings live **in the NetworkManager profile `Hotspot`** (the same one GNOME Settings → Wi-Fi → ⋮ → "Turn On
   Wi-Fi Hotspot" uses), so there is a single source of truth and nothing duplicated in GSettings.
   `autoconnect` is forced to `no` every time.

## 4. Repository layout

```
hotspotctl                                  bash; all real logic (NM + iw)
install.sh                                  user-level install/uninstall (copies files; no sudo)
gnome-extension/hotspot-tile@local/
    metadata.json                           uuid hotspot-tile@local, shell-version ["46"]
    extension.js                            QuickMenuToggle + SystemIndicator (ESM, GNOME 46 API)
    prefs.js                                Adw prefs: SSID (EntryRow), password (PasswordEntryRow), band (ComboRow)
tests/nmcli                                 python stub of nmcli (one "Hotspot" profile in $STUB_DIR/state.json)
tests/run_test.sh                           scenario test: set → up → override → down/restore → bad input
```

`extension.js` is deliberately thin: it only shells out to `hotspotctl` (status poll every 5 s, `up`/`down` on
click, `get ssid` for the subtitle). Keep logic in `hotspotctl` so the CLI and the tile never diverge.

### Dev install (symlinks, so edits apply immediately)
```bash
chmod +x hotspotctl install.sh
mkdir -p ~/.local/bin ~/.local/share/gnome-shell/extensions
ln -sfn "$PWD/hotspotctl" ~/.local/bin/hotspotctl
ln -sfn "$PWD/gnome-extension/hotspot-tile@local" ~/.local/share/gnome-shell/extensions/hotspot-tile@local
# Alt+F2, r, Enter   (X11)
gnome-extensions enable hotspot-tile@local
gnome-extensions prefs hotspot-tile@local          # open the settings page
journalctl -f /usr/bin/gnome-shell | grep -i hotspot   # live log
```
Logic test without NetworkManager: `bash tests/run_test.sh "$PWD/hotspotctl"`
(expected: step 5 prints `ssid: <the original>` and `original-file-left: no`).

## 5. `hotspotctl` CLI contract (do not break; another project depends on it)

```
hotspotctl status                   -> prints "up" | "down"
hotspotctl get ssid|psk|band        -> prints the value; band is "bg" (2.4 GHz) or "a" (5 GHz)
hotspotctl set  [--ssid S] [--psk P] [--band bg|a]    permanent edit of profile "Hotspot" (psk >= 8 chars)
hotspotctl up   [--ssid S] [--psk P] [--band bg|a]    start. With options = TEMPORARY override:
                                    the user's original ssid/psk/band are saved to
                                    ~/.local/state/hotspotctl/original (mode 600) once, then restored by `down`.
                                    If already up with identical values: prints "already up", exit 0.
hotspotctl down                     stop; delete ttvap0 / P2P-GO if present; restore saved originals; exit 0
hotspotctl mcc status|on|off        check / enable / reset the 2-channel firmware override (per boot)
```
Exit code non-zero + message on stderr on failure. `HOTSPOT_CON` env var overrides the profile name
(default `Hotspot`). The caller is responsible for re-starting the hotspot after `down` if it had been on before
the override (the tinyTV launcher does that).

## 6. State: what is done / what is NOT verified

Done and tested (nmcli stub **and** the real machine):
- Profile creation with random password, `set`, `get`, `up` with/without overrides, saving + restoring
  originals, "already up" no-op, input validation.
- `hotspotctl up/status/down` on real NM, non-concurrent: AP came up, ESP joined.
- Tile appears in Quick Settings, `Enabled: Yes`, `State: ACTIVE`; prefs reads/writes; `get psk` works as a
  normal user via `nmcli -s`.
- `pkexec` from the GUI works (polkit prompt); `hotspotctl wifi up|down` does not touch the radio or drop the
  link. The second "Wi-Fi link" tile was removed at the owner's request — CLI-only now.
- **Concurrent mode, same band**: with Wi-Fi on 2.4 GHz ch 12, `hotspotctl up` creates `ttvap0` and runs
  `hostapd` + `dnsmasq`. NM/wpa_supplicant cannot grab the virtual interface, so the hostapd fallback is the
  real path, not a backup. Verified: `ttvap0` type AP, IP 10.42.0.1/24, DHCP, Wi-Fi client stayed on ch 12,
  ping passed, `down` removed the AP without disturbing the client.
- Critical ordering discovered: start **hostapd before `ip link set ttvap0 up`**. The interface starts as
  `managed`; bringing it up first returns `EBUSY` because the driver allows only one `managed` interface.
  hostapd switches it to `AP` and brings it up itself.
- **Different band (Wi-Fi 5 GHz + hotspot 2.4 GHz) WORKS via P2P-GO + runtime firmware override**: stock firmware
  `rtw8852b_fw-1.bin` is 0.29.29.5, just below the kernel `BEACON_FILTER` threshold 0.29.29.7, so `iw list`
  advertises only `#channels <= 1` and hostapd on another channel is rejected by the kernel. Copying firmware
  0.29.29.15 into XDG state, pointing `/sys/module/firmware_class/parameters/path` at it and reloading rtw89
  exposes a second combo `#{ managed } <= 1, #{ P2P-client, P2P-GO } <= 1, total <= 2, #channels <= 2`.
  `hotspotctl up` does this automatically once per boot. The helper captures the active NM connection name and
  SSID before the reload and calls `nmcli connection up <same connection> ifname <dev>` as soon as the adapter
  reappears, instead of waiting ~20 s for NM's autoconnect and then racing it with a second `wifi connect`.
  Verified on the real machine (2026-11-29): reload at 20:12:43–44, Wi-Fi back at 20:12:50–51 with **no manual
  reconnect**, GO up at 20:12:57; `mcc on` uses the same helper. Then it starts a **P2P Group Owner** with the
  requested SSID/passphrase on 2437 MHz while the client stays
  on 5745 MHz. Verified on the real machine: custom SSID/password, WPA2-PSK, `10.42.0.1/24` + dnsmasq, uplink
  ping 3/3, and **ESP32 joined after a reboot and streamed flawlessly**. `hotspotctl down` removes the group,
  the stale `p2p-<dev>-N` interface and the wpa_supplicant network, and restores saved settings. `hotspotctl mcc
  status|on|off` is the escape hatch. Nothing about the driver persists across reboot (the sysfs path is cleared
  by reboot; only the firmware copy in XDG state remains). Driver patching was abandoned; the rollback snapshot
  at commit `9c47b46` was never used. `tests/p2p_probe.sh` documents the probe.

Still not verified: tile placement by eye next to the GNOME Wi-Fi tile, long-term USB-tethering stability after
repeated mode switches.

Resolved earlier decision: keep GNOME's original Wi-Fi tile untouched; independent client control is CLI-only
(`hotspotctl wifi up|down`) — the owner asked to remove the second "Wi-Fi link" tile.

## 7. Rules for you

- No persistence: don't add systemd units, sudoers entries, firewall rules, kernel params or autoconnect.
  The only persistent artifacts allowed: the NM profile `Hotspot` (autoconnect no), the extension files in
  `~/.local`, and `~/.local/state/hotspotctl/original` while an override is active.
- Prefer small, reversible steps; show the owner exact commands and the expected output. Never claim something
  works until you saw it run on the real machine — say what you did and did not test.
- Keep the extension thin and the CLI authoritative. Target GNOME Shell 46 only (ESM imports; `QuickMenuToggle`,
  `SystemIndicator`, `Adw` prefs). If you add support for other versions, do it via `shell-version` + guarded code.
- Don't use the third-party "GNOME Hotspot Toggle" extension (github.com/shell-extensions/gnome-hotspot): it runs
  `nmcli radio wifi off` when disabling (kills the owner's only internet, the phone hotspot) and installs
  wildcard NOPASSWD sudoers rules plus iptables/sysctl changes. Already evaluated and rejected.
  "Wi-Fi Hotspot Quick Settings" (extensions.gnome.org/extension/10566) supports only Shell 50/51.
- Git: the owner keeps this in VS Code with git initialized. Commit in small steps with clear messages.
