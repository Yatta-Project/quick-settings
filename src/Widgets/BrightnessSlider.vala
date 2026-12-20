/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Screen brightness slider widget using org.gnome.SettingsDaemon.Power.Screen
 */

public class QuickSettings.BrightnessSlider : Gtk.Box {
    private Gtk.Image brightness_image;
    private SmoothSlider slider;
    private Gtk.Label percent_label;
    private DBusConnection? session_bus = null;
    private bool updating_internally = false;
    private bool is_user_interacting = false;
    private uint throttle_timer_id = 0;
    private int target_brightness = -1;
    private int last_sent_brightness = -1;
    private bool bus_call_in_progress = false;
    private int64 last_interaction_time = 0;

    public BrightnessSlider () {
        Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 8);
    }

    construct {
        get_style_context ().add_class ("quicksettings-slider-box");
        valign = Gtk.Align.CENTER;

        brightness_image = new Gtk.Image () {
            valign = Gtk.Align.CENTER,
            width_request = 28
        };
        ThemeIcons.set_icon (brightness_image, { "display-brightness-symbolic" }, 16);
        brightness_image.style_updated.connect (() => {
            ThemeIcons.set_icon (brightness_image, { "display-brightness-symbolic" }, 16);
        });

        slider = new SmoothSlider (1.0, 100.0, 1.0) {
            hexpand = true,
            valign = Gtk.Align.CENTER
        };

        percent_label = new Gtk.Label ("100%") {
            valign = Gtk.Align.CENTER,
            width_chars = 4,
            xalign = 1.0f
        };
        percent_label.get_style_context ().add_class ("dim-label");

        add (brightness_image);
        add (slider);
        add (percent_label);

        slider.slider_drag_begin.connect (() => {
            is_user_interacting = true;
            last_interaction_time = GLib.get_monotonic_time ();
        });

        slider.slider_drag_end.connect (() => {
            is_user_interacting = false;
            last_interaction_time = GLib.get_monotonic_time ();
            if (target_brightness >= 0) {
                schedule_send ();
            }
        });

        init_bus.begin ();

        slider.value_changed.connect ((val) => {
            if (updating_internally) {
                return;
            }

            last_interaction_time = GLib.get_monotonic_time ();
            int int_val = (int) Math.round (val).clamp (1, 100);
            percent_label.label = "%d%%".printf (int_val);
            target_brightness = int_val;

            schedule_send ();
        });
    }

    private void schedule_send () {
        if (throttle_timer_id != 0) {
            return;
        }

        throttle_timer_id = Timeout.add (30, () => {
            throttle_timer_id = 0;
            if (target_brightness >= 0 && !bus_call_in_progress && target_brightness != last_sent_brightness) {
                send_brightness_async (target_brightness);
            }
            return false;
        });
    }

    private void send_brightness_async (int val) {
        if (session_bus == null || val < 0 || bus_call_in_progress) {
            return;
        }

        last_sent_brightness = val;
        bus_call_in_progress = true;

        var builder = new VariantBuilder (new VariantType ("(ssv)"));
        builder.add ("s", "org.gnome.SettingsDaemon.Power.Screen");
        builder.add ("s", "Brightness");
        builder.add ("v", new Variant.int32 (val));

        session_bus.call.begin (
            "org.gnome.SettingsDaemon.Power",
            "/org/gnome/SettingsDaemon/Power",
            "org.freedesktop.DBus.Properties",
            "Set",
            builder.end (),
            null,
            DBusCallFlags.NONE,
            -1,
            null,
            (obj, res) => {
                try {
                    session_bus.call.end (res);
                } catch (Error e) {
                    // ignore
                }
                bus_call_in_progress = false;
                if (target_brightness >= 0 && target_brightness != last_sent_brightness) {
                    schedule_send ();
                }
            }
        );
    }

    private async void init_bus () {
        try {
            session_bus = yield Bus.get (BusType.SESSION);
            session_bus.signal_subscribe (
                "org.gnome.SettingsDaemon.Power",
                "org.freedesktop.DBus.Properties",
                "PropertiesChanged",
                "/org/gnome/SettingsDaemon/Power",
                null,
                DBusSignalFlags.NONE,
                (conn, sender, path, iface, sig, parameters) => {
                    on_properties_changed (parameters);
                }
            );

            read_initial_brightness.begin ();
        } catch (Error e) {
            warning ("Failed to connect to Power Screen DBus: %s", e.message);
        }
    }

    private void on_properties_changed (Variant parameters) {
        if (is_user_interacting || (GLib.get_monotonic_time () - last_interaction_time < 1200000)) {
            return;
        }

        VariantIter iter = parameters.iterator ();
        string interface_name;
        iter.next ("s", out interface_name);
        if (interface_name != "org.gnome.SettingsDaemon.Power.Screen") {
            return;
        }

        Variant changed_props;
        iter.next ("@a{sv}", out changed_props);
        var val = changed_props.lookup_value ("Brightness", new VariantType ("i"));
        if (val != null) {
            int b = val.get_int32 ();
            if (b >= 0) {
                updating_internally = true;
                slider.set_initial_value (b);
                percent_label.label = "%d%%".printf (b);
                updating_internally = false;
            }
        }
    }

    private async void read_initial_brightness () {
        if (session_bus == null) {
            return;
        }

        try {
            var res = yield session_bus.call (
                "org.gnome.SettingsDaemon.Power",
                "/org/gnome/SettingsDaemon/Power",
                "org.freedesktop.DBus.Properties",
                "Get",
                new Variant ("(ss)", "org.gnome.SettingsDaemon.Power.Screen", "Brightness"),
                null,
                DBusCallFlags.NONE,
                -1
            );
            Variant val;
            res.get ("(v)", out val);
            int b = val.get_int32 ();
            if (b >= 0) {
                updating_internally = true;
                slider.set_initial_value (b);
                percent_label.label = "%d%%".printf (b);
                updating_internally = false;
            }
        } catch (Error e) {
            warning ("Failed to read initial brightness: %s", e.message);
        }
    }

    public void refresh () {
        if (!is_user_interacting) {
            read_initial_brightness.begin ();
        }
    }
}
