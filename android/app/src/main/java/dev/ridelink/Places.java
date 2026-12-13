package dev.ridelink;

import android.content.Context;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.net.HttpURLConnection;
import java.net.URL;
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

    // ---- Google Maps links: the coordinates are in where the short link leads ----

    // Only Google's own addresses: "google.evil.com" must not pass, so the ending is spelled out.
    private static final String GOOGLE_END = "google\\.(?:com|[a-z]{2}|co\\.[a-z]{2}|com\\.[a-z]{2})";
    private static final Pattern GOOGLE_HOST = Pattern.compile("^https://(?:maps\\.app\\.goo\\.gl|goo\\.gl|(?:www\\.|maps\\.|consent\\.)?"
            + GOOGLE_END + ")/.*");
    private static final Pattern AT = Pattern.compile("@(-?\\d{1,2}\\.\\d+),(-?\\d{1,3}\\.\\d+)");
    private static final Pattern BANG = Pattern.compile("!3d(-?\\d{1,2}\\.\\d+)!4d(-?\\d{1,3}\\.\\d+)");
    private static final Pattern QUERY = Pattern.compile("[?&](?:q|ll|destination|daddr)=(-?\\d{1,2}\\.\\d+)(?:,|%2C)(-?\\d{1,3}\\.\\d+)");
    private static final Pattern PLACE_NAME = Pattern.compile("/maps/place/([^/@?]+)");

    /** A Google Maps link in shared text, or null. */
    static String googleLink(String text) {
        if (text == null) return null;
        Matcher words = URL.matcher(text);
        while (words.find()) {
            if (GOOGLE_HOST.matcher(words.group()).matches()) return words.group();
        }
        return null;
    }

    /** Coordinates (and the name, if the address has one) written in a Google Maps address; null if none. */
    static Place fromGoogleAddress(String address) {
        String decoded = address;
        try { decoded = URLDecoder.decode(address, "UTF-8"); } catch (Exception ignored) { }
        double[] c = null;
        for (Pattern pattern : new Pattern[]{BANG, AT, QUERY}) {
            Matcher m = pattern.matcher(decoded);
            if (!m.find()) m = pattern.matcher(address);
            if (m.find()) {
                double lat = Double.parseDouble(m.group(1)), lon = Double.parseDouble(m.group(2));
                if (Math.abs(lat) <= 90 && Math.abs(lon) <= 180) { c = new double[]{lat, lon}; break; }
            }
        }
        if (c == null) return null;
        Matcher n = PLACE_NAME.matcher(address);
        String name = "";
        if (n.find()) {
            try { name = URLDecoder.decode(n.group(1), "UTF-8"); } catch (Exception ignored) { }
        }
        return new Place(name, c[0], c[1]);
    }

    // Where a page itself says the place is: the preview picture's centre, a "ll" parameter.
    private static final Pattern PAGE_CENTER = Pattern.compile("center=(-?\\d{1,2}\\.\\d+)(?:%2C|,)(-?\\d{1,3}\\.\\d+)");
    private static final String BROWSER = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36";

    /** A place from the text of a Google Maps page, or null. */
    static Place fromPage(String html) {
        for (Pattern pattern : new Pattern[]{PAGE_CENTER, BANG, AT, QUERY}) {
            Matcher m = pattern.matcher(html);
            if (m.find()) {
                double lat = Double.parseDouble(m.group(1)), lon = Double.parseDouble(m.group(2));
                if (Math.abs(lat) <= 90 && Math.abs(lon) <= 180) return new Place("", lat, lon);
            }
        }
        return null;
    }

    /**
     * Follow a Google Maps short link (a few redirects, Google addresses only) to the
     * coordinates it ends at: in the address, or in the page it ends on. Blocks on the
     * network: not for the main thread. Logs each step with the server's name only.
     */
    static Place resolveGoogle(String link) {
        String next = link;
        for (int hop = 0; hop < 6 && next != null; hop++) {
            Place found = fromGoogleAddress(next);
            if (found != null) {
                android.util.Log.i("RideLink", "Share: coordinates in the address at step " + hop);
                return found;
            }
            if (!GOOGLE_HOST.matcher(next).matches()) {
                android.util.Log.i("RideLink", "Share: step " + hop + " leaves Google, stopped");
                return null; // never follow a redirect off Google
            }
            HttpURLConnection con = null;
            try {
                con = (HttpURLConnection) new URL(next).openConnection();
                con.setInstanceFollowRedirects(false);
                con.setConnectTimeout(6000);
                con.setReadTimeout(8000);
                con.setRequestProperty("User-Agent", BROWSER);
                con.setRequestProperty("Accept-Language", "en");
                int code = con.getResponseCode();
                String location = con.getHeaderField("Location");
                android.util.Log.i("RideLink", "Share: step " + hop + " " + new URL(next).getHost() + " -> " + code
                        + (location != null ? " redirect to " + new URL(new URL(next), location).getHost() : ""));
                if (code / 100 == 3 && location != null) {
                    next = location.startsWith("/") ? new URL(new URL(next), location).toString() : location;
                    continue;
                }
                if (code == 200) {
                    StringBuilder body = new StringBuilder();
                    try (java.io.BufferedReader in = new java.io.BufferedReader(new java.io.InputStreamReader(con.getInputStream(), "UTF-8"))) {
                        char[] buf = new char[8192];
                        int n;
                        while ((n = in.read(buf)) > 0 && body.length() < 3_000_000) body.append(buf, 0, n);
                    }
                    String text = body.toString();
                    Place page = fromPage(text);
                    android.util.Log.i("RideLink", "Share: page of " + text.length() + " characters, place "
                            + (page != null ? "found" : "not found") + "; has center= " + text.contains("center=")
                            + ", staticmap " + text.contains("staticmap") + ", !3d " + text.contains("!3d")
                            + ", /@ " + text.contains("/@") + ", og:image " + text.contains("og:image")
                            + ", APP_INITIALIZATION_STATE " + text.contains("APP_INITIALIZATION_STATE"));
                    // The address this ended on, with letters and digits masked: only its shape.
                    android.util.Log.i("RideLink", "Share: ended on " + new URL(next).getPath().replaceAll("[A-Za-z]", "a")
                            .replaceAll("[0-9]", "9").replaceAll("a+", "a").replaceAll("9+", "9")
                            + (new URL(next).getQuery() != null ? "?q" : ""));
                    if (page != null) return page;
                    Matcher n = PLACE_NAME.matcher(next);
                    if (n.find()) {
                        try { return new Place(URLDecoder.decode(n.group(1).replace('+', ' '), "UTF-8"), Double.NaN, Double.NaN); }
                        catch (Exception ignored) { }
                    }
                    return null;
                }
                return null;
            } catch (Exception e) {
                android.util.Log.w("RideLink", "Share: " + e.getClass().getSimpleName());
                return null;
            } finally {
                if (con != null) con.disconnect();
            }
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

    /** First match for a written address from OpenStreetMap's Nominatim, or null. Blocks on the network. */
    static Place geocode(String query) {
        try {
            String url = "https://nominatim.openstreetmap.org/search?format=json&limit=1&q=" + java.net.URLEncoder.encode(query, "UTF-8");
            org.json.JSONArray hits = new org.json.JSONArray(Extras.fetch(url));
            if (hits.length() == 0) return null;
            org.json.JSONObject hit = hits.getJSONObject(0);
            return new Place("", hit.getDouble("lat"), hit.getDouble("lon"));
        } catch (Exception e) {
            android.util.Log.w("RideLink", "Share: address lookup failed, " + e.getClass().getSimpleName());
            return null;
        }
    }
}
