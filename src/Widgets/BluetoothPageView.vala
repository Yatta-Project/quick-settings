/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * BluetoothPageView: Detailed subpage for Bluetooth devices in Quick Settings
 */

public class QuickSettings.BluetoothPageView : Gtk.Box {
    public signal void back_clicked ();

    private BluezAdapterInterface? bt_proxy = null;
    private Gtk.Switch toggle_switch;
    private Gtk.Stack content_stack;
    private Gtk.ListBox device_list;
    private Gtk.Box off_box;
    private Gtk.Box empty_box;
    private Gtk.Separator bottom_sep;
    private bool updating_switch = false;
    private uint refresh_debounce_id = 0;
    private bool loading_devices = false;
    private double scroll_target_v = 0.0;
    private uint scroll_tick_id = 0;
    private bool scroll_animating = false;

    private class DeviceInfo {
        public string object_path;
        public string mac;
        public string name;
        public bool connected;

        public DeviceInfo (string object_path, string mac, string name, bool connected) {
            this.object_path = object_path;
            this.mac = mac;
            this.name = name;
            this.connected = connected;
        }
    }

    private class DeviceRow : Gtk.ListBoxRow {
        public string object_path;
        public string mac;
        public string dev_name;
        public bool is_connected;

        public DeviceRow (string object_path, string mac, string name, bool is_connected) {
            this.object_path = object_path;
            this.mac = mac;
            this.dev_name = name;
            this.is_connected = is_connected;
            this.activatable = true;

            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                margin_start = 8,
                margin_end = 8,
                margin_top = 6,
                margin_bottom = 6
            };

            string[] dev_icons = get_device_icons (name);
            var icon = new Gtk.Image () {
                pixel_size = 16,
                valign = Gtk.Align.CENTER
            };
            ThemeIcons.set_icon (icon, dev_icons, 16, icon.get_style_context ());
            icon.style_updated.connect (() => {
                ThemeIcons.set_icon (icon, dev_icons, 16, icon.get_style_context ());
            });
            box.add (icon);

            var name_lbl = new Gtk.Label (name) {
                halign = Gtk.Align.START,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                valign = Gtk.Align.CENTER
            };
            name_lbl.get_style_context ().add_class ("card-sub");
            box.add (name_lbl);

            add (box);
        }

        public static string[] get_device_icons (string name) {
            string lower = name.down ();
            if ("mouse" in lower || "r1se" in lower) {
                return { "input-mouse", "input-mouse-symbolic" };
            } else if ("keyboard" in lower || "kb" in lower) {
                return { "input-keyboard", "input-keyboard-symbolic" };
            } else if ("controller" in lower || "8bitdo" in lower || "xbox" in lower || "gamepad" in lower) {
                return { "input-gaming", "input-gaming-symbolic" };
            } else if ("headphone" in lower || "ear" in lower || "major" in lower || "pill" in lower || "audio" in lower || "mh-" in lower) {
                return { "audio-headphones", "audio-headphones-symbolic" };
            }
            return { "bluetooth", "bluetooth-active-symbolic" };
        }
    }

    public BluetoothPageView () {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
    }

    construct {
        margin = 4;
        width_request = 320;

        // 1. Header Box
        var header_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            margin_start = 4,
            margin_end = 4,
            margin_top = 2,
            margin_bottom = 4
        };

        var back_img = new Gtk.Image () {
            pixel_size = 16
        };
        var back_btn = new Gtk.Button () {
            child = back_img,
            valign = Gtk.Align.CENTER,
            can_focus = false,
            has_tooltip = false
        };
        back_btn.get_style_context ().add_class ("flat");
        back_btn.get_style_context ().add_class ("circular");
        ThemeIcons.set_icon (back_img, { "go-previous-symbolic" }, 16, back_btn.get_style_context ());
        back_btn.style_updated.connect (() => {
            ThemeIcons.set_icon (back_img, { "go-previous-symbolic" }, 16, back_btn.get_style_context ());
        });
        back_btn.clicked.connect (() => {
            back_clicked ();
        });

        var title_label = new Gtk.Label (_("Bluetooth")) {
            halign = Gtk.Align.START,
            hexpand = true,
            valign = Gtk.Align.CENTER
        };
        title_label.get_style_context ().add_class ("card-title");

        toggle_switch = new Gtk.Switch () {
            valign = Gtk.Align.CENTER
        };
        toggle_switch.get_style_context ().add_class ("accent-switch");

        header_box.add (back_btn);
        header_box.add (title_label);
        header_box.add (toggle_switch);
        add (header_box);

        add (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

        // 2. Content Stack (List vs Off vs Empty)
        content_stack = new Gtk.Stack () {
            vhomogeneous = false,
            interpolate_size = true,
            vexpand = true,
            transition_type = Gtk.StackTransitionType.CROSSFADE
        };

        // Off box
        off_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin = 24,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        var off_icon = new Gtk.Image () {
            pixel_size = 48
        };
        ThemeIcons.set_icon (off_icon, { "bluetooth-disabled-symbolic" }, 48, off_icon.get_style_context ());
        off_icon.style_updated.connect (() => {
            ThemeIcons.set_icon (off_icon, { "bluetooth-disabled-symbolic" }, 48, off_icon.get_style_context ());
        });
        var off_label = new Gtk.Label (_("Bluetooth is Off"));
        off_label.get_style_context ().add_class ("card-sub");
        off_box.add (off_icon);
        off_box.add (off_label);
        content_stack.add_named (off_box, "off");

        // Empty box
        empty_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin = 24,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        var empty_icon = new Gtk.Image () {
            pixel_size = 48
        };
        ThemeIcons.set_icon (empty_icon, { "bluetooth-symbolic" }, 48, empty_icon.get_style_context ());
        empty_icon.style_updated.connect (() => {
            ThemeIcons.set_icon (empty_icon, { "bluetooth-symbolic" }, 48, empty_icon.get_style_context ());
        });
        var empty_label = new Gtk.Label (_("No paired devices"));
        empty_label.get_style_context ().add_class ("card-sub");
        empty_box.add (empty_icon);
        empty_box.add (empty_label);
        content_stack.add_named (empty_box, "empty");

        // List box
        device_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            margin_start = 10,
            margin_end = 10
        };
        device_list.get_style_context ().add_class ("menu");
        device_list.add_events (Gdk.EventMask.SCROLL_MASK | Gdk.EventMask.SMOOTH_SCROLL_MASK);
        device_list.set_header_func ((row, before) => {
            var current = row as DeviceRow;
            var prev = before as DeviceRow;
            if (current != null && prev != null && prev.is_connected && !current.is_connected) {
                var sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                    margin_top = 4,
                    margin_bottom = 4,
                    margin_start = 8,
                    margin_end = 8
                };
                sep.show ();
                row.set_header (sep);
            } else {
                row.set_header (null);
            }
        });

        device_list.row_activated.connect ((row) => {
            var dev_row = row as DeviceRow;
            if (dev_row != null) {
                string obj_path = dev_row.object_path;
                string method = dev_row.is_connected ? "Disconnect" : "Connect";
                Bus.get.begin (BusType.SYSTEM, null, (obj, res) => {
                    try {
                        var con = Bus.get.end (res);
                        con.call.begin (
                            "org.bluez",
                            obj_path,
                            "org.bluez.Device1",
                            method,
                            null,
                            null,
                            DBusCallFlags.NONE,
                            30000,
                            null,
                            (cobj, cres) => {
                                try {
                                    con.call.end (cres);
                                } catch (Error e) {
                                    warning ("BluetoothPageView: %s %s failed: %s", method, obj_path, e.message);
                                }
                                schedule_refresh (300);
                            }
                        );
                    } catch (Error e) {
                        warning ("BluetoothPageView: Failed to get system bus: %s", e.message);
                    }
                });
            }
        });

        var scroll = new Gtk.ScrolledWindow (null, null) {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
            kinetic_scrolling = false,
            max_content_height = 180,
            propagate_natural_height = true,
            margin_start = 6,
            margin_end = 6
        };
        scroll.add_events (Gdk.EventMask.SCROLL_MASK | Gdk.EventMask.SMOOTH_SCROLL_MASK);
        var vadj = scroll.vadjustment;
        vadj.value_changed.connect (() => {
            if (!scroll_animating) {
                scroll_target_v = vadj.value;
            }
        });
        scroll.scroll_event.connect ((e) => {
            return handle_scroll_event (e, scroll, vadj);
        });
        device_list.scroll_event.connect ((e) => {
            return handle_scroll_event (e, scroll, vadj);
        });
        scroll.add (device_list);
        content_stack.add_named (scroll, "list");

        add (content_stack);

        bottom_sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);

        // 3. Footer
        var bt_footer_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
            valign = Gtk.Align.END,
            margin_start = 6,
            margin_end = 6,
            margin_top = 4,
            margin_bottom = 4
        };
        var settings_btn = new Gtk.Button () {
            hexpand = true
        };
        settings_btn.get_style_context ().add_class ("flat");
        settings_btn.get_style_context ().add_class ("footer-action");
        var bt_settings_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        var bt_settings_icon = new Gtk.Image () {
            pixel_size = 16,
            valign = Gtk.Align.CENTER
        };
        ThemeIcons.set_icon (bt_settings_icon, { "preferences-system-symbolic", "emblem-system-symbolic" }, 13, bt_settings_icon.get_style_context ());
        bt_settings_icon.style_updated.connect (() => {
            ThemeIcons.set_icon (bt_settings_icon, { "preferences-system-symbolic", "emblem-system-symbolic" }, 13, bt_settings_icon.get_style_context ());
        });
        var bt_settings_lbl = new Gtk.Label (_("Bluetooth Settings…")) {
            halign = Gtk.Align.START,
            hexpand = true,
            valign = Gtk.Align.CENTER
        };
        bt_settings_box.add (bt_settings_icon);
        bt_settings_box.add (bt_settings_lbl);
        settings_btn.add (bt_settings_box);
        settings_btn.clicked.connect (() => {
            ((Gtk.Popover?) get_ancestor (typeof (Gtk.Popover)))?.popdown ();
            try {
                AppInfo.launch_default_for_uri ("settings://bluetooth", null);
            } catch (Error e) {
                try {
                    Process.spawn_command_line_async ("io.elementary.settings bluetooth");
                } catch (Error err) {}
            }
        });
        bt_footer_box.add (settings_btn);
        pack_end (bt_footer_box, false, false, 0);
        pack_end (bottom_sep, false, false, 0);

        // BlueZ proxy setup
        try {
            bt_proxy = Bus.get_proxy_sync (
                BusType.SYSTEM,
                "org.bluez",
                "/org/bluez/hci0"
            );

            var con = Bus.get_sync (BusType.SYSTEM);
            con.signal_subscribe (
                "org.bluez",
                null,
                null,
                null,
                null,
                DBusSignalFlags.NONE,
                () => { schedule_refresh (300); }
            );
        } catch (Error e) {
            warning ("BluetoothPageView: %s", e.message);
        }

        this.map.connect (() => {
            refresh ();
        });

        toggle_switch.notify["active"].connect (() => {
            if (updating_switch || bt_proxy == null) {
                return;
            }
            try {
                bt_proxy.powered = toggle_switch.active;
                schedule_refresh (250);
            } catch (Error e) {
                warning ("BluetoothPageView: Failed to set powered: %s", e.message);
            }
        });
    }

    private void schedule_refresh (uint delay_ms = 300) {
        if (!this.get_mapped ()) {
            return;
        }
        if (refresh_debounce_id != 0) {
            Source.remove (refresh_debounce_id);
            refresh_debounce_id = 0;
        }
        refresh_debounce_id = Timeout.add (delay_ms, () => {
            refresh_debounce_id = 0;
            if (this.get_mapped ()) {
                refresh ();
            }
            return Source.REMOVE;
        });
    }

    private bool handle_scroll_event (Gdk.EventScroll e, Gtk.ScrolledWindow scroll, Gtk.Adjustment vadj) {
        double max_v = vadj.upper - vadj.page_size;
        if (max_v < vadj.lower) {
            max_v = vadj.lower;
        }
        if (max_v <= vadj.lower) {
            return false;
        }
        double delta = 0.0;
        if (e.direction == Gdk.ScrollDirection.UP) {
            delta = -42.0;
        } else if (e.direction == Gdk.ScrollDirection.DOWN) {
            delta = 42.0;
        } else if (e.direction == Gdk.ScrollDirection.SMOOTH) {
            double dx = 0.0;
            double dy = 0.0;
            if (e.get_scroll_deltas (out dx, out dy)) {
                delta = dy * 36.0;
            }
        }
        if (delta == 0.0) {
            return false;
        }
        if (scroll_tick_id == 0) {
            scroll_target_v = vadj.value;
        }
        scroll_target_v = (scroll_target_v + delta).clamp (vadj.lower, max_v);
        if (scroll_tick_id == 0) {
            scroll_tick_id = scroll.add_tick_callback ((widget, clock) => {
                double cur = vadj.value;
                double diff = scroll_target_v - cur;
                double abs_diff = diff < 0.0 ? -diff : diff;
                if (abs_diff < 1.0) {
                    scroll_animating = true;
                    vadj.value = scroll_target_v;
                    scroll_animating = false;
                    scroll_tick_id = 0;
                    return Source.REMOVE;
                }
                scroll_animating = true;
                vadj.value = cur + diff * 0.38;
                scroll_animating = false;
                return Source.CONTINUE;
            });
        }
        return true;
    }

    public void refresh () {
        if (bt_proxy == null) {
            return;
        }

        try {
            bool powered = bt_proxy.powered;
            updating_switch = true;
            toggle_switch.active = powered;
            updating_switch = false;

            if (!powered) {
                content_stack.visible = false;
                bottom_sep.visible = false;
                return;
            }
            content_stack.visible = true;
            bottom_sep.visible = true;
        } catch (Error e) {
            return;
        }

        load_devices_async ();
    }

    private void load_devices_async () {
        if (loading_devices) {
            return;
        }
        loading_devices = true;

        Bus.get.begin (BusType.SYSTEM, null, (obj, res) => {
            try {
                var con = Bus.get.end (res);
                con.call.begin (
                    "org.bluez",
                    "/",
                    "org.freedesktop.DBus.ObjectManager",
                    "GetManagedObjects",
                    null,
                    new VariantType ("(a{oa{sa{sv}}})"),
                    DBusCallFlags.NONE,
                    5000,
                    null,
                    (cobj, cres) => {
                        loading_devices = false;
                        try {
                            var reply = con.call.end (cres);
                            populate_devices_from_dbus (reply);
                        } catch (Error e) {
                            warning ("BluetoothPageView: GetManagedObjects failed: %s", e.message);
                        }
                    }
                );
            } catch (Error e) {
                loading_devices = false;
                warning ("BluetoothPageView: Failed to get system bus: %s", e.message);
            }
        });
    }

    private void populate_devices_from_dbus (Variant reply) {
        foreach (var child in device_list.get_children ()) {
            device_list.remove (child);
            child.destroy ();
        }

        var paired_devices = new GLib.List<DeviceInfo> ();
        var objects = reply.get_child_value (0);
        VariantIter obj_iter = objects.iterator ();
        unowned string obj_path;
        Variant ifaces_var;

        while (obj_iter.next ("{&o@a{sa{sv}}}", out obj_path, out ifaces_var)) {
            var dev_props = ifaces_var.lookup_value ("org.bluez.Device1", new VariantType ("a{sv}"));
            if (dev_props == null) {
                continue;
            }

            bool paired = false;
            var paired_var = dev_props.lookup_value ("Paired", VariantType.BOOLEAN);
            if (paired_var != null) {
                paired = paired_var.get_boolean ();
            }
            if (!paired) {
                continue;
            }

            bool connected = false;
            var conn_var = dev_props.lookup_value ("Connected", VariantType.BOOLEAN);
            if (conn_var != null) {
                connected = conn_var.get_boolean ();
            }

            string mac = "";
            var addr_var = dev_props.lookup_value ("Address", VariantType.STRING);
            if (addr_var != null) {
                mac = addr_var.get_string ();
            }
            if (mac == "") {
                continue;
            }

            string name = "";
            var alias_var = dev_props.lookup_value ("Alias", VariantType.STRING);
            if (alias_var != null) {
                name = alias_var.get_string ().strip ();
            }
            if (name == "") {
                var name_var = dev_props.lookup_value ("Name", VariantType.STRING);
                if (name_var != null) {
                    name = name_var.get_string ().strip ();
                }
            }
            if (name == "") {
                name = mac;
            }

            paired_devices.append (new DeviceInfo (obj_path, mac, name, connected));
        }

        var seen_names = new GLib.GenericSet<string> (GLib.str_hash, GLib.str_equal);
        var conn_rows = new GLib.List<DeviceRow> ();
        var avail_rows = new GLib.List<DeviceRow> ();

        foreach (var dev in paired_devices) {
            if (dev.connected && !seen_names.contains (dev.name)) {
                seen_names.add (dev.name);
                conn_rows.append (new DeviceRow (dev.object_path, dev.mac, dev.name, true));
            }
        }

        foreach (var dev in paired_devices) {
            if (!dev.connected && !seen_names.contains (dev.name)) {
                seen_names.add (dev.name);
                avail_rows.append (new DeviceRow (dev.object_path, dev.mac, dev.name, false));
            }
        }

        int count = 0;
        foreach (var r in conn_rows) {
            device_list.add (r);
            count++;
        }
        foreach (var r in avail_rows) {
            device_list.add (r);
            count++;
        }

        device_list.show_all ();
        content_stack.visible = true;

        if (count > 0) {
            content_stack.visible_child_name = "list";
        } else {
            content_stack.visible_child_name = "empty";
        }
    }
}
