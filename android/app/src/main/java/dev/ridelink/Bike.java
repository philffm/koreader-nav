package dev.ridelink;

import android.content.Context;
import android.location.Location;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * "My bike": whether the rider is on their own bike or a shared one, and which type. Per bike share
 * network (a city) the choice is remembered. For a shared bike the stations nearby are listed.
 * Looks up only the public CityBikes lists; the rider's position stays on the phone.
 */
final class Bike {
    private static final String TAG = "RideLink";
    private static final double NEAR_M = 1500;

    private static volatile String network;     // CityBikes id near the rider, "" = none, null = not asked
    private static volatile String city = "";
    private static volatile double netLat, netLon;
    private static long networkAskedAt;
    private static volatile JSONArray stations;
    private static long stationsAskedAt;
    private static volatile long stationsAt;
    private static volatile JSONArray listed = new JSONArray(); // what the reader was last shown, with positions

    private Bike() {}

    /** Own or shared, from this city's memory first. "" = not chosen. */
    static String kind(Context c) {
        String net = network;
        if (net != null && !net.isEmpty()) {
            String remembered = Prefs.bikeCity(c, net);
            if (!remembered.isEmpty()) return remembered;
        }
        return Prefs.bikeKind(c);
    }

    static void update(Context c, JSONObject state, Location here, long now) throws JSONException {
        String kind = kind(c);
        JSONObject out = new JSONObject().put("kind", kind).put("type", Prefs.bikeType(c));
        if (here != null && now - here.getTime() < 6 * 3_600_000L) look(here, now);
        String net = network;
        if (net != null && !net.isEmpty()) {
            out.put("shared_here", true).put("city", city);
            JSONArray apps = new JSONArray();
            for (String[] a : Extras.routeApps(c)) apps.put(new JSONObject().put("id", a[0]).put("name", a[1]));
            out.put("apps", apps);
            out.put("remember", !Prefs.bikeCity(c, net).isEmpty());
        }
        if (here != null && "shared".equals(kind) && net != null && !net.isEmpty()) near(out, here, net, now);
        state.put("bike", out);
    }

    private static void look(Location here, long now) {
        if (network != null && Ride.distance(here.getLatitude(), here.getLongitude(), netLat, netLon) < 8000) return;
        if (now - networkAskedAt < 60_000) return;
        networkAskedAt = now;
        double lat = here.getLatitude(), lon = here.getLongitude();
        new Thread(() -> {
            try {
                JSONArray all = new JSONObject(Extras.fetch("https://api.citybik.es/v2/networks?fields=id,location"))
                        .getJSONArray("networks");
                String id = "", name = "";
                double best = 20_000, bl = 0, bo = 0;
                for (int i = 0; i < all.length(); i++) {
                    JSONObject n = all.getJSONObject(i), at = n.getJSONObject("location");
                    double d = Ride.distance(lat, lon, at.optDouble("latitude"), at.optDouble("longitude"));
                    if (d < best) {
                        best = d; id = n.getString("id"); name = at.optString("city", "");
                        bl = at.optDouble("latitude"); bo = at.optDouble("longitude");
                    }
                }
                if (!id.equals(network)) stations = null;
                city = name; netLat = id.isEmpty() ? lat : bl; netLon = id.isEmpty() ? lon : bo;
                network = id;
            } catch (Exception e) {
                Log.w(TAG, "Bike network lookup failed: " + e.getMessage());
            }
        }, "RideLink-bike-net").start();
    }

    private static void near(JSONObject out, Location here, String net, long now) throws JSONException {
        if (now - stationsAskedAt > 60_000) {
            stationsAskedAt = now;
            new Thread(() -> {
                try {
                    stations = new JSONObject(Extras.fetch("https://api.citybik.es/v2/networks/" + net
                            + "?fields=stations")).getJSONObject("network").getJSONArray("stations");
                    stationsAt = System.currentTimeMillis();
                } catch (Exception e) {
                    Log.w(TAG, "Station lookup failed: " + e.getMessage());
                }
            }, "RideLink-bike-stations").start();
        }
        JSONArray all = stations;
        if (all == null) return;
        List<JSONObject> list = new ArrayList<>();
        for (int i = 0; i < all.length(); i++) {
            JSONObject s = all.getJSONObject(i);
            double d = Ride.distance(here.getLatitude(), here.getLongitude(), s.optDouble("latitude"), s.optDouble("longitude"));
            if (d > NEAR_M) continue;
            if (s.optInt("free_bikes", 0) == 0 && s.optInt("empty_slots", 0) == 0) continue; // nothing to use
            list.add(new JSONObject().put("id", s.optString("id")).put("name", clean(s.optString("name", "Station")))
                    .put("lat", s.optDouble("latitude")).put("lon", s.optDouble("longitude"))
                    .put("bikes", s.optInt("free_bikes", 0)).put("free", s.optInt("empty_slots", 0))
                    .put("m", Math.round(d / 10) * 10));
        }
        // Stations with a bike first, nearest first; the empty ones only after those.
        list.sort((x, y) -> {
            int empty = Boolean.compare(x.optInt("bikes") == 0, y.optInt("bikes") == 0);
            return empty != 0 ? empty : Integer.compare(x.optInt("m"), y.optInt("m"));
        });
        JSONArray top = new JSONArray(), served = new JSONArray(); // served: without positions
        for (int i = 0; i < Math.min(2, list.size()); i++) {
            top.put(list.get(i));
            JSONObject copy = new JSONObject(list.get(i).toString());
            copy.remove("lat");
            copy.remove("lon");
            served.put(copy);
        }
        listed = top;
        if (served.length() > 0) out.put("near", served);
        else out.put("none_near", true);
    }

    /** "011_PZA_AYTO_CON_CALLE" -> "Pza Ayto Con Calle": no running number, no underscores, not all capitals. */
    static String clean(String raw) {
        String t = raw.replaceFirst("^\\s*\\d+\\s*[_.\\-:]\\s*", "").replace('_', ' ').replaceAll("\\s+", " ").trim();
        if (t.isEmpty()) return raw;
        if (!t.equals(t.toUpperCase(Locale.ROOT))) return t;
        StringBuilder sb = new StringBuilder();
        for (String w : t.toLowerCase(Locale.ROOT).split(" ")) {
            if (w.isEmpty()) continue;
            if (sb.length() > 0) sb.append(' ');
            sb.append(Character.toUpperCase(w.charAt(0))).append(w.substring(1));
        }
        return sb.toString();
    }

    /** "kind/own|shared", "type/<t>", "remember/on|off". */
    static boolean command(Context c, String path) {
        String[] p = path.split("/", 2);
        if (p.length < 2) return false;
        switch (p[0]) {
            case "kind":
                if (!p[1].equals("own") && !p[1].equals("shared")) return false;
                Prefs.setBikeKind(c, p[1]);
                String net = network;
                if (net != null && !net.isEmpty() && !Prefs.bikeCity(c, net).isEmpty()) Prefs.setBikeCity(c, net, p[1]);
                return true;
            case "go": {
                String[] q = p[1].split("/", 2); // "<id>" or "<id>/<app>"
                JSONArray l = listed;
                for (int i = 0; i < l.length(); i++) {
                    JSONObject d = l.optJSONObject(i);
                    if (d != null && d.optString("id").equals(q[0])) {
                        return Extras.routeTo(c, d.optDouble("lat"), d.optDouble("lon"), d.optString("name"),
                                q.length > 1 ? q[1] : "", true); // on foot: the bike is picked up there
                    }
                }
                return false;
            }
            case "type":
                Prefs.setBikeType(c, p[1]);
                return Prefs.bikeType(c).equals(p[1]);
            case "remember": {
                String n = network;
                if (n == null || n.isEmpty()) return false;
                Prefs.setBikeCity(c, n, p[1].equals("on") ? Prefs.bikeKind(c) : "");
                return true;
            }
            default: return false;
        }
    }
}
