package dev.ridelink;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.os.Bundle;
import android.widget.EditText;
import android.widget.Toast;

import java.util.List;

/** Share a place from CoMaps (or any app) to RideLink to save it for the e-reader. */
public class SharePlaceActivity extends Activity {
    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        Intent in = getIntent();
        String text = in.getStringExtra(Intent.EXTRA_TEXT);
        if (text == null && in.getData() != null) text = in.getData().toString();
        Places.Place found = Places.parse(text);
        if (found == null) {
            Toast.makeText(this, "No place found in what was shared", Toast.LENGTH_LONG).show();
            finish();
            return;
        }
        EditText name = new EditText(this);
        name.setText(found.name.isEmpty() ? "" : found.name);
        name.setHint("Name, e.g. Home");
        new AlertDialog.Builder(this)
                .setTitle("Save place for the e-reader")
                .setView(name)
                .setPositiveButton("Save", (d, w) -> {
                    String n = name.getText().toString().trim();
                    List<Places.Place> places = Places.load(this);
                    if (places.size() >= Places.MAX) places.remove(0);
                    places.add(new Places.Place(n.isEmpty() ? "Place" : n, found.lat, found.lon));
                    Places.save(this, places);
                    Toast.makeText(this, "Saved", Toast.LENGTH_SHORT).show();
                    finish();
                })
                .setNegativeButton("Cancel", (d, w) -> finish())
                .setOnCancelListener(d -> finish())
                .show();
    }
}
