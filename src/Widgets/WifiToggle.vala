/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Pantheon-style Wifi card for Quick Settings
 */

public class QuickSettings.WifiToggle : Gtk.Box {
    public signal void open_details ();

    private NMManagerInterface? nm_proxy = null;
    private bool updating_internally = false;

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

    public WifiToggle () {
        Object (
            orientation: Gtk.Orientation.HORIZONTAL,
            spacing: 4
        );
    }

    construct {
        get_style_context ().add_class ("pantheon-card");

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
        ThemeIcons.set_icon (image_icon, { "network-wireless-signal-excellent-symbolic", "network-wireless-symbolic" }, 16, toggle_button.get_style_context ());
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

        title_label = new Gtk.Label (_("Wi-Fi")) {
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
            update_wifi_icon (toggle_button.active);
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
            nm_proxy = Bus.get_proxy_sync (
                BusType.SYSTEM,
                "org.freedesktop.NetworkManager",
                "/org/freedesktop/NetworkManager"
            );

            var con = Bus.get_sync (BusType.SYSTEM);
            con.signal_subscribe (
                "org.freedesktop.NetworkManager",
                null,
                null,
                null,
                null,
                DBusSignalFlags.NONE,
                () => { refresh (); }
            );
        } catch (Error e) {
            warning ("Failed to get NM proxy: %s", e.message);
        }

        show_all ();
        no_show_all = true;
        refresh ();

        toggle_button.toggled.connect (() => {
            if (updating_internally || nm_proxy == null) {
                return;
            }

            try {
                nm_proxy.wireless_enabled = toggle_button.active;
                update_wifi_icon (toggle_button.active);
                if (!toggle_button.active) {
                    subtitle_label.label = _("Off");
                }
            } catch (Error e) {
                warning ("Failed to set wireless_enabled: %s", e.message);
            }
        });

        action_button.clicked.connect (() => {
            open_details ();
        });
    }

    private void update_wifi_icon (bool enabled) {
        if (enabled) {
            ThemeIcons.set_icon (image_icon, { "network-wireless-signal-excellent-symbolic", "network-wireless-symbolic" }, 16, toggle_button.get_style_context ());
        } else {
            ThemeIcons.set_icon (image_icon, { "network-wireless-disabled-symbolic", "network-wireless-offline-symbolic" }, 16, toggle_button.get_style_context ());
        }
    }

    public void refresh () {
        if (nm_proxy == null) {
            hardware_available = false;
            visible = false;
            return;
        }

        try {
            bool wifi_hw = false;
            try {
                foreach (var dev_path in nm_proxy.get_devices ()) {
                    NMDeviceInterface dev = Bus.get_proxy_sync (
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

            hardware_available = wifi_hw;
            visible = wifi_hw;
            if (!wifi_hw) {
                return;
            }

            bool enabled = nm_proxy.wireless_enabled;
            updating_internally = true;
            toggle_button.active = enabled;
            updating_internally = false;

            update_wifi_icon (enabled);
            if (enabled) {
                string current_ssid = "";
                var prim_path = nm_proxy.primary_connection;
                if (prim_path != null && prim_path != "/") {
                    try {
                        NMActiveConnectionInterface active_conn = Bus.get_proxy_sync (
                            BusType.SYSTEM,
                            "org.freedesktop.NetworkManager",
                            prim_path
                        );
                        if (active_conn.conn_type == "802-11-wireless") {
                            current_ssid = active_conn.id;
                        }
                    } catch (Error e) {}
                }

                if (current_ssid != "") {
                    subtitle_label.label = current_ssid;
                } else {
                    subtitle_label.label = _("Disconnected");
                }
            } else {
                subtitle_label.label = _("Off");
            }
        } catch (Error e) {
            warning ("Failed to refresh WifiToggle: %s", e.message);
        }
    }
}
