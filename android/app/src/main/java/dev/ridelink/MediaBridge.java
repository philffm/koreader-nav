package dev.ridelink;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.provider.Settings;
import android.view.KeyEvent;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.List;

/** What's playing on the phone, and play/pause/next/previous for it. */
final class MediaBridge {
    private MediaBridge() {}

    static boolean hasAccess(Context context) {
        String enabled = Settings.Secure.getString(context.getContentResolver(), "enabled_notification_listeners");
        ComponentName me = new ComponentName(context, MediaListener.class);
        return enabled != null && (enabled.contains(me.flattenToString()) || enabled.contains(me.flattenToShortString()));
    }

    /** The session to show and control: the one playing, else the most recent. */
    private static MediaController active(Context context) {
        if (!hasAccess(context)) return null;
        MediaSessionManager msm = context.getSystemService(MediaSessionManager.class);
        List<MediaController> sessions;
        try {
            sessions = msm.getActiveSessions(new ComponentName(context, MediaListener.class));
        } catch (SecurityException e) {
            return null;
        }
        for (MediaController c : sessions) {
            PlaybackState s = c.getPlaybackState();
            if (s != null && s.getState() == PlaybackState.STATE_PLAYING) return c;
        }
        return sessions.isEmpty() ? null : sessions.get(0);
    }

    static JSONObject read(Context context) {
        JSONObject out = new JSONObject();
        try {
            boolean access = hasAccess(context);
            out.put("available", access);
            out.put("volume", volume(context));
            if (!access) return out;
            MediaController c = active(context);
            if (c == null) return out.put("playing", false);
            out.put("app", appLabel(context, c.getPackageName()));
            MediaMetadata meta = c.getMetadata();
            if (meta != null) {
                out.put("title", meta.getString(MediaMetadata.METADATA_KEY_TITLE));
                String artist = meta.getString(MediaMetadata.METADATA_KEY_ARTIST);
                if (artist == null) artist = meta.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST);
                out.put("artist", artist);
            }
            PlaybackState s = c.getPlaybackState();
            out.put("playing", s != null && s.getState() == PlaybackState.STATE_PLAYING);
            // What's next, if the player says (many don't).
            java.util.List<android.media.session.MediaSession.QueueItem> queue = c.getQueue();
            if (queue != null && queue.size() > 1) {
                long current = s == null ? -1 : s.getActiveQueueItemId();
                int start = 0;
                for (int i = 0; i < queue.size(); i++) if (queue.get(i).getQueueId() == current) start = i + 1;
                org.json.JSONArray next = new org.json.JSONArray();
                for (int i = start; i < queue.size() && next.length() < 5; i++) {
                    android.media.MediaDescription d = queue.get(i).getDescription();
                    if (d.getTitle() == null) continue;
                    next.put(new JSONObject().put("id", queue.get(i).getQueueId()).put("title", d.getTitle().toString())
                            .put("artist", d.getSubtitle() == null ? "" : d.getSubtitle().toString()));
                }
                if (next.length() > 0) out.put("queue", next);
            }
            // Podcasts and audiobooks: long items get ±30 s instead of previous/next.
            long duration = meta == null ? 0 : meta.getLong(MediaMetadata.METADATA_KEY_DURATION);
            out.put("long_form", duration >= LONG_FORM_MS);
            // Whole minutes still to play, so the e-reader redraws once a minute at most.
            if (duration > 0 && s != null && s.getPosition() >= 0) {
                long position = s.getPosition();
                if (s.getState() == PlaybackState.STATE_PLAYING && s.getLastPositionUpdateTime() > 0) {
                    position += (long) ((android.os.SystemClock.elapsedRealtime() - s.getLastPositionUpdateTime())
                            * s.getPlaybackSpeed());
                }
                if (position < duration) out.put("left_min", (duration - position + 59_999) / 60_000);
            }
        } catch (JSONException ignored) { }
        return out;
    }

    private static final long LONG_FORM_MS = 20 * 60_000;
    private static final long SKIP_MS = 30_000;

    /** Music volume in percent. */
    static int volume(Context context) {
        AudioManager am = context.getSystemService(AudioManager.class);
        int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
        return max == 0 ? 0 : Math.round(am.getStreamVolume(AudioManager.STREAM_MUSIC) * 100f / max);
    }

    /** Jump by delta ms: seek if the app allows it, else its own fast-forward/rewind. */
    private static void skip(MediaController c, long delta) {
        PlaybackState s = c.getPlaybackState();
        MediaController.TransportControls t = c.getTransportControls();
        if (s != null && (s.getActions() & PlaybackState.ACTION_SEEK_TO) != 0) {
            long pos = s.getPosition();
            if (s.getState() == PlaybackState.STATE_PLAYING) {
                pos += (long) ((android.os.SystemClock.elapsedRealtime() - s.getLastPositionUpdateTime()) * s.getPlaybackSpeed());
            }
            t.seekTo(Math.max(0, pos + delta));
        } else if (delta > 0) {
            t.fastForward();
        } else {
            t.rewind();
        }
    }

    /** "toggle", "next", "prev", "fwd30", "back30", "volup", "voldown". False if unknown. */
    static boolean command(Context context, String name) {
        if ("volup".equals(name) || "voldown".equals(name)) {
            AudioManager am = context.getSystemService(AudioManager.class);
            am.adjustStreamVolume(AudioManager.STREAM_MUSIC,
                    "volup".equals(name) ? AudioManager.ADJUST_RAISE : AudioManager.ADJUST_LOWER, 0);
            return true;
        }
        MediaController c = active(context);
        if (name.startsWith("queue/")) {
            if (c == null) return false;
            try { c.getTransportControls().skipToQueueItem(Long.parseLong(name.substring(6))); }
            catch (NumberFormatException e) { return false; }
            return true;
        }
        if (c != null && ("fwd30".equals(name) || "back30".equals(name))) {
            skip(c, "fwd30".equals(name) ? SKIP_MS : -SKIP_MS);
            return true;
        }
        if (c != null) {
            MediaController.TransportControls t = c.getTransportControls();
            switch (name) {
                case "toggle":
                    PlaybackState s = c.getPlaybackState();
                    if (s != null && s.getState() == PlaybackState.STATE_PLAYING) t.pause(); else t.play();
                    return true;
                case "next": t.skipToNext(); return true;
                case "prev": t.skipToPrevious(); return true;
                default: return false;
            }
        }
        // No session (nothing played yet, or no access): a media key resumes the last player.
        int key;
        switch (name) {
            case "toggle": key = KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE; break;
            case "next": key = KeyEvent.KEYCODE_MEDIA_NEXT; break;
            case "prev": key = KeyEvent.KEYCODE_MEDIA_PREVIOUS; break;
            default: return false;
        }
        AudioManager am = context.getSystemService(AudioManager.class);
        am.dispatchMediaKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, key));
        am.dispatchMediaKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, key));
        return true;
    }

    private static String appLabel(Context context, String pkg) {
        try {
            PackageManager pm = context.getPackageManager();
            ApplicationInfo info = pm.getApplicationInfo(pkg, 0);
            return pm.getApplicationLabel(info).toString();
        } catch (PackageManager.NameNotFoundException e) {
            return pkg;
        }
    }
}
