package dev.ridelink;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.widget.Toast;

/**
 * Share a place from CoMaps, Google Maps or any app to RideLink: it is noted as the
 * next destination, and the e-reader asks whether to ride there.
 */
public class SharePlaceActivity extends Activity {
    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        Intent in = getIntent();
        String text = in.getStringExtra(Intent.EXTRA_TEXT);
        if (text == null && in.getData() != null) text = in.getData().toString();
        final String shared = text;
        // Google Maps shares the place's name above its link.
        String firstLine = shared == null ? "" : shared.split("\\R", 2)[0].trim();
        final String fallbackName = firstLine.startsWith("http") || firstLine.matches(".*\\d+\\.\\d+.*") ? "" : firstLine;

        Places.Place found = Places.parse(shared);
        String link = Places.googleLink(shared);
        android.util.Log.i("RideLink", "Share: " + (shared == null ? 0 : shared.length()) + " characters, place "
                + (found != null) + ", Google link " + (link != null)
                + (link != null ? " shape " + link.replaceAll("[A-Za-z]", "a").replaceAll("[0-9]", "9") : ""));
        if (found != null) {
            noted(found, fallbackName);
        } else if (link != null) {
            Toast.makeText(this, "Looking up the place…", Toast.LENGTH_SHORT).show();
            new Thread(() -> {
                Places.Place p = Places.resolveGoogle(link);
                runOnUiThread(() -> {
                    if (p != null && !Double.isNaN(p.lat)) noted(p, fallbackName);
                    else if (p != null) written(p.name);
                    else fail();
                });
            }, "RideLink-share").start();
        } else {
            fail();
        }
    }

    /** A place Google only gave as an address: look it up if allowed, else hand it to CoMaps' search. */
    private void written(String address) {
        if (Prefs.placeLookup(this)) {
            Toast.makeText(this, "Looking up the address…", Toast.LENGTH_SHORT).show();
            new Thread(() -> {
                Places.Place p = Places.geocode(address);
                runOnUiThread(() -> {
                    if (p != null) noted(new Places.Place(address.split(",", 2)[0], p.lat, p.lon), "");
                    else fail();
                });
            }, "RideLink-geocode").start();
            return;
        }
        Intent search = new Intent(Intent.ACTION_VIEW, android.net.Uri.parse("geo:0,0?q=" + android.net.Uri.encode(address)));
        search.setPackage("app.comaps.fdroid");
        search.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            startActivity(search);
            Toast.makeText(this, "Opened in CoMaps search. Turn on address lookup to send it to the e-reader", Toast.LENGTH_LONG).show();
        } catch (Exception e) {
            fail();
        }
        finish();
    }

    private void noted(Places.Place place, String fallbackName) {
        String name = !place.name.isEmpty() ? place.name : fallbackName;
        Pending.set(new Places.Place(name, place.lat, place.lon));
        Toast.makeText(this, RideLinkService.running
                ? "Destination noted: answer on the e-reader"
                : "Destination noted. Start sharing to see it on the e-reader",
                Toast.LENGTH_LONG).show();
        finish();
    }

    private void fail() {
        Toast.makeText(this, "No place found in what was shared", Toast.LENGTH_LONG).show();
        finish();
    }
}
