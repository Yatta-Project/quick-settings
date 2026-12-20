/*
 * System DBus interfaces for QuickSettings
 */

[DBus (name = "org.freedesktop.NetworkManager")]
public interface QuickSettings.NMManagerInterface : Object {
    [DBus (name = "WirelessEnabled")]
    public abstract bool wireless_enabled { owned get; set; }
    [DBus (name = "State")]
    public abstract uint32 state { get; }
    [DBus (name = "PrimaryConnection")]
    public abstract ObjectPath primary_connection { owned get; }
    public abstract ObjectPath[] get_devices () throws Error;
}

[DBus (name = "org.freedesktop.NetworkManager.Device")]
public interface QuickSettings.NMDeviceInterface : Object {
    [DBus (name = "DeviceType")]
    public abstract uint32 device_type { get; }
}

[DBus (name = "org.freedesktop.NetworkManager.Connection.Active")]
public interface QuickSettings.NMActiveConnectionInterface : Object {
    [DBus (name = "Id")]
    public abstract string id { owned get; }
    [DBus (name = "Type")]
    public abstract string conn_type { owned get; }
    [DBus (name = "State")]
    public abstract uint32 state { get; }
}

[DBus (name = "org.bluez.Adapter1")]
public interface QuickSettings.BluezAdapterInterface : Object {
    [DBus (name = "Powered")]
    public abstract bool powered { get; set; }
    [DBus (name = "Name")]
    public abstract string name { owned get; }
}

[DBus (name = "org.freedesktop.UPower.Device")]
public interface QuickSettings.UPowerDeviceInterface : Object {
    [DBus (name = "Percentage")]
    public abstract double percentage { get; }
    [DBus (name = "State")]
    public abstract uint32 state { get; }
    [DBus (name = "IconName")]
    public abstract string icon_name { owned get; }
    [DBus (name = "TimeToEmpty")]
    public abstract int64 time_to_empty { get; }
    [DBus (name = "TimeToFull")]
    public abstract int64 time_to_full { get; }
    [DBus (name = "IsPresent")]
    public abstract bool is_present { get; }
}

[DBus (name = "net.hadess.PowerProfiles")]
public interface QuickSettings.PowerProfilesInterface : Object {
    [DBus (name = "ActiveProfile")]
    public abstract string active_profile { owned get; set; }
}

[DBus (name = "org.gnome.SettingsDaemon.Power.Screen")]
public interface QuickSettings.PowerScreenInterface : Object {
    [DBus (name = "Brightness")]
    public abstract int32 brightness { get; set; }
}

public class QuickSettings.ThemeIcons : Object {
    private static GLib.Settings? cached_iface = null;
    private static bool iface_checked = false;
    private static string cached_theme_name = "";
    private static Gtk.IconTheme? cached_user_theme = null;
    private static GLib.HashTable<string, Cairo.Surface>? trimmed_surface_cache = null;

    public static Gtk.IconTheme get_user_theme (out Gtk.IconTheme default_theme) {
        default_theme = Gtk.IconTheme.get_default ();
        try {
            if (!iface_checked) {
                iface_checked = true;
                var schema_source = SettingsSchemaSource.get_default ();
                if (schema_source != null && schema_source.lookup ("org.gnome.desktop.interface", true) != null) {
                    cached_iface = new GLib.Settings ("org.gnome.desktop.interface");
                }
            }
            if (cached_iface != null) {
                var user_theme = cached_iface.get_string ("icon-theme");
                if (user_theme != null && user_theme != "") {
                    if (cached_user_theme != null && cached_theme_name == user_theme) {
                        return cached_user_theme;
                    }
                    var custom_theme = new Gtk.IconTheme ();
                    string[] paths;
                    default_theme.get_search_path (out paths);
                    custom_theme.set_search_path (paths);
                    custom_theme.set_custom_theme (user_theme);
                    cached_theme_name = user_theme;
                    cached_user_theme = custom_theme;
                    if (trimmed_surface_cache != null) {
                        trimmed_surface_cache.remove_all ();
                    }
                    return custom_theme;
                }
            }
        } catch (Error e) {}
        return default_theme;
    }

    public static void get_ink_bbox (Gdk.Pixbuf pb, out int min_x, out int min_y, out int max_x, out int max_y) {
        int w = pb.width;
        int h = pb.height;
        min_x = 0;
        min_y = 0;
        max_x = w - 1;
        max_y = h - 1;
        if (!pb.has_alpha || pb.n_channels < 4 || w <= 0 || h <= 0) {
            return;
        }
        unowned uint8[] pixels = pb.get_pixels ();
        int rowstride = pb.rowstride;
        int n_ch = pb.n_channels;
        int found_min_x = w;
        int found_min_y = h;
        int found_max_x = -1;
        int found_max_y = -1;
        for (int y = 0; y < h; y++) {
            int row_off = y * rowstride;
            for (int x = 0; x < w; x++) {
                if (pixels[row_off + x * n_ch + 3] > 8) {
                    if (x < found_min_x) found_min_x = x;
                    if (x > found_max_x) found_max_x = x;
                    if (y < found_min_y) found_min_y = y;
                    if (y > found_max_y) found_max_y = y;
                }
            }
        }
        if (found_min_x <= found_max_x && found_min_y <= found_max_y) {
            min_x = found_min_x;
            min_y = found_min_y;
            max_x = found_max_x;
            max_y = found_max_y;
        }
    }

    public static void set_icon (Gtk.Image img, string[] names, int size, Gtk.StyleContext? ctx_override = null) {
        if (names.length == 0) {
            return;
        }
        Gtk.IconTheme default_theme;
        var user_theme = get_user_theme (out default_theme);
        var ctx = ctx_override ?? img.get_style_context ();
        int scale = int.max (1, img.get_scale_factor ());

        if (trimmed_surface_cache == null) {
            trimmed_surface_cache = new GLib.HashTable<string, Cairo.Surface> (str_hash, str_equal);
        }
        string cache_key = "%d|%d|%s|%s".printf (
            size,
            scale,
            ctx.get_color (ctx.get_state ()).to_string (),
            string.joinv (",", names)
        );
        var cached = trimmed_surface_cache.lookup (cache_key);
        if (cached != null) {
            img.set_from_surface (cached);
            return;
        }

        int render_size = int.max (64, size * 2);
        Gtk.IconTheme[] themes = { user_theme, default_theme };
        foreach (var theme in themes) {
            foreach (var name in names) {
                if (name == "") {
                    continue;
                }
                var info = theme.lookup_icon_for_scale (name, render_size, scale, Gtk.IconLookupFlags.FORCE_SIZE);
                if (info == null) {
                    continue;
                }
                Gdk.Pixbuf? pb = null;
                try {
                    bool was_symbolic;
                    pb = info.load_symbolic_for_context (ctx, out was_symbolic);
                } catch (Error e) {}
                if (pb == null) {
                    try {
                        pb = info.load_icon ();
                    } catch (Error e) {}
                }
                if (pb == null) {
                    continue;
                }
                int min_x, min_y, max_x, max_y;
                get_ink_bbox (pb, out min_x, out min_y, out max_x, out max_y);
                int crop_w = max_x - min_x + 1;
                int crop_h = max_y - min_y + 1;
                double fit = (double) (size * scale) / (double) int.max (crop_w, crop_h);
                int target_w = int.max (1, (int) Math.round ((double) crop_w * fit));
                int target_h = int.max (1, (int) Math.round ((double) crop_h * fit));
                var cropped = new Gdk.Pixbuf.subpixbuf (pb, min_x, min_y, crop_w, crop_h);
                var scaled = cropped.scale_simple (target_w, target_h, Gdk.InterpType.HYPER);
                var surface = Gdk.cairo_surface_create_from_pixbuf (scaled ?? pb, scale, img.get_window ());
                trimmed_surface_cache.insert (cache_key, surface);
                img.set_from_surface (surface);
                return;
            }
        }
        img.icon_name = names[names.length - 1];
        img.pixel_size = size;
    }

    public static string[] get_battery_icon_names (double pct, uint32 state) {
        bool is_on_ac = (state == 1 || state == 4 || state == 5);

        string icon_name = "battery";
        if (pct >= 99.0) {
            icon_name = "battery-100";
        } else if (pct > 10.0) {
            int rounded = (int) (5 * Math.round (pct / 5.0)).clamp (20, 100);
            icon_name += "-%i".printf (rounded);
        } else if (pct > 0.0) {
            icon_name += "-10";
        } else {
            icon_name += "-0";
        }
        if (is_on_ac) {
            icon_name += "-charging";
        }
        icon_name += "-symbolic";

        int pct10 = (int) (10 * Math.round (pct / 10.0)).clamp (0, 100);
        string std_charging = "battery-level-%d-charging-symbolic".printf (pct10);
        string std_plain = "battery-level-%d-symbolic".printf (pct10);

        int pct20 = ((int) Math.round (pct / 20.0) * 20).clamp (0, 100);
        string padded_charging = "battery-%03d-charging-symbolic".printf (pct20);
        string padded_plain = "battery-%03d-symbolic".printf (pct20);

        string sem_base;
        if (pct >= 95.0) sem_base = "battery-full";
        else if (pct >= 65.0) sem_base = "battery-good";
        else if (pct >= 35.0) sem_base = "battery-medium";
        else if (pct >= 15.0) sem_base = "battery-low";
        else if (pct > 5.0) sem_base = "battery-caution";
        else sem_base = "battery-empty";

        if (state == 4 && pct >= 99.0) {
            return { "battery-level-100-charged-symbolic", "battery-full-charged-symbolic", "battery-100-charged-symbolic", std_charging, padded_charging, sem_base + "-charging-symbolic", icon_name };
        } else if (state == 5) {
            return { "battery-health-symbolic", "battery-conservation-symbolic", "battery-limit-symbolic", std_charging, padded_charging, sem_base + "-charging-symbolic", icon_name };
        } else if (is_on_ac) {
            return { std_charging, padded_charging, sem_base + "-charging-symbolic", icon_name };
        } else if (state == 0) {
            return { "battery-missing-symbolic", std_plain, padded_plain, sem_base + "-symbolic", icon_name };
        } else {
            return { std_plain, padded_plain, sem_base + "-symbolic", icon_name };
        }
    }
}
