package dev.ridelink;

import android.app.Notification;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.service.notification.StatusBarNotification;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Directions from another navigation app's notification (Google Maps, Komoot,
 * OsmAnd…), for when CoMaps isn't navigating. Less than CoMaps shares: the
 * arrow comes as a picture, which is converted to black and white for e-ink.
 */
final class NotificationNav {
    private NotificationNav() {}

    private static final Pattern DIST = Pattern.compile(
            "(\\d+(?:[.,]\\d+)?)\\s*(km|m|mi|ft|yd)\\b", Pattern.CASE_INSENSITIVE);
    private static final Pattern DIST_ONLY = Pattern.compile(
            "^\\s*(?:in\\s+|in\\s|en\\s+|a\\s+)?(\\d+(?:[.,]\\d+)?)\\s*(km|m|mi|ft|yd)\\s*$", Pattern.CASE_INSENSITIVE);
    private static final Pattern TIME = Pattern.compile(
            "\\b(\\d{1,2}:\\d{2}(?:\\s?[AaPp]\\.?\\s?[Mm]\\.?)?)");

    // Last converted arrow, served at /turn.png.
    private static volatile byte[] turnPng;
    private static volatile String turnHash;
    private static volatile String turnSourceKey;

    static byte[] turnPng() { return turnPng; }

    private static String clean(CharSequence cs) {
        return cs == null ? "" : cs.toString().replace(' ', ' ').replace(' ', ' ').trim();
    }

    /** RideLink state from a navigation notification. */
    static JSONObject read(Context context, StatusBarNotification sbn) throws JSONException {
        Notification n = sbn.getNotification();
        String title = clean(n.extras.getCharSequence(Notification.EXTRA_TITLE));
        String text = clean(n.extras.getCharSequence(Notification.EXTRA_TEXT));
        String big = clean(n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT));
        String sub = clean(n.extras.getCharSequence(Notification.EXTRA_SUB_TEXT));
        String info = clean(n.extras.getCharSequence(Notification.EXTRA_INFO_TEXT));
        if (text.isEmpty()) text = big;

        // Distance to the turn: usually the title on its own ("350 m"), sometimes inside it.
        String dist = "", value = "", unit = "", instruction;
        Matcher m;
        if ((m = DIST_ONLY.matcher(title)).matches()) {
            value = m.group(1); unit = m.group(2); instruction = text;
        } else if ((m = DIST_ONLY.matcher(text)).matches()) {
            value = m.group(1); unit = m.group(2); instruction = title;
        } else if ((m = DIST.matcher(title)).find()) {
            value = m.group(1); unit = m.group(2);
            String rest = (title.substring(0, m.start()) + title.substring(m.end())).replaceAll("^[\\s·,-]+|[\\s·,-]+$", "");
            instruction = rest.isEmpty() ? text : (text.isEmpty() ? rest : rest + "\n" + text);
        } else {
            instruction = title.isEmpty() ? text : (text.isEmpty() ? title : title + "\n" + text);
        }
        if (!value.isEmpty()) dist = value + " " + unit;

        // Arrival time and distance left, usually in the sub text ("18:30 · 4.2 km").
        String extra = sub + " " + info;
        Matcher t = TIME.matcher(extra);
        Matcher d = DIST.matcher(extra);

        JSONObject out = new JSONObject()
                .put("v", 1)
                .put("updated_ms", System.currentTimeMillis())
                .put("status", "navigating")
                .put("session_state", "OnRoute")
                .put("source", sbn.getPackageName())
                .put("source_app", appLabel(context, sbn.getPackageName()))
                .put("turn", guessTurn(instruction))
                .put("instruction", instruction)
                .put("dist_to_turn", dist)
                .put("dist_to_turn_value", value)
                .put("dist_to_turn_unit", unit)
                .put("dist_to_target", d.find() ? d.group(1) + " " + d.group(2) : "")
                .put("eta", t.find() ? t.group(1) : "")
                .put("current_street", "");

        String hash = updateArrow(context, sbn);
        if (hash != null) out.put("turn_image", "/turn.png?h=" + hash);
        return out;
    }

    /** Best guess at the turn from the words, for apps without an arrow picture. */
    static String guessTurn(String instruction) {
        String s = instruction.toLowerCase(Locale.ROOT);
        boolean right = s.contains("right") || s.contains("rechts") || s.contains("derecha") || s.contains("dreta");
        boolean left = s.contains("left") || s.contains("links") || s.contains("izquierda") || s.contains("esquerra");
        if (s.contains("roundabout") || s.contains("kreisverkehr") || s.contains("rotonda")) return "ENTER_ROUND_ABOUT";
        if (s.contains("u-turn") || s.contains("wenden") || s.contains("cambio de sentido")) return "U_TURN_LEFT";
        if (s.contains("arrive") || s.contains("destination") || s.contains("ziel") || s.contains("destino")) return "REACHED_YOUR_DESTINATION";
        boolean slight = s.contains("slight") || s.contains("keep") || s.contains("leicht") || s.contains("halten") || s.contains("ligeramente") || s.contains("mantente");
        boolean sharp = s.contains("sharp") || s.contains("scharf") || s.contains("cerrado");
        if (right) return sharp ? "TURN_SHARP_RIGHT" : slight ? "TURN_SLIGHT_RIGHT" : "TURN_RIGHT";
        if (left) return sharp ? "TURN_SHARP_LEFT" : slight ? "TURN_SLIGHT_LEFT" : "TURN_LEFT";
        return "GO_STRAIGHT";
    }

    /** Convert the notification's arrow to a 1-bit PNG; returns its hash, or null if there's no arrow. */
    private static String updateArrow(Context context, StatusBarNotification sbn) {
        String key = sbn.getKey() + "@" + sbn.getPostTime();
        if (key.equals(turnSourceKey)) return turnHash;
        Bitmap src = largeIcon(context, sbn.getNotification());
        turnSourceKey = key;
        if (src == null) {
            turnPng = null;
            turnHash = null;
            return null;
        }
        Bitmap bw = toBlackAndWhite(src);
        ByteArrayOutputStream png = new ByteArrayOutputStream();
        bw.compress(Bitmap.CompressFormat.PNG, 100, png);
        byte[] bytes = png.toByteArray();
        String hash = Integer.toHexString(java.util.Arrays.hashCode(bytes));
        turnPng = bytes;
        turnHash = hash;
        return hash;
    }

    private static Bitmap largeIcon(Context context, Notification n) {
        Icon icon = n.getLargeIcon();
        if (icon != null) {
            Drawable d = icon.loadDrawable(context);
            if (d != null) {
                int w = Math.max(1, d.getIntrinsicWidth()), h = Math.max(1, d.getIntrinsicHeight());
                Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
                Canvas c = new Canvas(b);
                d.setBounds(0, 0, w, h);
                d.draw(c);
                return b;
            }
        }
        Object extra = n.extras.get(Notification.EXTRA_LARGE_ICON);
        return extra instanceof Bitmap ? (Bitmap) extra : null;
    }

    /** Height the arrow is enlarged to; the e-reader shows it a few hundred pixels tall. */
    private static final int ARROW_PX = 512;

    /**
     * Arrow pixels black, everything else white, with soft edges. Arrows are drawn
     * either on a transparent background (use the alpha) or on a solid one (use the
     * difference from the corner colour). The picture is small, so it is enlarged
     * first: cutting to black and white at the original size looks blocky.
     */
    static Bitmap toBlackAndWhite(Bitmap source) {
        Bitmap src = source.copy(Bitmap.Config.ARGB_8888, false);
        if (src.getHeight() < ARROW_PX) {
            int width = Math.max(1, Math.round(src.getWidth() * (float) ARROW_PX / src.getHeight()));
            src = Bitmap.createScaledBitmap(src, width, ARROW_PX, true);
        }
        int w = src.getWidth(), h = src.getHeight();
        int[] px = new int[w * h];
        src.getPixels(px, 0, w, 0, 0, w, h);
        int opaque = 0;
        for (int p : px) if (Color.alpha(p) > 128) opaque++;
        boolean useAlpha = opaque < px.length * 0.85;
        int bg = px[0];
        int[] out = new int[w * h];
        for (int i = 0; i < px.length; i++) {
            int p = px[i];
            int ink; // 0 = paper, 255 = full ink
            if (useAlpha) {
                ink = ramp(Color.alpha(p), 96, 160);
            } else {
                int diff = Math.abs(Color.red(p) - Color.red(bg)) + Math.abs(Color.green(p) - Color.green(bg))
                        + Math.abs(Color.blue(p) - Color.blue(bg));
                ink = ramp(diff, 90, 150);
            }
            int grey = 255 - ink;
            out[i] = Color.rgb(grey, grey, grey);
        }
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888);
    }

    private static int ramp(int value, int from, int to) {
        return Math.max(0, Math.min(255, (value - from) * 255 / (to - from)));
    }

    private static String appLabel(Context context, String pkg) {
        try {
            android.content.pm.PackageManager pm = context.getPackageManager();
            return pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString();
        } catch (android.content.pm.PackageManager.NameNotFoundException e) {
            return pkg;
        }
    }
}
