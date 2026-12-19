package dev.ridelink;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.BatteryManager;
import android.content.pm.ServiceInfo;
import android.database.ContentObserver;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.service.notification.StatusBarNotification;
import android.util.Log;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;

/**
 * Foreground service: keeps the latest CoMaps state and serves it over HTTP
 * while a ride is on, even with the screen off.
 */
public class RideLinkService extends Service {
    private static final String TAG = "RideLink";
    private static final String CHANNEL = "ridelink";
    private static final int NOTIFICATION_ID = 1;
    private static final long POLL_MS = 2000;
    private static final long FOCUS_GRACE_MS = 60_000;
    private static final long IDLE_STOP_MS = 10 * 60_000;

    static volatile boolean running;
    private static volatile String latestMapJson;
    private static volatile String latestJson = "{\"v\":1,\"status\":\"starting\"}";

    private HandlerThread worker;
    private Handler handler;
    private StateServer server;
    private Ride ride;
    private ContentObserver observer;
    private android.os.PowerManager.WakeLock wake;
    private String observedPackage;
    private volatile long lastNavigatingAt = System.currentTimeMillis();
    private volatile long lastRequestAt = System.currentTimeMillis();
    /** When an e-reader last asked for the state; 0 = not since this app started. */
    static volatile long readerSeenAt;
    /** The last thing that went wrong, in words with the time, or "". */
    static volatile String lastProblem = "";
    private boolean gapNoted;
    private boolean lastHaveStreets;
    static boolean awake() { return instanceAwake; }
    private static volatile boolean instanceAwake;

    static String latest() { return latestJson; }

    /** Counts content changes; starts from the launch time so a restart never repeats a number. */
    private static final long SEQ_BASE = System.currentTimeMillis();
    private static volatile long seq = SEQ_BASE;
    private String lastBody = "";

    static void start(Context c) {
        c.startForegroundService(new Intent(c, RideLinkService.class));
    }

    static void stop(Context c) {
        c.stopService(new Intent(c, RideLinkService.class));
    }

    private final Runnable poll = new Runnable() {
        @Override public void run() {
            refresh();
            instanceAwake = wake != null && wake.isHeld();
            long gap = System.currentTimeMillis() - readerSeenAt;
            if (readerSeenAt > 0 && gap > 40_000 && !gapNoted) {
                gapNoted = true;
                lastProblem = "Reader silent for 40 s at " + new java.text.SimpleDateFormat("HH:mm", java.util.Locale.getDefault()).format(new java.util.Date());
            } else if (gap < 10_000) {
                gapNoted = false;
            }
            handler.postDelayed(this, POLL_MS);
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        startInForeground();
        // Screen off must not put the CPU to sleep: the e-reader polls every second,
        // and our own timer would otherwise stall until the phone is woken up.
        wake = getSystemService(android.os.PowerManager.class)
                .newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "ridelink:service");
        wake.setReferenceCounted(false);
        wake.acquire(12 * 60 * 60_000L);
        worker = new HandlerThread("RideLink-worker");
        worker.start();
        handler = new Handler(worker.getLooper());
        Sos.init(this);
        ride = new Ride(this, worker.getLooper());
        server = new StateServer(new StateServer.StateSource() {
            @Override public String code() {
                return Prefs.requirePairing(RideLinkService.this) ? Prefs.pairingCode(RideLinkService.this) : null;
            }
            @Override public long seq() { return seq; }
            @Override public byte[] asset(String name) { return readAsset("web/" + name); }
            @Override public byte[] page() { return readAsset("web/index.html"); }
            private byte[] readAsset(String name) {
                try (java.io.InputStream in = getAssets().open(name)) {
                    java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
                    byte[] buf = new byte[4096];
                    for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
                    return out.toByteArray();
                } catch (java.io.IOException e) {
                    return null;
                }
            }
            @Override public String json() {
                lastRequestAt = readerSeenAt = System.currentTimeMillis();
                return latest();
            }
            @Override public String json(boolean map) {
                String body = json();
                if (map && ride != null) ride.streetsAsked();
                return map && latestMapJson != null ? latestMapJson : body;
            }
            @Override public byte[] turnPng() { return NotificationNav.turnPng(); }
            @Override public String command(String path) {
                if (!runCommand(path)) return null;
                // Apps take a moment to react; answer with a fresh read shortly after.
                try { Thread.sleep(300); } catch (InterruptedException ignored) { }
                readNow();
                return latest();
            }
        });
        try {
            server.start();
        } catch (IOException e) {
            Log.e(TAG, "Could not open port " + StateServer.PORT, e);
            stopSelf();
            return;
        }
        running = true;
        handler.post(poll);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    /** Re-read CoMaps; (re)attach the change observer if CoMaps was installed or access granted. */
    private void refresh() {
        String pkg = NavReader.findComaps(this);
        if (pkg != null && NavReader.hasAccess(this, pkg) && !pkg.equals(observedPackage)) {
            unobserve();
            observer = new ContentObserver(handler) {
                @Override public void onChange(boolean selfChange) { readNow(); }
            };
            try {
                getContentResolver().registerContentObserver(NavReader.liveUri(pkg), false, observer);
                observedPackage = pkg;
            } catch (SecurityException e) {
                observer = null;
            }
        }
        readNow();
    }

    /** "media/…", "call/answer|decline", "message/reply|dismiss", "route/<n>", "assistant". */
    private boolean runCommand(String path) {
        String[] p = path.split("/", 2);
        if (p.length == 1) p = new String[]{p[0], ""};
        switch (p[0]) {
            case "media": return MediaBridge.command(this, p[1]);
            case "call": return MediaListener.callCommand(this, p[1]);
            case "route":
                try { return Extras.startRoute(this, Integer.parseInt(p[1])); }
                catch (NumberFormatException e) { return false; }
            case "assistant": return Extras.assistant(this);
            case "place": {
                String[] q = p[1].split("/", 2); // "<id>" or "<id>/<app>"
                return ride != null && ride.routeToPlace(q[0], q.length > 1 ? q[1] : "");
            }
            case "save": return ride != null && ride.savePending(p[1]);
            case "app":
                if (!Prefs.appScreen(this)) return false;
                try { return Apps.open(this, Integer.parseInt(p[1])); }
                catch (NumberFormatException e) { return false; }
            case "strava":
                // Only if switched on here, and never on top of a running recording.
                return Prefs.stravaStart(this) && !MediaListener.stravaRecording() && Extras.startStrava(this);
            case "bike": return Bike.command(this, p[1]);
            case "dock": return ride != null && ride.routeToDock(p[1]);
            case "places":
                if (ride != null) ride.wantPlaces();
                return true;
            case "sos":
                switch (p[1]) {
                    case "start": return Sos.start(this);
                    case "cancel": return Sos.cancel();
                    case "now": return Sos.now(this);
                    case "stop": return Sos.stop(this);
                    case "dial": return Sos.dial(this);
                    default: return false;
                }
            case "message":
                if ("reply".equals(p[1])) return MediaListener.replyToMessage(this);
                if ("dismiss".equals(p[1])) return MediaListener.dismissMessage();
                return false;
            default: return false;
        }
    }

    private synchronized void readNow() {
        JSONObject state = NavReader.read(this);
        boolean navigating = "navigating".equals(state.optString("status"));
        // CoMaps first; otherwise another navigation app's notification.
        StatusBarNotification other = MediaListener.navNotification();
        if (!navigating && other != null) {
            try {
                state = NotificationNav.read(this, other);
                navigating = true;
            } catch (JSONException | RuntimeException e) {
                Log.w(TAG, "Could not read navigation notification", e);
            }
        }
        long now = System.currentTimeMillis();
        if (navigating) {
            lastNavigatingAt = now;
            Extras.navSource = state.optString("source");
        }

        // Ride Focus: Do Not Disturb while navigating; off a minute after navigation ends.
        if (navigating && Prefs.rideFocus(this)) MediaListener.focusOn();
        else if (now - lastNavigatingAt > FOCUS_GRACE_MS) MediaListener.focusOff();

        try {
            state.put("media", MediaBridge.read(this));
            state.put("phone", battery());
            state.put("focus", MediaListener.focusActive());
            state.put("call", orNull(MediaListener.callState()));
            state.put("message", orNull(MediaListener.messageState(this)));
            state.put("strava", orNull(MediaListener.stravaState()));
            Extras.maybeCheckRain(this);
            state.put("rain", Extras.rain() == null ? JSONObject.NULL : Extras.rain());
            state.put("places", Places.names(this));
            state.put("can_open_apps", Extras.canOpenApps(this));
            state.put("sos", Sos.state(this));
            if (!Extras.routeProblem.isEmpty() && System.currentTimeMillis() - Extras.routeProblemAt < 60_000) {
                state.put("route_problem", Extras.routeProblem);
            }
            if (ride != null) ride.update(state, navigating);
            if (Prefs.appScreen(this) && Extras.canOpenApps(this)) state.put("apps", Apps.state(this));

            // The rider's choice. What is switched off isn't sent at all.
            org.json.JSONArray display = new org.json.JSONArray();
            for (String key : Prefs.displayOrder(this)) if (Prefs.displays(this, key)) display.put(key);
            state.put("display", display);
            if (!Prefs.displays(this, "comms")) { state.remove("call"); state.remove("message"); }
            if (!Prefs.displays(this, "strava")) state.remove("strava");
            // Without notification access we couldn't tell whether Strava is already recording.
            if (Prefs.stravaStart(this) && MediaListener.stravaState() == null && MediaBridge.hasAccess(this)
                    && Extras.canOpenApps(this) && Extras.hasStrava(this)) {
                state.put("strava_start", true);
            }
            if (!Prefs.displays(this, "speed")) state.remove("speed_kmh");
        } catch (JSONException ignored) { }
        // The read time changes on every poll and nobody shows it: it would make each state "new".
        state.remove("updated_ms");
        String body = state.toString();
        // The streets for map readers arrive some seconds after the route: that is a change for them (not for others).
        boolean haveStreets = ride != null && ride.streetsOut() != null && ride.streetsOut().length() > 0;
        if (!body.equals(lastBody) || haveStreets != lastHaveStreets) {
            lastBody = body;
            lastHaveStreets = haveStreets;
            seq++;
        }
        try { state.put("seq", seq); } catch (JSONException ignored) { }
        latestJson = state.toString();
        latestMapJson = null;
        try {
            org.json.JSONArray streets = ride == null ? null : ride.streetsOut();
            JSONObject path = state.optJSONObject("path");
            if (streets != null && streets.length() > 0 && path != null) {
                path.put("streets", streets);
                latestMapJson = state.toString();
                path.remove("streets");
            }
        } catch (JSONException ignored) { }

        // Nobody navigating and no e-reader asking for a while: stop to save battery.
        // The next CoMaps route starts RideLink again (auto start).
        if (Prefs.autoStart(this) && !Sos.active() && now - lastNavigatingAt > IDLE_STOP_MS && now - lastRequestAt > IDLE_STOP_MS) {
            stopSelf();
        }
    }

    private static Object orNull(JSONObject o) {
        return o == null ? JSONObject.NULL : o;
    }

    private JSONObject battery() throws JSONException {
        Intent b = registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        JSONObject out = new JSONObject();
        if (b == null) return out;
        int level = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
        int scale = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
        int status = b.getIntExtra(BatteryManager.EXTRA_STATUS, -1);
        return out.put("battery", level < 0 ? JSONObject.NULL : Math.round(level * 100f / scale))
                .put("charging", status == BatteryManager.BATTERY_STATUS_CHARGING
                        || status == BatteryManager.BATTERY_STATUS_FULL);
    }

    private void unobserve() {
        if (observer != null) getContentResolver().unregisterContentObserver(observer);
        observer = null;
        observedPackage = null;
    }

    private void startInForeground() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Ride display link",
                NotificationManager.IMPORTANCE_LOW));
        PendingIntent open = PendingIntent.getActivity(this, 0,
                new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        Notification n = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat)
                .setContentTitle("Velin Ride is on")
                .setContentText("Sharing CoMaps directions with your e-reader (port " + StateServer.PORT + ")")
                .setContentIntent(open)
                .setOngoing(true)
                .build();
        if (Build.VERSION.SDK_INT < 29) {
            startForeground(NOTIFICATION_ID, n);
            return;
        }
        int special = Build.VERSION.SDK_INT >= 34 ? ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE : 0;
        // The location type is what lets speed keep updating with the phone in a pocket.
        if (Extras.hasLocation(this)) {
            try {
                startForeground(NOTIFICATION_ID, n, special | ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
                return;
            } catch (SecurityException e) {
                Log.w(TAG, "Location not available from the background: " + e.getMessage());
            }
        }
        if (special != 0) startForeground(NOTIFICATION_ID, n, special);
        else startForeground(NOTIFICATION_ID, n);
    }

    @Override
    public void onDestroy() {
        running = false;
        MediaListener.focusOff();
        if (handler != null) {
            handler.removeCallbacksAndMessages(null);
            ride.stop();
            unobserve();
        }
        if (server != null) server.stop();
        if (worker != null) worker.quitSafely();
        if (wake != null && wake.isHeld()) wake.release();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
