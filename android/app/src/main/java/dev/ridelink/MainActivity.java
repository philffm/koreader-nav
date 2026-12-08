package dev.ridelink;

import android.app.Activity;
import android.content.pm.PackageManager;
import android.graphics.Typeface;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONException;
import org.json.JSONObject;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Setup screen: grant CoMaps access, start/stop sharing, see what the e-reader gets. */
public class MainActivity extends Activity {
    private static final int REQ_ACCESS = 1;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private TextView status, addresses, preview;
    private Button access, toggle, media;
    private TextView mediaHint;
    private Button openApps, location;
    private LinearLayout placesBox;

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            update();
            ui.postDelayed(this, 2000);
        }
    };

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        int pad = (int) (20 * getResources().getDisplayMetrics().density);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(pad, pad * 2, pad, pad);

        TextView title = new TextView(this);
        title.setText("RideLink");
        title.setTextSize(28);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        status = text(root, 18);
        access = new Button(this);
        access.setText("Allow access to CoMaps navigation");
        access.setOnClickListener(v -> requestAccess());
        root.addView(access);

        media = new Button(this);
        media.setText("Allow media control (notification access)");
        media.setOnClickListener(v -> startActivity(
                new android.content.Intent(android.provider.Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)));
        root.addView(media);
        mediaHint = text(root, 13);
        mediaHint.setText("Turn on RideLink in the list. If Android says it's a restricted setting: "
                + "App info → RideLink → ⋮ → Allow restricted settings, then try again.");

        android.widget.Switch auto = new android.widget.Switch(this);
        auto.setText("Start automatically when CoMaps navigates");
        auto.setTextSize(16);
        auto.setChecked(Prefs.autoStart(this));
        auto.setOnCheckedChangeListener((v, on) -> Prefs.setAutoStart(this, on));
        root.addView(auto);

        android.widget.Switch focus = new android.widget.Switch(this);
        focus.setText("Ride Focus: Do Not Disturb while navigating");
        focus.setTextSize(16);
        focus.setChecked(Prefs.rideFocus(this));
        focus.setOnCheckedChangeListener((v, on) -> Prefs.setRideFocus(this, on));
        root.addView(focus);

        Button openApps = new Button(this);
        openApps.setText("Allow opening apps (display over other apps)");
        openApps.setOnClickListener(v -> startActivity(new android.content.Intent(
                android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                android.net.Uri.parse("package:" + getPackageName()))));
        root.addView(openApps);
        this.openApps = openApps;

        Button location = new Button(this);
        location.setText("Allow location (rain warning, start routes)");
        location.setOnClickListener(v -> requestPermissions(new String[]{
                "android.permission.ACCESS_FINE_LOCATION", "android.permission.ACCESS_COARSE_LOCATION"}, 3));
        root.addView(location);
        this.location = location;

        TextView placesTitle = text(root, 16);
        placesTitle.setTypeface(Typeface.DEFAULT_BOLD);
        placesTitle.setText("\nPlaces on the e-reader");
        TextView placesHelp = text(root, 13);
        placesHelp.setText("To add one: in CoMaps, open a place → Share → RideLink. Up to " + Places.MAX + ".");
        placesBox = new LinearLayout(this);
        placesBox.setOrientation(LinearLayout.VERTICAL);
        root.addView(placesBox);

        toggle = new Button(this);
        toggle.setOnClickListener(v -> {
            if (RideLinkService.running) RideLinkService.stop(this); else RideLinkService.start(this);
            ui.postDelayed(this::update, 300);
        });
        root.addView(toggle);

        addresses = text(root, 16);
        TextView label = text(root, 14);
        label.setText("\nWhat the e-reader receives:");
        preview = text(root, 13);
        preview.setTypeface(Typeface.MONOSPACE);

        ScrollView scroll = new ScrollView(this);
        scroll.addView(root);
        setContentView(scroll);

        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 2);
        }
    }

    private TextView text(LinearLayout parent, int sp) {
        TextView t = new TextView(this);
        t.setTextSize(sp);
        t.setPadding(0, 16, 0, 16);
        parent.addView(t, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));
        return t;
    }

    private void requestAccess() {
        String pkg = NavReader.findComaps(this);
        if (pkg != null) requestPermissions(new String[]{NavReader.permission(pkg)}, REQ_ACCESS);
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] results) {
        update();
    }

    @Override
    protected void onResume() {
        super.onResume();
        ui.post(tick);
    }

    @Override
    protected void onPause() {
        ui.removeCallbacks(tick);
        super.onPause();
    }

    private void update() {
        String pkg = NavReader.findComaps(this);
        boolean granted = pkg != null && NavReader.hasAccess(this, pkg);
        if (pkg == null) {
            status.setText("CoMaps not found. Install CoMaps (version 2026.11 or newer), then reopen RideLink.");
        } else if (!granted) {
            status.setText("Found " + pkg + ". Allow access so RideLink can read your directions.");
        } else {
            status.setText("Connected to " + pkg + ".");
        }
        access.setVisibility(pkg != null && !granted ? Button.VISIBLE : Button.GONE);
        boolean mediaOk = MediaBridge.hasAccess(this);
        media.setVisibility(mediaOk ? Button.GONE : Button.VISIBLE);
        mediaHint.setVisibility(mediaOk ? TextView.GONE : TextView.VISIBLE);
        openApps.setVisibility(Extras.canOpenApps(this) ? Button.GONE : Button.VISIBLE);
        location.setVisibility(Extras.hasLocation(this) ? Button.GONE : Button.VISIBLE);
        updatePlaces();
        toggle.setText(RideLinkService.running ? "Stop sharing" : "Start sharing with e-reader");

        StringBuilder sb = new StringBuilder();
        if (RideLinkService.running) {
            sb.append("On the e-reader, join this phone's hotspot. The plugin finds the phone by itself.\n");
            sb.append("Or set the phone address to:\n");
            for (String a : localAddresses()) sb.append("  ").append(a).append('\n');
            sb.append("Port ").append(StateServer.PORT);
        }
        addresses.setText(sb.toString());

        String json = RideLinkService.running ? RideLinkService.latest() : NavReader.read(this).toString();
        if (!RideLinkService.running) {
            try { json = new JSONObject(json).put("media", MediaBridge.read(this)).toString(); }
            catch (JSONException ignored) { }
        }
        try {
            preview.setText(new JSONObject(json).toString(2));
        } catch (JSONException e) {
            preview.setText(json);
        }
    }

    private int shownPlaces = -1;

    private void updatePlaces() {
        java.util.List<Places.Place> places = Places.load(this);
        if (places.size() == shownPlaces) return;
        shownPlaces = places.size();
        placesBox.removeAllViews();
        if (places.isEmpty()) {
            TextView none = new TextView(this);
            none.setText("No places yet.");
            placesBox.addView(none);
        }
        for (int i = 0; i < places.size(); i++) {
            final int index = i;
            LinearLayout row = new LinearLayout(this);
            row.setOrientation(LinearLayout.HORIZONTAL);
            TextView name = new TextView(this);
            name.setText(places.get(i).name);
            name.setTextSize(16);
            row.addView(name, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
            Button remove = new Button(this);
            remove.setText("Remove");
            remove.setOnClickListener(v -> {
                java.util.List<Places.Place> all = Places.load(this);
                all.remove(index);
                Places.save(this, all);
                shownPlaces = -1;
                updatePlaces();
            });
            row.addView(remove);
            placesBox.addView(row);
        }
    }

    private static List<String> localAddresses() {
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
