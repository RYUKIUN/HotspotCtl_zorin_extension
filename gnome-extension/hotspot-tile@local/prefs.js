// Hotspot Tile — preferences (SSID / password / band). Stored in the NetworkManager
// profile "Hotspot" through hotspotctl, so GNOME Settings and tinytv see the same values.
import Adw from 'gi://Adw';
import Gtk from 'gi://Gtk';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import {ExtensionPreferences} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

const CTL = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'hotspotctl']);

function ctlSync(args) {
    try {
        const [, out] = GLib.spawn_sync(null, [CTL, ...args], null, GLib.SpawnFlags.DEFAULT, null);
        return new TextDecoder().decode(out ?? new Uint8Array()).trim();
    } catch (e) {
        return '';
    }
}

export default class HotspotPrefs extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        const page = new Adw.PreferencesPage({title: 'Hotspot', icon_name: 'network-wireless-hotspot-symbolic'});
        const group = new Adw.PreferencesGroup({
            title: 'Wi-Fi hotspot',
            description: 'Saved in the NetworkManager profile "Hotspot". Applies the next time the hotspot starts. ' +
                'ESP32 devices need 2.4 GHz.',
        });
        page.add(group);

        const ssid = new Adw.EntryRow({title: 'Network name (SSID)', text: ctlSync(['get', 'ssid'])});
        const psk = new Adw.PasswordEntryRow({title: 'Password (8-63 characters)', text: ctlSync(['get', 'psk'])});
        const band = new Adw.ComboRow({title: 'Band', model: Gtk.StringList.new(['2.4 GHz', '5 GHz'])});
        band.selected = ctlSync(['get', 'band']) === 'a' ? 1 : 0;
        group.add(ssid);
        group.add(psk);
        group.add(band);

        const saveRow = new Adw.ActionRow({title: 'Save changes'});
        const btn = new Gtk.Button({label: 'Save', valign: Gtk.Align.CENTER, css_classes: ['suggested-action']});
        saveRow.add_suffix(btn);
        group.add(saveRow);

        btn.connect('clicked', () => {
            const s = ssid.text.trim();
            const p = psk.text;
            // Same rules as hotspotctl: SSID 1-32 bytes, password 8-63 printable ASCII.
            if (!s || new TextEncoder().encode(s).length > 32) {
                window.add_toast(new Adw.Toast({title: 'Network name must be 1-32 bytes'}));
                return;
            }
            if (!/^[\x20-\x7e]{8,63}$/.test(p)) {
                window.add_toast(new Adw.Toast({title: 'Password must be 8-63 printable ASCII characters'}));
                return;
            }
            const proc = Gio.Subprocess.new(
                [CTL, 'set', '--ssid', s, '--psk', p, '--band', band.selected === 1 ? 'a' : 'bg'],
                Gio.SubprocessFlags.STDERR_PIPE);
            proc.communicate_utf8_async(null, null, (pr, res) => {
                let ok = false, err = '';
                try {
                    const [, , e] = pr.communicate_utf8_finish(res);
                    ok = pr.get_successful();
                    err = (e ?? '').trim();
                } catch (e) {
                    err = e.message;
                }
                window.add_toast(new Adw.Toast({title: ok ? 'Saved' : `Failed: ${err}`}));
            });
        });

        window.add(page);
    }
}
