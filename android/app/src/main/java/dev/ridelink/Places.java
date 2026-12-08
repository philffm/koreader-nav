package dev.ridelink;

import android.content.Context;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Saved places (Home, Work…) that the e-reader can start a route to. */
final class Places {
    private Places() {}

    static final int MAX = 6;

    static final class Place {
        final String name;
        final double lat, lon;
        Place(String name, double lat, double lon) { this.name = name; this.lat = lat; this.lon = lon; }
    }

    static List<Place> load(Context c) {
        List<Place> out = new ArrayList<>();
        try {
            JSONArray a = new JSONArray(c.getSharedPreferences("ridelink", Context.MODE_PRIVATE).getString("places", "[]"));
            for (int i = 0; i < a.length(); i++) {
                JSONObject o = a.getJSONObject(i);
                out.add(new Place(o.getString("name"), o.getDouble("lat"), o.getDouble("lon")));
            }
        } catch (JSONException ignored) { }
        return out;
    }

    static void save(Context c, List<Place> places) {
        JSONArray a = new JSONArray();
        try {
            for (Place p : places) a.put(new JSONObject().put("name", p.name).put("lat", p.lat).put("lon", p.lon));
        } catch (JSONException ignored) { }
        c.getSharedPreferences("ridelink", Context.MODE_PRIVATE).edit().putString("places", a.toString()).apply();
    }

    /** Names only, for the e-reader. */
    static JSONArray names(Context c) {
        JSONArray a = new JSONArray();
        for (Place p : load(c)) a.put(p.name);
        return a;
    }

    // ---- Reading a place from shared text ----

    private static final String[] GE0_PREFIXES = {
            "https://comaps.at/", "http://comaps.at/", "comaps://", "cm://", "ge0://", "http://ge0.me/", "https://ge0.me/",
            "https://omaps.app/", "http://omaps.app/", "om://",
    };
    private static final String BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    private static final int MAX_POINT_BYTES = 10, MAX_COORD_BITS = MAX_POINT_BYTES * 3;
    private static final Pattern LAT_LON = Pattern.compile("(-?\\d{1,2}\\.\\d{3,})\\s*,\\s*(-?\\d{1,3}\\.\\d{3,})");
    private static final Pattern URL = Pattern.compile("\\S+");

    /** A place from text shared by CoMaps (its short link), a geo: link, or "lat, lon". Null if none found. */
    static Place parse(String text) {
        if (text == null) return null;
        Matcher words = URL.matcher(text);
        while (words.find()) {
            String w = words.group();
            for (String prefix : GE0_PREFIXES) {
                if (w.startsWith(prefix)) {
                    Place p = decodeGe0(w.substring(prefix.length()));
                    if (p != null) return p;
                }
            }
        }
        Matcher m = LAT_LON.matcher(text);
        if (m.find()) {
            double lat = Double.parseDouble(m.group(1)), lon = Double.parseDouble(m.group(2));
            if (Math.abs(lat) <= 90 && Math.abs(lon) <= 180) return new Place("", lat, lon);
        }
        return null;
    }

    /** CoMaps/Organic Maps short link: zoom char, 9 chars of interleaved lat/lon bits, then /Name. */
    static Place decodeGe0(String s) {
        if (s.length() < 10) return null;
        int lat = 0, lon = 0, shift = MAX_COORD_BITS - 3;
        String coords = s.substring(1, 10);
        for (int i = 0; i < coords.length(); i++, shift -= 3) {
            int a = BASE64.indexOf(coords.charAt(i));
            if (a < 0) return null;
            int lat1 = ((a >> 5) & 1) << 2 | ((a >> 3) & 1) << 1 | ((a >> 1) & 1);
            int lon1 = ((a >> 4) & 1) << 2 | ((a >> 2) & 1) << 1 | (a & 1);
            lat |= lat1 << shift;
            lon |= lon1 << shift;
        }
        double middle = 1 << (3 * (MAX_POINT_BYTES - coords.length()) - 1);
        int max = (1 << MAX_COORD_BITS) - 1;
        double latD = (lat + middle) / max * 180 - 90;
        double lonD = (lon + middle) / (max + 1.0) * 360.0 - 180;
        String name = "";
        if (s.length() > 11 && s.charAt(10) == '/') {
            try {
                name = URLDecoder.decode(s.substring(11), StandardCharsets.UTF_8.name());
            } catch (Exception ignored) { }
            // ge0 swaps spaces and underscores.
            StringBuilder b = new StringBuilder(name);
            for (int i = 0; i < b.length(); i++) {
                char ch = b.charAt(i);
                if (ch == '_') b.setCharAt(i, ' ');
                else if (ch == ' ') b.setCharAt(i, '_');
            }
            name = b.toString().trim();
        }
        return new Place(name, latD, lonD);
    }
}
