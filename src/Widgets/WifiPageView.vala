/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * WifiPageView: Detailed subpage for available Wi-Fi networks in Quick Settings
 */

public class QuickSettings.WifiPageView : Gtk.Box {
    public signal void back_clicked ();

    private NMManagerInterface? nm_proxy = null;
    private Gtk.Switch toggle_switch;
    private Gtk.Stack content_stack;
    private Gtk.ListBox network_list;
    private Gtk.Box off_box;
    private Gtk.Box empty_box;
    private bool updating_switch = false;
    private Gtk.Entry hidden_ssid_entry;
    private Gtk.Entry hidden_pass_entry;
    private Gtk.ComboBoxText hidden_sec_combo;
    private Gtk.Label hidden_status_label;
    private Gtk.Button hidden_connect_btn;
    private Gtk.Button hidden_cancel_btn;
    private Gtk.Box connected_card;
    private Gtk.Box card_inner;
    private Gtk.ToggleButton connected_icon_btn;
    private Gtk.Image connected_icon_img;
    private Gtk.Label connected_ssid_lbl;
    private Gtk.Separator bottom_sep;
    private string connected_ssid = "";
    private string connected_sig_icon = "network-wireless-signal-excellent-symbolic";
    private double scroll_target_v = 0.0;
    private uint scroll_tick_id = 0;
    private bool scroll_animating = false;
    private int64 last_rescan_us = 0;

    private class NetworkRow : Gtk.ListBoxRow {
        public string ssid;
        public bool in_use;
        public bool is_known;

        public NetworkRow (string ssid, int signal, bool is_secured, bool in_use, bool is_known = false) {
            this.ssid = ssid;
            this.in_use = in_use;
            this.is_known = is_known;
            this.activatable = true;

            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                margin_start = 8,
                margin_end = 8,
                margin_top = 6,
                margin_bottom = 6
            };

            string signal_icon_name = "network-wireless-signal-excellent-symbolic";
            if (signal < 25) {
                signal_icon_name = "network-wireless-signal-weak-symbolic";
            } else if (signal < 55) {
                signal_icon_name = "network-wireless-signal-ok-symbolic";
            } else if (signal < 80) {
                signal_icon_name = "network-wireless-signal-good-symbolic";
            }

            var icon = new Gtk.Image () {
                pixel_size = 16,
                valign = Gtk.Align.CENTER
            };
            ThemeIcons.set_icon (icon, { signal_icon_name }, 16, icon.get_style_context ());
            icon.style_updated.connect (() => {
                ThemeIcons.set_icon (icon, { signal_icon_name }, 16, icon.get_style_context ());
            });
            box.add (icon);

            var lbl = new Gtk.Label (ssid) {
                halign = Gtk.Align.START,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                valign = Gtk.Align.CENTER
            };
            if (in_use) {
                lbl.use_markup = true;
                lbl.label = "<b>" + GLib.Markup.escape_text (ssid) + "</b>";
            } else if (!is_known) {
                lbl.get_style_context ().add_class ("card-sub");
            }
            box.add (lbl);

            if (is_secured) {
                var lock_icon = new Gtk.Image () {
                    pixel_size = 12,
                    valign = Gtk.Align.CENTER
                };
                lock_icon.get_style_context ().add_class ("dim-label");
                ThemeIcons.set_icon (lock_icon, { "network-wireless-encrypted-symbolic", "channel-secure-symbolic", "system-lock-screen-symbolic" }, 12, lock_icon.get_style_context ());
                lock_icon.style_updated.connect (() => {
                    ThemeIcons.set_icon (lock_icon, { "network-wireless-encrypted-symbolic", "channel-secure-symbolic", "system-lock-screen-symbolic" }, 12, lock_icon.get_style_context ());
                });
                box.add (lock_icon);
            }

            if (in_use) {
                var check_icon = new Gtk.Image () {
                    pixel_size = 14,
                    valign = Gtk.Align.CENTER
                };
                ThemeIcons.set_icon (check_icon, { "object-select-symbolic" }, 14, check_icon.get_style_context ());
                check_icon.style_updated.connect (() => {
                    ThemeIcons.set_icon (check_icon, { "object-select-symbolic" }, 14, check_icon.get_style_context ());
                });
                box.add (check_icon);
            }

            add (box);
        }
    }

    public WifiPageView () {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
    }

    construct {
        margin = 4;
        width_request = 320;

        // 1. Header Box
        var header_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            margin_start = 4,
            margin_end = 4,
            margin_top = 2,
            margin_bottom = 4
        };

        var back_img = new Gtk.Image () {
            pixel_size = 16
        };
        var back_btn = new Gtk.Button () {
            child = back_img,
            valign = Gtk.Align.CENTER,
            can_focus = false,
            has_tooltip = false
        };
        back_btn.get_style_context ().add_class ("flat");
        back_btn.get_style_context ().add_class ("circular");
        ThemeIcons.set_icon (back_img, { "go-previous-symbolic" }, 16, back_btn.get_style_context ());
        back_btn.style_updated.connect (() => {
            ThemeIcons.set_icon (back_img, { "go-previous-symbolic" }, 16, back_btn.get_style_context ());
        });
        back_btn.clicked.connect (() => {
            if (content_stack.visible_child_name == "hidden") {
                content_stack.visible_child_name = "list";
            } else {
                back_clicked ();
            }
        });

        var title_label = new Gtk.Label (_("Wi-Fi Networks")) {
            halign = Gtk.Align.START,
            hexpand = true,
            valign = Gtk.Align.CENTER
        };
        title_label.get_style_context ().add_class ("card-title");

        toggle_switch = new Gtk.Switch () {
            valign = Gtk.Align.CENTER
        };
        toggle_switch.get_style_context ().add_class ("accent-switch");

        header_box.add (back_btn);
        header_box.add (title_label);
        header_box.add (toggle_switch);
        add (header_box);

        add (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

        // Connected Network Card (below separator)
        connected_card = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            margin_start = 4,
            margin_end = 4,
            margin_top = 2,
            margin_bottom = 2,
            no_show_all = true,
            visible = false
        };
        connected_card.get_style_context ().add_class ("pantheon-card");

        card_inner = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10) {
            margin_start = 6,
            margin_end = 6,
            margin_top = 5,
            margin_bottom = 5,
            hexpand = true
        };

        connected_icon_img = new Gtk.Image () {
            pixel_size = 18
        };
        connected_icon_btn = new Gtk.ToggleButton () {
            child = connected_icon_img,
            active = true,
            valign = Gtk.Align.CENTER,
            width_request = 34,
            height_request = 34,
            can_focus = false,
            has_tooltip = false
        };
        connected_icon_btn.get_style_context ().add_class ("image-button");
        connected_icon_btn.get_style_context ().add_class ("toggle");
        connected_icon_btn.toggled.connect (() => {
            if (!connected_icon_btn.active) {
                connected_icon_btn.active = true;
            }
        });
        ThemeIcons.set_icon (connected_icon_img, { connected_sig_icon }, 18, connected_icon_btn.get_style_context ());
        connected_icon_btn.style_updated.connect (() => {
            ThemeIcons.set_icon (connected_icon_img, { connected_sig_icon }, 18, connected_icon_btn.get_style_context ());
        });

        var conn_text_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.START,
            hexpand = true
        };
        connected_ssid_lbl = new Gtk.Label ("") {
            halign = Gtk.Align.START,
            ellipsize = Pango.EllipsizeMode.END
        };
        connected_ssid_lbl.get_style_context ().add_class ("card-title");
        var conn_sub_lbl = new Gtk.Label (_("Connected")) {
            halign = Gtk.Align.START
        };
        conn_sub_lbl.get_style_context ().add_class ("card-sub");
        conn_text_box.add (connected_ssid_lbl);
        conn_text_box.add (conn_sub_lbl);

        var disconnect_img = new Gtk.Image () {
            pixel_size = 14
        };
        var disconnect_btn = new Gtk.Button () {
            child = disconnect_img,
            valign = Gtk.Align.CENTER,
            can_focus = false,
            has_tooltip = false
        };
        disconnect_btn.get_style_context ().add_class ("flat");
        disconnect_btn.get_style_context ().add_class ("circular");
        ThemeIcons.set_icon (disconnect_img, { "window-close-symbolic", "network-wireless-offline-symbolic" }, 14, disconnect_btn.get_style_context ());
        disconnect_btn.style_updated.connect (() => {
            ThemeIcons.set_icon (disconnect_img, { "window-close-symbolic", "network-wireless-offline-symbolic" }, 14, disconnect_btn.get_style_context ());
        });
        disconnect_btn.clicked.connect (() => {
            if (connected_ssid != "") {
                try {
                    string[] argv = { "nmcli", "con", "down", "id", connected_ssid };
                    Process.spawn_async (null, argv, null, SpawnFlags.SEARCH_PATH, null, null);
                } catch (Error e) {}
                Timeout.add (500, () => {
                    refresh ();
                    return false;
                });
            }
        });

        card_inner.add (connected_icon_btn);
        card_inner.add (conn_text_box);
        card_inner.add (disconnect_btn);
        card_inner.show_all ();
        connected_card.add (card_inner);
        add (connected_card);

        // 2. Content Stack (List vs Off vs Empty vs Hidden)
        content_stack = new Gtk.Stack () {
            vhomogeneous = false,
            interpolate_size = true,
            vexpand = true,
            transition_type = Gtk.StackTransitionType.CROSSFADE
        };

        // Page: Off
        off_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin = 24,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        var off_icon = new Gtk.Image () {
            pixel_size = 48
        };
        ThemeIcons.set_icon (off_icon, { "network-wireless-offline-symbolic" }, 48, off_icon.get_style_context ());
        off_icon.style_updated.connect (() => {
            ThemeIcons.set_icon (off_icon, { "network-wireless-offline-symbolic" }, 48, off_icon.get_style_context ());
        });
        var off_label = new Gtk.Label (_("Wi-Fi is Off"));
        off_label.get_style_context ().add_class ("card-sub");
        off_box.add (off_icon);
        off_box.add (off_label);
        content_stack.add_named (off_box, "off");

        // Page: Empty / Scanning
        empty_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin = 24,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        var spin = new Gtk.Spinner () { active = true };
        var empty_label = new Gtk.Label (_("Searching for networks…"));
        empty_label.get_style_context ().add_class ("card-sub");
        empty_box.add (spin);
        empty_box.add (empty_label);
        content_stack.add_named (empty_box, "empty");

        // Page: Hidden Network
        var hidden_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_start = 12,
            margin_end = 12,
            margin_top = 8,
            margin_bottom = 8
        };

        var hidden_title = new Gtk.Label (_("Connect to Hidden Network")) {
            halign = Gtk.Align.START
        };
        hidden_title.get_style_context ().add_class ("card-title");
        hidden_box.add (hidden_title);

        hidden_ssid_entry = new Gtk.Entry () {
            placeholder_text = _("Network Name (SSID)"),
            hexpand = true
        };
        hidden_box.add (hidden_ssid_entry);

        hidden_sec_combo = new Gtk.ComboBoxText ();
        hidden_sec_combo.append ("wpa", _("WPA / WPA2 / WPA3 Personal"));
        hidden_sec_combo.append ("open", _("None (Open)"));
        hidden_sec_combo.active_id = "wpa";
        hidden_box.add (hidden_sec_combo);

        hidden_pass_entry = new Gtk.Entry () {
            placeholder_text = _("Password"),
            visibility = false,
            input_purpose = Gtk.InputPurpose.PASSWORD,
            hexpand = true
        };
        hidden_pass_entry.set_icon_from_icon_name (Gtk.EntryIconPosition.SECONDARY, "dialog-password-symbolic");
        hidden_pass_entry.set_icon_activatable (Gtk.EntryIconPosition.SECONDARY, true);
        hidden_pass_entry.icon_press.connect ((pos, event) => {
            hidden_pass_entry.visibility = !hidden_pass_entry.visibility;
        });
        hidden_box.add (hidden_pass_entry);

        hidden_sec_combo.changed.connect (() => {
            bool is_open = (hidden_sec_combo.active_id == "open");
            hidden_pass_entry.sensitive = !is_open;
            if (is_open) {
                hidden_pass_entry.text = "";
            }
        });

        hidden_status_label = new Gtk.Label ("") {
            halign = Gtk.Align.CENTER,
            wrap = true,
            max_width_chars = 30
        };
        hidden_status_label.get_style_context ().add_class ("card-sub");
        hidden_box.add (hidden_status_label);

        var actions_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            hexpand = true,
            margin_top = 4
        };

        hidden_cancel_btn = new Gtk.Button.with_label (_("Cancel"));
        hidden_cancel_btn.get_style_context ().add_class ("flat");
        hidden_cancel_btn.clicked.connect (() => {
            hidden_status_label.label = "";
            content_stack.visible_child_name = "list";
        });

        hidden_connect_btn = new Gtk.Button.with_label (_("Connect"));
        hidden_connect_btn.get_style_context ().add_class ("suggested-action");

        hidden_connect_btn.clicked.connect (do_connect_hidden);
        hidden_ssid_entry.activate.connect (do_connect_hidden);
        hidden_pass_entry.activate.connect (do_connect_hidden);

        actions_box.pack_start (hidden_cancel_btn, false, false, 0);
        actions_box.pack_end (hidden_connect_btn, false, false, 0);
        hidden_box.add (actions_box);

        content_stack.add_named (hidden_box, "hidden");

        // Page: List
        network_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            margin_start = 10,
            margin_end = 10
        };
        network_list.add_events (Gdk.EventMask.SCROLL_MASK | Gdk.EventMask.SMOOTH_SCROLL_MASK);
        network_list.get_style_context ().add_class ("menu");
        network_list.set_header_func ((row, before) => {
            var current = row as NetworkRow;
            var prev = before as NetworkRow;
            if (current != null && prev != null && prev.is_known && !current.is_known) {
                var sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                    margin_top = 4,
                    margin_bottom = 4,
                    margin_start = 8,
                    margin_end = 8
                };
                sep.show ();
                row.set_header (sep);
            } else {
                row.set_header (null);
            }
        });

        network_list.row_activated.connect ((row) => {
            var net_row = row as NetworkRow;
            if (net_row != null && !net_row.in_use) {
                try {
                    GLib.Process.spawn_command_line_async ("nmcli dev wifi connect \"" + net_row.ssid + "\"");
                } catch (Error e) {}
                Timeout.add (800, () => {
                    refresh ();
                    return false;
                });
            }
        });

        var scroll = new Gtk.ScrolledWindow (null, null) {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
            kinetic_scrolling = false,
            max_content_height = 180,
            propagate_natural_height = true,
            min_content_height = 110,
            margin_start = 6,
            margin_end = 6
        };
        scroll.add_events (Gdk.EventMask.SCROLL_MASK | Gdk.EventMask.SMOOTH_SCROLL_MASK);
        var vadj = scroll.vadjustment;
        vadj.value_changed.connect (() => {
            if (!scroll_animating) {
                scroll_target_v = vadj.value;
            }
        });
        scroll.scroll_event.connect ((e) => {
            return handle_scroll_event (e, scroll, vadj);
        });
        network_list.scroll_event.connect ((e) => {
            return handle_scroll_event (e, scroll, vadj);
        });
        scroll.add (network_list);
        content_stack.add_named (scroll, "list");

        add (content_stack);

        bottom_sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);

        // 3. Footer Box
        var footer_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
            valign = Gtk.Align.END,
            margin_start = 6,
            margin_end = 6,
            margin_top = 4,
            margin_bottom = 4
        };

        var hidden_network_btn = new Gtk.Button () {
            hexpand = true
        };
        hidden_network_btn.get_style_context ().add_class ("flat");
        hidden_network_btn.get_style_context ().add_class ("footer-action");
        var hidden_row_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        var hidden_row_icon = new Gtk.Image () {
            pixel_size = 16,
            valign = Gtk.Align.CENTER
        };
        ThemeIcons.set_icon (hidden_row_icon, { "list-add-symbolic", "network-wireless-symbolic" }, 13, hidden_row_icon.get_style_context ());
        hidden_row_icon.style_updated.connect (() => {
            ThemeIcons.set_icon (hidden_row_icon, { "list-add-symbolic", "network-wireless-symbolic" }, 13, hidden_row_icon.get_style_context ());
        });
        var hidden_row_lbl = new Gtk.Label (_("Connect to Hidden Network…")) {
            halign = Gtk.Align.START,
            hexpand = true,
            valign = Gtk.Align.CENTER
        };
        hidden_row_box.add (hidden_row_icon);
        hidden_row_box.add (hidden_row_lbl);
        hidden_network_btn.add (hidden_row_box);
        hidden_network_btn.clicked.connect (() => {
            content_stack.visible_child_name = "hidden";
        });

        var settings_btn = new Gtk.Button () {
            hexpand = true
        };
        settings_btn.get_style_context ().add_class ("flat");
        settings_btn.get_style_context ().add_class ("footer-action");
        var wifi_settings_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        var wifi_settings_icon = new Gtk.Image () {
            pixel_size = 16,
            valign = Gtk.Align.CENTER
        };
        ThemeIcons.set_icon (wifi_settings_icon, { "preferences-system-symbolic", "emblem-system-symbolic" }, 13, wifi_settings_icon.get_style_context ());
        wifi_settings_icon.style_updated.connect (() => {
            ThemeIcons.set_icon (wifi_settings_icon, { "preferences-system-symbolic", "emblem-system-symbolic" }, 13, wifi_settings_icon.get_style_context ());
        });
        var wifi_settings_lbl = new Gtk.Label (_("Network Settings…")) {
            halign = Gtk.Align.START,
            hexpand = true,
            valign = Gtk.Align.CENTER
        };
        wifi_settings_box.add (wifi_settings_icon);
        wifi_settings_box.add (wifi_settings_lbl);
        settings_btn.add (wifi_settings_box);
        settings_btn.clicked.connect (() => {
            ((Gtk.Popover?) get_ancestor (typeof (Gtk.Popover)))?.popdown ();
            try {
                AppInfo.launch_default_for_uri ("settings://network", null);
            } catch (Error e) {
                try {
                    Process.spawn_command_line_async ("io.elementary.settings network");
                } catch (Error err) {}
            }
        });

        footer_box.add (hidden_network_btn);
        footer_box.add (settings_btn);
        pack_end (footer_box, false, false, 0);
        pack_end (bottom_sep, false, false, 0);

        // NetworkManager proxy setup
        try {
            nm_proxy = Bus.get_proxy_sync (
                BusType.SYSTEM,
                "org.freedesktop.NetworkManager",
                "/org/freedesktop/NetworkManager"
            );

            var con = Bus.get_sync (BusType.SYSTEM);
            con.signal_subscribe (
                "org.freedesktop.NetworkManager",
                null,
                null,
                null,
                null,
                DBusSignalFlags.NONE,
                () => { refresh (); }
            );
        } catch (Error e) {
            warning ("WifiPageView: %s", e.message);
        }

        toggle_switch.notify["active"].connect (() => {
            if (updating_switch || nm_proxy == null) {
                return;
            }
            try {
                nm_proxy.wireless_enabled = toggle_switch.active;
                Timeout.add (200, () => {
                    refresh ();
                    return false;
                });
            } catch (Error e) {
                warning ("Failed to set wireless_enabled: %s", e.message);
            }
        });
    }

    private bool handle_scroll_event (Gdk.EventScroll e, Gtk.ScrolledWindow scroll, Gtk.Adjustment vadj) {
        double max_v = vadj.upper - vadj.page_size;
        if (max_v < vadj.lower) {
            max_v = vadj.lower;
        }
        if (max_v <= vadj.lower) {
            return false;
        }
        double delta = 0.0;
        if (e.direction == Gdk.ScrollDirection.UP) {
            delta = -42.0;
        } else if (e.direction == Gdk.ScrollDirection.DOWN) {
            delta = 42.0;
        } else if (e.direction == Gdk.ScrollDirection.SMOOTH) {
            double dx = 0.0;
            double dy = 0.0;
            if (e.get_scroll_deltas (out dx, out dy)) {
                delta = dy * 36.0;
            }
        }
        if (delta == 0.0) {
            return false;
        }
        if (scroll_tick_id == 0) {
            scroll_target_v = vadj.value;
        }
        scroll_target_v = (scroll_target_v + delta).clamp (vadj.lower, max_v);
        if (scroll_tick_id == 0) {
            scroll_tick_id = scroll.add_tick_callback ((widget, clock) => {
                double cur = vadj.value;
                double diff = scroll_target_v - cur;
                double abs_diff = diff < 0.0 ? -diff : diff;
                if (abs_diff < 1.0) {
                    scroll_animating = true;
                    vadj.value = scroll_target_v;
                    scroll_animating = false;
                    scroll_tick_id = 0;
                    return Source.REMOVE;
                }
                scroll_animating = true;
                vadj.value = cur + diff * 0.38;
                scroll_animating = false;
                return Source.CONTINUE;
            });
        }
        return true;
    }

    public void reset () {
        if (content_stack != null) {
            content_stack.set_visible_child_full ("list", Gtk.StackTransitionType.NONE);
        }
        int64 now = GLib.get_monotonic_time ();
        if (now - last_rescan_us > 15000000) {
            last_rescan_us = now;
            try {
                Process.spawn_command_line_async ("nmcli dev wifi rescan");
            } catch (Error e) {}
        }
    }

    public void show_hidden_network () {
        if (content_stack != null) {
            content_stack.visible_child_name = "hidden";
        }
    }

    public void refresh () {
        if (nm_proxy == null) {
            return;
        }

        try {
            bool enabled = nm_proxy.wireless_enabled;
            updating_switch = true;
            toggle_switch.active = enabled;
            updating_switch = false;

            if (!enabled) {
                connected_ssid = "";
                connected_card.visible = false;
                content_stack.visible = false;
                bottom_sep.visible = false;
                return;
            }
            content_stack.visible = true;
            bottom_sep.visible = true;
        } catch (Error e) {
            return;
        }

        if (content_stack.visible_child_name == "hidden") {
            return;
        }

        load_networks_async ();
    }

    private void load_networks_async () {
        new Thread<void*> ("load-networks", () => {
            try {
                string output;
                Process.spawn_command_line_sync (
                    "nmcli -t -f IN-USE,BSSID,SSID,SIGNAL,SECURITY dev wifi list --rescan no",
                    out output
                );
                string known_output = "";
                try {
                    Process.spawn_command_line_sync (
                        "nmcli -t -f NAME,TYPE connection show",
                        out known_output
                    );
                } catch (Error e) {}
                Idle.add (() => {
                    populate_networks (output, known_output);
                    return Source.REMOVE;
                });
            } catch (Error e) {
                warning ("WifiPageView: %s", e.message);
            }
            return null;
        });
    }

    private void populate_networks (string output, string known_output) {
        foreach (var child in network_list.get_children ()) {
            network_list.remove (child);
        }

        var known_ssids = new GLib.GenericSet<string> (GLib.str_hash, GLib.str_equal);
        foreach (var kline in known_output.split ("\n")) {
            var kraw = kline.strip ();
            if (kraw == "") continue;
            string kcleaned = kraw.replace ("\\:", "%%COLON%%");
            var kparts = kcleaned.split (":");
            if (kparts.length >= 2 && kparts[1].strip () == "802-11-wireless") {
                string kname = kparts[0].replace ("%%COLON%%", ":").strip ();
                if (kname != "") {
                    known_ssids.add (kname);
                }
            }
        }

        var lines = output.split ("\n");
        var seen_ssids = new GLib.GenericSet<string> (GLib.str_hash, GLib.str_equal);
        var known_rows = new GLib.List<NetworkRow> ();
        var other_rows = new GLib.List<NetworkRow> ();
        string active_ssid = "";
        string active_sig_icon = "network-wireless-signal-excellent-symbolic";

        foreach (var line in lines) {
            var raw = line.strip ();
            if (raw == "") continue;

            string cleaned = raw.replace ("\\:", "%%COLON%%");
            var parts = cleaned.split (":");
            if (parts.length < 5) continue;

            bool in_use = (parts[0].strip () == "*");
            string ssid = parts[2].replace ("%%COLON%%", ":").strip ();
            if (ssid == "" || seen_ssids.contains (ssid)) {
                continue;
            }
            seen_ssids.add (ssid);

            int signal = int.parse (parts[3].strip ());
            string security = parts[4].replace ("%%COLON%%", ":").strip ();
            bool is_secured = (security != "" && security != "--");

            if (in_use) {
                active_ssid = ssid;
                if (signal < 25) {
                    active_sig_icon = "network-wireless-signal-weak-symbolic";
                } else if (signal < 55) {
                    active_sig_icon = "network-wireless-signal-ok-symbolic";
                } else if (signal < 80) {
                    active_sig_icon = "network-wireless-signal-good-symbolic";
                } else {
                    active_sig_icon = "network-wireless-signal-excellent-symbolic";
                }
            } else if (known_ssids.contains (ssid)) {
                known_rows.append (new NetworkRow (ssid, signal, is_secured, false, true));
            } else {
                other_rows.append (new NetworkRow (ssid, signal, is_secured, false, false));
            }
        }

        if (active_ssid != "") {
            connected_ssid = active_ssid;
            connected_sig_icon = active_sig_icon;
            connected_ssid_lbl.label = active_ssid;
            ThemeIcons.set_icon (connected_icon_img, { connected_sig_icon }, 18, connected_icon_btn.get_style_context ());
            card_inner.show_all ();
            connected_card.visible = true;
        } else {
            connected_ssid = "";
            connected_card.visible = false;
        }

        int count = 0;
        foreach (var r in known_rows) {
            network_list.add (r);
            count++;
        }
        foreach (var r in other_rows) {
            network_list.add (r);
            count++;
        }

        network_list.show_all ();
        if (content_stack.visible_child_name != "hidden") {
            if (count > 0) {
                content_stack.visible_child_name = "list";
            } else {
                content_stack.visible_child_name = "empty";
            }
        }
    }

    private void do_connect_hidden () {
        string ssid = hidden_ssid_entry.text.strip ();
        if (ssid == "") {
            hidden_status_label.label = _("Enter a network name");
            return;
        }

        string pass = hidden_pass_entry.text;
        if (hidden_sec_combo.active_id == "wpa" && pass.length < 8) {
            hidden_status_label.label = _("Password must be at least 8 characters");
            return;
        }

        hidden_connect_btn.sensitive = false;
        hidden_cancel_btn.sensitive = false;
        hidden_ssid_entry.sensitive = false;
        hidden_pass_entry.sensitive = false;
        hidden_status_label.label = _("Connecting…");

        new Thread<void*> ("connect-hidden", () => {
            string[] argv;
            if (hidden_sec_combo.active_id == "open") {
                argv = {"nmcli", "dev", "wifi", "connect", ssid, "hidden", "yes"};
            } else {
                argv = {"nmcli", "dev", "wifi", "connect", ssid, "password", pass, "hidden", "yes"};
            }

            int exit_status = 0;
            string err_out = "";
            try {
                Process.spawn_sync (null, argv, null, SpawnFlags.SEARCH_PATH, null, null, out err_out, out exit_status);
            } catch (Error e) {
                exit_status = 1;
                err_out = e.message;
            }

            Idle.add (() => {
                hidden_connect_btn.sensitive = true;
                hidden_cancel_btn.sensitive = true;
                hidden_ssid_entry.sensitive = true;
                hidden_pass_entry.sensitive = true;

                if (exit_status == 0) {
                    hidden_status_label.label = _("Connected!");
                    Timeout.add (800, () => {
                        hidden_ssid_entry.text = "";
                        hidden_pass_entry.text = "";
                        hidden_status_label.label = "";
                        content_stack.visible_child_name = "list";
                        refresh ();
                        return false;
                    });
                } else {
                    string msg = err_out.strip ();
                    if (msg == "") {
                        msg = _("Connection failed");
                    }
                    hidden_status_label.label = msg;
                }
                return Source.REMOVE;
            });
            return null;
        });
    }
}
