/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Pantheon-style Bluetooth card for Quick Settings
 */

public class QuickSettings.BluetoothToggle : Gtk.Box {
    public signal void open_details ();

    private BluezAdapterInterface? bt_proxy = null;
    private bool updating_internally = false;
    private bool querying_devices = false;
    private string last_device_name = "";
    private string cache_path = "";

    private Gtk.ToggleButton toggle_button;
    private Gtk.Image image_icon;
    private Gtk.Image chevron_icon;
    private Gtk.Label title_label;
    private Gtk.Label subtitle_label;
    private Gtk.Button action_button;

    public bool hardware_available { get; private set; default = true; }

    public bool active {
        get {
            return toggle_button.active;
        }
    }

    public BluetoothToggle () {
        Object (
            orientation: Gtk.Orientation.HORIZONTAL,
            spacing: 4
        );
    }

    construct {
        get_style_context ().add_class ("pantheon-card");

        cache_path = GLib.Path.build_filename (GLib.Environment.get_user_config_dir (), "wingpanel-quicksettings-last-bt");
        if (FileUtils.test (cache_path, FileTest.EXISTS)) {
            try {
                string content;
                if (FileUtils.get_contents (cache_path, out content)) {
                    last_device_name = content.strip ();
                }
            } catch (Error e) {}
        }

        // 1. Round toggle button on left
        toggle_button = new Gtk.ToggleButton () {
            can_focus = false,
            valign = Gtk.Align.CENTER
        };
        toggle_button.get_style_context ().add_class ("image-button");
        toggle_button.get_style_context ().add_class ("toggle");

        image_icon = new Gtk.Image () {
            valign = Gtk.Align.CENTER
        };
        toggle_button.image = image_icon;
        ThemeIcons.set_icon (image_icon, { "bluetooth-active-symbolic" }, 16, toggle_button.get_style_context ());
        add (toggle_button);

        // 2. Clickable action area on right (text + chevron)
        action_button = new Gtk.Button () {
            can_focus = false,
            hexpand = true,
            valign = Gtk.Align.CENTER,
            has_tooltip = false
        };
        action_button.get_style_context ().add_class ("flat");
        action_button.get_style_context ().add_class ("card-action");

        var action_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2);

        var labels_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
            valign = Gtk.Align.CENTER,
            hexpand = true
        };

        title_label = new Gtk.Label (_("Bluetooth")) {
            halign = Gtk.Align.START,
            ellipsize = Pango.EllipsizeMode.END
        };
        title_label.get_style_context ().add_class ("card-title");

        subtitle_label = new Gtk.Label (_("Off")) {
            halign = Gtk.Align.START,
            ellipsize = Pango.EllipsizeMode.END,
            max_width_chars = 16
        };
        subtitle_label.get_style_context ().add_class ("card-sub");

        labels_box.add (title_label);
        labels_box.add (subtitle_label);

        chevron_icon = new Gtk.Image () {
            valign = Gtk.Align.CENTER
        };
        chevron_icon.get_style_context ().add_class ("chevron-icon");
        ThemeIcons.set_icon (chevron_icon, { "pan-end-symbolic" }, 12, action_button.get_style_context ());
        toggle_button.style_updated.connect (() => {
            update_bt_icon (toggle_button.active);
        });
        action_button.style_updated.connect (() => {
            ThemeIcons.set_icon (chevron_icon, { "pan-end-symbolic" }, 12, action_button.get_style_context ());
        });

        action_box.add (labels_box);
        action_box.add (chevron_icon);
        action_button.add (action_box);
        add (action_button);

        // DBus setup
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
                () => { refresh (); }
            );
        } catch (Error e) {
            warning ("Failed to get BlueZ proxy: %s", e.message);
        }

        show_all ();
        no_show_all = true;
        refresh ();

        toggle_button.toggled.connect (() => {
            if (updating_internally || bt_proxy == null) {
                return;
            }

            try {
                bt_proxy.powered = toggle_button.active;
                bool act = toggle_button.active;
                Idle.add (() => {
                    ThemeIcons.set_icon (image_icon, { act ? "bluetooth-active-symbolic" : "bluetooth-disabled-symbolic" }, 16, toggle_button.get_style_context ());
                    return Source.REMOVE;
                });
                if (!act) {
                    subtitle_label.label = _("Off");
                }
            } catch (Error e) {
                warning ("Failed to set bluetooth powered: %s", e.message);
            }
        });

        action_button.clicked.connect (() => {
            open_details ();
        });
    }

    private void update_bt_icon (bool powered) {
        ThemeIcons.set_icon (image_icon, { powered ? "bluetooth-active-symbolic" : "bluetooth-disabled-symbolic" }, 16, toggle_button.get_style_context ());
    }

    public void refresh () {
        if (bt_proxy == null) {
            hardware_available = false;
            visible = false;
            return;
        }

        try {
            bool powered = bt_proxy.powered;
            hardware_available = true;
            visible = true;
            updating_internally = true;
            toggle_button.active = powered;
            updating_internally = false;

            update_bt_icon (powered);
            if (powered) {
                if (!querying_devices) {
                    querying_devices = true;
                    query_connected_devices_async.begin ();
                }
            } else {
                subtitle_label.label = _("Off");
            }
        } catch (Error e) {
            hardware_available = false;
            visible = false;
        }
    }

    private async void query_connected_devices_async () {
        string connected_dev = "";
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
                    if (iface_name == "org.bluez.Device1") {
                        bool dev_conn = false;
                        props_var.lookup ("Connected", "b", out dev_conn);
                        if (dev_conn) {
                            string dev_name = "";
                            props_var.lookup ("Alias", "s", out dev_name);
                            if (dev_name == "") {
                                props_var.lookup ("Name", "s", out dev_name);
                            }
                            if (dev_name != "") {
                                connected_dev = dev_name;
                                break;
                            }
                        }
                    }
                }
                if (connected_dev != "") {
                    break;
                }
            }
        } catch (Error err) {}

        if (connected_dev != "") {
            subtitle_label.label = connected_dev;
            if (connected_dev != last_device_name) {
                last_device_name = connected_dev;
                try {
                    FileUtils.set_contents (cache_path, connected_dev);
                } catch (Error e) {}
            }
        } else if (last_device_name != "") {
            subtitle_label.label = last_device_name;
        } else {
            subtitle_label.label = _("Disconnected");
        }
        querying_devices = false;
    }
}
