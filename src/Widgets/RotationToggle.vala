/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 */

public class QuickSettings.RotationToggle: SettingsToggle {
    public RotationToggle () {
        Object (
            label: _("Rotation Lock")
        );
    }

    private void update_rotation_icon () {
        if (active) {
            set_icon_names ({ "rotation-locked-symbolic", "quick-settings-rotation-locked-symbolic" });
        } else {
            set_icon_names ({ "rotation-allowed-symbolic", "quick-settings-rotation-allowed-symbolic" });
        }
    }

    construct {
        settings_uri = "settings://display";

        var touchscreen_settings = new Settings ("org.gnome.settings-daemon.peripherals.touchscreen");
        touchscreen_settings.bind ("orientation-lock", this, "active", DEFAULT);

        notify["active"].connect (update_rotation_icon);
        update_rotation_icon ();
    }
}
