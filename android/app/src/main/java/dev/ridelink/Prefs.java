package dev.ridelink;

import android.content.Context;
import android.content.SharedPreferences;

/** RideLink's switches (both on by default) and whether it turned Do Not Disturb on. */
final class Prefs {
    private Prefs() {}

    private static SharedPreferences p(Context c) {
        return c.getSharedPreferences("ridelink", Context.MODE_PRIVATE);
    }

    static boolean autoStart(Context c) { return p(c).getBoolean("auto_start", true); }
    static void setAutoStart(Context c, boolean v) { p(c).edit().putBoolean("auto_start", v).apply(); }

    static boolean focusByUs(Context c) { return p(c).getBoolean("focus_by_us", false); }
    static void setFocusByUs(Context c, boolean v) { p(c).edit().putBoolean("focus_by_us", v).commit(); }

    static boolean rideFocus(Context c) { return p(c).getBoolean("ride_focus", true); }
    static void setRideFocus(Context c, boolean v) { p(c).edit().putBoolean("ride_focus", v).apply(); }
}
