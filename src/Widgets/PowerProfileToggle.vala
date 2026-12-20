/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Power Profile toggle for Quick Settings (Pantheon style)
 */

public class QuickSettings.PowerProfileToggle : SettingsToggle {
    private PowerProfilesInterface? pp_proxy = null;
    private bool updating_internally = false;
    private string current_profile = "balanced";

    public PowerProfileToggle () {
        Object (
            label: _("Power")
        );
    }

    construct {
        set_icon_names ({ "power-profile-balanced-symbolic", "power-mode-balanced-symbolic" });
        settings_uri = "settings://power";
        button.get_style_context ().add_class ("power-profile");
        get_style_context ().add_class ("power-profile");

        try {
            pp_proxy = Bus.get_proxy_sync (
                BusType.SYSTEM,
                "net.hadess.PowerProfiles",
                "/net/hadess/PowerProfiles"
            );

            var con = Bus.get_sync (BusType.SYSTEM);
            con.signal_subscribe (
                "net.hadess.PowerProfiles",
                null,
                null,
                null,
                null,
                DBusSignalFlags.NONE,
                () => { refresh (); }
            );
        } catch (Error e) {
            warning ("Failed to get PowerProfiles proxy: %s", e.message);
        }

        refresh ();

        toggled.connect (() => {
            if (updating_internally || pp_proxy == null) {
                return;
            }

            cycle_profile.begin ();
        });
    }

    public void refresh () {
        if (pp_proxy == null) {
            return;
        }

        try {
            current_profile = pp_proxy.active_profile;
            updating_internally = true;
            if (current_profile == "performance") {
                active = true;
                set_icon_names ({ "power-profile-performance-symbolic", "power-mode-performance-symbolic" });
            } else if (current_profile == "power-saver") {
                active = true;
                set_icon_names ({ "power-profile-power-saver-symbolic", "power-mode-powersaver-symbolic" });
            } else {
                // balanced
                active = false;
                set_icon_names ({ "power-profile-balanced-symbolic", "power-mode-balanced-symbolic" });
            }
            updating_internally = false;
        } catch (Error e) {
            warning ("Failed to refresh PowerProfileToggle: %s", e.message);
        }
    }

    private async void cycle_profile () {
        if (pp_proxy == null) return;
        try {
            string next_profile;
            if (current_profile == "balanced") {
                next_profile = "performance";
            } else if (current_profile == "performance") {
                next_profile = "power-saver";
            } else {
                next_profile = "balanced";
            }
            pp_proxy.active_profile = next_profile;
            current_profile = next_profile;
            refresh ();
        } catch (Error e) {
            warning ("Failed to cycle power profile: %s", e.message);
        }
    }
}
