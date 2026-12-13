package dev.ridelink;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.os.Bundle;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebView;

/**
 * The ride display in black and white on this phone: the e-paper page, served by
 * RideLink's own server and shown fullscreen. Keeps the screen on while open.
 */
public class EpaperActivity extends Activity {
    private WebView web;

    @SuppressLint({"SetJavaScriptEnabled", "JavascriptInterface"})
    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        if (!RideLinkService.running) RideLinkService.start(this);
        web = new WebView(this);
        web.getSettings().setJavaScriptEnabled(true);
        web.getSettings().setAllowFileAccess(false);
        web.addJavascriptInterface(new Object() {
            @JavascriptInterface public void close() { runOnUiThread(EpaperActivity.this::finish); }
        }, "Android");
        setContentView(web);
        // The pairing code stays in the address's fragment: it is never sent anywhere.
        String code = Prefs.requirePairing(this) ? Prefs.pairingCode(this) : "";
        // The server takes a moment to open when it was just started.
        web.postDelayed(() -> web.loadUrl("http://127.0.0.1:" + StateServer.PORT + "/" + (code.isEmpty() ? "" : "#code=" + code)), RideLinkService.running ? 0 : 800);
    }

    @Override
    protected void onDestroy() {
        if (web != null) web.destroy();
        super.onDestroy();
    }
}
