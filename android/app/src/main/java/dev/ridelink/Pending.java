package dev.ridelink;

/** A destination shared to RideLink, waiting for the rider to say yes on the e-reader. */
final class Pending {
    private static final long VALID_MS = 15 * 60_000;
    private static volatile Places.Place place;
    private static volatile long at;

    private Pending() { }

    /** Changes with every share, so a place declined once can be offered again. */
    static long stamp() { return at; }

    static void set(Places.Place p) {
        place = p;
        at = System.currentTimeMillis();
    }

    /** The waiting destination, or null if none or it has been waiting too long. */
    static Places.Place get() {
        Places.Place p = place;
        return p != null && System.currentTimeMillis() - at < VALID_MS ? p : null;
    }

    static void clear() {
        place = null;
    }
}
