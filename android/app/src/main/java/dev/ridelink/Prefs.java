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

    /** Places shown on the way ("water", "cafe"…) and "dock". Water, toilets, cafés and docks start on. */
    static boolean show(Context c, String kind) {
        return p(c).getBoolean("show_" + kind, kind.equals("water") || kind.equals("toilets") || kind.equals("cafe") || kind.equals("dock"));
    }
    static void setShow(Context c, String kind, boolean v) { p(c).edit().putBoolean("show_" + kind, v).apply(); }

    /** Off until the rider agrees: it sends the route to Open-Meteo. Never part of a backup. */
    static boolean elevation(Context c) { return p(c).getBoolean("elevation", false); }
    static void setElevation(Context c, boolean v) { p(c).edit().putBoolean("elevation", v).apply(); }

    /** Distances in metres: {smallest, largest, step, default}. */
    static final int[] OFF_ROUTE = {50, 500, 25, 150}, AHEAD = {500, 3000, 250, 1500}, DOCK = {200, 800, 50, 400};

    static int distance(Context c, String key, int[] range) {
        return fit(p(c).getInt(key, range[3]), range);
    }
    static void setDistance(Context c, String key, int v, int[] range) { p(c).edit().putInt(key, fit(v, range)).apply(); }
    private static int fit(int v, int[] r) {
        v = Math.max(r[0], Math.min(r[1], v));
        return r[0] + Math.round((v - r[0]) / (float) r[2]) * r[2];
    }

    /** Off by default: on the rider's own hotspot nobody else is on the network. */
    /** A "Strava ▶" button on the e-reader that starts a ride recording. Off unless asked for. */
    static boolean placeLookup(Context c) { return p(c).getBoolean("place_lookup", false); }
    static void setPlaceLookup(Context c, boolean on) { p(c).edit().putBoolean("place_lookup", on).apply(); }
    static boolean stravaStart(Context c) { return p(c).getBoolean("strava_start", false); }
    static void setStravaStart(Context c, boolean on) { p(c).edit().putBoolean("strava_start", on).apply(); }

    /** App tiles on the e-reader. Off unless asked for; no app is picked to begin with. */
    static boolean appScreen(Context c) { return p(c).getBoolean("app_screen", false); }
    static void setAppScreen(Context c, boolean on) { p(c).edit().putBoolean("app_screen", on).apply(); }

    static java.util.List<String> tileApps(Context c) {
        String saved = p(c).getString("tile_apps", "");
        return new java.util.ArrayList<>(saved.isEmpty() ? java.util.Collections.<String>emptyList()
                : java.util.Arrays.asList(saved.split(",")));
    }

    static void setTileApp(Context c, String pkg, boolean on) {
        java.util.List<String> apps = tileApps(c);
        apps.remove(pkg);
        if (on) apps.add(pkg);
        p(c).edit().putString("tile_apps", String.join(",", apps)).apply();
    }

    static boolean requirePairing(Context c) { return p(c).getBoolean("require_pairing", false); }
    static void setRequirePairing(Context c, boolean on) { p(c).edit().putBoolean("require_pairing", on).apply(); }

    /** What the e-reader must then send with every request. Not part of the backup. */
    static synchronized String pairingCode(Context c) {
        String code = p(c).getString("pairing_code", null);
        return code != null ? code : newPairingCode(c);
    }
    static synchronized String newPairingCode(Context c) {
        String code = String.format(java.util.Locale.ROOT, "%06d", new java.security.SecureRandom().nextInt(1_000_000));
        p(c).edit().putString("pairing_code", code).apply();
        return code;
    }

    // ---- What the e-reader shows, in the rider's order ----

    /** Everything that can be switched or reordered; the turn arrow is always there. */
    static final String[] DISPLAY = {"speed", "map", "pois", "sky", "media", "strava", "comms"};

    static java.util.List<String> displayOrder(Context c) {
        java.util.List<String> out = new java.util.ArrayList<>();
        java.util.List<String> known = java.util.Arrays.asList(DISPLAY);
        for (String k : p(c).getString("display_order", "").split(",")) {
            if (known.contains(k) && !out.contains(k)) out.add(k);
        }
        for (String k : DISPLAY) if (!out.contains(k)) out.add(k);
        return out;
    }
    static void setDisplayOrder(Context c, java.util.List<String> order) {
        p(c).edit().putString("display_order", String.join(",", order)).apply();
    }
    static boolean displays(Context c, String key) { return p(c).getBoolean("display_" + key, true); }
    static void setDisplays(Context c, String key, boolean v) { p(c).edit().putBoolean("display_" + key, v).apply(); }

    // ---- Emergency (SOS) ----

    /** Who gets the alert: "Name|number" entries. Not part of the backup. */
    static java.util.List<String[]> sosContacts(Context c) {
        java.util.List<String[]> out = new java.util.ArrayList<>();
        for (String e : p(c).getString("sos_contacts", "").split("\n")) {
            String[] n = e.split("\\|", 2);
            if (n.length == 2 && !n[1].trim().isEmpty()) out.add(new String[]{n[0], n[1]});
        }
        return out;
    }
    static void setSosContacts(Context c, java.util.List<String[]> list) {
        StringBuilder sb = new StringBuilder();
        for (String[] e : list) {
            if (sb.length() > 0) sb.append('\n');
            sb.append(e[0].replace("|", " ").replace("\n", " ")).append('|').append(e[1].replace("\n", " "));
        }
        p(c).edit().putString("sos_contacts", sb.toString()).apply();
    }

    /** The name in the message: whoever is riding. */
    static String sosName(Context c) { return p(c).getString("sos_name", ""); }
    static void setSosName(Context c, String v) { p(c).edit().putString("sos_name", v.trim()).apply(); }

    static final int[] SOS_COUNTDOWN = {5, 15, 1, 8};
    static int sosCountdown(Context c) { return distance(c, "sos_countdown", SOS_COUNTDOWN); }
    static void setSosCountdown(Context c, int s) { setDistance(c, "sos_countdown", s, SOS_COUNTDOWN); }

    /** An emergency number the rider typed; empty means automatic by country. */
    static String sosNumber(Context c) { return p(c).getString("sos_number", ""); }
    static void setSosNumber(Context c, String v) { p(c).edit().putString("sos_number", v.replaceAll("[^0-9+*#]", "")).apply(); }

    static boolean sosOffer112(Context c) { return p(c).getBoolean("sos_112", true); }
    static void setSosOffer112(Context c, boolean on) { p(c).edit().putBoolean("sos_112", on).apply(); }

    // ---- My bike ----

    static final String[] BIKE_TYPES = {"city", "road", "gravel", "cargo", "folding", "ebike"};

    /** "own", "shared" or "" (not chosen yet). */
    static String bikeKind(Context c) { return p(c).getString("bike_kind", ""); }
    static void setBikeKind(Context c, String v) { p(c).edit().putString("bike_kind", v).apply(); }

    static String bikeType(Context c) { return p(c).getString("bike_type", "city"); }
    static void setBikeType(Context c, String v) {
        if (java.util.Arrays.asList(BIKE_TYPES).contains(v)) p(c).edit().putString("bike_type", v).apply();
    }

    /** Remember the choice per bike share network ("valenbisi" -> "shared"). Off by default per city until set. */
    static String bikeCity(Context c, String network) { return p(c).getString("bike_city_" + network, ""); }
    static void setBikeCity(Context c, String network, String kind) {
        SharedPreferences.Editor e = p(c).edit();
        if (kind.isEmpty()) e.remove("bike_city_" + network); else e.putString("bike_city_" + network, kind);
        e.apply();
    }
}
