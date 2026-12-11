package dev.ridelink;

import android.app.Notification;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.content.Intent;
import android.os.Bundle;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import android.util.Log;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.Locale;

/**
 * Notification access is what lets RideLink control media, see calls,
 * messages and Strava, start itself when CoMaps navigates, and switch on
 * Ride Focus. (Named MediaListener because Android ties the user's grant to
 * this class name; renaming it would ask for access again.)
 */
public class MediaListener extends NotificationListenerService {
    private static final String TAG = "RideLink";
    static final String QUICK_REPLY = "Riding, call you later";
    private static final long MESSAGE_SHOW_MS = 60_000;

    private static volatile MediaListener instance;

    // Latest call / message / Strava, as seen in notifications.
    private static volatile StatusBarNotification call, message, strava, nav;

    /** Another app's navigation notification (Google Maps, Komoot…), or null. */
    static StatusBarNotification navNotification() { return nav; }
    private static volatile long messageAt;
    private static volatile String dismissedMessageKey;

    @Override
    public void onListenerConnected() {
        instance = this;
        for (StatusBarNotification sbn : getActiveNotifications()) consider(sbn);
    }

    @Override
    public void onListenerDisconnected() {
        instance = null;
    }

    @Override
    public void onNotificationPosted(StatusBarNotification sbn) {
        consider(sbn);
    }

    @Override
    public void onNotificationRemoved(StatusBarNotification sbn) {
        String key = sbn.getKey();
        if (call != null && call.getKey().equals(key)) call = null;
        if (message != null && message.getKey().equals(key)) message = null;
        if (strava != null && strava.getKey().equals(key)) strava = null;
        if (nav != null && nav.getKey().equals(key)) nav = null;
    }

    private void consider(StatusBarNotification sbn) {
        Notification n = sbn.getNotification();
        String pkg = sbn.getPackageName();
        if (pkg.equals(getPackageName())) return;

        // Navigation apps post an ongoing "navigation" notification during a route.
        // CoMaps' data comes from its provider; other apps' from this notification.
        if (Notification.CATEGORY_NAVIGATION.equals(n.category)) {
            if (!pkg.startsWith("app.comaps") && sbn.isOngoing()) nav = sbn;
            // Auto start when a route starts.
            if (Prefs.autoStart(this) && !RideLinkService.running) {
                try {
                    RideLinkService.start(this);
                } catch (RuntimeException e) {
                    Log.w(TAG, "Android didn't allow auto start: " + e.getMessage());
                }
            }
            return;
        }
        if (pkg.equals("com.strava")) {
            // Only the ongoing recording notification, not kudos or weekly summaries.
            if (sbn.isOngoing()) strava = sbn;
            return;
        }
        if (Notification.CATEGORY_CALL.equals(n.category)) {
            call = sbn;
            return;
        }
        boolean isMessage = Notification.CATEGORY_MESSAGE.equals(n.category)
                || n.extras.containsKey(Notification.EXTRA_MESSAGES);
        if (isMessage && (n.flags & Notification.FLAG_GROUP_SUMMARY) == 0 && !sbn.isOngoing()) {
            message = sbn;
            messageAt = System.currentTimeMillis();
        }
    }

    // ---- State for the e-reader ----

    private static String text(Bundle extras, String key) {
        CharSequence cs = extras.getCharSequence(key);
        return cs == null ? "" : cs.toString();
    }

    /** True for a call that is ringing rather than already answered. */
    private static boolean isRinging(Notification n) {
        if (n.extras.containsKey("android.callType")) {
            return n.extras.getInt("android.callType") == 1; // CallStyle: 1 incoming, 2 ongoing, 3 screening
        }
        return n.fullScreenIntent != null;
    }

    static JSONObject callState() throws JSONException {
        StatusBarNotification c = call;
        if (c == null) return null;
        Notification n = c.getNotification();
        return new JSONObject()
                .put("state", isRinging(n) ? "ringing" : "active")
                .put("name", text(n.extras, Notification.EXTRA_TITLE));
    }

    static JSONObject messageState(android.content.Context context) throws JSONException {
        StatusBarNotification m = message;
        if (m == null || m.getKey().equals(dismissedMessageKey)
                || System.currentTimeMillis() - messageAt > MESSAGE_SHOW_MS) return null;
        Notification n = m.getNotification();
        return new JSONObject()
                .put("id", m.getKey())
                .put("app", appLabel(context, m.getPackageName()))
                .put("from", text(n.extras, Notification.EXTRA_TITLE))
                .put("text", text(n.extras, Notification.EXTRA_TEXT))
                .put("can_reply", replyAction(n) != null);
    }

    static boolean stravaRecording() {
        return strava != null;
    }

    static JSONObject stravaState() throws JSONException {
        StatusBarNotification s = strava;
        if (s == null) return null;
        Notification n = s.getNotification();
        return new JSONObject()
                .put("title", text(n.extras, Notification.EXTRA_TITLE))
                .put("text", text(n.extras, Notification.EXTRA_TEXT));
    }

    private static String appLabel(android.content.Context context, String pkg) {
        try {
            android.content.pm.PackageManager pm = context.getPackageManager();
            return pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString();
        } catch (android.content.pm.PackageManager.NameNotFoundException e) {
            return "";
        }
    }

    // ---- Commands from the e-reader ----

    private static Notification.Action replyAction(Notification n) {
        if (n.actions == null) return null;
        for (Notification.Action a : n.actions) {
            if (a.getRemoteInputs() != null && a.getRemoteInputs().length > 0) return a;
        }
        return null;
    }

    /** The call notification's own button whose label matches one of the words. */
    private static Notification.Action callAction(Notification n, String... words) {
        if (n.actions == null) return null;
        for (Notification.Action a : n.actions) {
            String label = a.title == null ? "" : a.title.toString().toLowerCase(Locale.ROOT);
            for (String w : words) if (label.contains(w)) return a;
        }
        return null;
    }

    private static final String[] ANSWER = {"answer", "accept", "annehmen", "antworten", "contestar", "aceptar", "respondre"};
    private static final String[] DECLINE = {"decline", "reject", "hang up", "end", "ablehnen", "auflegen", "beenden", "rechazar", "colgar", "rebutjar", "penjar"};

    /** "answer" or "decline". Uses the call notification's buttons; no phone permission needed. */
    static boolean callCommand(android.content.Context context, String what) {
        StatusBarNotification c = call;
        if (c == null) return false;
        Notification.Action a = callAction(c.getNotification(), "answer".equals(what) ? ANSWER : DECLINE);
        if (a == null) return false;
        try {
            a.actionIntent.send();
            return true;
        } catch (PendingIntent.CanceledException e) {
            return false;
        }
    }

    static boolean dismissMessage() {
        StatusBarNotification m = message;
        if (m == null) return false;
        dismissedMessageKey = m.getKey();
        return true;
    }

    static boolean replyToMessage(android.content.Context context) {
        StatusBarNotification m = message;
        if (m == null) return false;
        Notification.Action a = replyAction(m.getNotification());
        if (a == null) return false;
        Intent fill = new Intent();
        Bundle results = new Bundle();
        for (RemoteInput ri : a.getRemoteInputs()) results.putCharSequence(ri.getResultKey(), QUICK_REPLY);
        RemoteInput.addResultsToIntent(a.getRemoteInputs(), fill, results);
        try {
            a.actionIntent.send(context, 0, fill);
            dismissedMessageKey = m.getKey();
            return true;
        } catch (PendingIntent.CanceledException e) {
            return false;
        }
    }

    // ---- Ride Focus ----
    // Whether RideLink switched Do Not Disturb on is saved, so it's switched off
    // again even if RideLink was killed mid-ride.

    /** Turn Do Not Disturb (priority only) on for the ride, unless it's already on. */
    static void focusOn() {
        MediaListener l = instance;
        if (l == null || Prefs.focusByUs(l)) return;
        if (l.getCurrentInterruptionFilter() == INTERRUPTION_FILTER_ALL) {
            l.requestInterruptionFilter(INTERRUPTION_FILTER_PRIORITY);
            Prefs.setFocusByUs(l, true);
        }
    }

    /** Switch Do Not Disturb off again, but only if RideLink switched it on. */
    static void focusOff() {
        MediaListener l = instance;
        if (l == null || !Prefs.focusByUs(l)) return;
        Prefs.setFocusByUs(l, false);
        if (l.getCurrentInterruptionFilter() == INTERRUPTION_FILTER_PRIORITY) {
            l.requestInterruptionFilter(INTERRUPTION_FILTER_ALL);
        }
    }

    static boolean focusActive() {
        MediaListener l = instance;
        return l != null && Prefs.focusByUs(l) && l.getCurrentInterruptionFilter() != INTERRUPTION_FILTER_ALL;
    }
}
