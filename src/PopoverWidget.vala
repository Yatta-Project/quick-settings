/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * PopoverWidget for Wingpanel Control Center (Pantheon Style)
 */

public class QuickSettings.PopoverWidget : Gtk.Box {
    public Wingpanel.IndicatorManager.ServerType server_type { get; construct; }

    public signal void volume_changed (double volume, bool is_muted);

    private Gtk.Stack content_stack;
    private Gtk.Box main_box;
    private WifiPageView wifi_page;
    private BluetoothPageView bt_page;

    private VolumeSlider volume_slider;
    private BrightnessSlider brightness_slider;

    private WifiToggle wifi_toggle;
    private BluetoothToggle bt_toggle;
    private DarkModeToggle darkmode_toggle;
    private NightLightToggle nightlight_toggle;
    private RotationToggle rotation_toggle;
    private PreventSleepToggle sleep_toggle;
    private PowerProfileToggle power_toggle;
    private ScreenKeyboardToggle keyboard_toggle;
    private BatteryWidget battery_widget;

    public PopoverWidget (Wingpanel.IndicatorManager.ServerType server_type) {
        Object (server_type: server_type, orientation: Gtk.Orientation.VERTICAL, spacing: 0);
    }

    class construct {
        set_css_name ("quicksettings");
    }

    construct {
        get_style_context ().add_class ("quicksettings-box");

        map.connect (() => {
            reset_stack ();
        });

        content_stack = new Gtk.Stack () {
            vhomogeneous = false,
            hhomogeneous = true,
            transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT,
            transition_duration = 200,
            interpolate_size = true
        };

        // Main Control Center Box
        main_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            margin = 6
        };

        // 1. Sliders Section (elementary style scalebox)
        var sliders_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
        sliders_box.get_style_context ().add_class ("scalebox");

        volume_slider = new VolumeSlider ();
        volume_slider.volume_changed.connect ((v, m) => {
            volume_changed (v, m);
        });
        brightness_slider = new BrightnessSlider ();

        sliders_box.add (volume_slider);
        sliders_box.add (brightness_slider);
        main_box.add (sliders_box);

        main_box.add (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

        // 2. Wide Connectivity Cards (Wi-Fi & Bluetooth)
        var wide_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            homogeneous = true,
            no_show_all = true
        };
        wide_box.get_style_context ().add_class ("wide-toggle-row");

        wifi_toggle = new WifiToggle ();
        bt_toggle = new BluetoothToggle ();

        wide_box.add (wifi_toggle);
        wide_box.add (bt_toggle);
        main_box.add (wide_box);

        var connectivity_sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
            no_show_all = true
        };
        main_box.add (connectivity_sep);

        GLib.SourceFunc sync_conn_layout = () => {
            bool has_w = wifi_toggle.hardware_available;
            bool has_b = bt_toggle.hardware_available;
            if (!has_w && !has_b) {
                wide_box.visible = false;
                connectivity_sep.visible = false;
            } else if (has_w && has_b) {
                wide_box.visible = true;
                connectivity_sep.visible = true;
                wide_box.homogeneous = true;
                wifi_toggle.halign = Gtk.Align.FILL;
                bt_toggle.halign = Gtk.Align.FILL;
                wifi_toggle.width_request = -1;
                bt_toggle.width_request = -1;
            } else {
                wide_box.visible = true;
                connectivity_sep.visible = true;
                wide_box.homogeneous = false;
                if (has_w) {
                    wifi_toggle.halign = Gtk.Align.CENTER;
                    wifi_toggle.width_request = 175;
                } else {
                    bt_toggle.halign = Gtk.Align.CENTER;
                    bt_toggle.width_request = 175;
                }
            }
            return false;
        };
        wifi_toggle.notify["hardware-available"].connect (() => { sync_conn_layout (); });
        bt_toggle.notify["hardware-available"].connect (() => { sync_conn_layout (); });
        sync_conn_layout ();

        // 3. Pantheon FlowBox Toggles (3 per row)
        var toggle_box = new Gtk.FlowBox () {
            column_spacing = 8,
            homogeneous = true,
            max_children_per_line = 3,
            row_spacing = 12,
            selection_mode = NONE
        };
        toggle_box.get_style_context ().add_class ("togglebox");

        darkmode_toggle = new DarkModeToggle ();
        nightlight_toggle = new NightLightToggle ();
        rotation_toggle = new RotationToggle ();
        sleep_toggle = new PreventSleepToggle ();
        power_toggle = new PowerProfileToggle ();
        keyboard_toggle = new ScreenKeyboardToggle ();

        toggle_box.add (darkmode_toggle);
        toggle_box.add (nightlight_toggle);
        toggle_box.add (rotation_toggle);
        toggle_box.add (sleep_toggle);
        toggle_box.add (power_toggle);
        toggle_box.add (keyboard_toggle);

        main_box.add (toggle_box);

        main_box.add (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

        // 4. Bottom Bar
        var bottom_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        bottom_box.get_style_context ().add_class ("footer-bar");

        battery_widget = new BatteryWidget () {
            halign = Gtk.Align.START,
            valign = Gtk.Align.CENTER
        };

        var settings_image = new Gtk.Image () {
            pixel_size = 16
        };
        var settings_button = new Gtk.Button () {
            child = settings_image,
            halign = Gtk.Align.END,
            valign = Gtk.Align.CENTER,
            hexpand = true,
            has_tooltip = false
        };
        settings_button.get_style_context ().add_class ("circular");
        settings_button.get_style_context ().add_class ("flat");
        settings_button.style_updated.connect (() => {
            ThemeIcons.set_icon (settings_image, { "preferences-system-symbolic" }, 16, settings_button.get_style_context ());
        });
        ThemeIcons.set_icon (settings_image, { "preferences-system-symbolic" }, 16, settings_button.get_style_context ());

        settings_button.clicked.connect (() => {
            ((Gtk.Popover?) get_ancestor (typeof (Gtk.Popover)))?.popdown ();
            try {
                AppInfo.launch_default_for_uri ("settings://", null);
            } catch (Error e) {
                warning ("Failed to open system settings: %s", e.message);
            }
        });

        bottom_box.add (battery_widget);
        bottom_box.add (settings_button);
        main_box.add (bottom_box);

        content_stack.add_named (main_box, "main");

        // Subpages
        wifi_page = new WifiPageView ();
        wifi_page.show_all ();
        wifi_page.back_clicked.connect (() => {
            content_stack.visible_child_name = "main";
        });
        content_stack.add_named (wifi_page, "wifi");

        bt_page = new BluetoothPageView ();
        bt_page.show_all ();
        bt_page.back_clicked.connect (() => {
            content_stack.visible_child_name = "main";
            volume_slider.refresh ();
        });
        content_stack.add_named (bt_page, "bluetooth");

        // Hook up detail signals from wide cards
        wifi_toggle.open_details.connect (() => {
            open_subpage ("wifi");
        });

        bt_toggle.open_details.connect (() => {
            open_subpage ("bluetooth");
        });

        add (content_stack);
        has_tooltip = false;
        disable_tooltips_recursive (this);
        show.connect (() => {
            disable_tooltips_recursive (this);
        });
    }

    private void disable_tooltips_recursive (Gtk.Widget w) {
        w.has_tooltip = false;
        w.tooltip_text = null;
        w.tooltip_markup = null;
        var container = w as Gtk.Container;
        if (container != null) {
            container.forall ((child) => {
                disable_tooltips_recursive (child);
            });
        }
    }

    public void open_subpage (string page_name) {
        if (page_name == "wifi") {
            wifi_page.reset ();
            wifi_page.refresh ();
            wifi_page.show_all ();
            content_stack.visible_child_name = "wifi";
        } else if (page_name == "wifi-hidden") {
            wifi_page.show_hidden_network ();
            wifi_page.show_all ();
            content_stack.visible_child_name = "wifi";
        } else if (page_name == "bluetooth") {
            bt_page.refresh ();
            bt_page.show_all ();
            content_stack.visible_child_name = "bluetooth";
        } else {
            content_stack.visible_child_name = "main";
        }
    }

    public void refresh_all () {
        volume_slider.refresh ();
        brightness_slider.refresh ();
        wifi_toggle.refresh ();
        bt_toggle.refresh ();
        power_toggle.refresh ();
        battery_widget.update_battery ();

        if (content_stack != null) {
            if (content_stack.visible_child_name == "wifi") {
                wifi_page.refresh ();
            } else if (content_stack.visible_child_name == "bluetooth") {
                bt_page.refresh ();
            }
        }
    }

    public void set_popover_open (bool open) {
        if (volume_slider != null) {
            volume_slider.popover_open = open;
        }
    }

    public void reset_stack () {
        if (wifi_page != null) {
            wifi_page.reset ();
        }
        if (content_stack != null) {
            content_stack.set_visible_child_full ("main", Gtk.StackTransitionType.NONE);
        }
    }
}
