/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Night Light toggle for Quick Settings (Pantheon style)
 */

[DBus (name = "org.gnome.SettingsDaemon.Color")]
public interface QuickSettings.ColorInterface : Object {
    public abstract bool night_light_active { owned get; }
    public abstract bool disabled_until_tomorrow { owned get; set; }
}

public class QuickSettings.NightLightToggle : SettingsToggle {
    private GLib.Settings? color_settings = null;
    private ColorInterface? color_proxy = null;
    private bool updating_internally = false;

    public NightLightToggle () {
        Object (
            label: _("Night Light")
        );
    }

    construct {
        icon_name = "night-light-disabled-symbolic";
        settings_uri = "settings://display";

        var schema_source = SettingsSchemaSource.get_default ();
        if (schema_source != null && schema_source.lookup ("org.gnome.settings-daemon.plugins.color", true) != null) {
            color_settings = new GLib.Settings ("org.gnome.settings-daemon.plugins.color");
        }

        try {
            color_proxy = Bus.get_proxy_sync (
                BusType.SESSION,
                "org.gnome.SettingsDaemon.Color",
                "/org/gnome/SettingsDaemon/Color"
            );

            var bus = Bus.get_sync (BusType.SESSION);
            bus.signal_subscribe (
                "org.gnome.SettingsDaemon.Color",
                "org.freedesktop.DBus.Properties",
                "PropertiesChanged",
                "/org/gnome/SettingsDaemon/Color",
                null,
                DBusSignalFlags.NONE,
                () => { sync_state (); }
            );
        } catch (Error e) {
            warning ("NightLightToggle: Failed to connect to Color DBus proxy: %s", e.message);
        }

        if (color_settings != null) {
            color_settings.changed["night-light-enabled"].connect (() => { sync_state (); });
            color_settings.changed["night-light-schedule-automatic"].connect (() => { sync_state (); });
        }

        bind_property ("active", this, "icon-name", BindingFlags.SYNC_CREATE, (b, src, ref tgt) => {
            bool is_active = (bool) src;
            tgt.set_string (is_active ? "night-light-symbolic" : "night-light-disabled-symbolic");
            return true;
        });

        toggled.connect (() => {
            if (updating_internally) {
                return;
            }
            toggle_night_light ();
        });

        sync_state ();
    }

    private void sync_state () {
        bool is_active = false;
        if (color_settings != null) {
            is_active = color_settings.get_boolean ("night-light-enabled");
        }

        updating_internally = true;
        active = is_active;
        updating_internally = false;
    }

    private void toggle_night_light () {
        if (color_settings == null) {
            return;
        }

        bool want_active = active;

        try {
            if (want_active) {
                color_settings.set_boolean ("night-light-enabled", true);

                if (color_proxy != null) {
                    try {
                        color_proxy.disabled_until_tomorrow = false;
                    } catch (Error e) {
                        warning ("NightLightToggle: Failed to set disabled_until_tomorrow: %s", e.message);
                    }
                }
            } else {
                color_settings.set_boolean ("night-light-enabled", false);

                if (color_proxy != null) {
                    try {
                        color_proxy.disabled_until_tomorrow = false;
                    } catch (Error e) {
                        // ignore
                    }
                }
            }
        } catch (Error e) {
            warning ("NightLightToggle: Failed to apply night light settings: %s", e.message);
        }

        Timeout.add (250, () => {
            sync_state ();
            return false;
        });
    }
}
