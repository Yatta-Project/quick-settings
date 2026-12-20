/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 */

public class QuickSettings.SettingsToggle : Gtk.FlowBoxChild {
    public signal void toggled ();

    public bool active {
        get {
            return button.active;
        }
        set {
            if (button.active != value) {
                button.active = value;
                notify_property ("active");
            }
        }
    }

    public string icon_name { get; set; }
    public string label { get; construct; }
    public string settings_uri { get; set; default = "settings://"; }

    public Gtk.Widget button_child {
        set {
            button.remove (button.get_child ());
            button.child = value;
        }
    }

    protected Gtk.ToggleButton button;
    private Gtk.Image image;
    private string[]? icon_candidates = null;
    private Gtk.GestureMultiPress middle_click_gesture;
    private Gtk.GestureMultiPress right_click_gesture;

    public SettingsToggle (string label) {
        Object (
            label: label
        );
    }

    construct {
        image = new Gtk.Image () {
            pixel_size = 18
        };

        button = new Gtk.ToggleButton () {
            halign = CENTER,
            image = image
        };
        button.get_style_context ().add_class ("image-button");
        button.get_style_context ().add_class ("toggle");

        var label_widget = new Gtk.Label (label) {
            ellipsize = MIDDLE,
            justify = CENTER,
            lines = 2,
            max_width_chars = 13,
            mnemonic_widget = button
        };
        label_widget.get_style_context ().add_class (Granite.STYLE_CLASS_SMALL_LABEL);

        var box = new Gtk.Box (VERTICAL, 3);
        box.add (button);
        box.add (label_widget);

        can_focus = false;
        child = box;
        has_tooltip = false;
        button.has_tooltip = false;

        button.style_updated.connect (update_icon);
        notify["icon-name"].connect (() => {
            icon_candidates = null;
            update_icon ();
        });
        update_icon ();

        button.toggled.connect (() => {
            notify_property ("active");
            toggled ();
        });

        middle_click_gesture = new Gtk.GestureMultiPress (button) {
            button = Gdk.BUTTON_MIDDLE
        };
        middle_click_gesture.pressed.connect (open_settings);

        right_click_gesture = new Gtk.GestureMultiPress (button) {
            button = Gdk.BUTTON_SECONDARY
        };
        right_click_gesture.pressed.connect (open_settings);
    }

    protected void set_icon_names (string[] names) {
        icon_candidates = names;
        update_icon ();
    }

    private void update_icon () {
        if (image == null || button == null) {
            return;
        }
        if (icon_candidates != null && icon_candidates.length > 0) {
            ThemeIcons.set_icon (image, icon_candidates, 16, button.get_style_context ());
        } else if (icon_name != null && icon_name != "") {
            ThemeIcons.set_icon (image, { icon_name }, 16, button.get_style_context ());
        }
    }

    private void open_settings () {
        try {
            AppInfo.launch_default_for_uri (settings_uri, null);

            var popover = (Gtk.Popover?) get_ancestor (typeof (Gtk.Popover));
            if (popover != null) {
                popover.popdown ();
            }
        } catch (Error e) {
            critical ("Failed to open system settings: %s", e.message);
        }
    }
}
