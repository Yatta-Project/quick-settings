/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * BatteryWidget for Wingpanel Control Center Popover Footer
 */

public class QuickSettings.BatteryWidget : Gtk.Button {
    private Gtk.Image image_battery;
    private Gtk.Label label_battery;
    private UPowerDeviceInterface? upower_proxy = null;
    private string[]? last_battery_names = null;

    construct {
        can_focus = false;
        valign = Gtk.Align.CENTER;
        get_style_context ().add_class ("flat");
        get_style_context ().add_class ("battery-button");
        has_tooltip = false;
        style_updated.connect (() => {
            if (last_battery_names != null) {
                ThemeIcons.set_icon (image_battery, last_battery_names, 16, get_style_context ());
            }
        });

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            valign = Gtk.Align.CENTER
        };

        image_battery = new Gtk.Image () {
            pixel_size = 16,
            valign = Gtk.Align.CENTER
        };

        label_battery = new Gtk.Label ("--%") {
            valign = Gtk.Align.CENTER
        };
        label_battery.get_style_context ().add_class ("battery-label");

        box.add (image_battery);
        box.add (label_battery);
        add (box);

        clicked.connect (() => {
            var popover = (Gtk.Popover?) get_ancestor (typeof (Gtk.Popover));
            if (popover != null) {
                popover.popdown ();
            }
            try {
                AppInfo.launch_default_for_uri ("settings://power", null);
            } catch (Error e) {
                try {
                    Process.spawn_command_line_async ("io.elementary.settings power");
                } catch (Error err) {
                    warning ("BatteryWidget: Failed to open power settings: %s", err.message);
                }
            }
        });

        init_upower ();
    }

    private void init_upower () {
        try {
            upower_proxy = Bus.get_proxy_sync (
                BusType.SYSTEM,
                "org.freedesktop.UPower",
                "/org/freedesktop/UPower/devices/DisplayDevice"
            );

            var con = Bus.get_sync (BusType.SYSTEM);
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
            warning ("BatteryWidget: Failed to connect to UPower: %s", e.message);
        }
    }

    public void update_battery () {
        if (upower_proxy == null) {
            return;
        }

        try {
            if (!upower_proxy.is_present) {
                visible = false;
                return;
            }

            visible = true;
            double pct = upower_proxy.percentage;
            uint32 state = upower_proxy.state; // 1 = charging, 2 = discharging, 4 = full, 5 = pending-charge
            last_battery_names = ThemeIcons.get_battery_icon_names (pct, state);
            ThemeIcons.set_icon (image_battery, last_battery_names, 16, get_style_context ());
            int int_pct = (int) Math.round (pct);
            label_battery.label = "%d%%".printf (int_pct);

            // Tooltips disabled to prevent detached popover tooltips
        } catch (Error e) {
            warning ("BatteryWidget: Failed to update battery: %s", e.message);
        }
    }
}
