/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SmoothSlider: 3-layer slider with global line-based speed gradient
 * (slower towards maximum, faster towards minimum, 100% VSync-synced)
 */

public class QuickSettings.SmoothSlider : Gtk.DrawingArea {
    public double min_value { get; construct set; default = 0.0; }
    public double max_value { get; construct set; default = 100.0; }
    public double step { get; construct set; default = 1.0; }

    public signal void value_changed (double actual_val);
    public signal void target_changed (double target_val);
    public signal void slider_drag_begin ();
    public signal void slider_drag_end ();

    private double target_val = 100.0;
    private double actual_val = 100.0;
    private double current_velocity = 0.0;
    private bool is_dragging = false;
    private bool is_hovered = false;

    private uint tick_id = 0;
    private int64 last_frame_time = 0;

    public SmoothSlider (double min = 0.0, double max = 100.0, double step = 1.0) {
        Object (min_value: min, max_value: max, step: step);
    }

    construct {
        get_style_context ().add_class ("smooth-slider");
        has_tooltip = false;
        can_focus = true;
        height_request = 28;
        hexpand = true;
        valign = Gtk.Align.CENTER;

        add_events (
            Gdk.EventMask.BUTTON_PRESS_MASK |
            Gdk.EventMask.BUTTON_RELEASE_MASK |
            Gdk.EventMask.POINTER_MOTION_MASK |
            Gdk.EventMask.ENTER_NOTIFY_MASK |
            Gdk.EventMask.LEAVE_NOTIFY_MASK |
            Gdk.EventMask.SCROLL_MASK |
            Gdk.EventMask.KEY_PRESS_MASK
        );

        button_press_event.connect (on_button_press);
        button_release_event.connect (on_button_release);
        motion_notify_event.connect (on_motion_notify);
        enter_notify_event.connect (() => {
            is_hovered = true;
            queue_draw ();
            return false;
        });
        leave_notify_event.connect (() => {
            is_hovered = false;
            queue_draw ();
            return false;
        });
        scroll_event.connect (on_scroll);
        key_press_event.connect (on_key_press);

        destroy.connect (() => {
            stop_animation ();
        });
    }

    ~SmoothSlider () {
        stop_animation ();
    }

    private void start_animation () {
        double diff = target_val - actual_val;
        double abs_diff = diff < 0 ? -diff : diff;
        if (abs_diff < 0.1) {
            actual_val = target_val;
            current_velocity = 0.0;
            stop_animation ();
            value_changed (actual_val);
            queue_draw ();
            return;
        }

        if (tick_id == 0) {
            last_frame_time = 0;
            tick_id = add_tick_callback (on_tick);
        }
    }

    private void stop_animation () {
        if (tick_id != 0) {
            remove_tick_callback (tick_id);
            tick_id = 0;
        }
        current_velocity = 0.0;
        last_frame_time = 0;
    }

    private bool on_tick (Gtk.Widget widget, Gdk.FrameClock frame_clock) {
        int64 now = frame_clock.get_frame_time ();
        if (last_frame_time == 0) {
            last_frame_time = now;
            return Source.CONTINUE;
        }

        double dt = (now - last_frame_time) / 1000000.0;
        last_frame_time = now;
        dt = dt.clamp (0.001, 0.05);

        double diff = target_val - actual_val;
        double abs_diff = diff < 0 ? -diff : diff;

        if (abs_diff < 0.15) {
            actual_val = target_val;
            current_velocity = 0.0;
            tick_id = 0;
            value_changed (actual_val);
            queue_draw ();
            return Source.REMOVE;
        }

        double range = max_value - min_value;
        if (range <= 0) range = 1.0;

        // Position on the entire line [0.0 .. 1.0]
        double u = ((actual_val - min_value) / range).clamp (0.0, 1.0);
        double direction = diff > 0 ? 1.0 : -1.0;

        // Base speed factor relative to the ENTIRE line:
        // Towards maximum (direction > 0): crawls slower as u approaches 1.0
        // Towards minimum (direction < 0): rushes faster as u approaches 0.0
        double mult = is_dragging ? 3.5 : 2.2;
        double desired_speed;
        if (direction > 0) {
            // At u=0%: 85 units/sec. At u=100%: 17 units/sec (5x slower at max!)
            desired_speed = mult * (85.0 - 68.0 * u);
        } else {
            // At u=100%: 90 units/sec. At u=0%: 220 units/sec (fast snap to quiet/dim!)
            desired_speed = mult * (90.0 + 130.0 * (1.0 - u));
        }

        // Gentle ease-out deceleration when approaching target
        if (abs_diff < 12.0) {
            desired_speed *= Math.pow (abs_diff / 12.0, 0.75);
        }

        double desired_v = direction * desired_speed;

        // Continuous acceleration limiter (ease-in, prevents jerky jump on first frame)
        double max_accel = 700.0; // units/sec^2
        double max_dv = max_accel * dt;
        double dv = (desired_v - current_velocity).clamp (-max_dv, max_dv);
        current_velocity += dv;

        // Advance position
        double dx = current_velocity * dt;
        double abs_dx = dx < 0 ? -dx : dx;

        double new_val = actual_val + dx;
        if (abs_dx >= abs_diff || (diff > 0 && new_val >= target_val) || (diff < 0 && new_val <= target_val)) {
            actual_val = target_val.clamp (min_value, max_value);
            current_velocity = 0.0;
            tick_id = 0;
            value_changed (actual_val);
            queue_draw ();
            return Source.REMOVE;
        }

        actual_val = new_val.clamp (min_value, max_value);
        value_changed (actual_val);
        queue_draw ();
        return Source.CONTINUE;
    }

    public void set_target_value (double val) {
        val = val.clamp (min_value, max_value);
        if (target_val == val && tick_id != 0) {
            return;
        }
        target_val = val;
        target_changed (target_val);
        start_animation ();
        queue_draw ();
    }

    public void set_initial_value (double val) {
        val = val.clamp (min_value, max_value);
        target_val = val;
        actual_val = val;
        stop_animation ();
        queue_draw ();
    }

    public double get_value () {
        return actual_val;
    }

    public double get_target_value () {
        return target_val;
    }

    private void set_target_from_x (double x) {
        Gtk.Allocation alloc;
        get_allocation (out alloc);
        double x_start = 8.0;
        double x_end = alloc.width - 8.0;
        double track_w = x_end - x_start;
        if (track_w <= 0) {
            return;
        }

        double ratio = ((x - x_start) / track_w).clamp (0.0, 1.0);
        double val = min_value + ratio * (max_value - min_value);
        set_target_value (val);
    }

    private bool on_button_press (Gdk.EventButton event) {
        if (event.button == 1) {
            grab_focus ();
            is_dragging = true;
            slider_drag_begin ();
            set_target_from_x (event.x);
            return true;
        }
        return false;
    }

    private bool on_button_release (Gdk.EventButton event) {
        if (event.button == 1 && is_dragging) {
            is_dragging = false;
            slider_drag_end ();
            start_animation ();
            return true;
        }
        return false;
    }

    private bool on_motion_notify (Gdk.EventMotion event) {
        if (is_dragging) {
            set_target_from_x (event.x);
            return true;
        }
        return false;
    }

    private bool on_scroll (Gdk.EventScroll event) {
        double delta = 0.0;
        if (event.direction == Gdk.ScrollDirection.UP) {
            delta = 2.0;
        } else if (event.direction == Gdk.ScrollDirection.DOWN) {
            delta = -2.0;
        } else if (event.direction == Gdk.ScrollDirection.SMOOTH) {
            delta = -event.delta_y * 2.0;
        }

        if (delta != 0.0) {
            set_target_value (target_val + delta);
            return true;
        }
        return false;
    }

    private bool on_key_press (Gdk.EventKey event) {
        switch (event.keyval) {
            case Gdk.Key.Left:
            case Gdk.Key.Down:
                set_target_value (target_val - 2.0);
                return true;
            case Gdk.Key.Right:
            case Gdk.Key.Up:
                set_target_value (target_val + 2.0);
                return true;
            case Gdk.Key.Page_Down:
                set_target_value (target_val - 10.0);
                return true;
            case Gdk.Key.Page_Up:
                set_target_value (target_val + 10.0);
                return true;
            case Gdk.Key.Home:
                set_target_value (min_value);
                return true;
            case Gdk.Key.End:
                set_target_value (max_value);
                return true;
        }
        return false;
    }

    private void draw_rounded_rect (Cairo.Context cr, double x, double y, double width, double height, double radius) {
        if (width <= 0 || height <= 0) {
            return;
        }
        double max_r = (width < height ? width : height) / 2.0;
        double r = radius.clamp (0.0, max_r);
        cr.new_sub_path ();
        cr.arc (x + width - r, y + r, r, -Math.PI / 2.0, 0.0);
        cr.arc (x + width - r, y + height - r, r, 0.0, Math.PI / 2.0);
        cr.arc (x + r, y + height - r, r, Math.PI / 2.0, Math.PI);
        cr.arc (x + r, y + r, r, Math.PI, 3.0 * Math.PI / 2.0);
        cr.close_path ();
    }

    public override bool draw (Cairo.Context cr) {
        Gtk.Allocation alloc;
        get_allocation (out alloc);

        double w = alloc.width;
        double h = alloc.height;

        // Native elementary OS dimensions & padding
        double thumb_radius = is_dragging ? 8.0 : (is_hovered ? 8.0 : 7.5);
        double x_start = 8.0;
        double x_end = w - 8.0;
        double track_w = x_end - x_start;
        if (track_w <= 0) {
            return false;
        }

        // Trough spans across the padded track area with rounded caps
        double trough_x = 2.0;
        double trough_w = w - 4.0;
        double track_h = 4.5;
        double track_y = (h - track_h) / 2.0;
        double cy = h / 2.0;

        double range = max_value - min_value;
        if (range <= 0) {
            range = 1.0;
        }

        double target_ratio = ((target_val - min_value) / range).clamp (0.0, 1.0);
        double actual_ratio = ((actual_val - min_value) / range).clamp (0.0, 1.0);

        double target_fill_x = target_ratio <= 0.0 ? trough_x : (target_ratio >= 1.0 ? (trough_x + trough_w) : (x_start + target_ratio * track_w));
        double actual_fill_x = actual_ratio <= 0.0 ? trough_x : (actual_ratio >= 1.0 ? (trough_x + trough_w) : (x_start + actual_ratio * track_w));
        double thumb_x = x_start + target_ratio * track_w;

        // Theme colors from StyleContext
        Gdk.RGBA text_color;
        if (!get_style_context ().lookup_color ("text_color", out text_color) && !get_style_context ().lookup_color ("theme_fg_color", out text_color)) {
            text_color = Gdk.RGBA () { red = 0.9, green = 0.9, blue = 0.9, alpha = 1.0 };
        }

        Gdk.RGBA accent_color;
        if (!get_style_context ().lookup_color ("accent_color", out accent_color) && !get_style_context ().lookup_color ("theme_selected_bg_color", out accent_color)) {
            accent_color = Gdk.RGBA () { red = 0.21, green = 0.54, blue = 0.90, alpha = 1.0 };
        }

        bool is_dark = (text_color.red + text_color.green + text_color.blue) / 3.0 > 0.5;

        // 1. LAYER 1 (BOTTOM / ПОДЛОЖКА): Background Trough
        double trough_alpha = is_dark ? 0.12 : 0.10;
        cr.set_source_rgba (text_color.red, text_color.green, text_color.blue, trough_alpha);
        draw_rounded_rect (cr, trough_x, track_y, trough_w, track_h, track_h / 2.0);
        cr.fill ();

        // Subtle trough inner border for native elementary depth
        cr.set_source_rgba (0.0, 0.0, 0.0, is_dark ? 0.25 : 0.15);
        cr.set_line_width (0.8);
        draw_rounded_rect (cr, trough_x, track_y, trough_w, track_h, track_h / 2.0);
        cr.stroke ();

        // 2. TWO ACTIVE BACKGROUND LAYERS:
        // - Cursor layer: follows mouse cursor immediately (целевое значение)
        // - Thumb layer: follows thumb smoothly (темнее/насыщеннее, фактическое значение)
        double min_fill_x = target_fill_x < actual_fill_x ? target_fill_x : actual_fill_x;
        double max_fill_x = target_fill_x > actual_fill_x ? target_fill_x : actual_fill_x;

        // A. Extended / Trailing layer (following the lead cursor or trailing tail)
        // Matches elementary OS "scale.accent fill" (alpha(@accent_color, 0.35))
        if (max_fill_x > trough_x) {
            cr.set_source_rgba (accent_color.red, accent_color.green, accent_color.blue, 0.35);
            draw_rounded_rect (cr, trough_x, track_y, max_fill_x - trough_x, track_h, track_h / 2.0);
            cr.fill ();
        }

        // B. Settled / Solid accent layer (darker and more vibrant)
        // Matches elementary OS "scale.accent highlight" (@accent_color)
        if (min_fill_x > trough_x) {
            cr.set_source_rgba (accent_color.red, accent_color.green, accent_color.blue, 1.0);
            draw_rounded_rect (cr, trough_x, track_y, min_fill_x - trough_x, track_h, track_h / 2.0);
            cr.fill ();
        }

        // 3. MAIN THUMB / HANDLE at thumb_x (100% native elementary OS style)
        // Drop shadow for thumb
        cr.set_source_rgba (0.0, 0.0, 0.0, is_dark ? 0.30 : 0.18);
        cr.arc (thumb_x, cy + 1.0, thumb_radius + 0.5, 0, 2 * Math.PI);
        cr.fill ();

        // Clean round thumb body (in dark mode #404040, in light mode #ffffff)
        if (is_dark) {
            cr.set_source_rgba (0.25, 0.25, 0.25, 1.0);
        } else {
            cr.set_source_rgba (1.0, 1.0, 1.0, 1.0);
        }
        cr.arc (thumb_x, cy, thumb_radius, 0, 2 * Math.PI);
        cr.fill ();

        // 3D top highlight bevel inside thumb
        cr.set_source_rgba (1.0, 1.0, 1.0, is_dark ? 0.20 : 0.60);
        cr.set_line_width (0.8);
        cr.arc (thumb_x, cy - 0.5, thumb_radius - 0.5, Math.PI, 2 * Math.PI);
        cr.stroke ();

        // Outer border
        cr.set_source_rgba (0.0, 0.0, 0.0, is_dark ? 0.40 : 0.22);
        cr.set_line_width (0.8);
        cr.arc (thumb_x, cy, thumb_radius, 0, 2 * Math.PI);
        cr.stroke ();

        return false;
    }
}
