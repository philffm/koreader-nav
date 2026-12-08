"""Fixed demo scenes for the README screenshots (made-up names). Usage: scenes.py <nav|call|message|ready|podcast|gmaps|night>"""
import json, sys, time, zlib, struct
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# Night mode follows sunset at the destination: put it where it's noon (day) or midnight (night) right now.
_utc_h = time.gmtime().tm_hour + time.gmtime().tm_min / 60
_noon_lon = ((-15 * (_utc_h - 12)) + 180) % 360 - 180
DAY = dict(dest_lat=0.0, dest_lon=round(_noon_lon, 2))
NIGHT = dict(dest_lat=0.0, dest_lon=round((_noon_lon + 360) % 360 - 180, 2))
NAV = dict(v=1, status="navigating", source="app.comaps", session_state="OnRoute",
           turn="TURN_RIGHT", car_direction="TURN_RIGHT", pedestrian_direction="NO_TURN", exit_num=0,
           dist_to_turn="350 m", dist_to_turn_value="350", dist_to_turn_unit="m",
           dist_to_target="8.4 km", time_left_s=1620, eta="18:09",
           current_street="Schönhauser Allee", next_street="Kastanienallee", completion_percent=42.5,
           dest_title="Tempelhofer Feld", **DAY)
MUSIC = dict(available=True, app="Spotify", title="Morning Ride", artist="The Spokes", playing=True, volume=60, long_form=False)
PODCAST = dict(available=True, app="Pocket Casts", title="Ep. 42: Climbing in the rain", artist="Bike Talk", playing=True, volume=60, long_form=True)
COMMON = dict(phone=dict(battery=67, charging=False), focus=True, places=[], can_open_apps=True, rain=None,
              strava=dict(title="Recording", text="42:10 · 12.6 km"), call=None, message=None)

def scene(name):
    s = dict(NAV, **COMMON, media=MUSIC)
    if name == "call":
        s.update(call=dict(state="ringing", name="Alex"), turn="TURN_LEFT", car_direction="TURN_LEFT",
                 dist_to_turn="1.2 km", dist_to_turn_value="1.2", dist_to_turn_unit="km", next_street="Oderberger Straße")
    elif name == "message":
        s.update(message={"id": "m1", "app": "Signal", "from": "Sam", "text": "Running 10 min late, see you at the café", "can_reply": True},
                 turn="ENTER_ROUND_ABOUT", car_direction="ENTER_ROUND_ABOUT", exit_num=2, dist_to_turn="600 m",
                 dist_to_turn_value="600", next_street="Bernauer Straße")
    elif name == "ready":
        s = dict(v=1, status="idle", source="app.comaps", session_state="RouteNotStarted", **COMMON, media=MUSIC)
        s.update(places=["Home", "Work", "Bakery", "Lake"], rain="Rain in 30 min", strava=None)
    elif name == "podcast":
        s.update(media=PODCAST, turn="TURN_SLIGHT_LEFT", car_direction="TURN_SLIGHT_LEFT", dist_to_turn="90 m",
                 dist_to_turn_value="90", next_street="Brunnenstraße", rain="Rain in 30 min")
    elif name == "night":
        s.update(NIGHT)
    elif name == "gmaps":
        s.update(source="com.google.android.apps.maps", source_app="Maps", instruction="Turn right onto Kastanienallee",
                 turn_image="/turn.png?h=demo", current_street="", dest_lat=None, dest_lon=None)
    s["updated_ms"] = int(time.time() * 1000)
    return s

def arrow_png(size=128):
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            u, v = x / size, y / size
            shaft = 0.38 < u < 0.56 and v > 0.42
            bend = 0.38 < u < 0.75 and 0.42 < v < 0.58
            head = u >= 0.7 and abs(v - 0.5) < (1.0 - u) * 1.1
            on = shaft or bend or head
            row += bytes([0, 0, 0, 255 if on else 0])
        rows.append(bytes(row))
    raw = zlib.compress(b"".join(rows))
    def chunk(k, d): return struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) + chunk(b"IDAT", raw) + chunk(b"IEND", b"")

ARROW = arrow_png()
NAME = sys.argv[1]

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, body, ctype):
        self.send_response(200); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        if self.path.startswith("/turn.png"): return self.reply(ARROW, "image/png")
        self.reply(json.dumps(scene(NAME), ensure_ascii=False).encode(), "application/json; charset=utf-8")
    do_POST = do_GET

ThreadingHTTPServer(("127.0.0.1", 8766), H).serve_forever()
