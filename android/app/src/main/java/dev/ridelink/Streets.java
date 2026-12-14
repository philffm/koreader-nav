package dev.ridelink;

import android.content.Context;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.net.URLEncoder;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * The streets around the rider, for readers that draw a map (Palm OS). OpenStreetMap through Overpass, like the
 * places; the position is rounded to about 100 m, one request when you have moved a few hundred metres.
 */
final class Streets {
    private Streets() {}

    private static final String TAG = "RideLink";
    private static final int RADIUS_M = 700, MOVE_M = 250, MAX_AGE_MS = 15 * 60_000, RETRY_MS = 60_000;
    private static final String KINDS = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|pedestrian|cycleway|path|track";
    private static final String MAJOR = "motorway|trunk|primary|secondary|tertiary";

    /** One street: its points as lat, lon pairs. */
    static final class Way {
        final boolean major;
        final double[] pts;
        Way(boolean major, double[] pts) { this.major = major; this.pts = pts; }
    }

    private static volatile List<Way> ways = new ArrayList<>();
    private static volatile double atLat, atLon;
    private static volatile long fetchedAt, triedAt;
    private static volatile boolean busy;

    /** Make sure there are streets around this position; fetches in the background when needed. */
    static void want(double lat, double lon) {
        long now = System.currentTimeMillis();
        boolean have = fetchedAt > 0 && now - fetchedAt < MAX_AGE_MS && Ride.distance(lat, lon, atLat, atLon) < MOVE_M;
        if (have || busy || now - triedAt < RETRY_MS) return;
        busy = true;
        triedAt = now;
        double cLat = Math.round(lat * 1000) / 1000.0, cLon = Math.round(lon * 1000) / 1000.0;
        new Thread(() -> {
            try {
                String q = String.format(Locale.ROOT, "[out:json][timeout:25];way[highway~\"^(%s)$\"](around:%d,%.3f,%.3f);out geom 600;",
                        KINDS, RADIUS_M, cLat, cLon);
                JSONArray elements = PlaceFetch.overpass(URLEncoder.encode(q, "UTF-8"));
                List<Way> found = new ArrayList<>();
                for (int i = 0; i < elements.length(); i++) {
                    JSONObject e = elements.getJSONObject(i);
                    JSONArray g = e.optJSONArray("geometry");
                    JSONObject tags = e.optJSONObject("tags");
                    if (g == null || g.length() < 2) continue;
                    double[] pts = new double[g.length() * 2];
                    for (int j = 0; j < g.length(); j++) {
                        pts[2 * j] = g.getJSONObject(j).getDouble("lat");
                        pts[2 * j + 1] = g.getJSONObject(j).getDouble("lon");
                    }
                    String kind = tags == null ? "" : tags.optString("highway");
                    found.add(new Way(MAJOR.contains(kind) && !kind.isEmpty(), pts));
                }
                ways = found;
                atLat = cLat;
                atLon = cLon;
                fetchedAt = System.currentTimeMillis();
                Log.i(TAG, "Streets: " + found.size() + " ways");
            } catch (Exception e) {
                Log.w(TAG, "Streets not loaded: " + e.getClass().getSimpleName());
            } finally {
                busy = false;
            }
        }, "RideLink-streets").start();
    }

    static List<Way> ways() { return ways; }
}
