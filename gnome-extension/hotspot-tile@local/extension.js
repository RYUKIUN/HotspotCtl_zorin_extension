// Hotspot Tile — GNOME Shell 46 Quick Settings toggle for the Wi-Fi hotspot.
// All real work is done by ~/.local/bin/hotspotctl (NetworkManager profile "Hotspot").
import GObject from 'gi://GObject';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as QuickSettings from 'resource:///org/gnome/shell/ui/quickSettings.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const CTL = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'hotspotctl']);
const ICON = 'network-wireless-hotspot-symbolic';

function run(args) {
    return new Promise(resolve => {
        try {
            const p = new Gio.Subprocess({
                argv: [CTL, ...args],
                flags: Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE,
            });
            p.init(null);
            p.communicate_utf8_async(null, null, (proc, res) => {
                try {
                    const [, out, err] = proc.communicate_utf8_finish(res);
                    resolve({ok: proc.get_successful(), out: (out ?? '').trim(), err: (err ?? '').trim()});
                } catch (e) {
                    resolve({ok: false, out: '', err: `${e.message}`});
                }
            });
        } catch (e) {
            resolve({ok: false, out: '', err: `${e.message} (is ${CTL} installed?)`});
        }
    });
}

const HotspotToggle = GObject.registerClass(
class HotspotToggle extends QuickSettings.QuickMenuToggle {
    _init(ext) {
        super._init({title: 'Hotspot', iconName: ICON, toggleMode: true});
        this._ext = ext;
        this._busy = false;
        this._destroyed = false;
        this.connect('destroy', () => { this._destroyed = true; });
        this.menu.setHeader(ICON, 'Wi-Fi Hotspot');
        this.menu.addAction('Hotspot settings…', () => this._ext.openPreferences());
        this.connect('clicked', () => this._onClicked());
    }

    async _onClicked() {
        if (this._busy) return;
        this._busy = true;
        const wantOn = this.checked;
        const r = await run([wantOn ? 'up' : 'down']);
        this._busy = false;
        if (this._destroyed) return;   // extension was disabled while the command ran
        if (!r.ok)
            Main.notifyError('Hotspot', r.err || 'Failed');
        await this.refresh();
    }

    async refresh() {
        if (this._busy) return;
        const st = await run(['status']);
        if (this._destroyed) return;
        const on = st.out === 'up';
        this.set({checked: on});
        if (on) {
            const ssid = await run(['get', 'ssid']);
            if (this._destroyed) return;
            this.subtitle = ssid.out || null;
        } else {
            this.subtitle = null;
        }
    }
});

const HotspotIndicator = GObject.registerClass(
class HotspotIndicator extends QuickSettings.SystemIndicator {
    _init(ext) {
        super._init();
        this.toggle = new HotspotToggle(ext);
        this.quickSettingsItems.push(this.toggle);
    }
});

export default class HotspotTileExtension extends Extension {
    enable() {
        this._indicator = new HotspotIndicator(this);
        const qs = Main.panel.statusArea.quickSettings;
        qs.addExternalIndicator(this._indicator);

        // Best effort: put the tile next to the Wi-Fi/network tile.
        try {
            const grid = qs.menu._grid;
            const net = qs._network?.quickSettingsItems?.[0];
            if (net) grid.set_child_above_sibling(this._indicator.toggle, net);
        } catch (e) {
            console.warn(`hotspot-tile: could not reorder tile: ${e.message}`);
        }

        this._indicator.toggle.refresh();
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 5, () => {
            this._indicator.toggle.refresh();
            return GLib.SOURCE_CONTINUE;
        });
    }

    disable() {
        if (this._timer) {
            GLib.source_remove(this._timer);
            this._timer = null;
        }
        this._indicator?.quickSettingsItems.forEach(i => i.destroy());
        this._indicator?.destroy();
        this._indicator = null;
    }
}
