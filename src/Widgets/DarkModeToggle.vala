/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 */

public class QuickSettings.DarkModeToggle: SettingsToggle {
    private GLib.Settings? elementary_settings = null;
    private GLib.Settings? gnome_settings = null;
    private bool updating_internally = false;

    public DarkModeToggle () {
        Object (
            label: _("Dark Mode")
        );
    }

    construct {
        icon_name = "dark-mode-symbolic";
        settings_uri = "settings://desktop/appearance";
        get_style_context ().add_class ("color-scheme");

        var schema_source = SettingsSchemaSource.get_default ();
        if (schema_source != null && schema_source.lookup ("io.elementary.settings-daemon.prefers-color-scheme", true) != null) {
            elementary_settings = new GLib.Settings ("io.elementary.settings-daemon.prefers-color-scheme");
        }

        if (schema_source != null && schema_source.lookup ("org.gnome.desktop.interface", true) != null) {
            gnome_settings = new GLib.Settings ("org.gnome.desktop.interface");
        }

        sync_from_system ();

        if (elementary_settings != null) {
            elementary_settings.changed["color-scheme"].connect (() => {
                if (!updating_internally) {
                    sync_from_system ();
                }
            });
        }

        if (gnome_settings != null) {
            gnome_settings.changed["color-scheme"].connect (() => {
                if (!updating_internally) {
                    sync_from_system ();
                }
            });
        }

        notify["active"].connect (() => {
            if (updating_internally) {
                return;
            }
            apply_color_scheme (active);
        });
    }

    private void sync_from_system () {
        updating_internally = true;
        bool is_dark = false;
        if (elementary_settings != null) {
            string val = elementary_settings.get_string ("color-scheme");
            is_dark = (val == "prefer-dark" || val == "dark");
        } else if (gnome_settings != null) {
            is_dark = (gnome_settings.get_string ("color-scheme") == "prefer-dark");
        }
        active = is_dark;
        updating_internally = false;
    }

    private void apply_color_scheme (bool dark) {
        updating_internally = true;

        // 1. Elementary prefers-color-scheme
        if (elementary_settings != null) {
            elementary_settings.set_string ("color-scheme", dark ? "prefer-dark" : "no-preference");
        }

        // 2. GNOME desktop interface
        if (gnome_settings != null) {
            gnome_settings.set_string ("color-scheme", dark ? "prefer-dark" : "default");
        }

        // 3. System AccountsService for Pantheon portal and GTK4 apps
        try {
            var conn = Bus.get_sync (BusType.SYSTEM);
            var res = conn.call_sync (
                "org.freedesktop.Accounts",
                "/org/freedesktop/Accounts",
                "org.freedesktop.Accounts",
                "FindUserByName",
                new Variant ("(s)", GLib.Environment.get_user_name ()),
                null,
                DBusCallFlags.NONE,
                -1
            );
            string user_path = "";
            res.get ("(o)", out user_path);
            if (user_path != "") {
                conn.call_sync (
                    "org.freedesktop.Accounts",
                    user_path,
                    "org.freedesktop.DBus.Properties",
                    "Set",
                    new Variant ("(ssv)", "io.elementary.pantheon.AccountsService", "PrefersColorScheme", new Variant.int32 (dark ? 1 : 0)),
                    null,
                    DBusCallFlags.NONE,
                    -1
                );
            }
        } catch (Error e) {
            warning ("DarkModeToggle: Failed to set AccountsService color scheme: %s", e.message);
        }

        updating_internally = false;
    }
}
