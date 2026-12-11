#!/usr/bin/env python3
"""Fake RideLink phone server for testing the KOReader plugin without a phone.

Serves GET /state like the Android companion does, cycling through a short
scripted ride so the display changes. Usage:

    python3 tools/mock_server.py [--port 8765]

Then point the plugin's phone address at this computer's IP.
"""
import argparse
import json
import struct
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

BASE = json.loads((Path(__file__).resolve().parent.parent / "protocol" / "state.example.json").read_text())

# (turn, metres to turn, next street, roundabout exit)
SCRIPT = [
    ("TURN_RIGHT", 350, "Kastanienallee", 0),
    ("TURN_LEFT", 1200, "Oderberger Straße", 0),
    ("ENTER_ROUND_ABOUT", 600, "Bernauer Straße", 2),
    ("TURN_SLIGHT_RIGHT", 90, "Brunnenstraße", 0),
    ("REACHED_YOUR_DESTINATION", 40, "", 0),
]
START = time.time()
TRACKS = ["[Track one]", "[Track two]", "[Podcast episode]"]
MEDIA = {"track": 0, "playing": True}
# Every minute: a call rings at 0:20-0:35, a message arrives at 0:40.
EVENTS = {"call": None, "call_cycle": -1, "message_cycle": -1, "message_hidden": -1}


def arrow_png(size=96):
    """A black right-turn arrow on white, as PNG, like a converted Google Maps icon."""
    rows = []
    for y in range(size):
        row = bytearray()
        for x in range(size):
            u, v = x / size, y / size
            shaft = 0.30 <= u <= 0.44 and 0.36 <= v <= 0.95
            bar = 0.30 <= u <= 0.70 and 0.30 <= v <= 0.44
            head = u >= 0.62 and abs(v - 0.37) <= (0.95 - u) * 0.9
            row.append(0 if (shaft or bar or head) else 255)
        rows.append(b"\x00" + bytes(row))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b""))


ARROW = arrow_png()
GMAPS = False
READY = False


def fmt_dist(m):
    return (f"{m} m", str(m), "m") if m < 1000 else (f"{m/1000:.1f} km", f"{m/1000:.1f}", "km")


def current_state():
    t = time.time() - START
    step = int(t // 8) % len(SCRIPT)
    turn, metres, street, exit_num = SCRIPT[step]
    metres = max(10, int(metres * (1 - (t % 8) / 8)))
    text, value, unit = fmt_dist(metres)
    left_s = max(0, 1620 - int(t))
    s = dict(BASE)
    s.update(
        turn=turn, car_direction=turn, exit_num=exit_num,
        dist_to_turn=text, dist_to_turn_value=value, dist_to_turn_unit=unit,
        next_street=street, time_left_s=left_s,
        eta=time.strftime("%H:%M", time.localtime(time.time() + left_s)),
        updated_ms=int(time.time() * 1000),
        media={"available": True, "app": "Mock player", "title": TRACKS[MEDIA["track"]],
               "artist": "[Artist]", "playing": MEDIA["playing"], "volume": MEDIA.get("volume", 50),
               "long_form": MEDIA["track"] == 2},  # third item acts like a podcast (±30 s)
        phone={"battery": 67, "charging": False},
        focus=True,
        strava={"title": f"Ride · {int(t//60)}:{int(t%60):02d} · {t*0.006:.1f} km", "text": ""},
        call=None, message=None,
        rain="Rain in 30 min", speed_kmh=17, heading=0, wind={"speed": 22, "from": 10},
        pois=[{"kind": "water", "dist_m": 300, "dir": 45}, {"kind": "cafe", "dist_m": 450, "dir": -90}],
        nearby=[{"kind": "water", "dist_m": 300, "dir": 45}, {"kind": "toilets", "dist_m": 900, "dir": 0}], docks={"updated": "18:49", "list": [{"id": "a1", "name": "Plaza del Ayuntamiento", "free": 7, "bikes": 12, "goal_m": 60}, {"id": "b2", "name": "Calle Colon", "free": 2, "bikes": 18, "goal_m": 180}]},
        path={"points": [[0,-40],[0,0],[0,60],[10,90],[110,100],[120,125],[118,190],[75,225],[0,240],[-15,280]], "turn": [10,90]},
        profile={"h": [34,36,35,41,52,68,74,70,58,49,46], "step_m": 500, "done_m": 800},
        display=["speed", "pois", "sky", "media", "strava", "comms"], places=["Home", "Work", "[Saved place]"], can_open_apps=True,
    )
    if READY:
        s.update(status="idle", session_state="RouteNotStarted")
    if GMAPS:
        # Like RideLink reading Google Maps' notification: own wording, arrow picture, no street cells.
        s.update(source="com.google.android.apps.maps", source_app="Maps", instruction=f"Turn right onto {street}",
                 turn_image="/turn.png?h=mockarrow", current_street="", dest_lat=None, dest_lon=None)
    cycle, sec = int(t // 60), t % 60
    if 20 <= sec < 35 and EVENTS["call_cycle"] != cycle:
        EVENTS["call"] = EVENTS["call"] or "ringing"
    elif EVENTS["call"] == "ringing" and sec >= 35:
        EVENTS["call"] = None
    if EVENTS["call"]:
        s["call"] = {"state": EVENTS["call"], "name": "[Caller name]"}
    if sec >= 40 and EVENTS["message_hidden"] != cycle:
        s["message"] = {"id": f"m{cycle}", "app": "Messages", "from": "[Sender]",
                        "text": "[First line of the message]", "can_reply": True}
    return s


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        path = self.path.split("?")[0]
        cycle = int((time.time() - START) // 60)
        if path in ("/call/answer", "/call/decline"):
            EVENTS["call"] = "active" if path.endswith("answer") and EVENTS["call"] else None
            EVENTS["call_cycle"] = cycle
            print("call:", path, EVENTS["call"])
            self.do_GET(force_state=True)
            return
        if path.startswith("/route/") or path == "/assistant":
            print("phone would open:", path)
            self.do_GET(force_state=True)
            return
        if path in ("/message/reply", "/message/dismiss"):
            EVENTS["message_hidden"] = cycle
            print("message:", path)
            self.do_GET(force_state=True)
            return
        action = path.removeprefix("/media/")
        if action == "toggle":
            MEDIA["playing"] = not MEDIA["playing"]
        elif action in ("volup", "voldown"):
            MEDIA["volume"] = max(0, min(100, MEDIA.get("volume", 50) + (10 if action == "volup" else -10)))
        elif action in ("fwd30", "back30"):
            pass  # podcasts: nothing to show in the mock beyond the request
        elif action in ("next", "prev"):
            MEDIA["track"] = (MEDIA["track"] + (1 if action == "next" else -1)) % len(TRACKS)
            MEDIA["playing"] = True
        else:
            self.send_error(404)
            return
        print("media:", action, MEDIA)
        self.do_GET(force_state=True)


    def do_GET(self, force_state=False):
        if self.path.split("?")[0] == "/turn.png":
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(ARROW)))
            self.end_headers()
            self.wfile.write(ARROW)
            return
        if not force_state and self.path.split("?")[0] != "/state":
            self.send_error(404)
            return
        body = json.dumps(current_state(), ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--gmaps", action="store_true", help="act like Google Maps via notification (arrow as picture)")
    ap.add_argument("--ready", action="store_true", help="not navigating: show the Ready screen with places")
    args = ap.parse_args()
    port, GMAPS, READY = args.port, args.gmaps, args.ready
    print(f"Mock RideLink on http://0.0.0.0:{port}/state")
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
