package dev.ridelink;

import android.content.Context;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/** The rider's setup as one JSON file. Permissions are never part of it. */
final class Backup {
    private Backup() {}

    private static final String[] SHOWN = {"water", "toilets", "cafe", "charging", "power", "repair", "dock"};

    static JSONObject export(Context c, boolean withPlaces) throws JSONException {
        JSONArray display = new JSONArray().put("turn");
        for (String k : Prefs.displayOrder(c)) if (Prefs.displays(c, k)) display.put(k);
        JSONArray pois = new JSONArray();
        for (String k : SHOWN) if (Prefs.show(c, k)) pois.put(k);
        JSONObject out = new JSONObject().put("ridelink", 1).put("display", display).put("pois", pois)
                .put("distances", new JSONObject()
                        .put("offRoute", Prefs.distance(c, "off_route_m", Prefs.OFF_ROUTE))
                        .put("ahead", Prefs.distance(c, "ahead_m", Prefs.AHEAD))
                        .put("dock", Prefs.distance(c, "dock_m", Prefs.DOCK)))
                .put("autoStart", Prefs.autoStart(c)).put("rideFocus", Prefs.rideFocus(c));
        if (withPlaces) {
            JSONArray places = new JSONArray();
            for (Places.Place p : Places.load(c)) {
                places.put(new JSONObject().put("name", p.name).put("lat", p.lat).put("lon", p.lon));
            }
            out.put("places", places);
        }
        return out;
    }

    /** A checked file, ready to apply. Sections the file doesn't have stay as they are. */
    static final class Plan {
        List<String> display, pois;
        Boolean autoStart, rideFocus;
        JSONObject distances;
        List<Places.Place> places;

        String describe() {
            StringBuilder s = new StringBuilder();
            if (display != null) s.append("On the Kindle: turn").append(display.isEmpty() ? "" : ", ")
                    .append(String.join(", ", display)).append('\n');
            if (pois != null) s.append("Places on the way: ").append(pois.isEmpty() ? "none" : String.join(", ", pois)).append('\n');
            if (distances != null) s.append("Distances: ").append(distances.optInt("offRoute")).append(" m off route, ")
                    .append(distances.optInt("ahead")).append(" m ahead, docks ").append(distances.optInt("dock")).append(" m\n");
            if (autoStart != null) s.append("Start automatically: ").append(autoStart ? "on" : "off").append('\n');
            if (rideFocus != null) s.append("Ride Focus: ").append(rideFocus ? "on" : "off").append('\n');
            if (places != null) {
                s.append("Saved places are replaced by:");
                for (Places.Place p : places) s.append(' ').append(p.name).append(';');
                if (places.isEmpty()) s.append(" none");
            }
            return s.toString().trim();
        }

        void apply(Context c) {
            if (display != null) {
                List<String> order = new ArrayList<>(display);
                for (String k : Prefs.DISPLAY) {
                    Prefs.setDisplays(c, k, display.contains(k));
                    if (!order.contains(k)) order.add(k);
                }
                Prefs.setDisplayOrder(c, order);
            }
            if (pois != null) for (String k : SHOWN) Prefs.setShow(c, k, pois.contains(k));
            if (distances != null) {
                Prefs.setDistance(c, "off_route_m", distances.optInt("offRoute", Prefs.OFF_ROUTE[3]), Prefs.OFF_ROUTE);
                Prefs.setDistance(c, "ahead_m", distances.optInt("ahead", Prefs.AHEAD[3]), Prefs.AHEAD);
                Prefs.setDistance(c, "dock_m", distances.optInt("dock", Prefs.DOCK[3]), Prefs.DOCK);
            }
            if (autoStart != null) Prefs.setAutoStart(c, autoStart);
            if (rideFocus != null) Prefs.setRideFocus(c, rideFocus);
            if (places != null) Places.save(c, places);
        }
    }

    /** Throws if this isn't a RideLink file; unknown entries are ignored. */
    static Plan read(String text) throws JSONException {
        JSONObject in = new JSONObject(text);
        if (in.optInt("ridelink") != 1) throw new JSONException("Not a RideLink backup");
        Plan plan = new Plan();
        if (in.has("display")) plan.display = known(in.getJSONArray("display"), Prefs.DISPLAY);
        if (in.has("pois")) plan.pois = known(in.getJSONArray("pois"), SHOWN);
        if (in.has("distances")) plan.distances = in.getJSONObject("distances");
        if (in.has("autoStart")) plan.autoStart = in.getBoolean("autoStart");
        if (in.has("rideFocus")) plan.rideFocus = in.getBoolean("rideFocus");
        if (in.has("places")) {
            plan.places = new ArrayList<>();
            JSONArray a = in.getJSONArray("places");
            for (int i = 0; i < a.length() && plan.places.size() < Places.MAX; i++) {
                JSONObject p = a.getJSONObject(i);
                double lat = p.getDouble("lat"), lon = p.getDouble("lon");
                if (Math.abs(lat) > 90 || Math.abs(lon) > 180) continue;
                String name = p.getString("name").trim();
                if (name.length() > 40) name = name.substring(0, 40);
                plan.places.add(new Places.Place(name.isEmpty() ? "Place" : name, lat, lon));
            }
        }
        return plan;
    }

    private static List<String> known(JSONArray a, String[] allowed) {
        List<String> out = new ArrayList<>();
        List<String> ok = java.util.Arrays.asList(allowed);
        for (int i = 0; i < a.length(); i++) {
            String k = a.optString(i);
            if (ok.contains(k) && !out.contains(k)) out.add(k);
        }
        return out;
    }
}
