package dev.ridelink;

import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.net.URLEncoder;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** Gets places from OpenStreetMap (Overpass), a little while riding or a whole area on request. */
final class PlaceFetch {
    private PlaceFetch() {}

    private static final String TAG = "RideLink";
    private static final int AREA_M = 10_000, PARKING_M = 5_000, ROUTE_M = 1_000;

    /** Free public servers that welcome apps; the second is for when the first fails. */
    private static final String[] OVERPASS = {"https://ovp.dresel.systems/api/interpreter",
            "https://overpass.private.coffee/api/interpreter"};
    private static volatile int server;

    // The area the rider asked to load, for the Places tab.
    static volatile boolean loading, failed;
    static volatile int step;          // 0 = water and toilets, 1 = food and shops
    static volatile int changes;       // goes up whenever the tab would look different
    private static volatile int run;   // a cancelled run is ignored

    /** "(south,west,north,east)" around a point. */
    static String box(double lat, double lon, int metres) {
        double dy = metres / 111_320.0, dx = metres / (111_320.0 * Math.max(0.2, Math.cos(Math.toRadians(lat))));
        return String.format(Locale.ROOT, "(%.2f,%.2f,%.2f,%.2f)", lat - dy, lon - dx, lat + dy, lon + dx);
    }

    private static String kindOf(JSONObject tags) {
        switch (tags.optString("amenity")) {
            case "drinking_water": return "water";
            case "toilets": return "toilets";
            case "cafe": return "cafe";
            case "charging_station": return "charging";
            case "device_charging_station": return "power";
            case "bicycle_repair_station": return "repair";
            case "compressed_air": return "pump";
            case "shelter": return "shelter";
            case "bicycle_parking": return "parking";
            default:
        }
        switch (tags.optString("shop")) {
            case "bakery": return "bakery";
            case "supermarket": return "market";
            case "bicycle": return "shop";
            default:
        }
        String rail = tags.optString("railway");
        return rail.equals("station") || rail.equals("halt") ? "station" : null;
    }

    static Map<String, List<double[]>> search(String q) throws Exception {
        JSONArray elements = overpass(URLEncoder.encode(q, "UTF-8"));
        Map<String, List<double[]>> byKind = new HashMap<>();
        for (int i = 0; i < elements.length(); i++) {
            JSONObject e = elements.getJSONObject(i), tags = e.optJSONObject("tags");
            JSONObject at = e.has("center") ? e.getJSONObject("center") : e;
            if (tags == null || !at.has("lat")) continue;
            if ("charging_station".equals(tags.optString("amenity")) && !"yes".equals(tags.optString("bicycle"))) continue;
            if ("toilets".equals(tags.optString("amenity")) && tags.optString("access").matches("private|no|customers")) continue;
            String kind = kindOf(tags);
            if (kind == null) continue;
            double[] point = {at.getDouble("lat"), at.getDouble("lon")};
            // A repair stand with a pump counts as both.
            if (kind.equals("repair") && "yes".equals(tags.optString("service:bicycle:pump"))) {
                byKind.computeIfAbsent("pump", k -> new ArrayList<>()).add(point);
            }
            byKind.computeIfAbsent(kind, k -> new ArrayList<>()).add(point);
        }
        return byKind;
    }

    private static JSONArray overpass(String query) throws Exception {
        Exception failure = null;
        for (int i = 0; i < OVERPASS.length; i++) {
            int n = (server + i) % OVERPASS.length;
            try {
                String answer = Extras.fetch(OVERPASS[n] + "?data=" + query, 100_000);
                if (!answer.startsWith("{")) throw new java.io.IOException("not an answer");
                JSONObject reply = new JSONObject(answer);
                // A search that ran out of time or memory is answered with part of the places and a remark.
                if (reply.has("remark")) throw new java.io.IOException("incomplete answer");
                server = n; // start with the one that works next time
                return reply.getJSONArray("elements");
            } catch (Exception e) {
                Log.w(TAG, Uri.parse(OVERPASS[n]).getHost() + ": " + e.getClass().getSimpleName());
                failure = e;
            }
        }
        throw failure;
    }

    /** CoMaps' route line, as [lat, lon]; empty if it can't be read. */
    static List<double[]> route(Context context, String source) {
        List<double[]> points = new ArrayList<>();
        try (Cursor c = context.getContentResolver().query(
                Uri.parse("content://" + NavReader.authority(source) + "/route"), null, null, null, null)) {
            if (c != null) {
                int lat = c.getColumnIndex("lat"), lon = c.getColumnIndex("lon");
                while (lat >= 0 && lon >= 0 && c.moveToNext()) points.add(new double[]{c.getDouble(lat), c.getDouble(lon)});
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not read the route: " + e.getMessage());
        }
        return points;
    }

    static double length(List<double[]> line) {
        double total = 0;
        for (int i = 1; i < line.size(); i++) {
            total += Ride.distance(line.get(i - 1)[0], line.get(i - 1)[1], line.get(i)[0], line.get(i)[1]);
        }
        return total;
    }

    /** Points every 500 m (coarser on long routes, at most 120), to about 100 m. */
    static List<double[]> thin(List<double[]> line) {
        double spacing = Math.max(500, length(line) / 119), walked = 0;
        List<double[]> out = new ArrayList<>();
        for (int i = 0; i < line.size(); i++) {
            double[] p = line.get(i);
            if (i > 0) walked += Ride.distance(line.get(i - 1)[0], line.get(i - 1)[1], p[0], p[1]);
            if (i == 0 || walked >= spacing || i == line.size() - 1) {
                out.add(new double[]{Math.round(p[0] * 1000) / 1000.0, Math.round(p[1] * 1000) / 1000.0});
                walked = 0;
            }
        }
        return out;
    }

    static void cancel() {
        run++;
        loading = false;
        changes++;
    }

    /** Loads (or refreshes) a saved area: a circle, or a corridor along `area.line`. */
    static synchronized void load(Context context, PlaceCache.Area area) {
        if (loading) return;
        loading = true;
        failed = false;
        step = 0;
        changes++;
        int mine = ++run;
        Context app = context.getApplicationContext();
        new Thread(() -> {
            try {
                String near, parking;
                if (area.line != null) {
                    StringBuilder b = new StringBuilder("(around:" + ROUTE_M);
                    for (double[] p : area.line) b.append(String.format(Locale.ROOT, ",%.3f,%.3f", p[0], p[1]));
                    near = parking = b.append(')').toString();
                } else {
                    near = box(area.lat, area.lon, AREA_M);
                    parking = box(area.lat, area.lon, PARKING_M);
                }
                Map<String, List<double[]>> all = search("[out:json][timeout:90];("
                        + "nw[amenity~\"^(drinking_water|toilets|compressed_air|shelter|bicycle_repair_station"
                        + "|charging_station|device_charging_station)$\"]" + near + ";nw[shop=bicycle]" + near + ";"
                        + "nw[railway~\"^(station|halt)$\"]" + near + ";);out center 20000;");
                if (mine != run) return;
                step = 1;
                changes++;
                all.putAll(search("[out:json][timeout:90];(nw[amenity=cafe]" + near + ";"
                        + "nw[shop~\"^(bakery|supermarket)$\"]" + near + ";);out center 20000;"
                        + "nw[amenity=bicycle_parking]" + parking + ";out center 10000;"));
                if (mine != run) return;
                PlaceCache.get(app).put(area.loaded(all, System.currentTimeMillis()));
            } catch (Exception e) {
                if (mine == run) failed = true;
                Log.w(TAG, "Area not loaded: " + e.getClass().getSimpleName());
            } finally {
                if (mine == run) {
                    loading = false;
                    changes++;
                }
            }
        }, "RideLink-area").start();
    }
}
