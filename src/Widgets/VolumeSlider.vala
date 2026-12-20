/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Volume slider widget using direct non-blocking wpctl spawn
 */

public class QuickSettings.AudioSinkInfo : Object {
    public int id;
    public string name;
    public string[] icon_candidates;
    public bool is_default;
    public bool is_internal;

    public AudioSinkInfo (int id, string name, string[] icon_candidates, bool is_default, bool is_internal = false) {
        this.id = id;
        this.name = name;
        this.icon_candidates = icon_candidates;
        this.is_default = is_default;
        this.is_internal = is_internal;
    }
}

public class QuickSettings.VolumeSlider : Gtk.Box {
    public signal void volume_changed (double volume, bool is_muted);

    private Gtk.Button mute_button;
    private Gtk.Image mute_image;
    private SmoothSlider slider;
    private Gtk.Label percent_label;
    private Gtk.Separator sink_separator;
    private Gtk.Box sink_box;
    private int current_default_sink_id = -1;
    private int selected_external_index = 0;
    private bool updating_internally = false;
    private bool is_user_interacting = false;
    private uint throttle_timer_id = 0;
    private double target_vol = -1.0;
    private double last_sent_vol = -1.0;
    private bool is_muted_state = false;
    private string last_mute_icon_name = "";
    private bool _popover_open = false;
    private bool is_destroyed = false;
    private uint refresh_generation = 0;
    private uint scheduled_refresh_id = 0;
    private uint followup_refresh_id = 0;
    private uint pw_mon_restart_id = 0;
    private Subprocess? pw_mon_proc = null;
    private Cancellable? pw_mon_cancellable = null;
    private DataInputStream? pw_mon_stream = null;
    private GenericSet<string> known_audio_ids = new GenericSet<string> (GLib.str_hash, GLib.str_equal);
    private string pw_current_obj_id = "";
    private bool pw_in_removed_block = false;
    private int64 pw_ready_after_us = 0;
    private DBusConnection? system_bus = null;
    private uint bluez_sub_props_id = 0;
    private uint bluez_sub_added_id = 0;
    private uint bluez_sub_removed_id = 0;

    public bool popover_open {
        get { return _popover_open; }
        set {
            _popover_open = value;
            if (!value) {
                cancel_scheduled_refreshes ();
            }
        }
    }

    public VolumeSlider () {
        Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 8);
    }

    construct {
        get_style_context ().add_class ("quicksettings-slider-box");
        valign = Gtk.Align.CENTER;

        mute_image = new Gtk.Image () {
            valign = Gtk.Align.CENTER
        };

        mute_button = new Gtk.Button () {
            child = mute_image,
            valign = Gtk.Align.CENTER,
            width_request = 28,
            can_focus = false,
            has_tooltip = false
        };
        mute_button.get_style_context ().add_class ("flat");
        mute_button.get_style_context ().add_class ("circular");
        ThemeIcons.set_icon (mute_image, { "audio-volume-high-symbolic" }, 16, mute_button.get_style_context ());
        mute_button.style_updated.connect (() => {
            if (last_mute_icon_name != "") {
                ThemeIcons.set_icon (mute_image, { last_mute_icon_name }, 16, mute_button.get_style_context ());
            }
        });

        slider = new SmoothSlider (0.0, 100.0, 1.0) {
            hexpand = true,
            valign = Gtk.Align.CENTER
        };

        percent_label = new Gtk.Label ("100%") {
            valign = Gtk.Align.CENTER,
            width_chars = 4,
            xalign = 1.0f
        };
        percent_label.get_style_context ().add_class ("dim-label");

        sink_separator = new Gtk.Separator (Gtk.Orientation.VERTICAL) {
            valign = Gtk.Align.CENTER,
            height_request = 18,
            margin_start = 4,
            margin_end = 4,
            no_show_all = true
        };

        sink_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            valign = Gtk.Align.CENTER,
            no_show_all = true
        };
        sink_box.get_style_context ().add_class ("linked");
        sink_box.get_style_context ().add_class ("sink-pill");

        add (mute_button);
        add (slider);
        add (percent_label);
        add (sink_separator);
        add (sink_box);

        mute_button.clicked.connect (() => {
            try {
                string[] argv = {"wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"};
                Process.spawn_async (null, argv, null, SpawnFlags.SEARCH_PATH, null, null);
                Timeout.add (50, () => {
                    refresh ();
                    return false;
                });
            } catch (Error e) {
                warning ("Failed to toggle mute: %s", e.message);
            }
        });

        slider.slider_drag_begin.connect (() => {
            is_user_interacting = true;
        });

        slider.slider_drag_end.connect (() => {
            is_user_interacting = false;
            if (target_vol >= 0.0) {
                send_volume_async (target_vol);
            }
        });

        slider.value_changed.connect ((val) => {
            if (updating_internally) {
                return;
            }

            int percent = (int) Math.round (val).clamp (0.0, 100.0);
            percent_label.label = "%d%%".printf (percent);
            update_mute_icon (percent, is_muted_state);

            target_vol = (val / 100.0).clamp (0.0, 1.0);
            volume_changed (target_vol, is_muted_state);

            if (throttle_timer_id == 0) {
                throttle_timer_id = Timeout.add (50, () => {
                    throttle_timer_id = 0;
                    if (target_vol >= 0.0 && Math.fabs (target_vol - last_sent_vol) >= 0.01) {
                        send_volume_async (target_vol);
                    }
                    return false;
                });
            }
        });

        refresh ();
        start_pw_monitor ();
        start_bluez_monitor ();

        destroy.connect (() => {
            is_destroyed = true;
            cancel_scheduled_refreshes ();
            stop_pw_monitor ();
            stop_bluez_monitor ();
        });
    }

    private void cancel_scheduled_refreshes () {
        if (scheduled_refresh_id != 0) {
            Source.remove (scheduled_refresh_id);
            scheduled_refresh_id = 0;
        }
        if (followup_refresh_id != 0) {
            Source.remove (followup_refresh_id);
            followup_refresh_id = 0;
        }
    }

    private void schedule_refresh (uint delay_ms, uint followup_delay_ms = 0) {
        if (is_destroyed || !_popover_open) {
            return;
        }
        if (scheduled_refresh_id != 0) {
            Source.remove (scheduled_refresh_id);
            scheduled_refresh_id = 0;
        }
        scheduled_refresh_id = Timeout.add (delay_ms, () => {
            scheduled_refresh_id = 0;
            if (!is_destroyed && _popover_open) {
                refresh ();
            }
            return Source.REMOVE;
        });

        if (followup_delay_ms > 0) {
            if (followup_refresh_id != 0) {
                Source.remove (followup_refresh_id);
                followup_refresh_id = 0;
            }
            followup_refresh_id = Timeout.add (followup_delay_ms, () => {
                followup_refresh_id = 0;
                if (!is_destroyed && _popover_open) {
                    refresh ();
                }
                return Source.REMOVE;
            });
        }
    }

    private void start_pw_monitor () {
        if (is_destroyed || pw_mon_proc != null) {
            return;
        }
        try {
            pw_mon_cancellable = new Cancellable ();
            pw_current_obj_id = "";
            pw_in_removed_block = false;
            pw_ready_after_us = GLib.get_monotonic_time () + 500000;
            known_audio_ids.remove_all ();

            pw_mon_proc = new Subprocess.newv (
                { "stdbuf", "-oL", "pw-mon", "-N", "-a" },
                SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE
            );
            var stdout_pipe = pw_mon_proc.get_stdout_pipe ();
            if (stdout_pipe == null) {
                stop_pw_monitor ();
                return;
            }
            pw_mon_stream = new DataInputStream (stdout_pipe);
            read_pw_mon_line.begin ();
        } catch (Error e) {
            warning ("VolumeSlider: Failed to start pw-mon: %s", e.message);
            stop_pw_monitor ();
        }
    }

    private async void read_pw_mon_line () {
        while (!is_destroyed && pw_mon_stream != null && pw_mon_cancellable != null && !pw_mon_cancellable.is_cancelled ()) {
            try {
                string? line = yield pw_mon_stream.read_line_utf8_async (Priority.DEFAULT, pw_mon_cancellable);
                if (line == null) {
                    break;
                }
                handle_pw_mon_line (line);
            } catch (IOError.CANCELLED e) {
                return;
            } catch (Error e) {
                break;
            }
        }

        if (!is_destroyed) {
            stop_pw_monitor ();
            if (pw_mon_restart_id == 0) {
                pw_mon_restart_id = Timeout.add (2000, () => {
                    pw_mon_restart_id = 0;
                    if (!is_destroyed) {
                        start_pw_monitor ();
                    }
                    return Source.REMOVE;
                });
            }
        }
    }

    private void handle_pw_mon_line (string line) {
        string trimmed = line.strip ();
        if (trimmed == "") {
            return;
        }

        bool is_ready = GLib.get_monotonic_time () >= pw_ready_after_us;

        if (trimmed == "added:" || trimmed == "changed:") {
            pw_in_removed_block = false;
            pw_current_obj_id = "";
            return;
        }
        if (trimmed == "removed:") {
            pw_in_removed_block = true;
            pw_current_obj_id = "";
            return;
        }

        if (trimmed.has_prefix ("id:")) {
            string id_str = trimmed.substring (3).strip ();
            int space_idx = id_str.index_of (" ");
            if (space_idx > 0) {
                id_str = id_str.substring (0, space_idx);
            }
            pw_current_obj_id = id_str;
            if (pw_in_removed_block) {
                pw_in_removed_block = false;
                if (known_audio_ids.contains (id_str)) {
                    known_audio_ids.remove (id_str);
                    if (is_ready) {
                        schedule_refresh (180, 750);
                    }
                }
            }
            return;
        }

        if (pw_in_removed_block) {
            return;
        }

        bool is_audio_obj =
            trimmed.contains ("media.class = \"Audio/Sink\"") ||
            trimmed.contains ("media.class = \"Audio/Device\"") ||
            trimmed.contains ("api.bluez5.") ||
            trimmed.contains ("bluez_output.") ||
            trimmed.contains ("bluez_card.");

        if (is_audio_obj) {
            if (pw_current_obj_id != "") {
                known_audio_ids.add (pw_current_obj_id);
            }
            if (is_ready) {
                schedule_refresh (180, 900);
            }
            return;
        }

        if (is_ready && trimmed.contains ("default.audio.sink")) {
            schedule_refresh (150);
        }
    }

    private void stop_pw_monitor () {
        if (pw_mon_restart_id != 0) {
            Source.remove (pw_mon_restart_id);
            pw_mon_restart_id = 0;
        }
        if (pw_mon_cancellable != null) {
            pw_mon_cancellable.cancel ();
            pw_mon_cancellable = null;
        }
        if (pw_mon_stream != null) {
            try {
                pw_mon_stream.close (null);
            } catch (Error e) {}
            pw_mon_stream = null;
        }
        if (pw_mon_proc != null) {
            pw_mon_proc.force_exit ();
            pw_mon_proc = null;
        }
    }

    private void start_bluez_monitor () {
        try {
            system_bus = Bus.get_sync (BusType.SYSTEM);
            bluez_sub_props_id = system_bus.signal_subscribe (
                "org.bluez",
                "org.freedesktop.DBus.Properties",
                "PropertiesChanged",
                null,
                "org.bluez.Device1",
                DBusSignalFlags.NONE,
                (conn, sender, path, iface, sig, parms) => {
                    if (parms != null && parms.n_children () >= 2) {
                        var changed = parms.get_child_value (1);
                        if (changed.lookup_value ("Connected", VariantType.BOOLEAN) != null ||
                            changed.lookup_value ("ServicesResolved", VariantType.BOOLEAN) != null) {
                            schedule_refresh (300, 1500);
                        }
                    }
                }
            );
            bluez_sub_added_id = system_bus.signal_subscribe (
                "org.bluez",
                "org.freedesktop.DBus.ObjectManager",
                "InterfacesAdded",
                null,
                null,
                DBusSignalFlags.NONE,
                () => {
                    schedule_refresh (300, 1500);
                }
            );
            bluez_sub_removed_id = system_bus.signal_subscribe (
                "org.bluez",
                "org.freedesktop.DBus.ObjectManager",
                "InterfacesRemoved",
                null,
                null,
                DBusSignalFlags.NONE,
                () => {
                    schedule_refresh (300, 1200);
                }
            );
        } catch (Error e) {
            warning ("VolumeSlider: Failed to subscribe to BlueZ signals: %s", e.message);
        }
    }

    private void stop_bluez_monitor () {
        if (system_bus == null) {
            return;
        }
        if (bluez_sub_props_id != 0) {
            system_bus.signal_unsubscribe (bluez_sub_props_id);
            bluez_sub_props_id = 0;
        }
        if (bluez_sub_added_id != 0) {
            system_bus.signal_unsubscribe (bluez_sub_added_id);
            bluez_sub_added_id = 0;
        }
        if (bluez_sub_removed_id != 0) {
            system_bus.signal_unsubscribe (bluez_sub_removed_id);
            bluez_sub_removed_id = 0;
        }
        system_bus = null;
    }

    private void send_volume_async (double vol) {
        if (vol < 0.0) {
            return;
        }

        last_sent_vol = vol;
        try {
            int pct = (int) Math.round (vol * 100.0).clamp (0, 150);
            string vol_str = "%d%%".printf (pct);
            string[] argv = {"wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", vol_str};
            Process.spawn_async (null, argv, null, SpawnFlags.SEARCH_PATH, null, null);
        } catch (Error e) {
            warning ("Failed to spawn wpctl: %s", e.message);
        }
    }

    private void update_mute_icon (int percent, bool is_muted) {
        string name;
        if (is_muted || percent == 0) {
            name = "audio-volume-muted-symbolic";
        } else if (percent < 35) {
            name = "audio-volume-low-symbolic";
        } else if (percent < 70) {
            name = "audio-volume-medium-symbolic";
        } else {
            name = "audio-volume-high-symbolic";
        }
        if (name != last_mute_icon_name) {
            last_mute_icon_name = name;
            ThemeIcons.set_icon (mute_image, { name }, 16, mute_button.get_style_context ());
        }
    }

    public void refresh () {
        if (is_user_interacting || is_destroyed) {
            return;
        }

        uint gen = ++refresh_generation;
        new Thread<void*> ("volume-sinks-worker", () => {
            string vol_out = "";
            bool have_vol = false;
            try {
                int status = 0;
                Process.spawn_command_line_sync ("wpctl get-volume @DEFAULT_AUDIO_SINK@", out vol_out, null, out status);
                have_vol = (status == 0 && vol_out != null && vol_out.strip () != "");
            } catch (Error e) {
                have_vol = false;
            }

            bool muted = false;
            double vol = 0.0;
            if (have_vol) {
                muted = vol_out.contains ("[MUTED]");
                var parts = vol_out.strip ().split (" ");
                if (parts.length >= 2) {
                    vol = double.parse (parts[1]);
                }
            }

            GLib.List<AudioSinkInfo>? sinks = null;
            string status_out = "";
            try {
                Process.spawn_command_line_sync ("wpctl status", out status_out);
                if (status_out != null && status_out != "") {
                    sinks = parse_sinks (status_out);
                }
            } catch (Error e) {
                sinks = null;
            }

            Idle.add (() => {
                if (is_destroyed || gen != refresh_generation || is_user_interacting) {
                    return Source.REMOVE;
                }
                if (have_vol) {
                    is_muted_state = muted;
                    int percent = (int) Math.round (vol * 100.0).clamp (0.0, 100.0);
                    updating_internally = true;
                    slider.set_initial_value (percent);
                    percent_label.label = "%d%%".printf (percent);
                    updating_internally = false;
                    update_mute_icon (percent, is_muted_state);
                    volume_changed (vol, is_muted_state);
                }
                if (sinks != null) {
                    update_sinks_ui (sinks);
                }
                return Source.REMOVE;
            });
            return null;
        });
    }

    private GLib.List<AudioSinkInfo> parse_sinks (string status_out) {
        var list = new GLib.List<AudioSinkInfo> ();
        var lines = status_out.split ("\n");
        bool in_sinks = false;

        foreach (unowned string line in lines) {
            string trimmed = line.strip ();
            if (trimmed.contains ("Sinks:")) {
                in_sinks = true;
                continue;
            }

            if (in_sinks) {
                if (trimmed.has_prefix ("├─") || trimmed.has_prefix ("└─") ||
                    trimmed.contains ("Sources:") || trimmed.contains ("Video") ||
                    trimmed.contains ("Filters:") || trimmed.contains ("Streams:")) {
                    break;
                }

                int dot_idx = trimmed.index_of (".");
                if (dot_idx > 0) {
                    bool is_def = trimmed.contains ("*");
                    string before_dot = trimmed.slice (0, dot_idx);
                    int id_start = -1;
                    int id_end = -1;
                    for (int i = 0; i < before_dot.length; i++) {
                        if (before_dot[i].isdigit ()) {
                            if (id_start < 0) {
                                id_start = i;
                            }
                            id_end = i + 1;
                        } else if (id_start >= 0) {
                            break;
                        }
                    }
                    if (id_start >= 0) {
                        int sink_id = int.parse (before_dot.slice (id_start, id_end));
                        string after_dot = trimmed.slice (dot_idx + 1, trimmed.length).strip ();
                        int bracket_idx = after_dot.index_of ("[");
                        string sink_name = (bracket_idx > 0) ? after_dot.slice (0, bracket_idx).strip () : after_dot;

                        string[] icons = inspect_sink_icons (sink_id, sink_name);
                        string tooltip = format_sink_tooltip (sink_name);

                        bool is_internal = is_internal_sink_name (sink_name);
                        list.append (new AudioSinkInfo (sink_id, tooltip, icons, is_def, is_internal));
                    }
                }
            }
        }
        return list;
    }

    private bool is_internal_sink_name (string raw_name) {
        string lower = raw_name.down ();
        return lower.contains ("встроен") || lower.contains ("built-in") ||
               lower.contains ("analog") || lower.contains ("speaker") ||
               lower.contains ("динамик") || lower.contains ("alc274");
    }

    private static string extract_wpctl_prop (string inspect_out, string key) {
        foreach (unowned string line in inspect_out.split ("\n")) {
            string t = line.strip ();
            if (t.has_prefix ("*")) {
                t = t.substring (1).strip ();
            }
            if (t.has_prefix (key + " = ")) {
                string val = t.substring (key.length + 3).strip ();
                if (val.length >= 2 && val.has_prefix ("\"") && val.has_suffix ("\"")) {
                    val = val.substring (1, val.length - 2);
                }
                return val;
            }
        }
        return "";
    }

    private string[] inspect_sink_icons (int sink_id, string raw_name) {
        string[] cands = {};
        string dev_icon = "";
        string bluez_icon = "";
        string form_factor = "";

        try {
            string node_out;
            Process.spawn_command_line_sync ("wpctl inspect %d".printf (sink_id), out node_out);
            if (node_out != null) {
                dev_icon = extract_wpctl_prop (node_out, "device.icon-name");
                form_factor = extract_wpctl_prop (node_out, "device.form-factor");
                string dev_id = extract_wpctl_prop (node_out, "device.id");
                if (dev_id != "") {
                    string dev_out;
                    Process.spawn_command_line_sync ("wpctl inspect %s".printf (dev_id), out dev_out);
                    if (dev_out != null) {
                        if (dev_icon == "") dev_icon = extract_wpctl_prop (dev_out, "device.icon-name");
                        if (bluez_icon == "") bluez_icon = extract_wpctl_prop (dev_out, "api.bluez5.icon");
                        if (form_factor == "") form_factor = extract_wpctl_prop (dev_out, "device.form-factor");
                    }
                }
            }
        } catch (Error e) {}

        if (dev_icon != "") {
            if (!dev_icon.has_suffix ("-symbolic")) cands += (dev_icon + "-symbolic");
            cands += dev_icon;
        }
        if (bluez_icon != "" && bluez_icon != dev_icon) {
            if (!bluez_icon.has_suffix ("-symbolic")) cands += (bluez_icon + "-symbolic");
            cands += bluez_icon;
        }
        if (form_factor == "headset") {
            cands += "audio-headset-symbolic";
        } else if (form_factor == "headphone") {
            cands += "audio-headphones-symbolic";
        } else if (form_factor == "speaker") {
            cands += "audio-speakers-symbolic";
        } else if (form_factor == "hdmi") {
            cands += "video-display-symbolic";
        }
        cands += get_sink_icon (raw_name);
        return cands;
    }

    private string get_sink_icon (string raw_name) {
        string lower = raw_name.down ();
        if (lower.contains ("headphone") || lower.contains ("headset") ||
            lower.contains ("major") || lower.contains ("buds") ||
            lower.contains ("airpod") || lower.contains ("ear") ||
            lower.contains ("pill") || lower.contains ("moondrop") ||
            lower.contains ("гарнитур") || lower.contains ("наушник")) {
            return "audio-headset-symbolic";
        } else if (lower.contains ("hdmi") || lower.contains ("displayport") ||
                   lower.contains ("dp") || lower.contains ("tv") ||
                   lower.contains ("монитор") || lower.contains ("экран")) {
            return "video-display-symbolic";
        } else {
            return "audio-volume-high-symbolic";
        }
    }

    private string format_sink_tooltip (string raw_name) {
        string lower = raw_name.down ();
        if (lower.contains ("встроен") || lower.contains ("built-in") || lower.contains ("analog") || lower.contains ("speaker")) {
            return _("Built-in Audio: Speakers");
        } else if (lower.contains ("headphone") || lower.contains ("headset") || lower.contains ("наушник") || lower.contains ("гарнитур")) {
            return _("%s (Headset)").printf (raw_name);
        }
        return raw_name;
    }

    private void update_sinks_ui (GLib.List<AudioSinkInfo> sinks) {
        AudioSinkInfo? internal_sink = null;
        var external_sinks = new GLib.List<AudioSinkInfo> ();

        foreach (var s in sinks) {
            if (s.is_internal && internal_sink == null) {
                internal_sink = s;
            } else {
                external_sinks.append (s);
            }
        }

        if (internal_sink == null && sinks.length () > 0) {
            internal_sink = sinks.nth_data (0);
            external_sinks.remove (internal_sink);
        }

        // If no external devices exist, hide the pill and return
        if (external_sinks.length () == 0) {
            sink_separator.hide ();
            sink_box.hide ();
            foreach (unowned Gtk.Widget child in sink_box.get_children ()) {
                sink_box.remove (child);
            }
            return;
        }

        // Keep selected_external_index in bounds
        if (selected_external_index >= (int) external_sinks.length ()) {
            selected_external_index = 0;
        }

        // If an external sink is currently default in wpctl, point selected_external_index to it
        int idx = 0;
        foreach (var ext in external_sinks) {
            if (ext.is_default) {
                selected_external_index = idx;
                break;
            }
            idx++;
        }

        bool is_speaker_active = (internal_sink != null && internal_sink.is_default);
        int active_id = is_speaker_active ? internal_sink.id : external_sinks.nth_data (selected_external_index).id;
        current_default_sink_id = active_id;

        // Clear existing children
        foreach (unowned Gtk.Widget child in sink_box.get_children ()) {
            sink_box.remove (child);
        }

        // 1. LEFT BUTTON: Internal Speakers
        string[] spk_cands = internal_sink != null ? internal_sink.icon_candidates : new string[] { "audio-speakers-symbolic", "audio-volume-high-symbolic" };
        var speaker_btn = new Gtk.Button () {
            valign = Gtk.Align.CENTER,
            has_tooltip = false
        };
        speaker_btn.get_style_context ().add_class ("flat");
        speaker_btn.get_style_context ().add_class ("sink-btn");
        var speaker_img = new Gtk.Image ();
        speaker_btn.add (speaker_img);

        // 2. RIGHT BUTTON: Dynamic External Slot
        var current_ext = external_sinks.nth_data (selected_external_index);
        var ext_btn = new Gtk.Button () {
            valign = Gtk.Align.CENTER,
            has_tooltip = false
        };
        ext_btn.get_style_context ().add_class ("flat");
        ext_btn.get_style_context ().add_class ("sink-btn");
        var ext_img = new Gtk.Image ();
        ext_btn.add (ext_img);

        if (is_speaker_active) {
            speaker_btn.get_style_context ().add_class ("active");
        } else {
            ext_btn.get_style_context ().add_class ("active");
        }

        string[] active_ext_cands = current_ext.icon_candidates;
        ThemeIcons.set_icon (speaker_img, spk_cands, 14, speaker_btn.get_style_context ());
        ThemeIcons.set_icon (ext_img, active_ext_cands, 14, ext_btn.get_style_context ());
        speaker_btn.style_updated.connect (() => {
            ThemeIcons.set_icon (speaker_img, spk_cands, 14, speaker_btn.get_style_context ());
        });
        ext_btn.style_updated.connect (() => {
            ThemeIcons.set_icon (ext_img, active_ext_cands, 14, ext_btn.get_style_context ());
        });

        int internal_id = internal_sink != null ? internal_sink.id : -1;
        speaker_btn.clicked.connect (() => {
            if (internal_id >= 0 && current_default_sink_id != internal_id) {
                speaker_btn.get_style_context ().add_class ("active");
                ext_btn.get_style_context ().remove_class ("active");
                ThemeIcons.set_icon (speaker_img, spk_cands, 14, speaker_btn.get_style_context ());
                ThemeIcons.set_icon (ext_img, active_ext_cands, 14, ext_btn.get_style_context ());
                switch_to_sink (internal_id);
            }
        });

        ext_btn.clicked.connect (() => {
            if (is_speaker_active) {
                speaker_btn.get_style_context ().remove_class ("active");
                ext_btn.get_style_context ().add_class ("active");
                is_speaker_active = false;
                ThemeIcons.set_icon (speaker_img, spk_cands, 14, speaker_btn.get_style_context ());
                ThemeIcons.set_icon (ext_img, active_ext_cands, 14, ext_btn.get_style_context ());
                switch_to_sink (current_ext.id);
            } else {
                if (external_sinks.length () > 1) {
                    selected_external_index = (selected_external_index + 1) % (int) external_sinks.length ();
                    var next_ext = external_sinks.nth_data (selected_external_index);
                    active_ext_cands = next_ext.icon_candidates;
                    ThemeIcons.set_icon (ext_img, active_ext_cands, 14, ext_btn.get_style_context ());
                    switch_to_sink (next_ext.id);
                }
            }
        });

        sink_box.add (speaker_btn);
        sink_box.add (ext_btn);
        speaker_btn.show_all ();
        ext_btn.show_all ();

        sink_separator.show ();
        sink_box.show ();
    }

    private void switch_to_sink (int sink_id) {
        if (sink_id == current_default_sink_id) {
            return;
        }

        current_default_sink_id = sink_id;

        try {
            string[] argv = {"wpctl", "set-default", sink_id.to_string ()};
            Process.spawn_async (null, argv, null, SpawnFlags.SEARCH_PATH, null, null);
        } catch (Error e) {
            warning ("Failed to switch sink: %s", e.message);
        }

        Timeout.add (80, () => {
            refresh ();
            return false;
        });
        Timeout.add (300, () => {
            refresh ();
            return false;
        });
    }
}
