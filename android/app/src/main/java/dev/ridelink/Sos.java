package dev.ridelink;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.location.Location;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.telephony.SmsManager;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.function.Consumer;

/**
 * The emergency button. The phone does everything: it counts down, sends the SMS and keeps
 * sharing the position; the e-reader only shows this state and sends start / cancel / now / stop.
 * Phases: idle, countdown, sending, sent, failed. "sent" is only reached when the phone's SMS
 * service reports success for at least one contact, never before.
 */
final class Sos {
    private Sos() {}

    private static final String TAG = "RideLink";
    private static final String ACTION_SENT = "dev.ridelink.SOS_SENT";
    /** How often the position is sent again after the alert, and when sharing ends by itself. */
    static final long SHARE_EVERY_MS = 60_000, SHARE_CAP_MS = 3 * 60 * 60_000L;

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static String phase = "idle";
    private static long deadline, sentAt, shareUntil;
    private static int generation;
    private static boolean sharing, receiverOn;
    private static final List<String> okNames = new ArrayList<>();
    /** Per contact of the first send: {parts still unreported, parts failed}. */
    private static final Map<Integer, int[]> pending = new HashMap<>();
    private static List<String[]> targets = new ArrayList<>();
    private static Consumer<Boolean> testDone;

    static synchronized boolean active() {
        return !phase.equals("idle");
    }

    static boolean hasSmsPermission(Context c) {
        return c.checkSelfPermission(android.Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED;
    }

    static boolean ready(Context c) {
        return hasSmsPermission(c) && !Prefs.sosContacts(c).isEmpty();
    }

    // ---- Commands from the e-reader ----

    /** Starts the countdown. Only when set up, and not while an alert is already out. */
    static synchronized boolean start(Context c) {
        if (phase.equals("countdown")) return true;
        if (!(phase.equals("idle") || phase.equals("failed")) || !ready(c)) return false;
        phase = "countdown";
        long ms = Prefs.sosCountdown(c) * 1000L;
        deadline = System.currentTimeMillis() + ms;
        Context app = c.getApplicationContext();
        int gen = ++generation;
        main.postDelayed(() -> fire(app, gen), ms);
        return true;
    }

    /** Stops the countdown; nothing has been sent. */
    static synchronized boolean cancel() {
        if (!phase.equals("countdown")) return false;
        phase = "idle";
        generation++;
        main.removeCallbacksAndMessages(null);
        return true;
    }

    /** Skips the rest of the countdown. A stray request cannot send anything outside a countdown. */
    static synchronized boolean now(Context c) {
        if (!phase.equals("countdown")) return false;
        generation++;
        main.removeCallbacksAndMessages(null);
        sendAlert(c.getApplicationContext());
        return true;
    }

    /** Ends the sharing (telling the contacts), or clears a failed alert. */
    static synchronized boolean stop(Context c) {
        if (phase.equals("sent") && sharing) {
            sendTo(c.getApplicationContext(), Prefs.sosContacts(c), who(c) + " has stopped sharing the position. Please call to check.", 0, null);
        }
        boolean was = !phase.equals("idle");
        phase = "idle";
        sharing = false;
        generation++;
        main.removeCallbacksAndMessages(null);
        return was;
    }

    /**
     * The general emergency number where the rider is: 112 (the EU number, which GSM networks
     * mostly route to the local service) unless a few well-known countries use another one.
     */
    static String autoNumber(Context c) {
        String country = "";
        try {
            android.telephony.TelephonyManager tm = c.getSystemService(android.telephony.TelephonyManager.class);
            country = tm.getNetworkCountryIso();
            if (country == null || country.isEmpty()) country = tm.getSimCountryIso();
        } catch (RuntimeException ignored) { }
        switch (country == null ? "" : country.toLowerCase(Locale.ROOT)) {
            case "us": case "ca": case "mx": return "911";
            case "au": return "000";
            case "nz": return "111";
            case "gb": return "999";
            default: return "112";
        }
    }

    /** What the e-reader button dials: the rider's own number if set, else the one for this country. */
    static String number(Context c) {
        String own = Prefs.sosNumber(c);
        return own.isEmpty() ? autoNumber(c) : own;
    }

    /** Opens the dialer with the emergency number filled in. Android does not let apps place emergency calls. */
    static boolean dial(Context c) {
        if (!Prefs.sosOffer112(c) || !Extras.canOpenApps(c)) return false;
        Intent i = new Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", number(c), null)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            c.startActivity(i);
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "Could not open the dialer", e);
            return false;
        }
    }

    // ---- Sending ----

    private static synchronized void fire(Context app, int gen) {
        if (gen != generation || !phase.equals("countdown")) return;
        sendAlert(app);
    }

    private static void sendAlert(Context app) {
        phase = "sending";
        okNames.clear();
        pending.clear();
        List<String[]> contacts = Prefs.sosContacts(app);
        targets = contacts;
        int gen = ++generation;
        if (contacts.isEmpty() || !hasSmsPermission(app)) {
            phase = "failed";
            return;
        }
        sendTo(app, contacts, who(app) + " needs help. " + where(app) + " Sent by RideLink.", gen, null);
        // No answer from the SMS service for a minute counts as not sent.
        main.postDelayed(() -> timeout(gen), 60_000);
    }

    private static synchronized void timeout(int gen) {
        if (gen == generation && phase.equals("sending")) finish();
    }

    private static String who(Context c) {
        String n = Prefs.sosName(c);
        return n.isEmpty() ? "Someone using RideLink" : n;
    }

    private static String where(Context c) {
        Location l = Extras.lastLocation(c);
        if (l == null) return "Position unknown.";
        long age = Math.max(0, (System.currentTimeMillis() - l.getTime()) / 1000);
        String ago = age < 90 ? age + " s" : (age / 60) + " min";
        return String.format(Locale.ROOT, "Position: https://www.openstreetmap.org/?mlat=%.5f&mlon=%.5f (fix %s ago).",
                l.getLatitude(), l.getLongitude(), ago);
    }

    /** Sends one text to each contact. gen > 0 tracks the result of that first alert. */
    private static void sendTo(Context app, List<String[]> to, String text, int gen, Consumer<Boolean> done) {
        ensureReceiver(app);
        SmsManager sms = app.getSystemService(SmsManager.class);
        for (int i = 0; i < to.size(); i++) {
            try {
                ArrayList<String> parts = sms.divideMessage(text);
                ArrayList<PendingIntent> sent = new ArrayList<>();
                for (int p = 0; p < parts.size(); p++) {
                    Intent in = new Intent(ACTION_SENT).setPackage(app.getPackageName())
                            .putExtra("gen", gen).putExtra("n", i).putExtra("test", done != null);
                    sent.add(PendingIntent.getBroadcast(app, (gen * 64 + i) * 16 + (p % 16), in,
                            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
                }
                if (gen > 0) pending.put(i, new int[]{parts.size(), 0});
                if (done != null) { testDone = done; pending.put(i, new int[]{parts.size(), 0}); }
                sms.sendMultipartTextMessage(to.get(i)[1], null, parts, sent, null);
            } catch (RuntimeException e) {
                Log.w(TAG, "SMS not sent: " + e.getMessage());
                if (gen > 0) pending.put(i, new int[]{0, 1});
                if (done != null) { Consumer<Boolean> d = done; testDone = null; main.post(() -> d.accept(false)); }
            }
        }
        if (gen > 0) afterResult(gen, to);
    }

    private static synchronized void ensureReceiver(Context app) {
        if (receiverOn) return;
        BroadcastReceiver r = new BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent in) {
                onResult(in.getIntExtra("gen", 0), in.getIntExtra("n", 0), in.getBooleanExtra("test", false),
                        getResultCode() == Activity.RESULT_OK);
            }
        };
        IntentFilter f = new IntentFilter(ACTION_SENT);
        if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(r, f, Context.RECEIVER_NOT_EXPORTED);
        else app.registerReceiver(r, f);
        receiverOn = true;
    }

    private static synchronized void onResult(int gen, int n, boolean test, boolean ok) {
        if (test) {
            int[] t = pending.get(n);
            if (t != null && !ok) t[1]++;
            if (t != null && --t[0] <= 0 && testDone != null) {
                Consumer<Boolean> d = testDone;
                testDone = null;
                boolean good = t[1] == 0;
                main.post(() -> d.accept(good));
            }
            return;
        }
        if (gen != generation || !phase.equals("sending")) return;
        int[] p = pending.get(n);
        if (p == null) return;
        p[0]--;
        if (!ok) p[1]++;
        afterResult(gen, targets);
    }

    private static void afterResult(int gen, List<String[]> to) {
        if (gen != generation || !phase.equals("sending")) return;
        for (int i = 0; i < to.size(); i++) {
            int[] p = pending.get(i);
            if (p == null || p[0] > 0) return; // still waiting for someone
        }
        finish();
    }

    /** Called when every contact has reported (or the minute is up). */
    private static void finish() {
        okNames.clear();
        for (int i = 0; i < targets.size(); i++) {
            int[] p = pending.get(i);
            if (p != null && p[0] <= 0 && p[1] == 0) okNames.add(targets.get(i)[0]);
        }
        if (okNames.isEmpty()) {
            phase = "failed";
            return;
        }
        phase = "sent";
        sentAt = System.currentTimeMillis();
        sharing = true;
        shareUntil = sentAt + SHARE_CAP_MS;
        int gen = generation;
        Context app = appContext;
        if (app != null) scheduleShare(app, gen);
    }

    private static Context appContext;

    private static void scheduleShare(Context app, int gen) {
        main.postDelayed(() -> shareTick(app, gen), SHARE_EVERY_MS);
    }

    private static synchronized void shareTick(Context app, int gen) {
        if (gen != generation || !sharing) return;
        if (System.currentTimeMillis() > shareUntil) {
            stop(app);
            return;
        }
        List<String[]> to = new ArrayList<>();
        for (String[] t : targets) if (okNames.contains(t[0])) to.add(t);
        sendTo(app, to, "Update from " + who(app) + ": " + where(app), 0, null);
        scheduleShare(app, gen);
    }

    /** One test text to a number the rider typed (their own); done(true) once the SMS service says sent. */
    static boolean test(Context c, String number, Consumer<Boolean> done) {
        if (!hasSmsPermission(c) || number.trim().isEmpty() || active()) return false;
        List<String[]> one = new ArrayList<>();
        one.add(new String[]{"me", number.trim()});
        synchronized (Sos.class) {
            pending.clear();
            sendTo(c.getApplicationContext(), one, "RideLink test: this is how an alert would look. " + where(c), 0, done);
        }
        return true;
    }

    /** Remember an application context for timers started from callbacks. */
    static void init(Context c) {
        appContext = c.getApplicationContext();
    }

    // ---- What the e-reader sees ----

    /** {ready, phase, left, to, ok, dial}; "ready" is false until contacts and permission are set. */
    static synchronized JSONObject state(Context c) throws JSONException {
        JSONObject o = new JSONObject().put("ready", ready(c)).put("phase", phase);
        if (phase.equals("idle")) return o;
        JSONArray to = new JSONArray();
        for (String[] t : phase.equals("countdown") ? Prefs.sosContacts(c) : targets) to.put(t[0]);
        o.put("to", to);
        if (phase.equals("countdown")) {
            o.put("left", (int) Math.max(0, (deadline - System.currentTimeMillis() + 999) / 1000));
        }
        if (phase.equals("sent")) {
            JSONArray ok = new JSONArray();
            for (String n : okNames) ok.put(n);
            o.put("ok", ok).put("sent_at", sentAt);
        }
        o.put("dial", Prefs.sosOffer112(c) && Extras.canOpenApps(c)).put("number", number(c));
        return o;
    }
}
