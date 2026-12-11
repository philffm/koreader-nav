package dev.ridelink;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** The app tiles on the e-reader: apps the rider picked, opened on the phone with a tap. */
final class Apps {
    private static final String TAG = "RideLink";
    static final int MAX = 6;
    private static final String[] NAVIGATION = {"app.comaps.fdroid", "app.comaps.google", "app.comaps",
            "app.comaps.huawei", "com.google.android.apps.maps", "de.komoot.android", "net.osmand",
            "net.osmand.plus", "com.strava"};

    static final class App {
        final String pkg, name, kind;
        App(String pkg, String name, String kind) { this.pkg = pkg; this.name = name; this.kind = kind; }
    }

    /** Everything that can be picked: navigation and ride apps, then apps that play media. */
    static List<App> candidates(Context c) {
        PackageManager pm = c.getPackageManager();
        Map<String, App> found = new LinkedHashMap<>();
        for (String pkg : NAVIGATION) add(pm, found, pkg, "nav");
        List<App> media = new ArrayList<>();
        Map<String, App> players = new LinkedHashMap<>();
        for (ResolveInfo r : pm.queryIntentServices(new Intent("android.media.browse.MediaBrowserService"), 0)) {
            String pkg = r.serviceInfo.packageName;
            if (!pkg.equals(c.getPackageName()) && !found.containsKey(pkg)) add(pm, players, pkg, "media");
        }
        media.addAll(players.values());
        media.sort((x, y) -> x.name.compareToIgnoreCase(y.name));
        List<App> all = new ArrayList<>(found.values());
        all.addAll(media);
        return all;
    }

    /** Only apps with their own screen: system parts that merely play sound are left out. */
    private static void add(PackageManager pm, Map<String, App> into, String pkg, String kind) {
        if (pm.getLaunchIntentForPackage(pkg) == null) return;
        try {
            String name = pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString();
            into.put(pkg, new App(pkg, name, kind));
        } catch (PackageManager.NameNotFoundException ignored) { }
    }

    /** The picked apps that are still installed, in the order picked. */
    static List<App> picked(Context c) {
        List<App> all = candidates(c), out = new ArrayList<>();
        for (String pkg : Prefs.tileApps(c)) {
            for (App a : all) if (a.pkg.equals(pkg)) out.add(a);
        }
        return out;
    }

    /** Names and kinds for the e-reader; no package names. */
    static JSONArray state(Context c) throws JSONException {
        JSONArray out = new JSONArray();
        for (App a : picked(c)) out.put(new JSONObject().put("name", a.name).put("kind", a.kind));
        return out;
    }

    static boolean open(Context c, int index) {
        List<App> apps = picked(c);
        if (index < 0 || index >= apps.size() || !Extras.canOpenApps(c)) return false;
        Intent i = c.getPackageManager().getLaunchIntentForPackage(apps.get(index).pkg);
        if (i == null) return false;
        try {
            c.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not open the app", e);
            return false;
        }
    }
}
