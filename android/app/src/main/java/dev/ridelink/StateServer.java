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
        String json();
        /** The current turn arrow from another navigation app, as PNG, or null. */
        byte[] turnPng();
        /** Runs a command like "media/toggle"; returns the new state, or null if unknown or failed. */
        String command(String name);
    }

    private final StateSource source;
    private final ExecutorService workers = Executors.newFixedThreadPool(4);
    private volatile ServerSocket socket;
    private Thread acceptor;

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
            // Drain headers so the client isn't reset mid-send.
            String line;
            while ((line = in.readLine()) != null && !line.isEmpty()) { /* skip */ }

            OutputStream out = c.getOutputStream();
            String result;
            byte[] png;
            if ("GET".equals(parts[0]) && "/state".equals(path)) {
                respond(out, "200 OK", "application/json; charset=utf-8", source.json());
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
