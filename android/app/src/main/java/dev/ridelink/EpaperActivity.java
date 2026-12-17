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
        web.getSettings().setDomStorageEnabled(true);
        if (BuildConfig.DEBUG) {
            // Debug builds only: page errors go to logcat (tag RideLinkWeb) and the page can be inspected from Chrome.
            WebView.setWebContentsDebuggingEnabled(true);
            web.setWebChromeClient(new android.webkit.WebChromeClient() {
                @Override public boolean onConsoleMessage(android.webkit.ConsoleMessage m) {
                    android.util.Log.d("RideLinkWeb", m.messageLevel() + " " + m.sourceId() + ":" + m.lineNumber() + " " + m.message());
                    return true;
                }
            });
        }
        web.addJavascriptInterface(new Object() {
            @JavascriptInterface public void close() { runOnUiThread(EpaperActivity.this::finish); }
        }, "Android");
        setContentView(web);
        // Android 15 draws apps edge to edge: keep the page out from under the status and navigation bars.
        androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(web, (v, insets) -> {
            androidx.core.graphics.Insets bars = insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars()
                    | androidx.core.view.WindowInsetsCompat.Type.displayCutout());
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            return androidx.core.view.WindowInsetsCompat.CONSUMED;
        });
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
