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

    // ---- Rain in the next hour ----

    private static final long RAIN_EVERY_MS = 10 * 60_000;
    private static volatile long rainCheckedAt;
    private static volatile String rainText;

    static String rain() { return rainText; }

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
                rainText = rainFrom(fetch(String.format(Locale.ROOT,
                        "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f"
                                + "&minutely_15=precipitation&forecast_minutely_15=5&timezone=UTC", lat, lon)));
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

    private static String fetch(String url) throws Exception {
        HttpURLConnection con = (HttpURLConnection) new URL(url).openConnection();
        con.setConnectTimeout(8000);
        con.setReadTimeout(8000);
        con.setRequestProperty("User-Agent", "RideLink");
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
        String pkg = NavReader.findComaps(c);
        Location here = lastLocation(c);
        if (index < 0 || index >= places.size() || pkg == null || here == null || !canOpenApps(c)) return false;
        Places.Place p = places.get(index);
        Uri uri = Uri.parse(String.format(Locale.ROOT,
                "cm://route?sll=%.6f,%.6f&saddr=%s&dll=%.6f,%.6f&daddr=%s&type=bicycle",
                here.getLatitude(), here.getLongitude(), Uri.encode("My position"),
                p.lat, p.lon, Uri.encode(p.name)));
        Intent i = new Intent(Intent.ACTION_VIEW, uri).setPackage(pkg).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            c.startActivity(i);
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not open CoMaps: " + e.getMessage());
            return false;
        }
    }

    /** Open the phone's voice assistant. */
    static boolean assistant(Context c) {
        if (!canOpenApps(c)) return false;
        for (String action : new String[]{Intent.ACTION_VOICE_COMMAND, Intent.ACTION_ASSIST}) {
            try {
                c.startActivity(new Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                return true;
            } catch (RuntimeException ignored) { }
        }
        return false;
    }
}
