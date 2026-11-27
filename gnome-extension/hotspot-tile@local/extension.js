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
const WIFI_ICON = 'network-wireless-symbolic';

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
        this.menu.setHeader(ICON, 'Wi-Fi Hotspot');
        this.menu.addAction('Hotspot settings…', () => this._ext.openPreferences());
        this.connect('clicked', () => this._onClicked());
    }

    async _onClicked() {
        if (this._busy) return;
        this._busy = true;
        const wantOn = this.checked;
        const r = await run([wantOn ? 'up' : 'down']);
        if (!r.ok)
            Main.notifyError('Hotspot', r.err || 'Failed');
        this._busy = false;
        await this.refresh();
    }

    async refresh() {
        if (this._busy) return;
        const st = await run(['status']);
        const on = st.out === 'up';
        this.set({checked: on});
        if (on) {
            const ssid = await run(['get', 'ssid']);
            this.subtitle = ssid.out || null;
        } else {
            this.subtitle = null;
        }
    }
});

// Second tile: connect/disconnect the Wi-Fi *client* only. GNOME's own Wi-Fi
// tile stays in charge of the radio, so turning this off never kills the AP.
const WifiLinkToggle = GObject.registerClass(
class WifiLinkToggle extends QuickSettings.QuickMenuToggle {
    _init() {
        super._init({title: 'Wi-Fi link', iconName: WIFI_ICON, toggleMode: true});
        this._busy = false;
        this.menu.setHeader(WIFI_ICON, 'Wi-Fi link (client only)');
        this.connect('clicked', () => this._onClicked());
    }

    async _onClicked() {
        if (this._busy) return;
        this._busy = true;
        const wantOn = this.checked;
        const r = await run(['wifi', wantOn ? 'up' : 'down']);
        if (!r.ok)
            Main.notifyError('Wi-Fi link', r.err || 'Failed');
        this._busy = false;
        await this.refresh();
    }

    async refresh() {
        if (this._busy) return;
        const st = await run(['wifi', 'status']);
        this.set({checked: st.out === 'up'});
    }
});

const HotspotIndicator = GObject.registerClass(
class HotspotIndicator extends QuickSettings.SystemIndicator {
    _init(ext) {
        super._init();
        this.toggle = new HotspotToggle(ext);
        this.wifiToggle = new WifiLinkToggle();
        this.quickSettingsItems.push(this.toggle, this.wifiToggle);
    }
});

export default class HotspotTileExtension extends Extension {
    enable() {
        this._indicator = new HotspotIndicator(this);
        const qs = Main.panel.statusArea.quickSettings;
        qs.addExternalIndicator(this._indicator);

        // Best effort: put both tiles next to the Wi-Fi/network tile.
        try {
            const grid = qs.menu._grid;
            const net = qs._network?.quickSettingsItems?.[0];
            if (net) {
                grid.set_child_above_sibling(this._indicator.wifiToggle, net);
                grid.set_child_above_sibling(this._indicator.toggle, this._indicator.wifiToggle);
            }
        } catch (e) {
            console.warn(`hotspot-tile: could not reorder tiles: ${e.message}`);
        }

        this._indicator.toggle.refresh();
        this._indicator.wifiToggle.refresh();
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 5, () => {
            this._indicator.toggle.refresh();
            this._indicator.wifiToggle.refresh();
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
