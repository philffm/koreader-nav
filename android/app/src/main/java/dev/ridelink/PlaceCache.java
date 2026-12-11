package dev.ridelink;

import android.content.Context;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;

/**
 * Places already looked up, kept on the phone for two weeks, so a known area works
 * without asking the server again (or when it's overloaded). Never leaves the phone.
 */
final class PlaceCache {
    static final long FRESH_MS = 14L * 24 * 60 * 60_000;
    private static final int MAX_AUTO = 20, MAX_SAVED = 10;

    /** One looked-up area; never changed once shared between threads. */
    static final class Area {
        final double lat, lon;
        final long at;
        final boolean essentials, food;
        final Map<String, List<double[]>> places;
        boolean saved;       // asked for by the rider: kept until deleted
        String name = "";
        List<double[]> line; // along a route, else a circle around lat/lon

        Area(double lat, double lon, long at) {
            this(lat, lon, at, false, false, new HashMap<>());
        }

        private Area(double lat, double lon, long at, boolean essentials, boolean food, Map<String, List<double[]>> places) {
            this.lat = lat;
            this.lon = lon;
            this.at = at;
            this.essentials = essentials;
            this.food = food;
            this.places = places;
        }

        /** An area the rider wants to keep, before its places are loaded. */
        static Area saved(String name, double lat, double lon, List<double[]> line) {
            Area a = new Area(lat, lon, 0);
            a.saved = true;
            a.name = name;
            a.line = line;
            return a;
        }

        Area loaded(Map<String, List<double[]>> all, long now) {
            Area a = new Area(lat, lon, now, true, true, all);
            a.saved = saved;
            a.name = name;
            a.line = line;
            return a;
        }

        Area with(Map<String, List<double[]>> more, boolean isEssentials) {
            Map<String, List<double[]>> all = new HashMap<>(places);
            all.putAll(more);
            return new Area(lat, lon, at, essentials || isEssentials, food || !isEssentials, all);
        }

        boolean complete() { return essentials && food; }

        /** Whether everything within reach of this spot is in here. */
        boolean covers(double atLat, double atLon) {
            if (line != null) {
                for (double[] p : line) if (Ride.distance(atLat, atLon, p[0], p[1]) <= 800) return true;
                return false;
            }
            return Ride.distance(atLat, atLon, lat, lon) <= (saved ? 8500 : 1000);
        }

        int count() {
            int n = 0;
            for (List<double[]> l : places.values()) n += l.size();
            return n;
        }
    }

    private static PlaceCache shared;
    private final File file;
    private volatile List<Area> areas;

    static synchronized PlaceCache get(Context c) {
        if (shared == null) shared = new PlaceCache(c.getApplicationContext());
        return shared;
    }

    private PlaceCache(Context c) {
        file = new File(c.getFilesDir(), "places-cache.json");
        areas = load();
    }

    /** A saved area that covers this spot, else the closest recent lookup within 2 km, or null. */
    Area near(double lat, double lon, long now) {
        for (Area a : areas) if (a.saved && a.covers(lat, lon)) return a;
        Area best = null;
        double bestM = 2000;
        for (Area a : areas) {
            if (a.saved) continue;
            double d = Ride.distance(lat, lon, a.lat, a.lon);
            if (d <= bestM && now - a.at < FRESH_MS) {
                best = a;
                bestM = d;
            }
        }
        return best;
    }

    List<Area> savedAreas() {
        List<Area> out = new ArrayList<>();
        for (Area a : areas) if (a.saved) out.add(a);
        return out;
    }

    private static boolean same(Area a, Area b) {
        return a.saved == b.saved && a.lat == b.lat && a.lon == b.lon && (a.line == null) == (b.line == null);
    }

    synchronized void put(Area area) {
        List<Area> next = new ArrayList<>();
        next.add(area);
        int auto = area.saved ? 0 : 1, saved = area.saved ? 1 : 0;
        for (Area a : areas) {
            if (same(a, area)) continue;
            if (a.saved ? saved++ < MAX_SAVED : auto++ < MAX_AUTO) next.add(a);
        }
        areas = next;
        write();
    }

    synchronized void remove(Area area) {
        List<Area> next = new ArrayList<>(areas);
        next.removeIf(a -> same(a, area));
        areas = next;
        write();
    }

    private static JSONArray flat(List<double[]> points) throws org.json.JSONException {
        JSONArray out = new JSONArray();
        for (double[] p : points) out.put(p[0]).put(p[1]);
        return out;
    }

    private static List<double[]> points(JSONArray flat) throws org.json.JSONException {
        List<double[]> list = new ArrayList<>();
        for (int j = 0; j + 1 < flat.length(); j += 2) list.add(new double[]{flat.getDouble(j), flat.getDouble(j + 1)});
        return list;
    }

    private void write() {
        try {
            JSONArray out = new JSONArray();
            for (Area a : areas) {
                JSONObject kinds = new JSONObject();
                for (Map.Entry<String, List<double[]>> e : a.places.entrySet()) kinds.put(e.getKey(), flat(e.getValue()));
                JSONObject o = new JSONObject().put("lat", a.lat).put("lon", a.lon).put("at", a.at)
                        .put("essentials", a.essentials).put("food", a.food).put("saved", a.saved)
                        .put("name", a.name).put("kinds", kinds);
                if (a.line != null) o.put("line", flat(a.line));
                out.put(o);
            }
            Files.write(file.toPath(), out.toString().getBytes(StandardCharsets.UTF_8));
        } catch (Exception e) {
            Log.w("RideLink", "Could not save places: " + e.getMessage());
        }
    }

    private List<Area> load() {
        List<Area> out = new ArrayList<>();
        try {
            if (!file.exists()) return out;
            JSONArray in = new JSONArray(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
            for (int i = 0; i < in.length(); i++) {
                JSONObject a = in.getJSONObject(i), kinds = a.getJSONObject("kinds");
                Map<String, List<double[]>> places = new HashMap<>();
                for (Iterator<String> it = kinds.keys(); it.hasNext(); ) {
                    String kind = it.next();
                    places.put(kind, points(kinds.getJSONArray(kind)));
                }
                Area area = new Area(a.getDouble("lat"), a.getDouble("lon"), a.getLong("at"),
                        a.getBoolean("essentials"), a.getBoolean("food"), places);
                area.saved = a.optBoolean("saved");
                area.name = a.optString("name");
                if (a.has("line")) area.line = points(a.getJSONArray("line"));
                out.add(area);
            }
        } catch (Exception e) {
            Log.w("RideLink", "Could not read saved places: " + e.getMessage());
        }
        return out;
    }
}
