package dev.ridelink;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.location.Location;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.appcompat.app.AppCompatActivity;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.recyclerview.widget.ItemTouchHelper;
import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;

import com.google.android.material.bottomnavigation.BottomNavigationView;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.card.MaterialCardView;
import com.google.android.material.chip.Chip;
import com.google.android.material.chip.ChipGroup;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;
import com.google.android.material.materialswitch.MaterialSwitch;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.function.Consumer;

/** Four tabs: Ride (connection and setup), Display (what the e-reader shows), Places, Backup. */
public class MainActivity extends AppCompatActivity {
    private static final int REQ_ACCESS = 1, REQ_EXPORT = 10, REQ_IMPORT = 11, REQ_SMS = 4, REQ_CONTACT = 12;
    // Colours follow the light or dark theme (res/values/colors.xml, res/values-night/colors.xml).
    private int PRIMARY, CARD, HERO, VARIANT, ROW, ERROR;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private FrameLayout content;
    private TextView heading;
    private int tab = 0;
    private boolean exportPlaces;
    private String rideShown = "";
    private boolean diagOpen;
    private int areasShown;

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (tab == 0 && !rideKey().equals(rideShown)) show(0);
            if (tab == 2 && PlaceFetch.changes != areasShown) show(2);
            ui.postDelayed(this, 2000);
        }
    };

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        PRIMARY = getColor(R.color.velin_primary);
        CARD = getColor(R.color.velin_card);
        HERO = getColor(R.color.velin_hero);
        VARIANT = getColor(R.color.velin_variant);
        ROW = getColor(R.color.velin_row);
        ERROR = getColor(R.color.velin_error);
        if (saved != null) {
            tab = saved.getInt("tab");
            exportPlaces = saved.getBoolean("exportPlaces");
        }
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);

        heading = new TextView(this);
        heading.setTextSize(28);
        heading.setPadding(dp(20), dp(24), dp(20), dp(16));
        root.addView(heading);
        content = new FrameLayout(this);
        root.addView(content, new LinearLayout.LayoutParams(-1, 0, 1));

        BottomNavigationView nav = new BottomNavigationView(this);
        String[] names = {"Ride", "Display", "Places", "Backup", "Emergency"};
        int[] icons = {R.drawable.ic_tab_ride, R.drawable.ic_tab_display,
                R.drawable.ic_tab_places, R.drawable.ic_tab_backup, R.drawable.ic_tab_sos};
        for (int i = 0; i < names.length; i++) nav.getMenu().add(0, i + 1, i, names[i]).setIcon(icons[i]);
        nav.setSelectedItemId(tab + 1);
        nav.setOnItemSelectedListener(item -> {
            show(item.getItemId() - 1);
            return true;
        });
        root.addView(nav, new LinearLayout.LayoutParams(-1, -2));

        ViewCompat.setOnApplyWindowInsetsListener(root, (v, insets) -> {
            v.setPadding(0, insets.getInsets(WindowInsetsCompat.Type.statusBars()).top, 0, 0);
            return insets;
        });
        setContentView(root);

        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 2);
        }
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putInt("tab", tab);
        out.putBoolean("exportPlaces", exportPlaces);
    }

    @Override
    protected void onResume() {
        super.onResume();
        show(tab);
        ui.postDelayed(tick, 2000);
    }

    @Override
    protected void onPause() {
        ui.removeCallbacks(tick);
        super.onPause();
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] results) {
        super.onRequestPermissionsResult(code, perms, results);
        // A running service picks up location only when it starts.
        if (code == 3 && RideLinkService.running) {
            RideLinkService.stop(this);
            ui.postDelayed(() -> RideLinkService.start(this), 500);
        }
        show(tab);
    }

    private void show(int which) {
        tab = which;
        heading.setText(new String[]{"Velin Ride", "On the e-reader", "Places", "Backup", "Emergency"}[which]);
        View old = content.getChildAt(0);
        int scroll = old instanceof ScrollView && Integer.valueOf(which).equals(old.getTag()) ? old.getScrollY() : 0;
        content.removeAllViews();
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setPadding(dp(16), 0, dp(16), dp(24));
        if (which == 0) ride(page);
        else if (which == 1) display(page);
        else if (which == 2) places(page);
        else if (which == 3) backup(page);
        else emergency(page);
        ScrollView sv = new ScrollView(this);
        sv.setTag(which);
        sv.addView(page);
        content.addView(sv);
        if (scroll > 0) sv.post(() -> sv.scrollTo(0, scroll));
    }

    // ---- Ride ----

    /** Changes when something on the Ride tab would look different. */
    private String rideKey() {
        String pkg = NavReader.findComaps(this);
        return "" + RideLinkService.running + connected() + pkg + (pkg != null && NavReader.hasAccess(this, pkg))
                + MediaBridge.hasAccess(this) + Extras.hasLocation(this) + Extras.canOpenApps(this) + preview()
                + (diagOpen ? "d" + System.currentTimeMillis() / 5000 + RideLinkService.lastProblem : "");
    }

    private static boolean connected() {
        return RideLinkService.running && System.currentTimeMillis() - RideLinkService.readerSeenAt < 10_000;
    }

    private static String ago(long at) {
        if (at <= 0) return "not yet";
        long s = Math.max(0, (System.currentTimeMillis() - at) / 1000);
        return s < 90 ? s + " s ago" : s / 60 + " min ago";
    }

    /** What works right now, so a problem on the road can be told apart: reader, position, navigation, background. */
    private void diagnostics(LinearLayout page) {
        label(page, "What is working");
        long seen = RideLinkService.readerSeenAt;
        add(page, row("E-reader", seen == 0 ? "Has not asked yet" : "Asked " + ago(seen)
                + (StateServer.lastClient.isEmpty() ? "" : " · " + StateServer.lastClient), null,
                tick(seen > 0 && System.currentTimeMillis() - seen < 10_000), CARD));
        Location fix = Extras.lastLocation(this);
        long fixAge = fix == null ? -1 : System.currentTimeMillis() - fix.getTime();
        add(page, row("Phone position", fix == null ? (Extras.hasLocation(this) ? "No position yet" : "Location is not allowed")
                : "Fix " + ago(fix.getTime()) + " · ±" + Math.round(fix.getAccuracy()) + " m", null,
                tick(fix != null && fixAge < 30_000), CARD));
        String json = RideLinkService.latest();
        String status = "";
        try { status = new org.json.JSONObject(json).optString("status"); } catch (Exception ignored) { }
        String source = Extras.navSource;
        add(page, row("Navigation", status.equals("navigating") ? "Navigating in "
                + (source.startsWith("com.google") ? "Google Maps" : source.startsWith("app.comaps") ? "CoMaps" : "a map app")
                : "Not navigating", null, tick(status.equals("navigating")), CARD));
        boolean saver = getSystemService(android.os.PowerManager.class).isIgnoringBatteryOptimizations(getPackageName());
        add(page, row("Background", (RideLinkService.awake() ? "Kept awake" : "Not kept awake")
                + " · battery optimisation " + (saver ? "off" : "on"), null, tick(RideLinkService.awake() && saver), CARD));
        String problem = RideLinkService.lastProblem;
        if (!problem.isEmpty()) add(page, row("Last problem", problem, null, null, CARD));
        List<String> addresses = localAddresses();
        add(page, row("Address of this phone", addresses.isEmpty() ? "No network address" : "http://" + addresses.get(0).split(" ")[0] + ":" + StateServer.PORT, null, null, CARD));
    }

    private View tick(boolean ok) {
        TextView t = new TextView(this);
        t.setText(ok ? "✓" : "!");
        t.setTextSize(20);
        t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setTextColor(ok ? PRIMARY : ERROR);
        return t;
    }

    private void ride(LinearLayout page) {
        rideShown = rideKey();
        boolean on = RideLinkService.running;
        String title = connected() ? "E-reader connected" : on ? "Waiting for the e-reader" : "Not sharing";
        String sub = connected() ? "Sharing over your hotspot" : on ? "Join this phone's hotspot and open Ride display"
                : "Switch on, or just start a route";
        View hero = row(title, sub + (on ? (diagOpen ? " · tap to close details" : " · tap for details") : ""), null, toggle(on, v -> {
            if (v) RideLinkService.start(this); else RideLinkService.stop(this);
            ui.postDelayed(() -> show(0), 400);
        }), HERO);
        hero.setOnClickListener(v -> {
            diagOpen = !diagOpen;
            show(0);
        });
        add(page, hero);
        if (on && diagOpen) diagnostics(page);

        label(page, "On your e-reader right now");
        TextView screen = new TextView(this);
        screen.setText(preview());
        screen.setTextColor(Color.BLACK);
        screen.setTextSize(18);
        screen.setTypeface(Typeface.DEFAULT_BOLD);
        screen.setGravity(Gravity.CENTER);
        screen.setPadding(dp(12), dp(20), dp(12), dp(20));
        screen.setBackgroundColor(Color.WHITE);
        MaterialCardView device = card(0xff141414);
        device.setContentPadding(dp(8), dp(8), dp(8), dp(24));
        device.addView(screen);
        LinearLayout.LayoutParams narrow = new LinearLayout.LayoutParams(dp(220), -2);
        narrow.gravity = Gravity.CENTER_HORIZONTAL;
        narrow.topMargin = dp(8);
        page.addView(device, narrow);

        label(page, "Setup");
        String pkg = NavReader.findComaps(this);
        if (pkg == null) {
            add(page, row("CoMaps not found", "Install CoMaps 2026.11 or newer. Google Maps works without it.", null, null, CARD));
        } else {
            permission(page, "CoMaps directions", "Reading your route from CoMaps", NavReader.hasAccess(this, pkg),
                    () -> requestPermissions(new String[]{NavReader.permission(pkg)}, REQ_ACCESS));
        }
        permission(page, "Notification access",
                "Music, calls, messages, Strava. If Android calls it restricted: App info → ⋮ → Allow restricted settings.",
                MediaBridge.hasAccess(this),
                () -> startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)));
        permission(page, "Location", "Speed, rain, wind, places on the way", Extras.hasLocation(this),
                () -> requestPermissions(new String[]{"android.permission.ACCESS_FINE_LOCATION",
                        "android.permission.ACCESS_COARSE_LOCATION"}, 3));
        permission(page, "Opening apps", "Starting routes and the assistant", Extras.canOpenApps(this),
                () -> startActivity(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:" + getPackageName()))));

        label(page, "Behaviour");
        add(page, row("Start automatically", "When a route starts", null,
                toggle(Prefs.autoStart(this), v -> Prefs.setAutoStart(this, v)), CARD));
        add(page, row("Ride Focus", "Do Not Disturb while navigating", null,
                toggle(Prefs.rideFocus(this), v -> Prefs.setRideFocus(this, v)), CARD));

        boolean pairing = Prefs.requirePairing(this);
        String code = pairing ? Prefs.pairingCode(this) : "";
        add(page, row(pairing ? "Pairing code  " + code.substring(0, 3) + " " + code.substring(3) : "Pairing code",
                pairing ? "On the e-reader: Velin → Pairing code" : "For shared Wi-Fi. Not needed on your own hotspot.",
                null, toggle(pairing, v -> {
                    Prefs.setRequirePairing(this, v);
                    ui.postDelayed(() -> show(0), 200);
                }), CARD));

        if (on) {
            StringBuilder a = new StringBuilder("On other Wi-Fi, set the phone address to:");
            for (String ip : localAddresses()) a.append("\n").append(ip);
            note(page, a.toString());
        }
    }

    private void permission(LinearLayout page, String title, String why, boolean granted, Runnable allow) {
        View trail;
        if (granted) {
            TextView check = new TextView(this);
            check.setText("✓");
            check.setTextSize(22);
            check.setTextColor(PRIMARY);
            trail = check;
        } else {
            MaterialButton b = new MaterialButton(this);
            b.setText("Allow");
            b.setOnClickListener(v -> allow.run());
            trail = b;
        }
        add(page, row(title, granted ? "Allowed" : why, null, trail, CARD));
    }

    /** A few lines of what the e-reader is showing. */
    private String preview() {
        if (!RideLinkService.running) return "Not sharing";
        try {
            JSONObject s = new JSONObject(RideLinkService.latest());
            if (!"navigating".equals(s.optString("status"))) return "Ready";
            String street = s.optString("next_street", "");
            if (street.isEmpty()) street = s.optString("instruction", "");
            String turn = s.optString("turn", "").replace("TURN_", "").replace('_', ' ').toLowerCase(java.util.Locale.ROOT);
            return s.optString("dist_to_turn", "") + "\n" + turn + (street.isEmpty() ? "" : "\n" + street);
        } catch (JSONException e) {
            return "Starting…";
        }
    }

    // ---- Display ----

    private static String[] describe(String key) {
        switch (key) {
            case "speed": return new String[]{"Speed", "Cell at the bottom"};
            case "map": return new String[]{"Route line", "Your way ahead with places, CoMaps only. Tap for the big arrow."};
            case "pois": return new String[]{"Places around the arrow", "Appear by themselves. The pin button works either way."};
            case "sky": return new String[]{"Daylight and wind", "“Dark in 25 min · Headwind 22 km/h”"};
            case "media": return new String[]{"Music controls", "Play, skip, volume"};
            case "strava": return new String[]{"Strava", "Time and distance while recording"};
            default: return new String[]{"Calls and messages", "Banners over the directions"};
        }
    }

    private void display(LinearLayout page) {
        label(page, "Show Velin on the e-reader");
        View open = row("On this phone", "Black and white, like the e-reader. Keeps the screen on while open.", null, null, CARD);
        open.setOnClickListener(v -> startActivity(new Intent(this, EpaperActivity.class)));
        add(page, open);
        List<String> addresses = localAddresses();
        add(page, row("On any e-reader with a browser", addresses.isEmpty() ? "Join this phone's hotspot first"
                : "Open http://" + addresses.get(0).split(" ")[0] + ":" + StateServer.PORT + " in its browser"
                + (Prefs.requirePairing(this) ? " (a pairing code is on, so use the app's page)" : ""), null, null, CARD));
        label(page, "Drag to set what comes first");
        add(page, row("Turn arrow and distance", "Always on top", null, null, CARD));

        List<String> order = new ArrayList<>(Prefs.displayOrder(this));
        sortable(page, order.size(), (i, handle) -> {
            String key = order.get(i);
            String[] d = describe(key);
            return row(d[0], d[1], handle, toggle(Prefs.displays(this, key), v -> Prefs.setDisplays(this, key, v)), CARD);
        }, (from, to) -> {
            order.add(to, order.remove(from));
            Prefs.setDisplayOrder(this, order);
        });
        add(page, row("Elevation profile", "CoMaps only · uses Open-Meteo", null, elevationSwitch(), CARD));
        add(page, row("Look up shared addresses", "Google Maps places: sends the address text to OpenStreetMap's Nominatim. Off: opens CoMaps search.",
                null, toggle(Prefs.placeLookup(this), on -> Prefs.setPlaceLookup(this, on)), CARD));
        add(page, row("Start Strava from the e-reader", "A button next to the arrival time. Needs “Opening apps”.",
                null, toggle(Prefs.stravaStart(this), on -> Prefs.setStravaStart(this, on)), CARD));
        boolean apps = Prefs.appScreen(this);
        add(page, row("App screen on the e-reader", "Tiles that open your apps on the phone. Needs “Opening apps”.",
                null, toggle(apps, on -> {
                    Prefs.setAppScreen(this, on);
                    ui.postDelayed(() -> show(1), 200);
                }), CARD));
        if (apps) {
            label(page, "Apps on that screen, up to " + Apps.MAX);
            for (Apps.App app : Apps.candidates(this)) {
                add(page, row(app.name, app.kind.equals("nav") ? "Navigation and rides" : "Plays media", null,
                        toggle(Prefs.tileApps(this).contains(app.pkg), on -> {
                            if (on && Apps.picked(this).size() >= Apps.MAX) {
                                ui.postDelayed(() -> show(1), 200); // full: the switch goes back
                                return;
                            }
                            Prefs.setTileApp(this, app.pkg, on);
                        }), CARD));
            }
        }
        note(page, "The order applies to the bottom cells (speed, Strava) and to the lines above them (places, daylight "
                + "and wind). Music and banners have their own fixed spots.");

        label(page, "Places around the arrow");
        ChipGroup chips = new ChipGroup(this);
        String[][] choices = {{"water", "Water"}, {"toilets", "Toilets"}, {"cafe", "Café"}, {"charging", "E-bike charger"},
                {"power", "Phone charging"}, {"repair", "Repair"}, {"dock", "Bike docks"}};
        for (String[] choice : choices) {
            Chip chip = new Chip(this);
            chip.setText(choice[1]);
            chip.setCheckable(true);
            chip.setChecked(Prefs.show(this, choice[0]));
            chip.setOnCheckedChangeListener((v, on) -> Prefs.setShow(this, choice[0], on));
            chips.addView(chip);
        }
        page.addView(chips);
        distance(page, "How far off the route", "off_route_m", Prefs.OFF_ROUTE,
                "50 m: only right on your way · 500 m: also a few streets off");
        distance(page, "How far ahead", "ahead_m", Prefs.AHEAD, "Places further along show up as you get closer");
        distance(page, "Docks near the destination", "dock_m", Prefs.DOCK, "Stations this close to where you're going");
        note(page, "The pin button on the e-reader lists every kind. Places are looked up in OpenStreetMap and CityBikes, "
                + "with your location rounded to about 1 km.");
    }

    /** Turning it on asks first, because the route leaves the phone. */
    private MaterialSwitch elevationSwitch() {
        return toggle(Prefs.elevation(this), on -> {
            if (!on) {
                Prefs.setElevation(this, false);
            } else if (!Prefs.elevation(this)) {
                new MaterialAlertDialogBuilder(this)
                        .setTitle("Show the elevation profile?")
                        .setMessage("Only with CoMaps. Google Maps, Komoot and others don’t share the route.\n\n"
                                + "Your route goes to Open-Meteo: points along it, to about 100 m, including roughly "
                                + "where you start and where you’re going.\n\n"
                                + "Heights are estimates. Bridges, tunnels and short ramps can be off.")
                        .setPositiveButton("Turn on", (d, w) -> Prefs.setElevation(this, true))
                        .setNegativeButton("Not now", null)
                        .setOnDismissListener(d -> show(1)) // the switch shows what was chosen
                        .show();
            }
        });
    }

    private void distance(LinearLayout page, String title, String key, int[] range, String help) {
        TextView value = new TextView(this);
        value.setTextSize(16);
        value.setTextColor(PRIMARY);
        value.setTypeface(Typeface.DEFAULT_BOLD);
        com.google.android.material.slider.Slider slider = new com.google.android.material.slider.Slider(this);
        slider.setValueFrom(range[0]);
        slider.setValueTo(range[1]);
        slider.setStepSize(range[2]);
        slider.setValue(Prefs.distance(this, key, range));
        slider.setTickVisible(false);
        slider.setLabelBehavior(com.google.android.material.slider.LabelFormatter.LABEL_GONE);
        slider.setContentDescription(title);
        value.setText(metres((int) slider.getValue()));
        slider.addOnChangeListener((s, v, byUser) -> {
            value.setText(metres((int) v));
            if (byUser) Prefs.setDistance(this, key, (int) v, range);
        });
        panel(page, CARD, title, value, slider, caption(help));
    }

    private static String metres(int m) {
        return m < 1000 ? m + " m" : (m % 1000 == 0 ? m / 1000 + " km" : m / 1000.0 + " km");
    }

    // ---- Places ----

    private void places(LinearLayout page) {
        areas(page);
        List<Places.Place> all = Places.load(this);
        label(page, all.isEmpty() ? "Your destinations: none yet" : "Your destinations, in the e-reader's order");
        Location here = Extras.lastLocation(this);
        sortable(page, all.size(), (i, handle) -> {
            Places.Place p = all.get(i);
            String away = "";
            if (here != null) {
                double m = Ride.distance(here.getLatitude(), here.getLongitude(), p.lat, p.lon);
                away = m < 1000 ? Math.round(m / 10) * 10 + " m away" : String.format("%.1f km away", m / 1000);
            }
            MaterialButton remove = new MaterialButton(this, null, com.google.android.material.R.attr.borderlessButtonStyle);
            remove.setText("Remove");
            remove.setOnClickListener(v -> new MaterialAlertDialogBuilder(this)
                    .setTitle("Remove " + p.name + "?")
                    .setPositiveButton("Remove", (d, w) -> {
                        List<Places.Place> now = Places.load(this);
                        if (i < now.size()) now.remove(i);
                        Places.save(this, now);
                        show(2);
                    })
                    .setNegativeButton("Cancel", null).show());
            return row(p.name, away, handle, remove, CARD);
        }, (from, to) -> {
            all.add(to, all.remove(from));
            Places.save(this, all);
        });
        note(page, "To add one: in CoMaps, open a place, then Share → Save place for e-reader. Up to " + Places.MAX + ".");
    }

    // ---- Areas kept on the phone ----

    private void areas(LinearLayout page) {
        areasShown = PlaceFetch.changes;
        Location here = Extras.lastLocation(this);
        if (PlaceFetch.loading) {
            com.google.android.material.progressindicator.LinearProgressIndicator bar =
                    new com.google.android.material.progressindicator.LinearProgressIndicator(this);
            bar.setProgressCompat(PlaceFetch.step == 0 ? 15 : 60, false);
            MaterialButton cancel = outlined("Cancel");
            cancel.setOnClickListener(v -> {
                PlaceFetch.cancel();
                show(2);
            });
            panel(page, HERO, "Loading places…", bar,
                    caption(PlaceFetch.step == 0 ? "Water and toilets…" : "Water and toilets ✓ · food and shops…"), cancel);
        } else {
            MaterialButton load = new MaterialButton(this);
            load.setText("Load places around me");
            load.setOnClickListener(v -> loadAround());
            panel(page, HERO, "Load my area",
                    caption("Water, toilets, cafés and more within 10 km, kept on this phone. On the road no server is needed."),
                    load, caption("A few MB in a city. Best on Wi-Fi."));

            JSONObject nav = NavReader.read(this);
            String source = nav.optString("source");
            if ("navigating".equals(nav.optString("status")) && source.startsWith("app.comaps")) {
                List<double[]> route = PlaceFetch.route(this, source);
                if (route.size() > 1) {
                    String km = Math.max(1, Math.round(PlaceFetch.length(route) / 1000)) + " km";
                    MaterialButton along = outlined("Load along the route");
                    along.setOnClickListener(v -> {
                        List<double[]> line = PlaceFetch.thin(route);
                        double[] start = line.get(0);
                        PlaceFetch.load(this, PlaceCache.Area.saved("Route, " + km, start[0], start[1], line));
                        show(2);
                    });
                    panel(page, CARD, "Or: along your route",
                            caption("CoMaps is navigating " + km + ". Load 1 km either side of it."), along,
                            caption("The line of your route, to about 100 m, is sent to the map server."));
                }
            }
        }
        if (PlaceFetch.failed) {
            panel(page, CARD, "Server busy", caption("Try again in a little while. What's already saved still works."));
        }

        List<PlaceCache.Area> saved = PlaceCache.get(this).savedAreas();
        if (!saved.isEmpty()) label(page, "Saved areas");
        for (PlaceCache.Area a : saved) {
            long days = (System.currentTimeMillis() - a.at) / (24 * 60 * 60_000L);
            MaterialButton delete = new MaterialButton(this, null, com.google.android.material.R.attr.borderlessButtonStyle);
            delete.setText("Delete");
            delete.setOnClickListener(v -> {
                PlaceCache.get(this).remove(a);
                show(2);
            });
            add(page, row(a.name, (days == 0 ? "loaded today" : days + (days == 1 ? " day" : " days") + " ago")
                    + " · " + java.text.NumberFormat.getIntegerInstance().format(a.count()) + " places", null, delete, CARD));
        }
        note(page, "Areas are refreshed after two weeks. Your location is sent rounded to about 1 km.");
    }

    private void loadAround() {
        Location here = Extras.lastLocation(this);
        if (here == null) {
            Toast.makeText(this, "No location yet. Allow location on the Ride tab.", Toast.LENGTH_LONG).show();
            return;
        }
        String name = "10 km area";
        for (Places.Place p : Places.load(this)) {
            if (Ride.distance(here.getLatitude(), here.getLongitude(), p.lat, p.lon) < 3000) {
                name = "Around " + p.name;
                break;
            }
        }
        PlaceFetch.load(this, PlaceCache.Area.saved(name, Math.round(here.getLatitude() * 100) / 100.0,
                Math.round(here.getLongitude() * 100) / 100.0, null));
        show(2);
    }

    private MaterialButton outlined(String text) {
        MaterialButton b = new MaterialButton(this, null, com.google.android.material.R.attr.materialButtonOutlinedStyle);
        b.setText(text);
        return b;
    }

    private TextView caption(String text) {
        TextView t = new TextView(this);
        t.setText(text);
        t.setTextSize(13);
        t.setTextColor(VARIANT);
        return t;
    }

    /** A card with a title and a column of things. */
    private void panel(LinearLayout page, int colour, String title, View... things) {
        LinearLayout column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setPadding(dp(16), dp(14), dp(16), dp(14));
        TextView head = new TextView(this);
        head.setText(title);
        head.setTextSize(18);
        column.addView(head);
        for (View v : things) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
            lp.topMargin = dp(8);
            column.addView(v, lp);
        }
        MaterialCardView c = card(colour);
        c.addView(column);
        add(page, c);
    }

    // ---- Emergency ----

    private void emergency(LinearLayout page) {
        if (!BuildConfig.SMS_SOS) {
            note(page, "The emergency texts are not part of this version of the app yet. "
                    + "Until then, call the local emergency number yourself.");
            return;
        }
        note(page, "Hold SOS on the e-reader for 3 seconds. After a short countdown this phone texts your contacts "
                + "your position, then updates it every minute until you stop it. It adds to the emergency call, it does not replace it.");
        permission(page, "Send SMS", "Needed to text your contacts from this phone", Sos.hasSmsPermission(this),
                () -> requestPermissions(new String[]{android.Manifest.permission.SEND_SMS}, REQ_SMS));

        List<String[]> contacts = Prefs.sosContacts(this);
        LinearLayout list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        for (int i = 0; i < contacts.size(); i++) {
            final int at = i;
            MaterialButton remove = outlined("Remove");
            remove.setOnClickListener(v -> {
                List<String[]> now = Prefs.sosContacts(this);
                if (at < now.size()) now.remove(at);
                Prefs.setSosContacts(this, now);
                show(tab);
            });
            list.addView(row(contacts.get(i)[0], contacts.get(i)[1], null, remove, ROW));
        }
        MaterialButton add = outlined("Add a contact");
        add.setOnClickListener(v -> startActivityForResult(
                new Intent(Intent.ACTION_PICK, android.provider.ContactsContract.CommonDataKinds.Phone.CONTENT_URI), REQ_CONTACT));
        panel(page, CARD, "Who gets the alert", list, add,
                caption(contacts.isEmpty() ? "Without a contact the SOS button stays hidden." : "By SMS from your own SIM. No account, no server of ours."));

        android.widget.EditText name = new android.widget.EditText(this);
        name.setHint("Your name, as in “Phil needs help”");
        name.setSingleLine(true);
        name.setText(Prefs.sosName(this));
        name.setOnFocusChangeListener((v, focus) -> { if (!focus) Prefs.setSosName(this, name.getText().toString()); });
        panel(page, CARD, "The message", name,
                caption("“" + (Prefs.sosName(this).isEmpty() ? "Someone using Velin" : Prefs.sosName(this))
                        + " needs help. Position: openstreetmap.org link (fix 12 s ago). Sent by Velin.”"));

        TextView secs = new TextView(this);
        secs.setText(Prefs.sosCountdown(this) + " seconds");
        secs.setTextSize(16);
        MaterialButton less = outlined("−"), more = outlined("+");
        less.setOnClickListener(v -> { Prefs.setSosCountdown(this, Prefs.sosCountdown(this) - 1); show(tab); });
        more.setOnClickListener(v -> { Prefs.setSosCountdown(this, Prefs.sosCountdown(this) + 1); show(tab); });
        LinearLayout line = new LinearLayout(this);
        line.setGravity(Gravity.CENTER_VERTICAL);
        line.addView(less);
        line.addView(secs, new LinearLayout.LayoutParams(0, -2, 1));
        line.addView(more);
        panel(page, CARD, "Countdown before sending", line, caption("Time to cancel by mistake: 5 to 15 seconds."));

        add(page, row("Offer to call " + Sos.number(this), "A button on the e-reader opens the dialer; you press call",
                null, toggle(Prefs.sosOffer112(this), on -> Prefs.setSosOffer112(this, on)), CARD));
        android.widget.EditText emergency = new android.widget.EditText(this);
        emergency.setHint("Automatic: " + Sos.autoNumber(this));
        emergency.setInputType(android.text.InputType.TYPE_CLASS_PHONE);
        emergency.setText(Prefs.sosNumber(this));
        emergency.setOnFocusChangeListener((v, focus) -> {
            if (!focus) { Prefs.setSosNumber(this, emergency.getText().toString()); }
        });
        panel(page, CARD, "Emergency number", emergency,
                caption("Empty = by country: 112 in the EU, 911 in the US, Canada and Mexico, 999 in the UK, 000 in Australia, 111 in New Zealand. 112 elsewhere."));
        if (Prefs.sosOffer112(this) && !Extras.canOpenApps(this)) {
            note(page, "The emergency call button also needs “Display over other apps” (see the Ride tab).");
        }

        MaterialButton test = outlined("Send a test to myself");
        test.setOnClickListener(v -> {
            android.widget.EditText number = new android.widget.EditText(this);
            number.setHint("Your own number");
            number.setInputType(android.text.InputType.TYPE_CLASS_PHONE);
            new MaterialAlertDialogBuilder(this).setTitle("Send a test text to").setView(number)
                    .setNegativeButton("Cancel", null)
                    .setPositiveButton("Send", (d, w) -> {
                        boolean started = Sos.test(this, number.getText().toString(), ok -> Toast.makeText(this,
                                ok ? "Test text sent" : "The test text did not go out", Toast.LENGTH_LONG).show());
                        if (!started) Toast.makeText(this, "Allow SMS first and enter a number", Toast.LENGTH_LONG).show();
                    }).show();
        });
        add(page, test);
        note(page, "Texts may cost what your plan charges. Contacts and this setup stay on the phone and are not part of a backup.");
    }

    private void onContactPicked(int code, int result, Intent data) {
        if (code == REQ_CONTACT && result == RESULT_OK && data != null && data.getData() != null) {
            try (android.database.Cursor q = getContentResolver().query(data.getData(), new String[]{
                    android.provider.ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                    android.provider.ContactsContract.CommonDataKinds.Phone.NUMBER}, null, null, null)) {
                if (q != null && q.moveToFirst()) {
                    List<String[]> all = Prefs.sosContacts(this);
                    all.add(new String[]{q.getString(0), q.getString(1)});
                    Prefs.setSosContacts(this, all);
                }
            } catch (RuntimeException e) {
                Toast.makeText(this, "Could not read that contact", Toast.LENGTH_LONG).show();
            }
            show(tab);
        }
    }

    // ---- Backup ----

    private void backup(LinearLayout page) {
        note(page, "Save your setup as one file: move it to a new phone or share a layout with friends.");
        TextView code = new TextView(this);
        code.setTypeface(Typeface.MONOSPACE);
        code.setTextSize(13);
        try { code.setText(Backup.export(this, exportPlaces).toString(2)); }
        catch (JSONException e) { code.setText(e.getMessage()); }
        MaterialCardView box = card(CARD);
        box.setContentPadding(dp(16), dp(16), dp(16), dp(16));
        box.addView(code);
        add(page, box);
        add(page, row("Include my saved places", "They contain exact locations, such as your home", null,
                toggle(exportPlaces, v -> { exportPlaces = v; show(3); }), CARD));

        MaterialButton export = new MaterialButton(this);
        export.setText("Export JSON");
        export.setOnClickListener(v -> startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType("application/json")
                .putExtra(Intent.EXTRA_TITLE, "ridelink-setup.json"), REQ_EXPORT));
        add(page, export);
        MaterialButton in = new MaterialButton(this, null, com.google.android.material.R.attr.materialButtonOutlinedStyle);
        in.setText("Import from file");
        in.setOnClickListener(v -> startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*"), REQ_IMPORT));
        add(page, in);
        note(page, "Importing shows what will change before anything is replaced. Permissions are never part of the file.");
    }

    @Override
    protected void onActivityResult(int code, int result, Intent data) {
        super.onActivityResult(code, result, data);
        onContactPicked(code, result, data);
        if (result != Activity.RESULT_OK || data == null || data.getData() == null) return;
        try {
            if (code == REQ_EXPORT) {
                try (OutputStream out = getContentResolver().openOutputStream(data.getData(), "wt")) {
                    out.write(Backup.export(this, exportPlaces).toString(2).getBytes(StandardCharsets.UTF_8));
                }
                Toast.makeText(this, "Saved", Toast.LENGTH_SHORT).show();
            } else if (code == REQ_IMPORT) {
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                try (InputStream in = getContentResolver().openInputStream(data.getData())) {
                    byte[] buf = new byte[4096];
                    for (int n; (n = in.read(buf)) > 0; ) {
                        bytes.write(buf, 0, n);
                        if (bytes.size() > 100_000) throw new java.io.IOException("File is too large");
                    }
                }
                Backup.Plan plan = Backup.read(bytes.toString("UTF-8"));
                new MaterialAlertDialogBuilder(this)
                        .setTitle("Import this setup?")
                        .setMessage(plan.describe())
                        .setPositiveButton("Import", (d, w) -> {
                            plan.apply(this);
                            show(tab);
                        })
                        .setNegativeButton("Cancel", null).show();
            }
        } catch (Exception e) {
            Toast.makeText(this, (code == REQ_EXPORT ? "Could not save: " : "Could not import: ") + e.getMessage(),
                    Toast.LENGTH_LONG).show();
        }
    }

    // ---- Building blocks ----

    private interface Item { View make(int index, TextView handle); }
    private interface Move { void moved(int from, int to); }

    /** Cards that can be dragged by their handle. */
    private void sortable(LinearLayout page, int count, Item item, Move move) {
        List<Integer> ids = new ArrayList<>();
        for (int i = 0; i < count; i++) ids.add(i);
        RecyclerView list = new RecyclerView(this);
        list.setLayoutManager(new LinearLayoutManager(this));
        list.setNestedScrollingEnabled(false);

        final ItemTouchHelper[] helper = new ItemTouchHelper[1];
        RecyclerView.Adapter<RecyclerView.ViewHolder> adapter = new RecyclerView.Adapter<RecyclerView.ViewHolder>() {
            @Override public int getItemCount() { return ids.size(); }
            @Override public int getItemViewType(int position) { return ids.get(position); }

            @Override public RecyclerView.ViewHolder onCreateViewHolder(ViewGroup parent, int id) {
                FrameLayout holder = new FrameLayout(MainActivity.this);
                holder.setLayoutParams(new RecyclerView.LayoutParams(-1, -2));
                holder.setPadding(0, dp(6), 0, dp(6));
                holder.setClipToPadding(false);
                return new RecyclerView.ViewHolder(holder) { };
            }

            @Override public void onBindViewHolder(RecyclerView.ViewHolder vh, int position) {
                FrameLayout holder = (FrameLayout) vh.itemView;
                if (holder.getChildCount() > 0) return;
                TextView handle = new TextView(MainActivity.this);
                handle.setText("⠿");
                handle.setTextSize(22);
                handle.setPadding(0, dp(8), dp(14), dp(8));
                handle.setContentDescription("Drag to reorder");
                handle.setOnTouchListener((v, e) -> {
                    if (e.getActionMasked() == MotionEvent.ACTION_DOWN) {
                        // Keep the page from scrolling while the card is dragged.
                        v.getParent().requestDisallowInterceptTouchEvent(true);
                        helper[0].startDrag(vh);
                    }
                    return true;
                });
                holder.addView(item.make(ids.get(position), handle));
            }
        };
        helper[0] = new ItemTouchHelper(new ItemTouchHelper.SimpleCallback(ItemTouchHelper.UP | ItemTouchHelper.DOWN, 0) {
            private int from = -1, to = -1;
            @Override public boolean isLongPressDragEnabled() { return false; }
            @Override public boolean onMove(RecyclerView r, RecyclerView.ViewHolder a, RecyclerView.ViewHolder b) {
                int x = a.getAdapterPosition(), y = b.getAdapterPosition();
                if (from < 0) from = x;
                to = y;
                ids.add(y, ids.remove(x));
                adapter.notifyItemMoved(x, y);
                return true;
            }
            @Override public void clearView(RecyclerView r, RecyclerView.ViewHolder vh) {
                super.clearView(r, vh);
                if (from >= 0 && from != to) {
                    move.moved(from, to);
                    // Rebuild so positions and the lists behind the buttons match again.
                    r.post(() -> show(tab));
                }
                from = to = -1;
            }
            @Override public void onSwiped(RecyclerView.ViewHolder vh, int direction) { }
        });
        list.setAdapter(adapter);
        helper[0].attachToRecyclerView(list);
        page.addView(list, new LinearLayout.LayoutParams(-1, -2));
    }

    private MaterialCardView card(int colour) {
        MaterialCardView c = new MaterialCardView(this);
        c.setCardBackgroundColor(ColorStateList.valueOf(colour));
        c.setStrokeWidth(0);
        c.setRadius(dp(16));
        c.setCardElevation(0);
        return c;
    }

    private View row(String title, String sub, View lead, View trail, int colour) {
        LinearLayout line = new LinearLayout(this);
        line.setGravity(Gravity.CENTER_VERTICAL);
        line.setMinimumHeight(dp(64));
        line.setPadding(dp(16), dp(10), dp(12), dp(10));
        if (lead != null) line.addView(lead);
        LinearLayout words = new LinearLayout(this);
        words.setOrientation(LinearLayout.VERTICAL);
        TextView a = new TextView(this);
        a.setText(title);
        a.setTextSize(16);
        words.addView(a);
        if (sub != null && !sub.isEmpty()) {
            TextView b = new TextView(this);
            b.setText(sub);
            b.setTextSize(13);
            b.setTextColor(VARIANT);
            words.addView(b);
        }
        line.addView(words, new LinearLayout.LayoutParams(0, -2, 1));
        if (trail != null) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
            lp.leftMargin = dp(12);
            line.addView(trail, lp);
        }
        MaterialCardView c = card(colour);
        c.addView(line);
        return c;
    }

    private MaterialSwitch toggle(boolean on, Consumer<Boolean> changed) {
        MaterialSwitch s = new MaterialSwitch(this);
        s.setChecked(on);
        s.setOnCheckedChangeListener((v, checked) -> changed.accept(checked));
        return s;
    }

    private void add(LinearLayout page, View v) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.topMargin = dp(8);
        page.addView(v, lp);
    }

    private void label(LinearLayout page, String text) {
        TextView t = new TextView(this);
        t.setText(text);
        t.setTextSize(14);
        t.setTextColor(PRIMARY);
        t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setPadding(dp(4), dp(18), dp(4), dp(4));
        page.addView(t);
    }

    private void note(LinearLayout page, String text) {
        TextView t = new TextView(this);
        t.setText(text);
        t.setTextSize(14);
        t.setTextColor(VARIANT);
        t.setPadding(dp(4), dp(10), dp(4), dp(6));
        page.addView(t);
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    /** Network addresses of this phone; the hotspot or Wi-Fi ones first, mobile data last. */
    private static List<String> localAddresses() {
        List<String> all = rawAddresses();
        List<String> out = new ArrayList<>();
        for (String a : all) if (a.contains("wlan") || a.contains("ap")) out.add(a);
        for (String a : all) if (!out.contains(a)) out.add(a);
        return out;
    }

    private static List<String> rawAddresses() {
        List<String> out = new ArrayList<>();
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses())) {
                    if (a instanceof Inet4Address && a.isSiteLocalAddress()) {
                        out.add(a.getHostAddress() + "  (" + ni.getName() + ")");
                    }
                }
            }
        } catch (Exception ignored) { }
        return out;
    }
}
