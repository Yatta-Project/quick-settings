/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * CapsuleWidget for Wingpanel Control Center indicator
 * Permanent Sound + Battery, dynamic 60-second Wi-Fi & Bluetooth on state change.
 */

public class QuickSettings.CapsuleWidget : Gtk.Box {
    private Gtk.Revealer revealer_wifi;
    private Gtk.Image image_wifi;
    private uint wifi_timer_id = 0;
    private bool wifi_initialized = false;
    private bool last_wifi_enabled = true;
    private uint32 last_wifi_state = 0;
    private string last_wifi_ssid = "";

    private Gtk.Revealer revealer_bt;
    private Gtk.Image image_bt;
    private uint bt_timer_id = 0;
    private bool bt_initialized = false;
    private string last_bt_state_str = "";

    private Gtk.Image image_sound;
    private class CachedIcon : Object {
        public Cairo.Surface surface;
        public int left_pad;
        public int right_pad;
        public CachedIcon (Cairo.Surface surface, int left_pad, int right_pad) {
            this.surface = surface;
            this.left_pad = left_pad;
            this.right_pad = right_pad;
        }
    }

    private string last_sound_icon = "";
    private string last_battery_key = "";
    private GLib.HashTable<string, CachedIcon> icon_surface_cache = new GLib.HashTable<string, CachedIcon> (str_hash, str_equal);
    private string[]? last_wifi_names = null;
    private string[]? last_bt_names = null;

    private Gtk.EventBox battery_event_box;
    private Gtk.Box battery_box;
    private Gtk.Image image_battery;
    private Gtk.Revealer revealer_battery_percent;
    private Gtk.Label label_battery_percent;
    private GLib.Settings? power_settings = null;
    private UPowerDeviceInterface? upower_proxy = null;

    private NMManagerInterface? nm_proxy = null;
    private const bool DEBUG_SHOW_ALL_ICONS = true;
    private const int CAPSULE_REF_HEIGHT = 11;
    private const int CAPSULE_RENDER_SIZE = 64;
    private const double CAPSULE_WIDE_THRESHOLD = 1.55;
    private const double CAPSULE_WIDE_HEIGHT_RATIO = 0.90;
    private bool has_battery = true;
    private bool has_bt = false;
    private bool has_wifi_hw = false;
    private string last_net_key = "";
    private BluezAdapterInterface? bt_proxy = null;

    public CapsuleWidget () {
        Object (
            orientation: Gtk.Orientation.HORIZONTAL,
            spacing: 9,
            margin_start: 10,
            margin_end: 10
        );
    }

    private Gdk.Pixbuf? load_icon_pixbuf (string[] names, int size, int scale) {
        Gtk.IconTheme default_theme;
        var user_theme = ThemeIcons.get_user_theme (out default_theme);
        var ctx = get_style_context ();

        Gtk.IconTheme[] themes = { user_theme, default_theme };
        foreach (var theme in themes) {
            foreach (var name in names) {
                var info = theme.lookup_icon_for_scale (name, size, scale, Gtk.IconLookupFlags.FORCE_SIZE);
                if (info == null) {
                    continue;
                }
                try {
                    bool was_symbolic;
                    var pb = info.load_symbolic_for_context (ctx, out was_symbolic);
                    if (pb != null) {
                        return pb;
                    }
                } catch (Error e) {}
                try {
                    var pb = info.load_icon ();
                    if (pb != null) {
                        return pb;
                    }
                } catch (Error e) {}
            }
        }
        return null;
    }

    private static void get_ink_bbox (Gdk.Pixbuf pb, out int min_x, out int min_y, out int max_x, out int max_y) {
        int w = pb.width;
        int h = pb.height;
        min_x = 0;
        min_y = 0;
        max_x = w - 1;
        max_y = h - 1;
        if (!pb.has_alpha || pb.n_channels < 4 || w <= 0 || h <= 0) {
            return;
        }
        unowned uint8[] pixels = pb.get_pixels ();
        int rowstride = pb.rowstride;
        int n_ch = pb.n_channels;
        int found_min_x = w;
        int found_min_y = h;
        int found_max_x = -1;
        int found_max_y = -1;
        for (int y = 0; y < h; y++) {
            int row_off = y * rowstride;
            for (int x = 0; x < w; x++) {
                if (pixels[row_off + x * n_ch + 3] > 8) {
                    if (x < found_min_x) found_min_x = x;
                    if (x > found_max_x) found_max_x = x;
                    if (y < found_min_y) found_min_y = y;
                    if (y > found_max_y) found_max_y = y;
                }
            }
        }
        if (found_min_x <= found_max_x && found_min_y <= found_max_y) {
            min_x = found_min_x;
            min_y = found_min_y;
            max_x = found_max_x;
            max_y = found_max_y;
        }
    }

    private static void compute_target_size (int crop_w, int crop_h, int scale, out int target_w, out int target_h) {
        double base_h = (double) (CAPSULE_REF_HEIGHT * scale);
        double h = ((double) crop_w > (double) crop_h * CAPSULE_WIDE_THRESHOLD)
            ? base_h * CAPSULE_WIDE_HEIGHT_RATIO
            : base_h;
        target_h = int.max (1, (int) Math.round (h));
        target_w = int.max (1, (int) Math.round ((double) target_h * (double) crop_w / (double) crop_h));
    }

    private static void compute_edge_pads (Gdk.Pixbuf pb, int min_x, int min_y, int crop_w, int crop_h, out int left_pad, out int right_pad) {
        left_pad = 0;
        right_pad = 0;
        if (!pb.has_alpha || pb.n_channels < 4 || crop_w <= 2 || crop_h <= 2) {
            return;
        }
        int band_w = int.max (1, (int) Math.round ((double) crop_w * 0.22));
        unowned uint8[] pixels = pb.get_pixels ();
        int rowstride = pb.rowstride;
        int n_ch = pb.n_channels;
        int left_hits = 0;
        int right_hits = 0;
        int total = band_w * crop_h;
        for (int dy = 0; dy < crop_h; dy++) {
            int row_off = (min_y + dy) * rowstride;
            for (int dx = 0; dx < band_w; dx++) {
                if (pixels[row_off + (min_x + dx) * n_ch + 3] > 32) {
                    left_hits++;
                }
                if (pixels[row_off + (min_x + crop_w - 1 - dx) * n_ch + 3] > 32) {
                    right_hits++;
                }
            }
        }
        if ((double) left_hits / (double) total >= 0.60) {
            left_pad = 1;
        }
        if ((double) right_hits / (double) total >= 0.60) {
            right_pad = 1;
        }
    }

    private void update_layout_metrics () {
        int visible_count = 0;
        if (revealer_wifi != null && revealer_wifi.visible && revealer_wifi.reveal_child) visible_count++;
        if (revealer_bt != null && revealer_bt.visible && revealer_bt.reveal_child) visible_count++;
        if (image_sound != null && image_sound.visible) visible_count++;
        if (battery_event_box != null && battery_event_box.visible && has_battery) visible_count++;

        double spacing_ratio = (visible_count <= 2) ? 1.30 : (visible_count == 3 ? 1.25 : 1.20);
        int dyn_spacing = int.max (4, (int) Math.round ((double) CAPSULE_REF_HEIGHT * spacing_ratio));
        int base_margin = int.max (4, (int) Math.round ((double) CAPSULE_REF_HEIGHT * 1.15));
        int shadow_pad = is_light_panel () ? 0 : 2;
        this.spacing = int.max (2, dyn_spacing - shadow_pad * 2);
        this.margin_start = int.max (2, base_margin - shadow_pad);
        this.margin_end = int.max (2, base_margin - shadow_pad);
    }

    private bool is_light_panel () {
        Gtk.Widget? anc = this;
        while (anc != null) {
            var actx = anc.get_style_context ();
            if (actx.has_class ("color-light")) {
                return true;
            }
            if (actx.has_class ("color-dark")) {
                return false;
            }
            anc = anc.get_parent ();
        }
        return false;
    }

    private static double sample_gaussian_alpha (uint8[] src, int w, int h, int rs, int ch, int cx, int cy, int radius) {
        double sigma = (double) radius * 0.55;
        double two_sigma2 = 2.0 * sigma * sigma;
        double w_sum = 0.0;
        double a_sum = 0.0;
        for (int dy = -radius; dy <= radius; dy++) {
            int py = cy + dy;
            for (int dx = -radius; dx <= radius; dx++) {
                int px = cx + dx;
                double wt = Math.exp (-((double) (dx * dx + dy * dy)) / two_sigma2);
                w_sum += wt;
                if (px >= 0 && px < w && py >= 0 && py < h) {
                    a_sum += wt * ((double) src[py * rs + px * ch + 3] / 255.0);
                }
            }
        }
        return (w_sum > 0.0) ? (a_sum / w_sum) : 0.0;
    }

    private static Gdk.Pixbuf apply_outside_shadow (Gdk.Pixbuf icon, int scale) {
        int w = icon.width;
        int h = icon.height;
        if (!icon.has_alpha || icon.n_channels < 4 || w <= 0 || h <= 0) {
            return icon;
        }
        int pad = 2 * scale;
        int out_w = w + pad * 2;
        int out_h = h + pad * 2;
        var out_pb = new Gdk.Pixbuf (Gdk.Colorspace.RGB, true, 8, out_w, out_h);
        out_pb.fill (0x00000000);

        unowned uint8[] src = icon.get_pixels ();
        int src_rs = icon.rowstride;
        int src_ch = icon.n_channels;
        unowned uint8[] dst = out_pb.get_pixels ();
        int dst_rs = out_pb.rowstride;
        int dst_ch = out_pb.n_channels;

        for (int oy = 0; oy < out_h; oy++) {
            int iy = oy - pad;
            int d_row = oy * dst_rs;
            for (int ox = 0; ox < out_w; ox++) {
                int ix = ox - pad;
                uint8 cur_a = 0;
                if (ix >= 0 && ix < w && iy >= 0 && iy < h) {
                    cur_a = src[iy * src_rs + ix * src_ch + 3];
                }
                int d_off = d_row + ox * dst_ch;
                if (cur_a > 16) {
                    dst[d_off] = src[iy * src_rs + ix * src_ch];
                    dst[d_off + 1] = src[iy * src_rs + ix * src_ch + 1];
                    dst[d_off + 2] = src[iy * src_rs + ix * src_ch + 2];
                    dst[d_off + 3] = cur_a;
                } else {
                    double a_drop = sample_gaussian_alpha (src, w, h, src_rs, src_ch, ix, iy - scale, pad) * 0.50;
                    double a_glow = sample_gaussian_alpha (src, w, h, src_rs, src_ch, ix, iy, pad) * 0.25;
                    double a_total = a_drop + a_glow * (1.0 - a_drop);
                    int sh_a = (int) Math.round (a_total * 255.0);
                    if (sh_a > 0) {
                        dst[d_off] = 0;
                        dst[d_off + 1] = 0;
                        dst[d_off + 2] = 0;
                        dst[d_off + 3] = (uint8) sh_a.clamp (0, 255);
                    }
                }
            }
        }
        return out_pb;
    }

    private void set_trimmed_icon (Gtk.Image img, string[] names, string[]? slot_ref_names = null) {
        int scale = int.max (1, get_scale_factor ());
        bool with_shadow = !is_light_panel ();
        string cache_key = "%d|%d|%s|%s".printf (
            scale,
            with_shadow ? 1 : 0,
            string.joinv (",", names),
            slot_ref_names != null ? string.joinv (",", slot_ref_names) : ""
        );
        var cached = icon_surface_cache.lookup (cache_key);
        if (cached != null) {
            img.set_from_surface (cached.surface);
            img.margin_start = cached.left_pad;
            img.margin_end = cached.right_pad;
            return;
        }

        var pb = load_icon_pixbuf (names, CAPSULE_RENDER_SIZE, scale);
        if (pb == null) {
            img.icon_name = names[names.length - 1];
            img.margin_start = 0;
            img.margin_end = 0;
            return;
        }

        int min_x, min_y, max_x, max_y;
        get_ink_bbox (pb, out min_x, out min_y, out max_x, out max_y);
        int crop_w = max_x - min_x + 1;
        int crop_h = max_y - min_y + 1;

        int left_pad = 0;
        int right_pad = 0;

        int scaled_w, scaled_h;
        compute_target_size (crop_w, crop_h, scale, out scaled_w, out scaled_h);

        var cropped = new Gdk.Pixbuf.subpixbuf (pb, min_x, min_y, crop_w, crop_h);
        var scaled = cropped.scale_simple (scaled_w, scaled_h, Gdk.InterpType.HYPER);
        if (scaled == null) {
            img.icon_name = names[names.length - 1];
            img.margin_start = 0;
            img.margin_end = 0;
            return;
        }

        int dest_w = scaled_w;
        int dest_h = scaled_h;
        if (slot_ref_names != null) {
            var ref_pb = load_icon_pixbuf (slot_ref_names, CAPSULE_RENDER_SIZE, scale);
            if (ref_pb != null) {
                int rmin_x, rmin_y, rmax_x, rmax_y;
                get_ink_bbox (ref_pb, out rmin_x, out rmin_y, out rmax_x, out rmax_y);
                int ref_w, ref_h;
                compute_target_size (rmax_x - rmin_x + 1, rmax_y - rmin_y + 1, scale, out ref_w, out ref_h);
                dest_w = int.max (dest_w, ref_w);
                dest_h = int.max (dest_h, ref_h);
            }
        }

        Gdk.Pixbuf dest;
        if (dest_w == scaled_w && dest_h == scaled_h) {
            dest = scaled;
        } else {
            dest = new Gdk.Pixbuf (Gdk.Colorspace.RGB, true, 8, dest_w, dest_h);
            dest.fill (0x00000000);
            scaled.copy_area (0, 0, scaled_w, scaled_h, dest, 0, (dest_h - scaled_h) / 2);
            if (scaled_w < dest_w) {
                right_pad = 0;
            }
        }

        if (with_shadow) {
            dest = apply_outside_shadow (dest, scale);
        }
        var surface = Gdk.cairo_surface_create_from_pixbuf (dest, scale, get_window ());
        var entry = new CachedIcon (surface, left_pad, right_pad);
        icon_surface_cache.insert (cache_key, entry);
        img.set_from_surface (surface);
        img.margin_start = left_pad;
        img.margin_end = right_pad;
    }

    private void set_network_icon (string conn_type, bool wifi_enabled, bool wifi_hw) {
        if (conn_type == "802-11-wireless") {
            last_wifi_names = { "network-wireless-signal-excellent-symbolic", "panel-network-wireless-signal-excellent-symbolic" };
        } else if (conn_type == "802-3-ethernet") {
            last_wifi_names = { "network-wired-symbolic", "network-transmit-receive-symbolic" };
        } else if (wifi_hw) {
            last_wifi_names = { "network-wireless-disabled-symbolic", "network-wireless-offline-symbolic", "panel-network-wireless-offline-symbolic" };
        } else {
            last_wifi_names = { "network-wired-disconnected-symbolic", "network-wired-offline-symbolic", "network-offline-symbolic" };
        }
        set_trimmed_icon (image_wifi, last_wifi_names);
    }

    private void set_bt_icon (bool active) {
        if (active) {
            last_bt_names = { "bluetooth-active-symbolic", "indicator-bluetooth-active-symbolic" };
        } else {
            last_bt_names = { "bluetooth-disabled-symbolic", "indicator-bluetooth-disabled-symbolic" };
        }
        set_trimmed_icon (image_bt, last_bt_names);
    }

    construct {
        get_style_context ().add_class ("control-center-capsule");
        valign = Gtk.Align.CENTER;

        // Dynamic Wi-Fi (reveals on state change for 60 seconds)
        image_wifi = new Gtk.Image () {
            valign = Gtk.Align.CENTER
        };
        image_wifi.get_style_context ().add_class ("capsule-wifi");
        set_network_icon ("802-11-wireless", true, true);
        image_wifi.show ();

        revealer_wifi = new Gtk.Revealer () {
            child = image_wifi,
            transition_type = Gtk.RevealerTransitionType.SLIDE_LEFT,
            transition_duration = 300,
            reveal_child = DEBUG_SHOW_ALL_ICONS,
            no_show_all = true,
            visible = DEBUG_SHOW_ALL_ICONS,
            valign = Gtk.Align.CENTER
        };
        revealer_wifi.notify["reveal-child"].connect (() => {
            update_layout_metrics ();
        });
        revealer_wifi.notify["child-revealed"].connect (() => {
            if (!revealer_wifi.reveal_child && !revealer_wifi.child_revealed) {
                revealer_wifi.visible = false;
            }
        });

        // Dynamic Bluetooth (reveals on state change for 60 seconds)
        image_bt = new Gtk.Image () {
            valign = Gtk.Align.CENTER
        };
        image_bt.get_style_context ().add_class ("capsule-bt");
        set_bt_icon (true);
        image_bt.show ();

        revealer_bt = new Gtk.Revealer () {
            child = image_bt,
            transition_type = Gtk.RevealerTransitionType.SLIDE_LEFT,
            transition_duration = 300,
            reveal_child = DEBUG_SHOW_ALL_ICONS,
            no_show_all = true,
            visible = DEBUG_SHOW_ALL_ICONS,
            valign = Gtk.Align.CENTER
        };
        revealer_bt.notify["reveal-child"].connect (() => {
            update_layout_metrics ();
        });
        revealer_bt.notify["child-revealed"].connect (() => {
            if (!revealer_bt.reveal_child && !revealer_bt.child_revealed) {
                revealer_bt.visible = false;
            }
        });

        // Permanent Sound
        image_sound = new Gtk.Image () {
            valign = Gtk.Align.CENTER
        };
        image_sound.get_style_context ().add_class ("capsule-sound");
        set_sound_state (100, false);
        image_sound.show ();

        // Permanent Battery
        battery_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            valign = Gtk.Align.CENTER
        };

        image_battery = new Gtk.Image () {
            valign = Gtk.Align.CENTER
        };
        image_battery.get_style_context ().add_class ("capsule-battery");
        set_trimmed_icon (image_battery, { "battery-100-symbolic", "battery-full-symbolic" });

        label_battery_percent = new Gtk.Label ("--%") {
            valign = Gtk.Align.CENTER
        };
        label_battery_percent.get_style_context ().add_class ("battery-label");

        revealer_battery_percent = new Gtk.Revealer () {
            child = label_battery_percent,
            transition_type = Gtk.RevealerTransitionType.SLIDE_RIGHT,
            transition_duration = 200,
            reveal_child = false,
            no_show_all = true,
            visible = false,
            valign = Gtk.Align.CENTER
        };
        revealer_battery_percent.notify["child-revealed"].connect (() => {
            if (!revealer_battery_percent.reveal_child && !revealer_battery_percent.child_revealed) {
                revealer_battery_percent.visible = false;
            }
        });

        battery_box.add (image_battery);
        battery_box.add (revealer_battery_percent);
        battery_box.show_all ();

        battery_event_box = new Gtk.EventBox () {
            visible_window = false,
            valign = Gtk.Align.CENTER
        };
        battery_event_box.add (battery_box);
        battery_event_box.show_all ();

        var schema_source = SettingsSchemaSource.get_default ();
        if (schema_source != null && schema_source.lookup ("io.elementary.desktop.wingpanel.power", true) != null) {
            power_settings = new GLib.Settings ("io.elementary.desktop.wingpanel.power");
            power_settings.changed["show-percentage"].connect (() => {
                update_battery ();
            });
        }

        battery_event_box.button_press_event.connect ((e) => {
            if (e.button == Gdk.BUTTON_MIDDLE && power_settings != null) {
                power_settings.set_boolean ("show-percentage", !power_settings.get_boolean ("show-percentage"));
                return true;
            }
            return false;
        });

        add (revealer_wifi);
        add (revealer_bt);
        add (image_sound);
        add (battery_event_box);
        update_layout_metrics ();

        init_services.begin ();

        style_updated.connect (() => {
            icon_surface_cache.remove_all ();
            last_sound_icon = "";
            last_battery_key = "";
            update_layout_metrics ();
            update_sound ();
            update_battery ();
            if (last_wifi_names != null) {
                set_trimmed_icon (image_wifi, last_wifi_names);
            }
            if (last_bt_names != null) {
                set_trimmed_icon (image_bt, last_bt_names);
            }
        });

        // Periodic background poll
        Timeout.add_seconds (3, () => {
            update_sound ();
            update_battery ();
            check_network_change.begin ();
            check_bluetooth_change.begin ();
            return true;
        });
    }

    public void reveal_all_icons () {
        trigger_wifi_reveal ();
        trigger_bt_reveal ();
    }

    public void hide_all_icons () {
        if (DEBUG_SHOW_ALL_ICONS) {
            return;
        }
        if (wifi_timer_id != 0) {
            Source.remove (wifi_timer_id);
            wifi_timer_id = 0;
        }
        if (bt_timer_id != 0) {
            Source.remove (bt_timer_id);
            bt_timer_id = 0;
        }
        revealer_wifi.reveal_child = !has_battery;
        revealer_bt.reveal_child = false;
    }

    private void trigger_wifi_reveal () {
        revealer_wifi.visible = true;
        revealer_wifi.reveal_child = true;
        if (wifi_timer_id != 0) {
            Source.remove (wifi_timer_id);
            wifi_timer_id = 0;
        }
        if (DEBUG_SHOW_ALL_ICONS || !has_battery) {
            return;
        }
        wifi_timer_id = Timeout.add_seconds (60, () => {
            if (has_battery) {
                revealer_wifi.reveal_child = false;
            }
            wifi_timer_id = 0;
            return false;
        });
    }

    private void trigger_bt_reveal () {
        if (!has_bt && !DEBUG_SHOW_ALL_ICONS) {
            revealer_bt.reveal_child = false;
            revealer_bt.visible = false;
            return;
        }
        revealer_bt.visible = true;
        revealer_bt.reveal_child = true;
        if (bt_timer_id != 0) {
            Source.remove (bt_timer_id);
            bt_timer_id = 0;
        }
        if (DEBUG_SHOW_ALL_ICONS) {
            return;
        }
        bt_timer_id = Timeout.add_seconds (60, () => {
            revealer_bt.reveal_child = false;
            bt_timer_id = 0;
            return false;
        });
    }

    private async void init_services () {
        yield init_network ();
        yield init_bluetooth ();
        yield init_battery ();
        update_sound ();
    }

    /* --- NetworkManager Monitoring --- */
    private async void init_network () {
        try {
            nm_proxy = yield Bus.get_proxy (
                BusType.SYSTEM,
                "org.freedesktop.NetworkManager",
                "/org/freedesktop/NetworkManager"
            );

            var con = yield Bus.get (BusType.SYSTEM);
            con.signal_subscribe (
                "org.freedesktop.NetworkManager",
                null,
                null,
                null,
                null,
                DBusSignalFlags.NONE,
                () => { check_network_change.begin (); }
            );

            yield check_network_change ();
        } catch (Error e) {
            warning ("Capsule: Failed to connect to NetworkManager DBus: %s", e.message);
        }
    }

    private async void check_network_change () {
        if (nm_proxy == null) {
            return;
        }

        bool enabled = true;
        uint32 state = 0;
        string conn_type = "";
        string ssid = "";
        bool wifi_hw = false;

        try {
            enabled = nm_proxy.wireless_enabled;
            state = nm_proxy.state;

            try {
                foreach (var dev_path in nm_proxy.get_devices ()) {
                    NMDeviceInterface dev = yield Bus.get_proxy (
                        BusType.SYSTEM,
                        "org.freedesktop.NetworkManager",
                        dev_path
                    );
                    if (dev.device_type == 2) {
                        wifi_hw = true;
                        break;
                    }
                }
            } catch (Error e) {}

            var prim_path = nm_proxy.primary_connection;
            if (prim_path != null && prim_path != "/") {
                try {
                    NMActiveConnectionInterface active_conn = yield Bus.get_proxy (
                        BusType.SYSTEM,
                        "org.freedesktop.NetworkManager",
                        prim_path
                    );
                    conn_type = active_conn.conn_type;
                    if (conn_type == "802-11-wireless") {
                        ssid = active_conn.id;
                    }
                } catch (Error e) {
                    // ignore
                }
            }
        } catch (Error e) {
            return;
        }

        has_wifi_hw = wifi_hw;
        string net_key = "%s:%s:%s:%s:%u".printf (conn_type, ssid, enabled ? "1" : "0", wifi_hw ? "1" : "0", state);

        if (!wifi_initialized) {
            wifi_initialized = true;
            last_wifi_enabled = enabled;
            last_wifi_state = state;
            last_wifi_ssid = ssid;
            last_net_key = net_key;

            set_network_icon (conn_type, enabled, wifi_hw);
            trigger_wifi_reveal ();
            return;
        }

        if (net_key != last_net_key) {
            last_wifi_enabled = enabled;
            last_wifi_state = state;
            last_wifi_ssid = ssid;
            last_net_key = net_key;

            set_network_icon (conn_type, enabled, wifi_hw);
            trigger_wifi_reveal ();
        }
    }

    /* --- Bluetooth Monitoring --- */
    private async void init_bluetooth () {
        try {
            bt_proxy = yield Bus.get_proxy (
                BusType.SYSTEM,
                "org.bluez",
                "/org/bluez/hci0"
            );

            var con = yield Bus.get (BusType.SYSTEM);
            con.signal_subscribe (
                "org.bluez",
                null,
                null,
                null,
                null,
                DBusSignalFlags.NONE,
                () => { check_bluetooth_change.begin (); }
            );

            yield check_bluetooth_change ();
        } catch (Error e) {
            warning ("Capsule: Failed to connect to BlueZ DBus: %s", e.message);
        }
    }

    private async void check_bluetooth_change () {
        bool powered = false;
        bool adapter_present = false;
        string all_connected_summary = "";
        int connected_count = 0;

        try {
            var conn = yield Bus.get (BusType.SYSTEM);
            var res = yield conn.call (
                "org.bluez",
                "/",
                "org.freedesktop.DBus.ObjectManager",
                "GetManagedObjects",
                null,
                null,
                DBusCallFlags.NONE,
                1500
            );
            var iter = res.iterator ();
            Variant dict_var = iter.next_value ();
            var dict_iter = dict_var.iterator ();
            string path;
            Variant ifaces_var;
            while (dict_iter.next ("{o@a{sa{sv}}}", out path, out ifaces_var)) {
                var ifaces_iter = ifaces_var.iterator ();
                string iface_name;
                Variant props_var;
                while (ifaces_iter.next ("{s@a{sv}}", out iface_name, out props_var)) {
                    if (iface_name == "org.bluez.Adapter1") {
                        adapter_present = true;
                        bool p = false;
                        if (props_var.lookup ("Powered", "b", out p) && p) {
                            powered = true;
                        }
                    } else if (iface_name == "org.bluez.Device1") {
                        bool dev_conn = false;
                        props_var.lookup ("Connected", "b", out dev_conn);
                        if (dev_conn) {
                            connected_count++;
                            string dev_name = "";
                            props_var.lookup ("Alias", "s", out dev_name);
                            if (dev_name == "") {
                                props_var.lookup ("Name", "s", out dev_name);
                            }
                            if (dev_name != "") {
                                if (all_connected_summary == "") {
                                    all_connected_summary = dev_name;
                                } else {
                                    all_connected_summary += ", " + dev_name;
                                }
                            }
                        }
                    }
                }
            }
        } catch (Error e) {
            // ignore
        }

        has_bt = adapter_present;
        if (!has_bt) {
            revealer_bt.reveal_child = false;
            revealer_bt.visible = false;
        }

        string current_bt_state = "%s:%s:%d:%s".printf (adapter_present ? "hw" : "nohw", powered ? "on" : "off", connected_count, all_connected_summary);

        if (!bt_initialized) {
            bt_initialized = true;
            last_bt_state_str = current_bt_state;

            if (!powered) {
                set_bt_icon (false);
            } else if (connected_count > 0) {
                set_bt_icon (true);
            } else {
                set_bt_icon (true);
            }

            // Reveal on start for 60 seconds if powered, then hide
            if (powered) {
                trigger_bt_reveal ();
            }
            return;
        }

        // Did status change?
        if (current_bt_state != last_bt_state_str) {
            last_bt_state_str = current_bt_state;

            if (!powered) {
                set_bt_icon (false);
            } else if (connected_count > 0) {
                set_bt_icon (true);
            } else {
                set_bt_icon (true);
            }

            // Reveal upon change for 60 seconds regardless of connected count
            trigger_bt_reveal ();
        }
    }

    /* --- Sound Monitoring --- */
    public void set_sound_missing () {
        if (last_sound_icon == "missing") {
            return;
        }
        last_sound_icon = "missing";
        set_trimmed_icon (image_sound, { "audio-volume-muted-blocking-symbolic", "audio-volume-off-symbolic", "audio-volume-muted-symbolic" }, { "audio-volume-high-symbolic" });
    }

    public void set_sound_state (int percent, bool is_muted) {
        string name;
        if (is_muted || percent == 0) {
            name = "audio-volume-muted-symbolic";
        } else if (percent < 35) {
            name = "audio-volume-low-symbolic";
        } else if (percent < 70) {
            name = "audio-volume-medium-symbolic";
        } else {
            name = "audio-volume-high-symbolic";
        }
        if (name == last_sound_icon) {
            return;
        }
        last_sound_icon = name;
        set_trimmed_icon (image_sound, { name }, { "audio-volume-high-symbolic" });
    }

    private bool sound_updating = false;

    public void update_sound () {
        if (sound_updating) {
            return;
        }
        sound_updating = true;

        new Thread<void*> ("capsule-update-sound", () => {
            string output = null;
            int exit_status = -1;
            try {
                Process.spawn_command_line_sync ("wpctl get-volume @DEFAULT_AUDIO_SINK@", out output, null, out exit_status);
            } catch (Error e) {
                Idle.add (() => {
                    set_sound_missing ();
                    sound_updating = false;
                    return Source.REMOVE;
                });
                return null;
            }

            bool has_audio = (exit_status == 0 && output != null && output.strip ().has_prefix ("Volume:"));
            bool is_muted = false;
            int percent = 0;
            if (has_audio) {
                is_muted = output.contains ("[MUTED]");
                double vol = 0.0;
                var parts = output.strip ().split (" ");
                if (parts.length >= 2) {
                    vol = double.parse (parts[1]);
                }
                percent = (int) Math.round (vol * 100.0);
            }

            Idle.add (() => {
                if (has_audio) {
                    set_sound_state (percent, is_muted);
                } else {
                    set_sound_missing ();
                }
                sound_updating = false;
                return Source.REMOVE;
            });
            return null;
        });
    }

    /* --- Battery Monitoring --- */
    private async void init_battery () {
        try {
            upower_proxy = yield Bus.get_proxy (
                BusType.SYSTEM,
                "org.freedesktop.UPower",
                "/org/freedesktop/UPower/devices/DisplayDevice"
            );

            var con = yield Bus.get (BusType.SYSTEM);
            con.signal_subscribe (
                "org.freedesktop.UPower",
                "org.freedesktop.DBus.Properties",
                "PropertiesChanged",
                "/org/freedesktop/UPower/devices/DisplayDevice",
                null,
                DBusSignalFlags.NONE,
                () => { update_battery (); }
            );

            update_battery ();
        } catch (Error e) {
            warning ("Capsule: Failed to connect to UPower: %s", e.message);
        }
    }

    private void update_battery () {
        if (upower_proxy == null) {
            return;
        }

        double pct = 100.0;
        uint32 state = 0;
        bool present = true;
        try {
            pct = upower_proxy.percentage;
            state = upower_proxy.state;
            present = upower_proxy.is_present;
        } catch (Error e) {
            return;
        }

        if (present != has_battery) {
            has_battery = present;
            battery_event_box.visible = has_battery;
            if (!has_battery) {
                revealer_wifi.visible = true;
                revealer_wifi.reveal_child = true;
            }
            update_layout_metrics ();
        }
        if (!has_battery) {
            return;
        }

        int64 time_to_empty = 0;
        try {
            time_to_empty = upower_proxy.time_to_empty;
        } catch (Error e) {
            time_to_empty = 0;
        }

        bool is_on_ac = (state == 1 || state == 4 || state == 5);
        var bat_names = ThemeIcons.get_battery_icon_names (pct, state);
        string bat_key = string.joinv (",", bat_names);
        if (bat_key != last_battery_key) {
            last_battery_key = bat_key;
            set_trimmed_icon (image_battery, bat_names);
        }

        bool is_charging = is_on_ac;

        int int_pct = (int) Math.round (pct);
        label_battery_percent.label = "%d%%".printf (int_pct);

        bool show_pct_setting = (power_settings != null) ? power_settings.get_boolean ("show-percentage") : false;
        bool should_reveal = show_pct_setting || (pct <= 20.0 && !is_charging);
        if (should_reveal) {
            revealer_battery_percent.visible = true;
        }
        revealer_battery_percent.reveal_child = should_reveal;

        if (pct <= 10 && !is_charging) {
            label_battery_percent.get_style_context ().add_class ("error");
            label_battery_percent.get_style_context ().remove_class ("warning");
        } else if (pct <= 20 && !is_charging) {
            label_battery_percent.get_style_context ().add_class ("warning");
            label_battery_percent.get_style_context ().remove_class ("error");
        } else {
            label_battery_percent.get_style_context ().remove_class ("error");
            label_battery_percent.get_style_context ().remove_class ("warning");
        }

        string primary_text = _("Battery: %d%%").printf (int_pct);
        string secondary_text = show_pct_setting ? _("Middle-click to hide percentage") : _("Middle-click to show percentage");
        if (is_charging && upower_proxy.time_to_full > 0) {
            int minutes = (int) (upower_proxy.time_to_full / 60);
            int hours = minutes / 60;
            int mins = minutes % 60;
            if (hours > 0) {
                primary_text += _(" (%d h %d min until full)").printf (hours, mins);
            } else {
                primary_text += _(" (%d min until full)").printf (mins);
            }
        } else if (!is_charging && upower_proxy.time_to_empty > 0) {
            int minutes = (int) (upower_proxy.time_to_empty / 60);
            int hours = minutes / 60;
            int mins = minutes % 60;
            if (hours > 0) {
                primary_text += _(" (%d h %d min remaining)").printf (hours, mins);
            } else {
                primary_text += _(" (%d min remaining)").printf (mins);
            }
        }
        battery_event_box.has_tooltip = false;
    }
}
