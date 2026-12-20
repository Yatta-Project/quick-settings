/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Do Not Disturb toggle for Quick Settings (Pantheon style)
 */

public class QuickSettings.DoNotDisturbToggle : SettingsToggle {
    private GLib.Settings? notif_settings = null;
    private bool updating_internally = false;

    public DoNotDisturbToggle () {
        Object (
            label: _("Do Not Disturb")
        );
    }

    construct {
        icon_name = "notification-symbolic";
        settings_uri = "settings://notifications";

        var schema_source = SettingsSchemaSource.get_default ();
        if (schema_source.lookup ("org.gnome.desktop.notifications", true) != null) {
            notif_settings = new GLib.Settings ("org.gnome.desktop.notifications");

            refresh ();

            notif_settings.changed["show-banners"].connect (() => {
                refresh ();
            });

            toggled.connect (() => {
                if (updating_internally || notif_settings == null) return;
                notif_settings.set_boolean ("show-banners", !active);
                refresh ();
            });
        }
    }

    public void refresh () {
        if (notif_settings == null) return;
        bool banners_enabled = notif_settings.get_boolean ("show-banners");
        updating_internally = true;
        active = !banners_enabled;
        icon_name = active ? "notification-disabled-symbolic" : "notification-symbolic";
        updating_internally = false;
    }
}
