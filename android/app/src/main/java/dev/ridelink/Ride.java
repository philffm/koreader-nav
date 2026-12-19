package dev.ridelink;

import android.content.Context;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
import android.os.Looper;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;
import java.util.List;
import java.util.Locale;

/**
 * What matters while riding, beyond the next turn: speed and heading, useful places
 * on the way, free bike docks at the destination, and a summary at the end.
 * Used from RideLinkService's worker thread only; downloads run on their own threads.
 */
final class Ride {
    private static final String TAG = "RideLink";

    private static final double AHEAD_MAX_M = 600;   // without a route line
    private static final double DOCKS_FROM_M = 500;   // the list of docks appears this close to the goal
    private static final long SUMMARY_MS = 3 * 60_000;

    private final Context context;
    private final Looper looper;

    private Location fix;
    private double heading = -1;
    private long headingAt;
    private volatile long placesWantedUntil;       // the place button was tapped on the e-reader
    private final Map<String, Integer> shownDir = new HashMap<>();
    private boolean offPath;
    private Frame frame; // where the route preview was drawn from, for placing things on it
    private boolean listening;

    // Current trip.
    private boolean riding;
    private long startedAt;
    private double metres, lastRemaining = -1;
    private JSONObject summary;
    private long summaryAt;

    // CoMaps' route line, as [lat, lon].
    private List<double[]> route = new ArrayList<>();
    private long routeReadAt;

    // Downloads.
    private volatile Map<String, List<double[]>> places = new HashMap<>(); // kind -> [lat, lon]
    private final PlaceCache cache;
    private List<double[]> nearbyParking;
    private volatile boolean fetching;
    private volatile int failures;
    private volatile long lastTryAt, nextTryAt;
    private volatile String bikeNetwork;       // CityBikes id, "" = none nearby
    private long networkAskedAt;
    private volatile JSONArray stations;
    private long stationsAskedAt;
    private volatile long stationsAt;
    private volatile JSONArray listedDocks = new JSONArray(); // what the e-reader was last shown

    private final LocationListener listener = new LocationListener() {
        @Override public void onLocationChanged(Location l) { moved(l); }
        @Override public void onProviderEnabled(String p) { }
        @Override public void onProviderDisabled(String p) { }
        @Override public void onStatusChanged(String p, int s, Bundle b) { }
    };

    Ride(Context context, Looper looper) {
        this.context = context;
        this.looper = looper;
        this.cache = PlaceCache.get(context);
    }

    private void listen(boolean on) {
        LocationManager lm = context.getSystemService(LocationManager.class);
        try {
            if (on && !listening && Extras.hasLocation(context)) {
                lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 2000, 3, listener, looper);
                listening = true;
            } else if (!on && listening) {
                lm.removeUpdates(listener);
                listening = false;
            }
        } catch (SecurityException | IllegalArgumentException e) {
            Log.w(TAG, "No GPS updates: " + e.getMessage());
        }
    }

    private void moved(Location l) {
        if (l.hasAccuracy() && l.getAccuracy() > 40) return;
        if (riding && fix != null) {
            double step = fix.distanceTo(l);
            // Ignore jitter while standing and jumps from a lost signal.
            if (step > 3 && step < 200) metres += step;
        }
        if (l.hasBearing() && l.hasSpeed() && l.getSpeed() > 1.5f) {
            heading = l.getBearing();
            headingAt = l.getTime();
        }
        fix = l;
    }

    void stop() { listen(false); }

    /** The rider asked for places: look them up for a while, even with automatic places off. */
    void wantPlaces() {
        long now = System.currentTimeMillis();
        placesWantedUntil = now + 2 * 60_000;
        if (now - lastTryAt > 60_000) nextTryAt = 0; // a person asked: one try despite the back-off
    }

    /** Add the ride fields to the state that is about to be served. */
    void update(JSONObject state, boolean navigating) throws JSONException {
        long now = System.currentTimeMillis();
        boolean wanted = now < placesWantedUntil;
        listen(navigating || wanted);
        trip(state, navigating, now);

        boolean fresh = fix != null && now - fix.getTime() < 10_000;
        if (navigating && fresh && fix.hasSpeed()) state.put("speed_kmh", Math.round(fix.getSpeed() * 3.6f));
        if (navigating && heading >= 0) state.put("heading", Math.round(heading));

        Location here = fresh ? fix : Extras.lastLocation(context);
        if (here != null) {
            // Rounded: only used to work out sunset.
            state.put("sun_lat", Math.round(here.getLatitude() * 10) / 10.0);
            state.put("sun_lon", Math.round(here.getLongitude() * 10) / 10.0);
        }
        if (Extras.wind() != null) state.put("wind", Extras.wind());
        if (summary != null && now - summaryAt < SUMMARY_MS && !navigating) state.put("arrival", summary);

        boolean auto = navigating && Prefs.displays(context, "pois");
        if (navigating) readRoute(state, now);
        frame = null;
        if (navigating && Prefs.displays(context, "map")) {
            // A fix from the last half minute; else CoMaps' own distance left tells where we are
            // (an app started in the background gets no GPS from Android).
            Location at = fix != null && now - fix.getTime() < 30_000 ? fix : Extras.lastLocation(context);
            if (at != null && now - at.getTime() > 30_000) at = null;
            path(state, at, now);
        }
        // Not every CoMaps build says where the route ends; the end of its line does.
        boolean guessed = navigating && !state.has("dest_lat") && route.size() > 1;
        if (guessed) {
            double[] end = route.get(route.size() - 1);
            state.put("dest_lat", end[0]).put("dest_lon", end[1]);
        }
        if (navigating && fresh && Prefs.elevation(context)) elevation(state, now);
        // Standing still gives no new fixes, but the place we're at is still right.
        Location spot = fix != null && now - fix.getTime() < 5 * 60_000 ? fix : Extras.lastLocation(context);
        if ((auto || wanted) && spot != null) pois(state, spot, now, auto);
        Places.Place waiting = Pending.get();
        if (waiting != null) {
            String id = placeId("pending" + Pending.stamp(), new double[]{waiting.lat, waiting.lon});
            String label = waiting.name.isEmpty() ? "Shared place" : waiting.name;
            placeNames.put(id, label);
            JSONArray apps = new JSONArray();
            for (String[] a : Extras.routeApps(context)) apps.put(new JSONObject().put("id", a[0]).put("name", a[1]));
            state.put("pending", new JSONObject().put("id", id).put("name", label).put("apps", apps));
        }
        Bike.update(context, state, here, now);
        if (auto && Prefs.show(context, "dock") && !"own".equals(Bike.kind(context))) docks(state, now);
        else if (navigating) dockLog("switched off in the Display tab");
        if (guessed) { // only used here: coordinates are not served
            state.remove("dest_lat");
            state.remove("dest_lon");
        }
    }

    private void trip(JSONObject state, boolean navigating, long now) throws JSONException {
        if (navigating) {
            if (!riding) {
                riding = true;
                startedAt = now;
                metres = 0;
                summary = null;
            }
            double left = metresIn(state.optString("dist_to_target"));
            if (left >= 0) lastRemaining = left;
        } else if (riding) {
            riding = false;
            long minutes = Math.round((now - startedAt) / 60_000.0);
            if (metres > 200 && minutes > 0) {
                double km = metres / 1000;
                summary = new JSONObject()
                        .put("km", Math.round(km * 10) / 10.0)
                        .put("min", minutes)
                        .put("kmh", Math.round(km / (minutes / 60.0)))
                        .put("arrived", lastRemaining >= 0 && lastRemaining < 150);
                summaryAt = now;
            }
            lastRemaining = -1;
            route = new ArrayList<>();
        }
    }

    /** "8.4 km" or "350 m" in metres, or -1. */
    static double metresIn(String distance) {
        if (distance == null) return -1;
        String s = distance.replace(' ', ' ').replace(' ', ' ').trim().replace(',', '.');
        try {
            if (s.endsWith("km")) return Double.parseDouble(s.substring(0, s.length() - 2).trim()) * 1000;
            if (s.endsWith("m")) return Double.parseDouble(s.substring(0, s.length() - 1).trim());
        } catch (NumberFormatException ignored) { }
        return -1;
    }

    private void readRoute(JSONObject state, long now) {
        String source = state.optString("source");
        if (!source.startsWith("app.comaps")) {
            route = new ArrayList<>();
            return;
        }
        if (now - routeReadAt < 20_000) return;
        routeReadAt = now;
        List<double[]> points = PlaceFetch.route(context, source);
        // CoMaps sometimes answers with no points although it is still navigating:
        // keep the last line. It is dropped when navigation ends.
        if (points.isEmpty() && !route.isEmpty()) return;
        if (route.size() != points.size()) Log.i(TAG, "Route line: " + points.size() + " points");
        route = points;
    }

    // ---- The route just ahead, as a line to draw ----

    private static final double PATH_M = 600, STEP_M = 20, OFF_PATH_M = 150;

    /** Metres to the right and ahead of the rider; no coordinates leave the phone. */
    private static final class Frame {
        double lat, lon, sin, cos;

        JSONArray point(double toLat, double toLon) {
            double east = (toLon - lon) * 111_320 * Math.cos(Math.toRadians(lat)), north = (toLat - lat) * 111_320;
            return new JSONArray().put(Math.round((east * cos - north * sin) / 5) * 5)
                    .put(Math.round((east * sin + north * cos) / 5) * 5);
        }
    }

    private boolean blind;
    private volatile JSONArray streetsOut;

    /** The streets around, in the frame of the current route preview (null without one). */
    JSONArray streetsOut() { return streetsOut; }

    /** A display with its street map switched on asked for the state; without that, no streets are loaded. */
    void streetsAsked() { streetsAskedAt = System.currentTimeMillis(); }

    private volatile long streetsAskedAt;

    private void path(JSONObject state, Location at, long now) throws JSONException {
        streetsOut = null;
        if (route.size() < 2) return;
        // Where along the route we are.
        double lat = at == null ? 0 : at.getLatitude(), lon = at == null ? 0 : at.getLongitude(), off = Double.MAX_VALUE, here = 0, along = 0;
        double[] lengths = new double[route.size() - 1];
        for (int i = 0; i < lengths.length; i++) {
            double[] a = route.get(i), b = route.get(i + 1);
            lengths[i] = distance(a[0], a[1], b[0], b[1]);
            double scale = Math.cos(Math.toRadians(a[0]));
            double bx = (b[1] - a[1]) * scale, by = b[0] - a[0], px = (lon - a[1]) * scale, py = lat - a[0];
            double u = bx * bx + by * by == 0 ? 0 : Math.max(0, Math.min(1, (px * bx + py * by) / (bx * bx + by * by)));
            double d = Math.hypot(px - u * bx, py - u * by) * 111_320;
            if (d < off) { off = d; here = along + u * lengths[i]; }
            along += lengths[i];
        }
        if (at == null) { // no usable position: along the route as far as CoMaps says is left
            double left = metresIn(state.optString("dist_to_target"));
            if (left < 0 || left > along + 200) return;
            here = Math.max(0, along - left);
            off = 0;
            if (!blind) { blind = true; Log.i(TAG, "Route preview from distance left: no GPS position"); }
        } else if (blind) {
            blind = false;
        }
        boolean away = off > OFF_PATH_M;
        if (away != offPath) {
            offPath = away;
            Log.i(TAG, away ? "No route preview: " + Math.round(off) + " m from the route line" : "Back on the route line");
        }
        if (away) return;
        here = Math.floor(here / 25) * 25; // fewer redraws on e-ink

        Frame f = new Frame();
        double[] start = pointAt(lengths, here), next = pointAt(lengths, here + 40);
        f.lat = start[0];
        f.lon = start[1];
        // Up is where you're riding; standing, it's where the route goes.
        double up = heading >= 0 && now - headingAt < 2 * 60_000 ? heading : bearing(start[0], start[1], next[0], next[1]);
        up = Math.toRadians(Math.round(up / 15) * 15);
        f.sin = Math.sin(up);
        f.cos = Math.cos(up);

        double end = Math.min(here + PATH_M, along);
        JSONArray points = new JSONArray();
        for (double m = Math.max(0, here - 40); m < end + STEP_M; m += STEP_M) {
            double[] p = pointAt(lengths, Math.min(m, end));
            points.put(f.point(p[0], p[1]));
        }
        JSONObject out = new JSONObject().put("points", points);
        double turn = metresIn(state.optString("dist_to_turn"));
        if (turn >= 0 && turn < PATH_M) {
            double[] p = pointAt(lengths, here + turn);
            out.put("turn", f.point(p[0], p[1]));
        }
        // Off by default on every display: no street map asked for, no position sent to Overpass.
        if (System.currentTimeMillis() - streetsAskedAt < 30_000) {
            if (at != null) Streets.want(at.getLatitude(), at.getLongitude());
            streetsOut = streets(f); // only for readers that ask for the map: see RideLinkService
        }
        state.put("path", out);
        frame = f;
    }

    private static final double MAP_M = 700, MAP_GAP_M = 15;
    private static final int MAP_WAYS = 140, MAP_POINTS = 1400;

    /** The streets around, in the same metres right/ahead as the route: main streets first, thinned out. */
    private JSONArray streets(Frame f) throws JSONException {
        // Every way near enough, with its distance from the rider; the nearest are kept when the caps bite,
        // so the map is full on all sides and not cut off where the download happened to stop.
        class Cand { boolean major; double dist; JSONArray line; }
        java.util.ArrayList<Cand> all = new java.util.ArrayList<>();
        for (Streets.Way w : Streets.ways()) {
            JSONArray line = new JSONArray();
            double lastX = 1e9, lastY = 1e9, best = 1e9;
            int n = w.pts.length / 2;
            boolean near = false;
            for (int i = 0; i < n; i++) {
                JSONArray p = f.point(w.pts[2 * i], w.pts[2 * i + 1]);
                double x = p.getDouble(0), y = p.getDouble(1);
                if (Math.abs(x) > 2 * MAP_M || Math.abs(y) > 2 * MAP_M) continue;
                if (Math.abs(x) < MAP_M && Math.abs(y) < MAP_M) near = true;
                best = Math.min(best, Math.hypot(x, y));
                if (i != n - 1 && Math.hypot(x - lastX, y - lastY) < MAP_GAP_M) continue;
                line.put(p);
                lastX = x;
                lastY = y;
            }
            if (!near || line.length() < 2) continue;
            Cand c = new Cand();
            c.major = w.major; c.dist = best; c.line = line;
            all.add(c);
        }
        java.util.Collections.sort(all, (a, b) -> Double.compare(a.dist, b.dist));
        JSONArray out = new JSONArray();
        int points = 0, count = 0;
        for (int pass = 0; pass < 2; pass++) {
            for (Cand c : all) {
                if (c.major != (pass == 0) || count >= MAP_WAYS || points >= MAP_POINTS) continue;
                out.put(new JSONObject().put("major", c.major).put("p", c.line));
                points += c.line.length();
                count++;
            }
        }
        return out;
    }

    private double[] pointAt(double[] lengths, double metres) {
        double along = 0;
        for (int i = 0; i < lengths.length; i++) {
            if (along + lengths[i] >= metres && lengths[i] > 0) {
                double u = Math.max(0, (metres - along) / lengths[i]);
                double[] a = route.get(i), b = route.get(i + 1);
                return new double[]{a[0] + u * (b[0] - a[0]), a[1] + u * (b[1] - a[1])};
            }
            along += lengths[i];
        }
        return route.get(route.size() - 1);
    }

    // ---- Useful places on the way (OpenStreetMap) ----

    /** Kinds the rider can switch on, in the order they are offered. */
    static final String[] KINDS = {"water", "toilets", "cafe", "charging", "power", "repair"};
    /** What the pin button lists. Bakery, shops and so on only appear there. */
    private static final String[] LISTED = {"water", "toilets", "cafe", "bakery", "market", "shop", "pump",
            "repair", "station", "charging", "power", "shelter"};

    /** How far around to look: less for what is everywhere, so the answer isn't cut off. */
    private static int radius(String kind) {
        switch (kind) {
            case "parking": return 900;
            case "cafe": case "bakery": case "market": case "toilets": return 1500;
            default: return 2500;
        }
    }

    private void pois(JSONObject state, Location spot, long now, boolean auto) throws JSONException {
        double lat = spot.getLatitude(), lon = spot.getLongitude();
        // Anything saved for around here is used; what's missing or old is fetched, with growing pauses.
        PlaceCache.Area area = cache.near(lat, lon, now);
        boolean covered = area != null && area.covers(lat, lon);
        // An area the rider saved is refreshed after two weeks; the old places serve meanwhile.
        if (covered && area.saved && now - area.at > PlaceCache.FRESH_MS && now >= nextTryAt) {
            nextTryAt = now + 30 * 60_000;
            PlaceFetch.load(context, area);
        }
        if ((!covered || !area.complete()) && !fetching && now >= nextTryAt) {
            fetching = true;
            lastTryAt = now;
            // Rounded to about 1 km; the boxes are generous to make up for it.
            double qLat = Math.round(lat * 100) / 100.0, qLon = Math.round(lon * 100) / 100.0;
            PlaceCache.Area target = covered ? area : null;
            new Thread(() -> fetchPlaces(target, qLat, qLon), "RideLink-places").start();
        }
        // Saved areas are big: only what is within reach is looked at.
        Map<String, List<double[]>> places = new HashMap<>();
        if (area != null) {
            for (Map.Entry<String, List<double[]>> e : area.places.entrySet()) {
                List<double[]> close = new ArrayList<>();
                for (double[] t : e.getValue()) {
                    if (Math.abs(t[0] - lat) < 0.03 && distance(lat, lon, t[0], t[1]) <= 3600) close.add(t);
                }
                places.put(e.getKey(), close);
            }
            this.nearbyParking = places.get("parking");
        }
        // A direction older than this says nothing about where the bike points now.
        boolean knowsDirection = heading >= 0 && now - headingAt < 2 * 60_000;

        int offRoute = Prefs.distance(context, "off_route_m", Prefs.OFF_ROUTE);
        int ahead_m = Prefs.distance(context, "ahead_m", Prefs.AHEAD);

        // For the button: the nearest of every kind, in any direction.
        List<JSONObject> nearby = new ArrayList<>();
        // By itself: the chosen kinds, on the route if there is one, else ahead of you.
        List<JSONObject> found = new ArrayList<>();
        // With rain coming a roof matters most, so it goes first.
        boolean rain = Extras.rain() != null;
        List<String> automatic = new ArrayList<>(java.util.Arrays.asList(KINDS));
        JSONObject shelter = null;
        List<String> kinds = new ArrayList<>(java.util.Arrays.asList(LISTED));
        for (String kind : kinds) {
            List<double[]> all = places.get(kind);
            if (all == null) continue;
            double[] closest = null;
            double closestM = -1, aheadM = -1;
            double[] ahead = null;
            for (double[] t : all) {
                double d = distance(lat, lon, t[0], t[1]);
                if (closest == null || d < closestM) { closest = t; closestM = d; }
                if (knowsDirection && d <= Math.min(ahead_m, AHEAD_MAX_M) && (aheadM < 0 || d < aheadM)
                        && Math.abs(turnTo(lat, lon, t)) <= 45) {
                    ahead = t;
                    aheadM = d;
                }
            }
            if (closest != null && closestM <= radius(kind)) {
                JSONObject near = new JSONObject().put("kind", kind).put("dist_m", Math.round(closestM))
                        .put("id", placeId(kind, closest));
                if (knowsDirection) near.put("dir", snap("near:" + kind, turnTo(lat, lon, closest)));
                nearby.add(near);
            }
            boolean roof = rain && kind.equals("shelter");
            if (!auto || !(roof || (automatic.contains(kind) && Prefs.show(context, kind)))) continue;
            boolean onRoute = route.size() > 1;
            if (onRoute) {
                double[] hit = nearestAlongRoute(route, lat, lon, all, offRoute, ahead_m);
                if (hit == null) continue;
                aheadM = hit[0];
                ahead = new double[]{hit[1], hit[2]};
            }
            if (ahead == null) continue;
            JSONObject place = new JSONObject().put("kind", kind).put("dist_m", Math.round(aheadM)).put("on_route", onRoute)
                    .put("id", placeId(kind, ahead));
            if (knowsDirection) place.put("dir", snap(kind, turnTo(lat, lon, ahead)));
            if (frame != null) place.put("at", frame.point(ahead[0], ahead[1]));
            if (roof) shelter = place;
            else found.add(place);
        }
        java.util.Comparator<JSONObject> nearestFirst = (x, y) -> Integer.compare(x.optInt("dist_m"), y.optInt("dist_m"));
        found.sort(nearestFirst);
        nearby.sort(nearestFirst);
        if (shelter != null) found.add(0, shelter);
        if (auto) parking(state, lat, lon, knowsDirection);
        if (!found.isEmpty()) state.put("pois", new JSONArray(found));
        if (area != null) state.put("nearby", new JSONArray(nearby));
        else if (failures > 0) state.put("places_error", true);
    }

    /** Where a point is relative to the riding direction: -180..180, 0 = straight ahead. */
    private double turnTo(double lat, double lon, double[] t) {
        return ((bearing(lat, lon, t[0], t[1]) - heading) + 540) % 360 - 180;
    }

    /** One of eight directions; only changes when clearly past the border, so e-ink doesn't flicker. */
    private int snap(String key, double angle) {
        Integer last = shownDir.get(key);
        if (last != null && Math.abs((angle - last + 540) % 360 - 180) <= 32) return last;
        int dir = (int) (Math.round(angle / 45) * 45);
        if (dir == -180) dir = 180;
        shownDir.put(key, dir);
        return dir;
    }

    /** Two small searches: what a rider needs first, then food and parking. Each is kept as it arrives. */
    private void fetchPlaces(PlaceCache.Area have, double lat, double lon) {
        try {
            PlaceCache.Area area = have != null ? have : new PlaceCache.Area(lat, lon, System.currentTimeMillis());
            if (!area.essentials) {
                area = area.with(PlaceFetch.search("[out:json][timeout:20];("
                        + "nw[amenity~\"^(drinking_water|toilets|compressed_air|shelter|bicycle_repair_station"
                        + "|charging_station|device_charging_station)$\"]" + PlaceFetch.box(area.lat, area.lon, 3000) + ";"
                        + "nw[shop=bicycle]" + PlaceFetch.box(area.lat, area.lon, 3000) + ";"
                        + "nw[railway~\"^(station|halt)$\"]" + PlaceFetch.box(area.lat, area.lon, 3000) + ";);out center 1500;"), true);
                cache.put(area);
            }
            if (!area.food) {
                area = area.with(PlaceFetch.search("[out:json][timeout:20];("
                        + "nw[amenity=cafe]" + PlaceFetch.box(area.lat, area.lon, 2000) + ";"
                        + "nw[shop~\"^(bakery|supermarket)$\"]" + PlaceFetch.box(area.lat, area.lon, 2000) + ";);out center 1500;"
                        + "nw[amenity=bicycle_parking]" + PlaceFetch.box(area.lat, area.lon, 1600) + ";out center 800;"), false);
                cache.put(area);
            }
            failures = 0;
        } catch (Exception e) {
            failures++;
            // 1, 2, 4, 8, 16, then every 30 minutes, as the servers ask of busy times.
            long pause = Math.min(30, 1L << Math.min(failures - 1, 5)) * 60_000;
            nextTryAt = System.currentTimeMillis() + pause;
            Log.w(TAG, "Places lookup failed, next try in " + pause / 60_000 + " min");
        } finally {
            fetching = false;
        }
    }

    /** How far along the route (from here) the first tap within 60 m of it is, or -1. */
    static double[] nearestAlongRoute(List<double[]> route, double lat, double lon, List<double[]> taps,
            double offRouteM, double aheadM) {
        int start = 0;
        double closest = Double.MAX_VALUE;
        for (int i = 0; i < route.size(); i++) {
            double d = distance(lat, lon, route.get(i)[0], route.get(i)[1]);
            if (d < closest) { closest = d; start = i; }
        }
        double best = -1, along = 0;
        double[] hit = null;
        for (int i = start; i + 1 < route.size() && along <= aheadM; i++) {
            double[] a = route.get(i), b = route.get(i + 1);
            double length = distance(a[0], a[1], b[0], b[1]);
            // Flat-earth projection is plenty over one route segment.
            double scale = Math.cos(Math.toRadians(a[0]));
            double bx = (b[1] - a[1]) * scale, by = b[0] - a[0];
            for (double[] t : taps) {
                double px = (t[1] - a[1]) * scale, py = t[0] - a[0];
                double u = bx * bx + by * by == 0 ? 0 : Math.max(0, Math.min(1, (px * bx + py * by) / (bx * bx + by * by)));
                double off = Math.hypot(px - u * bx, py - u * by) * 111_320;
                double at = along + u * length;
                if (off <= offRouteM && at > 20 && (best < 0 || at < best)) {
                    best = at;
                    hit = t;
                }
            }
            if (best >= 0) break; // later segments are further away
            along += length;
        }
        return best >= 0 && best <= aheadM ? new double[]{best, hit[0], hit[1]} : null;
    }

    /** Close to the goal: the bicycle parking nearest to it. */
    private void parking(JSONObject state, double lat, double lon, boolean knowsDirection) throws JSONException {
        if (!state.has("dest_lat") || !state.has("dest_lon")) return;
        double left = metresIn(state.optString("dist_to_target"));
        List<double[]> all = nearbyParking;
        if (left < 0 || left > 500 || all == null) return;
        double destLat = state.getDouble("dest_lat"), destLon = state.getDouble("dest_lon");
        double[] best = null;
        double bestM = 300;
        for (double[] t : all) {
            double d = distance(destLat, destLon, t[0], t[1]);
            if (d <= bestM) { best = t; bestM = d; }
        }
        if (best == null) return;
        JSONObject out = new JSONObject().put("goal_m", Math.round(bestM))
                .put("dist_m", Math.round(distance(lat, lon, best[0], best[1])));
        if (knowsDirection) out.put("dir", snap("parking", turnTo(lat, lon, best)));
        state.put("parking", out);
    }

    // ---- Elevation along CoMaps' route (Open-Meteo), only if the rider agreed ----

    /** Heights every `step` metres along the route they were fetched for. */
    private static final class Profile {
        List<double[]> points;     // where each height is, [lat, lon]
        int[] heights;
        double step;
        double[] goal;
    }
    private volatile Profile profile;
    private long profileAskedAt;

    private void elevation(JSONObject state, long now) throws JSONException {
        if (route.size() < 2) return;
        double[] goal = route.get(route.size() - 1);
        Profile have = profile;
        int at = -1;
        if (have != null && distance(goal[0], goal[1], have.goal[0], have.goal[1]) < 60) {
            double off = 0;
            for (int i = 0; i < have.points.size(); i++) {
                double d = distance(fix.getLatitude(), fix.getLongitude(), have.points.get(i)[0], have.points.get(i)[1]);
                if (at < 0 || d < off) { at = i; off = d; }
            }
            if (off > have.step + 80) at = -1; // rerouted
        }
        if (at < 0) {
            if (now - profileAskedAt > 60_000) {
                profileAskedAt = now;
                List<double[]> line = new ArrayList<>(route);
                new Thread(() -> fetchProfile(line), "RideLink-heights").start();
            }
            return;
        }
        JSONArray h = new JSONArray();
        for (int v : have.heights) h.put(v);
        state.put("profile", new JSONObject().put("h", h).put("step_m", Math.round(have.step))
                .put("done_m", Math.round(at * have.step)));
    }

    private void fetchProfile(List<double[]> line) {
        try {
            double total = 0;
            for (int i = 1; i < line.size(); i++) {
                total += distance(line.get(i - 1)[0], line.get(i - 1)[1], line.get(i)[0], line.get(i)[1]);
            }
            if (total < 300) return;
            // Every 100 m, coarser only on very long routes (at most 300 points).
            double step = Math.max(100, total / 299);
            List<double[]> samples = new ArrayList<>();
            samples.add(line.get(0));
            double walked = 0, next = step;
            for (int i = 1; i < line.size(); i++) {
                double[] a = line.get(i - 1), b = line.get(i);
                double length = distance(a[0], a[1], b[0], b[1]);
                while (length > 0 && next <= walked + length && samples.size() < 300) {
                    double u = (next - walked) / length;
                    samples.add(new double[]{a[0] + u * (b[0] - a[0]), a[1] + u * (b[1] - a[1])});
                    next += step;
                }
                walked += length;
            }
            int[] heights = new int[samples.size()];
            for (int from = 0; from < samples.size(); from += 100) {
                int to = Math.min(from + 100, samples.size());
                StringBuilder lats = new StringBuilder(), lons = new StringBuilder();
                for (int i = from; i < to; i++) {
                    if (i > from) { lats.append(','); lons.append(','); }
                    // Three decimals, about 100 m: as precise as the elevation data.
                    lats.append(String.format(Locale.ROOT, "%.3f", samples.get(i)[0]));
                    lons.append(String.format(Locale.ROOT, "%.3f", samples.get(i)[1]));
                }
                JSONArray got = new JSONObject(Extras.fetch("https://api.open-meteo.com/v1/elevation?latitude="
                        + lats + "&longitude=" + lons)).getJSONArray("elevation");
                for (int i = from; i < to; i++) heights[i] = (int) Math.round(got.getDouble(i - from));
            }
            Profile p = new Profile();
            p.points = samples;
            p.heights = heights;
            p.step = step;
            p.goal = line.get(line.size() - 1);
            profile = p;
        } catch (Exception e) {
            Log.w(TAG, "Elevation lookup failed: " + e.getMessage());
        }
    }

    // ---- Bike share docks at the destination (CityBikes) ----

    // ---- Riding to a place that was shown ----

    // Opaque ids: the e-reader can ask for a place without ever being told where it is.
    private final Map<String, String> placeIds = new java.util.concurrent.ConcurrentHashMap<>();
    private final Map<String, Object[]> placeTargets = new java.util.concurrent.ConcurrentHashMap<>();
    private final Map<String, String> placeNames = new java.util.concurrent.ConcurrentHashMap<>();

    private String placeId(String kind, double[] t) {
        String key = kind + "," + t[0] + "," + t[1];
        String id = placeIds.get(key);
        if (id == null) {
            id = String.valueOf(placeIds.size() + 1);
            placeIds.put(key, id);
            placeTargets.put(id, new Object[]{kind, t});
        }
        return id;
    }

    /** Keep the shared destination as a saved place, to ride to later. */
    boolean savePending(String id) {
        Object[] target = placeTargets.get(id);
        Places.Place waiting = Pending.get();
        if (target == null || waiting == null || !((String) target[0]).startsWith("pending")) return false;
        List<Places.Place> list = new ArrayList<>(Places.load(context));
        if (list.size() >= Places.MAX) return false;
        list.add(new Places.Place(waiting.name.isEmpty() ? "Shared place" : waiting.name, waiting.lat, waiting.lon));
        Places.save(context, list);
        Pending.clear();
        return true;
    }

    boolean routeToPlace(String id, String app) {
        Object[] target = placeTargets.get(id);
        if (target == null) return false;
        String kind = (String) target[0];
        double[] t = (double[]) target[1];
        String name = placeNames.containsKey(id) ? placeNames.get(id)
                : kind.equals("toilets") ? "Toilets" : kind.equals("cafe") ? "Café"
                : Character.toUpperCase(kind.charAt(0)) + kind.substring(1);
        boolean started = Extras.routeTo(context, t[0], t[1], name, app);
        if (started && kind.startsWith("pending")) Pending.clear();
        return started;
    }

    /** Navigate to one of the stations the e-reader was shown. */
    boolean routeToDock(String id) {
        JSONArray list = listedDocks;
        for (int i = 0; i < list.length(); i++) {
            JSONObject d = list.optJSONObject(i);
            if (d != null && d.optString("id").equals(id)) {
                return Extras.routeTo(context, d.optDouble("lat"), d.optDouble("lon"), d.optString("name"));
            }
        }
        return false;
    }

    private String dockSaid;

    /** Why the stations show or don't, for debugging. Logged on change only, never with positions. */
    private void dockLog(String text) {
        if (text.equals(dockSaid)) return;
        dockSaid = text;
        Log.i(TAG, "Docks: " + text);
    }

    private void docks(JSONObject state, long now) throws JSONException {
        if (!state.has("dest_lat") || !state.has("dest_lon")) {
            dockLog("CoMaps gave no destination and no route line");
            return;
        }
        double left = metresIn(state.optString("dist_to_target"));
        if (left < 0 || left > 1500) {
            dockLog(left < 0 ? "distance to go not readable" : "more than 1.5 km to go");
            return;
        }
        double lat = state.getDouble("dest_lat"), lon = state.getDouble("dest_lon");
        if (bikeNetwork == null) {
            if (now - networkAskedAt > 60_000) {
                networkAskedAt = now;
                new Thread(() -> findNetwork(lat, lon), "RideLink-bikes").start();
            }
            dockLog("looking up the bike share network");
            return;
        }
        if (bikeNetwork.isEmpty()) {
            dockLog("no bike share network within 20 km of the goal");
            return;
        }
        if (now - stationsAskedAt > 60_000) {
            stationsAskedAt = now;
            String id = bikeNetwork;
            new Thread(() -> {
                try {
                    stations = new JSONObject(Extras.fetch("https://api.citybik.es/v2/networks/" + id
                            + "?fields=stations")).getJSONObject("network").getJSONArray("stations");
                    stationsAt = System.currentTimeMillis();
                } catch (Exception e) {
                    Log.w(TAG, "Dock lookup failed: " + e.getMessage());
                }
            }, "RideLink-docks").start();
        }
        JSONArray all = stations;
        if (all == null) {
            dockLog("loading stations of " + bikeNetwork);
            return;
        }
        int reach = Prefs.distance(context, "dock_m", Prefs.DOCK);
        List<JSONObject> near = new ArrayList<>();
        for (int i = 0; i < all.length(); i++) {
            JSONObject s = all.getJSONObject(i);
            double d = distance(lat, lon, s.optDouble("latitude"), s.optDouble("longitude"));
            if (d > reach) continue;
            near.add(new JSONObject().put("id", s.optString("id")).put("name", s.optString("name", "Station"))
                    .put("free", s.optInt("empty_slots", 0)).put("bikes", s.optInt("free_bikes", 0))
                    .put("goal_m", Math.round(d)).put("lat", s.optDouble("latitude")).put("lon", s.optDouble("longitude")));
        }
        if (near.isEmpty()) {
            dockLog("no station within " + reach + " m of the goal");
            return;
        }
        near.sort((x, y) -> Integer.compare(x.optInt("goal_m"), y.optInt("goal_m")));

        // Far out: one line about the nearest free dock. Close: the stations to choose from.
        JSONObject free = null;
        for (JSONObject d : near) if (free == null && d.optInt("free") > 0) free = d;
        state.put("dock", new JSONObject().put("free", free == null ? 0 : free.optInt("free"))
                .put("dist_m", free == null ? 0 : free.optInt("goal_m")));
        if (left > DOCKS_FROM_M) {
            dockLog(near.size() + " stations at the goal; the list appears under 500 m to go");
            return;
        }
        dockLog("showing the list, " + near.size() + " stations at the goal");
        JSONArray listed = new JSONArray();
        JSONArray served = new JSONArray(); // without the stations' positions
        for (int i = 0; i < Math.min(5, near.size()); i++) {
            listed.put(near.get(i));
            JSONObject copy = new JSONObject(near.get(i).toString());
            // Metres right/ahead of the rider, so the reader can draw the station on its map; no coordinates leave.
            if (frame != null) copy.put("at", frame.point(copy.optDouble("lat"), copy.optDouble("lon")));
            copy.remove("lat");
            copy.remove("lon");
            served.put(copy);
        }
        listedDocks = listed;
        state.put("docks", new JSONObject().put("list", served).put("updated",
                new java.text.SimpleDateFormat("HH:mm", Locale.ROOT).format(new java.util.Date(stationsAt))));
    }

    private void findNetwork(double lat, double lon) {
        try {
            JSONArray networks = new JSONObject(Extras.fetch("https://api.citybik.es/v2/networks?fields=id,location"))
                    .getJSONArray("networks");
            String id = "";
            double best = 20_000;
            for (int i = 0; i < networks.length(); i++) {
                JSONObject n = networks.getJSONObject(i), at = n.getJSONObject("location");
                double d = distance(lat, lon, at.optDouble("latitude"), at.optDouble("longitude"));
                if (d < best) { best = d; id = n.getString("id"); }
            }
            bikeNetwork = id;
        } catch (Exception e) {
            Log.w(TAG, "Bike network lookup failed: " + e.getMessage());
        }
    }

    // ---- Geometry ----

    static double distance(double lat1, double lon1, double lat2, double lon2) {
        double dLat = Math.toRadians(lat2 - lat1), dLon = Math.toRadians(lon2 - lon1);
        double a = Math.sin(dLat / 2) * Math.sin(dLat / 2)
                + Math.cos(Math.toRadians(lat1)) * Math.cos(Math.toRadians(lat2)) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
        return 2 * 6_371_000 * Math.asin(Math.min(1, Math.sqrt(a)));
    }

    static double bearing(double lat1, double lon1, double lat2, double lon2) {
        double dLon = Math.toRadians(lon2 - lon1), a = Math.toRadians(lat1), b = Math.toRadians(lat2);
        double y = Math.sin(dLon) * Math.cos(b);
        double x = Math.cos(a) * Math.sin(b) - Math.sin(a) * Math.cos(b) * Math.cos(dLon);
        return (Math.toDegrees(Math.atan2(y, x)) + 360) % 360;
    }
}
