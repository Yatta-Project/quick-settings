/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * ControlCenterServer: DBus interface for Wingpanel Quick Settings
 */

[DBus (name = "io.elementary.wingpanel.quicksettings")]
public class QuickSettings.ControlCenterServer : Object {
    private static ControlCenterServer? instance;
    private PopoverWidget? popover_widget = null;
    private CapsuleWidget? capsule_widget = null;

    public static unowned ControlCenterServer get_default () {
        if (instance == null) {
            instance = new ControlCenterServer ();
        }
        return instance;
    }

    public static void init () {
        Bus.own_name (
            BusType.SESSION,
            "io.elementary.wingpanel.quicksettings",
            BusNameOwnerFlags.NONE,
            (connection) => {
                try {
                    connection.register_object ("/io/elementary/wingpanel/quicksettings", get_default ());
                } catch (Error e) {
                    warning ("ControlCenterServer: %s", e.message);
                }
            },
            () => {},
            () => warning ("Could not acquire quicksettings DBus name")
        );
    }

    [DBus (visible = false)]
    public void set_popover_widget (PopoverWidget widget) {
        this.popover_widget = widget;
    }

    [DBus (visible = false)]
    public void set_capsule_widget (CapsuleWidget widget) {
        this.capsule_widget = widget;
    }

    public void reveal_status_icons () throws Error {
        if (capsule_widget != null) {
            capsule_widget.reveal_all_icons ();
        }
    }

    public void hide_status_icons () throws Error {
        if (capsule_widget != null) {
            capsule_widget.hide_all_icons ();
        }
    }

    public void open_page (string page_name) throws Error {
        if (popover_widget != null) {
            popover_widget.open_subpage (page_name);
        }
    }
}
