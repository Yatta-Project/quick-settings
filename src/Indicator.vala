/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 */

public class QuickSettings.Indicator : Wingpanel.Indicator {
    public Wingpanel.IndicatorManager.ServerType server_type { get; construct; }

    private EndSessionDialog? current_dialog;
    private PopoverWidget? popover_widget;

    public Indicator (Wingpanel.IndicatorManager.ServerType server_type) {
        Object (
            code_name: "quick-settings",
            server_type: server_type,
            visible: true
        );
    }

    construct {
        GLib.Intl.bindtextdomain (Constants.GETTEXT_PACKAGE, Constants.LOCALEDIR);
        GLib.Intl.bind_textdomain_codeset (Constants.GETTEXT_PACKAGE, "UTF-8");

        // Prevent a race that skips automatic resource loading
        // https://github.com/elementary/wingpanel-indicator-bluetooth/issues/203
        Gtk.IconTheme.get_default ().add_resource_path ("/org/elementary/wingpanel/icons");

        EndSessionDialogServer.init ();
        EndSessionDialogServer.get_default ().show_dialog.connect (
            (type) => show_dialog ((EndSessionDialogType) type)
        );

        ControlCenterServer.init ();
    }

    private void show_dialog (EndSessionDialogType type) {
        ((Gtk.Popover?) popover_widget?.get_ancestor (typeof (Gtk.Popover)))?.popdown ();

        if (current_dialog != null) {
            if (current_dialog.dialog_type != type) {
                current_dialog.destroy ();
            } else {
                return;
            }
        }

        unowned var server = EndSessionDialogServer.get_default ();

        current_dialog = new EndSessionDialog (type);
        current_dialog.destroy.connect (() => {
            server.closed ();
            current_dialog = null;
        });

        current_dialog.cancelled.connect (() => server.canceled ());
        current_dialog.logout.connect (() => {
            server.confirmed_logout ();
            try {
                var conn = Bus.get_sync (BusType.SESSION);
                conn.call_sync (
                    "org.gnome.SessionManager",
                    "/org/gnome/SessionManager",
                    "org.gnome.SessionManager",
                    "Logout",
                    new Variant ("(u)", 1),
                    null,
                    DBusCallFlags.NONE,
                    -1
                );
            } catch (Error e) {
                try {
                    GLib.Process.spawn_command_line_async ("loginctl terminate-user " + GLib.Environment.get_user_name ());
                } catch (Error err) {
                    warning ("Unable to logout: %s", err.message);
                }
            }
        });
        current_dialog.shutdown.connect (() => {
            try {
                // See https://www.freedesktop.org/software/systemd/man/latest/org.freedesktop.login1.html for flags values
                // #define SD_LOGIND_ROOT_CHECK_INHIBITORS (UINT64_C(1) << 0) == 1
                Login1Manager.get_default ().proxy.power_off_with_flags (1);
            } catch (Error e) {
                warning ("Unable to shutdown: %s", e.message);
            }
        });

        current_dialog.reboot.connect (() => {
            try {
                // See https://www.freedesktop.org/software/systemd/man/latest/org.freedesktop.login1.html for flags values
                // #define SD_LOGIND_KEXEC_REBOOT (UINT64_C(1) << 1) == 2
                Login1Manager.get_default ().proxy.reboot_with_flags (2);
            } catch (Error e) {
                warning ("Unable to reboot: %s", e.message);
            }
        });

        current_dialog.present ();
    }

    private CapsuleWidget? capsule_widget = null;
    private bool css_loaded = false;

    private void ensure_css () {
        if (!css_loaded) {
            css_loaded = true;
            var provider = new Gtk.CssProvider ();
            provider.load_from_resource ("io/elementary/quick-settings/Indicator.css");

            Gtk.StyleContext.add_provider_for_screen (
                Gdk.Screen.get_default (),
                provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            );
        }
    }

    public override Gtk.Widget get_display_widget () {
        if (capsule_widget == null) {
            ensure_css ();
            capsule_widget = new CapsuleWidget ();
            ControlCenterServer.get_default ().set_capsule_widget (capsule_widget);
        }

        return capsule_widget;
    }

    public override Gtk.Widget? get_widget () {
        if (popover_widget == null) {
            ensure_css ();

            popover_widget = new PopoverWidget (server_type);
            ControlCenterServer.get_default ().set_popover_widget (popover_widget);
            popover_widget.volume_changed.connect ((v, m) => {
                if (capsule_widget != null) {
                    capsule_widget.set_sound_state ((int) Math.round (v * 100.0), m);
                }
            });
        }

        return popover_widget;
    }

    public override void opened () {
        if (popover_widget != null) {
            popover_widget.set_popover_open (true);
            popover_widget.reset_stack ();
            popover_widget.refresh_all ();
        }
        if (capsule_widget != null) {
            capsule_widget.update_sound ();
        }
    }

    public override void closed () {
        if (popover_widget != null) {
            popover_widget.set_popover_open (false);
            popover_widget.reset_stack ();
        }
    }
}

public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.IndicatorManager.ServerType server_type) {
    return new QuickSettings.Indicator (server_type);
}
