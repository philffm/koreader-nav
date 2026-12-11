package dev.ridelink;

import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.text.format.DateFormat;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.Date;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Reads CoMaps' live navigation ContentProvider and turns it into the
 * RideLink JSON state (see protocol/state.example.json).
 */
final class NavReader {
    static final String[] COMAPS_PACKAGES = {
            "app.comaps", "app.comaps.google", "app.comaps.fdroid", "app.comaps.huawei",
            "app.comaps.debug", "app.comaps.google.debug", "app.comaps.fdroid.debug",
    };

    private static final Pattern DISTANCE = Pattern.compile("^\\s*([\\d.,]+)\\s*(.*?)\\s*$");

    private NavReader() {}

    private static String loggedRoute;

    /** The installed CoMaps package that offers the navigation provider, or null. */
    static String findComaps(Context context) {
        PackageManager pm = context.getPackageManager();
        for (String pkg : COMAPS_PACKAGES) {
            if (pm.resolveContentProvider(authority(pkg), 0) != null) return pkg;
        }
        return null;
    }

    static String authority(String pkg) {
        return pkg + ".provider.navigation";
    }

    static String permission(String pkg) {
        return pkg + ".permission.READ_NAVIGATION_DATA";
    }

    static Uri liveUri(String pkg) {
        return Uri.parse("content://" + authority(pkg) + "/live");
    }

    static boolean hasAccess(Context context, String pkg) {
        return context.checkSelfPermission(permission(pkg)) == PackageManager.PERMISSION_GRANTED;
    }

    /** Current state as JSON. Never throws; problems become a status. */
    static JSONObject read(Context context) {
        JSONObject out = new JSONObject();
        try {
            out.put("v", 1);
            out.put("updated_ms", System.currentTimeMillis());
            String pkg = findComaps(context);
            if (pkg == null) return out.put("status", "no_comaps");
            out.put("source", pkg);
            if (!hasAccess(context, pkg)) return out.put("status", "no_permission");

            try (Cursor c = context.getContentResolver().query(liveUri(pkg), null, null, null, null)) {
                if (c == null || !c.moveToFirst()) return out.put("status", "idle");
                String session = string(c, "session_state");
                out.put("session_state", session);
                if (!isNavigating(session)) return out.put("status", "idle");

                String car = string(c, "car_direction");
                String ped = string(c, "pedestrian_direction");
                out.put("status", "navigating");
                out.put("car_direction", car);
                out.put("pedestrian_direction", ped);
                // Car routes fill car_direction; walking/cycling routes may only fill the pedestrian one.
                out.put("turn", isTurn(car) || !isTurn(ped) ? (car != null ? car : "NO_TURN") : ped);
                out.put("exit_num", integer(c, "exit_num"));

                // CoMaps formats "210 m" with a non-breaking space; normalise it.
                String dist = string(c, "dist_to_turn");
                if (dist != null) dist = dist.replace('\u00a0', ' ').replace('\u202f', ' ');
                out.put("dist_to_turn", dist);
                Matcher m = DISTANCE.matcher(dist == null ? "" : dist);
                if (m.matches()) {
                    out.put("dist_to_turn_value", m.group(1));
                    out.put("dist_to_turn_unit", m.group(2));
                }
                out.put("dist_to_target", string(c, "dist_to_target"));

                long left = integer(c, "total_time_seconds");
                out.put("time_left_s", left);
                out.put("eta", DateFormat.getTimeFormat(context)
                        .format(new Date(System.currentTimeMillis() + left * 1000L)));

                out.put("current_street", string(c, "current_street"));
                out.put("next_street", string(c, "next_street"));
                out.put("completion_percent", real(c, "completion_percent"));
                out.put("dest_title", string(c, "dest_title"));
                int destCol = c.getColumnIndex("dest_lat");
                String route = session + ", route points " + integer(c, "route_point_count")
                        + ", destination " + (destCol >= 0 && !c.isNull(destCol) ? "given" : "missing");
                if (!route.equals(loggedRoute)) {
                    loggedRoute = route; // no coordinates: just whether CoMaps offers them
                    android.util.Log.i("RideLink", "CoMaps: " + route);
                }
                // For sunset-based night mode on the reader.
                int lat = c.getColumnIndex("dest_lat"), lon = c.getColumnIndex("dest_lon");
                if (lat >= 0 && lon >= 0 && !c.isNull(lat) && !c.isNull(lon)) {
                    out.put("dest_lat", c.getDouble(lat));
                    out.put("dest_lon", c.getDouble(lon));
                }
            }
        } catch (SecurityException e) {
            put(out, "status", "no_permission");
        } catch (RuntimeException | JSONException e) {
            put(out, "status", "error");
            put(out, "error", e.getClass().getSimpleName() + ": " + e.getMessage());
        }
        return out;
    }

    private static boolean isTurn(String direction) {
        return direction != null && !"NO_TURN".equals(direction) && !"GO_STRAIGHT".equals(direction);
    }

    static boolean isNavigating(String session) {
        return "OnRoute".equals(session) || "OffRoute".equals(session)
                || "RouteNeedsRebuild".equals(session) || "RouteRebuilding".equals(session);
    }

    private static void put(JSONObject o, String k, Object v) {
        try { o.put(k, v); } catch (JSONException ignored) { }
    }

    private static String string(Cursor c, String col) {
        int i = c.getColumnIndex(col);
        return i < 0 || c.isNull(i) ? null : c.getString(i);
    }

    private static long integer(Cursor c, String col) {
        int i = c.getColumnIndex(col);
        return i < 0 || c.isNull(i) ? 0 : c.getLong(i);
    }

    private static double real(Cursor c, String col) {
        int i = c.getColumnIndex(col);
        return i < 0 || c.isNull(i) ? 0 : c.getDouble(i);
    }
}
