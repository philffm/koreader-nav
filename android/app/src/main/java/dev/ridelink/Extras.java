package dev.ridelink;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationManager;
import android.net.Uri;
import android.provider.Settings;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.List;
import java.util.Locale;

/** Location, rain warning, starting a CoMaps route, and the voice assistant. */
final class Extras {
    private static final String TAG = "RideLink";
    private Extras() {}

    // ---- Permissions ----

    static boolean hasLocation(Context c) {
        return c.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                || c.checkSelfPermission(android.Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    /** "Display over other apps": what lets RideLink open CoMaps or the assistant from the background. */
    static boolean canOpenApps(Context c) {
        return Settings.canDrawOverlays(c);
    }

    /** The freshest location any provider has, without switching GPS on ourselves (CoMaps already does). */
    static Location lastLocation(Context c) {
        if (!hasLocation(c)) return null;
        LocationManager lm = c.getSystemService(LocationManager.class);
        Location best = null;
        try {
            for (String provider : lm.getProviders(true)) {
                Location l = lm.getLastKnownLocation(provider);
                if (l != null && (best == null || l.getTime() > best.getTime())) best = l;
            }
        } catch (SecurityException ignored) { }
        return best;
    }

    /**
     * A position taken just now, so the start of a route matches what the map app itself knows
     * (it asks when they differ). Waits up to `ms`, then falls back to the last known one.
     */
    static Location freshLocation(Context c, long ms) {
        if (!hasLocation(c) || android.os.Build.VERSION.SDK_INT < 30) return lastLocation(c);
        LocationManager lm = c.getSystemService(LocationManager.class);
        final Location[] got = new Location[1];
        final java.util.concurrent.CountDownLatch done = new java.util.concurrent.CountDownLatch(1);
        android.os.CancellationSignal cancel = new android.os.CancellationSignal();
        try {
            String provider = lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ? LocationManager.GPS_PROVIDER
                    : LocationManager.NETWORK_PROVIDER;
            lm.getCurrentLocation(provider, cancel, Runnable::run, l -> { got[0] = l; done.countDown(); });
            done.await(ms, java.util.concurrent.TimeUnit.MILLISECONDS);
        } catch (SecurityException | IllegalArgumentException | InterruptedException ignored) {
        } finally {
            cancel.cancel();
        }
        return got[0] != null ? got[0] : lastLocation(c);
    }

    // ---- Rain in the next hour ----

    private static final long RAIN_EVERY_MS = 10 * 60_000;
    private static volatile long rainCheckedAt;
    private static volatile String rainText;

    private static volatile org.json.JSONObject windNow;

    static String rain() { return rainText; }

    /** {"speed": km/h, "from": degrees} from the same forecast, or null. */
    static org.json.JSONObject wind() { return windNow; }

    /** Refresh the rain forecast at most every 10 minutes, off the calling thread. */
    static void maybeCheckRain(Context c) {
        long now = System.currentTimeMillis();
        if (now - rainCheckedAt < RAIN_EVERY_MS) return;
        Location l = lastLocation(c);
        if (l == null) return;
        rainCheckedAt = now;
        // Rounded to 0.01° (about 1 km): enough for rain, less precise than where you are.
        double lat = Math.round(l.getLatitude() * 100) / 100.0, lon = Math.round(l.getLongitude() * 100) / 100.0;
        new Thread(() -> {
            try {
                String forecast = fetch(String.format(Locale.ROOT,
                        "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f"
                                + "&minutely_15=precipitation&forecast_minutely_15=5&timezone=UTC"
                                + "&current=wind_speed_10m,wind_direction_10m", lat, lon));
                rainText = rainFrom(forecast);
                JSONObject current = new JSONObject(forecast).optJSONObject("current");
                if (current != null) {
                    windNow = new JSONObject().put("speed", Math.round(current.optDouble("wind_speed_10m", 0)))
                            .put("from", Math.round(current.optDouble("wind_direction_10m", 0)));
                }
            } catch (Exception e) {
                Log.w(TAG, "Rain check failed: " + e.getMessage());
            }
        }, "RideLink-rain").start();
    }

    /** "Rain now", "Rain in 30 min" or null, from Open-Meteo's 15-minute precipitation. */
    static String rainFrom(String json) throws Exception {
        JSONArray mm = new JSONObject(json).getJSONObject("minutely_15").getJSONArray("precipitation");
        for (int i = 0; i < Math.min(5, mm.length()); i++) {
            if (!mm.isNull(i) && mm.getDouble(i) >= 0.2) return i == 0 ? "Rain now" : "Rain in " + (i * 15) + " min";
        }
        return null;
    }

    static String fetch(String url) throws Exception {
        return fetch(url, 8000);
    }

    static String fetch(String url, int readTimeoutMs) throws Exception {
        HttpURLConnection con = (HttpURLConnection) new URL(url).openConnection();
        con.setConnectTimeout(8000);
        con.setReadTimeout(readTimeoutMs);
        con.setRequestProperty("User-Agent", "RideLink/0.1");
        int status = con.getResponseCode();
        if (status >= 400) {
            con.disconnect();
            throw new java.io.IOException("HTTP " + status);
        }
        try (InputStream in = con.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
            return out.toString("UTF-8");
        } finally {
            con.disconnect();
        }
    }

    // ---- Opening other apps ----

    /** Start a cycling route in CoMaps from here to saved place #index. */
    static boolean startRoute(Context c, int index) {
        List<Places.Place> places = Places.load(c);
        if (index < 0 || index >= places.size()) return false;
        Places.Place p = places.get(index);
        return routeTo(c, p.lat, p.lon, p.name);
    }

    private static final String GOOGLE_MAPS = "com.google.android.apps.maps";

    /** The app whose directions are on the e-reader right now (its package), "" if none. */
    static volatile String navSource = "";

    /** Start cycling directions to a spot in Google Maps: its own link, from where the rider is. */
    private static boolean googleRoute(Context c, double lat, double lon, boolean walk) {
        if (c.getPackageManager().getLaunchIntentForPackage(GOOGLE_MAPS) == null) return false;
        Intent i = new Intent(Intent.ACTION_VIEW,
                Uri.parse(String.format(Locale.ROOT, "google.navigation:q=%.6f,%.6f&mode=%s", lat, lon, walk ? "w" : "b")))
                .setPackage(GOOGLE_MAPS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            c.startActivity(i);
            Log.i(TAG, "Google Maps: asked for directions");
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not open Google Maps: " + e.getMessage());
            return false;
        }
    }

    /** Start a cycling route from here, in the app that is guiding now, else CoMaps, else Google Maps. */
    static boolean routeTo(Context c, double lat, double lon, String name) {
        return routeTo(c, lat, lon, name, "");
    }

    /** The apps a destination can be sent to: {id, name}, the one guiding now first. */
    static List<String[]> routeApps(Context c) {
        List<String[]> apps = new java.util.ArrayList<>();
        boolean comaps = NavReader.findComaps(c) != null;
        boolean google = c.getPackageManager().getLaunchIntentForPackage(GOOGLE_MAPS) != null;
        if (comaps) apps.add(new String[]{"comaps", "CoMaps"});
        if (google) apps.add(new String[]{"google", "Google Maps"});
        if (google && navSource.startsWith(GOOGLE_MAPS) && apps.size() > 1) java.util.Collections.reverse(apps);
        return apps;
    }

    /** Why the last route could not start, for the reader to say; cleared by the next success. */
    static volatile String routeProblem = "";
    static volatile long routeProblemAt;

    private static boolean routeFailed(String why) {
        routeProblem = why;
        routeProblemAt = System.currentTimeMillis();
        return false;
    }

    /** As above, in the app the rider picked: "comaps", "google", or "" for the one guiding now. */
    static boolean routeTo(Context c, double lat, double lon, String name, String app) {
        return routeTo(c, lat, lon, name, app, false);
    }

    /** `walk`: on foot, as to a bike share station; otherwise by bicycle. */
    static boolean routeTo(Context c, double lat, double lon, String name, String app, boolean walk) {
        if (!canOpenApps(c)) {
            Log.w(TAG, "No route: may not open apps");
            return routeFailed("allow Display over other apps for Velin");
        }
        String pkg = NavReader.findComaps(c);
        if (app.equals("google") || (!app.equals("comaps") && navSource.startsWith(GOOGLE_MAPS)) || (pkg == null && c.getPackageManager().getLaunchIntentForPackage(GOOGLE_MAPS) != null)) {
            return googleRoute(c, lat, lon, walk);
        }
        Location here = freshLocation(c, 3000);
        if (pkg == null || here == null) {
            Log.w(TAG, "No route: CoMaps " + (pkg != null) + ", location " + (here != null) + ", may open apps " + canOpenApps(c));
            return routeFailed(pkg == null ? "CoMaps is not installed" : "the phone has no location yet; open CoMaps once");
        }
        Uri uri = Uri.parse(String.format(Locale.ROOT,
                "cm://route?sll=%.6f,%.6f&saddr=%s&dll=%.6f,%.6f&daddr=%s&type=%s",
                here.getLatitude(), here.getLongitude(), Uri.encode("My position"), lat, lon, Uri.encode(name),
                walk ? "pedestrian" : "bicycle"));
        Intent i = new Intent(Intent.ACTION_VIEW, uri).setPackage(pkg).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            c.startActivity(i);
            routeProblem = "";
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not open CoMaps: " + e.getMessage());
            return routeFailed("CoMaps would not open");
        }
    }

    private static final String GOOGLE = "com.google.android.googlequicksearchbox";

    /** The assistant chosen in the phone's settings, or Google. */
    private static String assistantPackage(Context c) {
        try {
            String component = Settings.Secure.getString(c.getContentResolver(), "assistant");
            if (component != null && component.indexOf('/') > 0) return component.substring(0, component.indexOf('/'));
            Log.i(TAG, "No assistant set; using Google");
        } catch (SecurityException e) {
            Log.w(TAG, "Can't read the assistant setting, using Google: " + e.getMessage());
        }
        return GOOGLE;
    }

    /**
     * Open the phone's own assistant, already listening. The intent names its package:
     * without that, Android offers every app that handles voice commands.
     */
    private static final String STRAVA = "com.strava";

    static boolean hasStrava(Context c) {
        return c.getPackageManager().getLaunchIntentForPackage(STRAVA) != null;
    }

    /** Start recording a ride in Strava, with Android's "track a bike ride" intent. */
    static boolean startStrava(Context c) {
        if (!canOpenApps(c)) return false;
        Intent i = new Intent("vnd.google.fitness.TRACK").setPackage(STRAVA)
                .setType("vnd.google.fitness.activity/biking")
                .putExtra("actionStatus", "ActiveActionStatus")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            c.startActivity(i);
            Log.i(TAG, "Strava: asked to record a ride");
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not start Strava", e);
            return false;
        }
    }

    static boolean assistant(Context c) {
        if (!canOpenApps(c)) return false;
        String pkg = assistantPackage(c);
        // "Listen now" entries first; ASSIST only opens the assistant.
        for (String action : new String[]{
                "android.intent.action.VOICE_ASSIST",
                "android.speech.action.VOICE_SEARCH_HANDS_FREE",
                Intent.ACTION_VOICE_COMMAND,
                Intent.ACTION_ASSIST}) {
            try {
                c.startActivity(new Intent(action).setPackage(pkg).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                Log.i(TAG, "Assistant: " + pkg + " via " + action);
                return true;
            } catch (RuntimeException ignored) { }
        }
        return false;
    }
}
