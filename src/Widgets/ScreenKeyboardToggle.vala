/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Onscreen Keyboard toggle for Quick Settings (Pantheon style)
 */

public class QuickSettings.ScreenKeyboardToggle : SettingsToggle {
    public ScreenKeyboardToggle () {
        Object (
            label: _("Keyboard")
        );
    }

    construct {
        set_icon_names ({ "on-screen-keyboard-symbolic", "input-keyboard-symbolic" });
        settings_uri = "settings://input/keyboard/behavior";

        var schema_source = SettingsSchemaSource.get_default ();
        if (schema_source.lookup ("org.gnome.desktop.a11y.applications", true) != null) {
            var a11y_settings = new GLib.Settings ("org.gnome.desktop.a11y.applications");
            a11y_settings.bind ("screen-keyboard-enabled", this, "active", SettingsBindFlags.DEFAULT);
        }
    }
}
