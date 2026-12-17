package dev.ridelink;

import android.util.Log;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Tiny HTTP server: GET /state returns the latest JSON; POST /media/..., /call/...
 * and /message/... run commands. Only answers devices
 * on the local network (hotspot / home Wi-Fi), never public addresses.
 */
final class StateServer {
    static final int PORT = 8765;
    private static final String TAG = "RideLink";

    interface StateSource {
        /** The pairing code a request has to carry, or null if none is needed. */
        String code();
        String json();
        /** Like json(), with the streets around for readers that draw a map. */
        String json(boolean map);
        /** Number of the state json() would return now; it changes whenever the content does. */
        long seq();
        /** The e-paper web page (static: no ride data in it), or null. */
        byte[] page();
        /** A static file of the web page (script, Lua source, icon) by name, or null. No ride data in any of them. */
        byte[] asset(String name);
        /** The current turn arrow from another navigation app, as PNG, or null. */
        byte[] turnPng();
        /** Runs a command like "media/toggle"; returns the new state, or null if unknown or failed. */
        String command(String name);
    }

    private final StateSource source;
    private final ExecutorService workers = Executors.newFixedThreadPool(4);
    private volatile ServerSocket socket;
    private Thread acceptor;
    private static final int MAX_WRONG = 10;
    /** Different wrong codes per address in the last minute, against guessing. */
    private final java.util.Map<InetAddress, java.util.Set<String>> wrong = new java.util.HashMap<>();
    private long wrongSince;
    /** When a request was last turned away, for the app to say so. */
    static volatile long rejectedAt;
    /** Who last asked for the state (a local address), for the app's diagnostics. */
    static volatile String lastClient = "";

    private synchronized boolean paired(InetAddress from, String given) {
        String needed = source.code();
        if (needed == null) return true;
        long now = System.currentTimeMillis();
        if (now - wrongSince > 60_000) {
            wrong.clear();
            wrongSince = now;
        }
        java.util.Set<String> tried = wrong.get(from);
        if (tried != null && tried.size() >= MAX_WRONG) return false;
        if (given != null && java.security.MessageDigest.isEqual(
                given.getBytes(StandardCharsets.UTF_8), needed.getBytes(StandardCharsets.UTF_8))) return true;
        rejectedAt = now;
        // A reader repeating its old code is not guessing: only new values count.
        if (given != null) wrong.computeIfAbsent(from, a -> new java.util.HashSet<>()).add(given);
        return false;
    }

    StateServer(StateSource source) {
        this.source = source;
    }

    void start() throws IOException {
        ServerSocket s = new ServerSocket(PORT);
        s.setReuseAddress(true);
        socket = s;
        acceptor = new Thread(() -> {
            while (!s.isClosed()) {
                try {
                    Socket client = s.accept();
                    workers.execute(() -> handle(client));
                } catch (IOException e) {
                    if (!s.isClosed()) Log.w(TAG, "accept failed", e);
                }
            }
        }, "RideLink-http");
        acceptor.start();
    }

    void stop() {
        ServerSocket s = socket;
        socket = null;
        if (s != null) {
            try { s.close(); } catch (IOException ignored) { }
        }
        workers.shutdownNow();
    }

    private static boolean isLocal(InetAddress a) {
        return a.isLoopbackAddress() || a.isSiteLocalAddress() || a.isLinkLocalAddress();
    }

    private void handle(Socket client) {
        try (Socket c = client) {
            c.setSoTimeout(3000);
            if (!isLocal(c.getInetAddress())) return;
            BufferedReader in = new BufferedReader(new InputStreamReader(c.getInputStream(), StandardCharsets.US_ASCII));
            String requestLine = in.readLine();
            if (requestLine == null) return;
            String[] parts = requestLine.split(" ");
            String path = parts.length > 1 ? parts[1].split("\\?")[0] : "";
            // "/state?since=N": the reader already has state N; say so instead of sending it again.
            String query = parts.length > 1 && parts[1].contains("?") ? parts[1].substring(parts[1].indexOf('?') + 1) : "";
            // Read all headers, so the client isn't reset mid-send.
            String line, code = null;
            while ((line = in.readLine()) != null && !line.isEmpty()) {
                if (line.regionMatches(true, 0, "X-RideLink-Code:", 0, 16)) code = line.substring(16).trim();
            }

            OutputStream out = c.getOutputStream();
            String result;
            byte[] png;
            byte[] page;
            if ("GET".equals(parts[0]) && ("/".equals(path) || "/epaper".equals(path)) && (page = source.page()) != null) {
                respond(out, "200 OK", "text/html; charset=utf-8", page);
            } else if ("GET".equals(parts[0]) && path.startsWith("/assets/") && path.substring(8).matches("[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*\\.[a-z0-9]+")
                    && (page = source.asset(path.substring(8))) != null) {
                String name = path.substring(path.lastIndexOf('.') + 1);
                respond(out, "200 OK", name.equals("js") ? "text/javascript; charset=utf-8" : name.equals("svg") ? "image/svg+xml"
                        : name.equals("ttf") ? "font/ttf" : "text/plain; charset=utf-8", page);
            } else if (!paired(c.getInetAddress(), code)) {
                respond(out, "401 Unauthorized", "text/plain; charset=utf-8", "Pairing code needed\n");
            } else if ("GET".equals(parts[0]) && "/state".equals(path)) {
                lastClient = c.getInetAddress().getHostAddress();
                boolean map = ("&" + query + "&").contains("&map=1&");
                String body = map ? source.json(true) : source.json();
                long now = source.seq();
                if (("&" + query + "&").contains("&since=" + now + "&")) body = "{\"v\":1,\"same\":true,\"seq\":" + now + "}";
                respond(out, "200 OK", "application/json; charset=utf-8", body);
            } else if ("GET".equals(parts[0]) && "/turn.png".equals(path) && (png = source.turnPng()) != null) {
                respond(out, "200 OK", "image/png", png);
            } else if ("POST".equals(parts[0]) && path.length() > 1
                    && (result = source.command(path.substring(1))) != null) {
                respond(out, "200 OK", "application/json; charset=utf-8", result);
            } else {
                respond(out, "404 Not Found", "text/plain; charset=utf-8", "Try GET /state\n");
            }
        } catch (IOException e) {
            Log.d(TAG, "request failed: " + e.getMessage());
        }
    }

    private static void respond(OutputStream out, String status, String type, String body) throws IOException {
        respond(out, status, type, body.getBytes(StandardCharsets.UTF_8));
    }

    private static void respond(OutputStream out, String status, String type, byte[] bytes) throws IOException {
        String head = "HTTP/1.1 " + status + "\r\n"
                + "Content-Type: " + type + "\r\n"
                + "Content-Length: " + bytes.length + "\r\n"
                + "Cache-Control: no-store\r\n"
                + "Connection: close\r\n\r\n";
        out.write(head.getBytes(StandardCharsets.US_ASCII));
        out.write(bytes);
        out.flush();
    }
}
