"""Fixed demo scenes for the README screenshots (made-up names). Usage: scenes.py <nav|call|message|ready|bike|bikepick|settings|podcast|gmaps|night|docks|map|...>"""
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
PODCAST = dict(available=True, app="Pocket Casts", title="Ep. 42: Climbing in the rain", artist="Bike Talk", playing=True, volume=60, long_form=True, left_min=18)
COMMON = dict(phone=dict(battery=67, charging=False), focus=True, places=[], can_open_apps=True, rain=None, speed_kmh=17, heading=0, wind=dict(speed=22, **{"from": 10}),
              pois=[dict(kind="water", dist_m=300, dir=45), dict(kind="cafe", dist_m=450, dir=-90), dict(kind="toilets", dist_m=900, dir=0)],
              display=["speed", "pois", "sky", "media", "strava", "comms"],
              strava=dict(title="Ride · 42:10 · 12.6 km", text=""), call=None, message=None)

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
    elif name in ("bike", "bikepick", "bikemore"):  # ready screen with "My bike": a shared bike in a city with stations
        s = dict(v=1, status="idle", source="app.comaps", session_state="RouteNotStarted", **COMMON, media=MUSIC)
        s.update(places=["Home", "Work", "Bakery"], strava=None, bike=dict(kind="shared", type="city", shared_here=True, city="Valencia", remember=True,
                 apps=[dict(id="comaps", name="CoMaps"), dict(id="google", name="Google Maps")],
                 near=[dict(id="a1", name="Plaza del Ayuntamiento", bikes=7, free=5, m=120), dict(id="b2", name="Calle Colón", bikes=3, free=9, m=260)]))
        if name == "bikemore":  # more places than fit: the last cell says "More places"
            s["places"] = ["Home", "Work", "Bakery", "Lake", "Dentist", "Studio", "Parents", "Gym"]
    elif name == "sosbutton":  # the emergency button is set up: a ring in the header
        s.update(sos=dict(ready=True, phase="idle"))
    elif name == "soscountdown":
        s.update(sos=dict(ready=True, phase="countdown", left=8, to=["Alex", "Sam"], dial=False, number="112"))
    elif name == "sossent":
        s.update(sos=dict(ready=True, phase="sent", to=["Alex", "Sam"], ok=["Alex", "Sam"], sent_at=int(time.time() * 1000), dial=True, number="112"))
    elif name == "sosfailed":
        s.update(sos=dict(ready=True, phase="failed", to=["Alex", "Sam"], ok=[], dial=True, number="112"))
    elif name == "settings":
        s = dict(v=1, status="idle", source="app.comaps", session_state="RouteNotStarted", **COMMON, media=MUSIC)
        s.update(places=["Home", "Work"], strava=None)
    elif name == "podcast":
        s.update(media=PODCAST, turn="TURN_SLIGHT_LEFT", car_direction="TURN_SLIGHT_LEFT", dist_to_turn="90 m",
                 dist_to_turn_value="90", next_street="Brunnenstraße", rain="Rain in 30 min")
    elif name == "docks":
        s.update(dist_to_target="450 m", docks=dict(updated="18:49", list=[
            dict(id="a1", name="Plaza del Ayuntamiento", free=7, bikes=12, goal_m=60),
            dict(id="b2", name="Calle Colón", free=2, bikes=18, goal_m=180),
            dict(id="c3", name="Estación del Norte", free=0, bikes=25, goal_m=240)]))
    elif name in ("map", "docksmap", "docksarrow"):
        s.update(display=["speed", "map", "pois", "sky", "media", "strava", "comms"])
        s.update(pois=[dict(kind="water", dist_m=120, dir=45, at=[100, 120]), dict(kind="cafe", dist_m=250, dir=0, at=[40, 190]),
                       dict(kind="toilets", dist_m=900, dir=-45, at=[-200, 600])])
        s.update(path=dict(points=[[0, -40], [0, 0], [0, 60], [10, 90], [110, 100], [120, 125], [118, 190], [75, 225], [0, 240], [-15, 280]], turn=[10, 90]))
        def grid():
            out = []
            for gx in range(-240, 300, 80):
                out.append(dict(major=(gx % 160 == 0), p=[[gx, -80], [gx + 6, 120], [gx - 4, 330]]))
            for gy in range(-60, 330, 90):
                out.append(dict(major=(gy % 180 == 30), p=[[-260, gy], [0, gy + 8], [300, gy - 6]]))
            return out
        s["path"]["streets"] = grid()
        if name != "map":  # close to the goal: the stations around it, with where each one lies
            s.update(dist_to_target="440 m", dist_to_turn="33 m", dist_to_turn_value="33", turn="GO_STRAIGHT", car_direction="GO_STRAIGHT",
                     docks=dict(updated="21:34", list=[
                         dict(id="a1", name="C/ Literato Azorín", free=8, bikes=7, goal_m=170, at=[-110, 235]),
                         dict(id="b2", name="C/ Cuba", free=1, bikes=11, goal_m=230, at=[95, 190]),
                         dict(id="c3", name="Gran Vía Germanías", free=19, bikes=1, goal_m=310, at=[150, 300]),
                         dict(id="d4", name="Plaza del Ayuntamiento", free=0, bikes=22, goal_m=140, at=[-150, 120])]))
    elif name == "places":
        s.update(places_button=True, nearby=[dict(kind=k, dist_m=d, dir=a) for k, d, a in [
            ("water", 300, 45), ("toilets", 900, 0), ("cafe", 450, -90), ("bakery", 520, 90),
            ("pump", 700, -45), ("shop", 800, 45), ("station", 1100, 90), ("shelter", 200, 135)]])
    elif name == "queue":
        s["media"] = dict(MUSIC, queue=[dict(id=str(i), title=t, artist=a) for i, (t, a) in enumerate(
            [("Tailwind", "The Spokes"), ("Cobblestones", "Mara Lenz"), ("Night Ferry", "Kite Club"), ("Uphill", "The Spokes")])])
    elif name == "arrived":
        s = dict(v=1, status="idle", source="app.comaps", session_state="RouteNotStarted", **COMMON, media=MUSIC)
        s.update(arrival=dict(arrived=True, km=12.6, min=42, kmh=18), places=["Home", "Work"])
    elif name == "climb":
        s.update(display=["speed", "pois", "sky", "media", "strava", "comms"], profile=dict(
            h=[10, 11, 12, 12, 14, 18, 24, 31, 39, 45, 48, 48, 46, 42, 40, 41, 43, 44, 44, 45], step_m=100, done_m=200))
    elif name == "long":
        s.update(next_street="Carrer de la Mare de Déu dels Desemparats", dist_to_turn="1.2 km", dist_to_turn_value="1.2",
                 dist_to_turn_unit="km", display=["speed", "map", "pois", "sky", "media", "strava", "comms"],
                 path=dict(points=[[0, -40], [0, 60], [90, 100], [100, 240]], turn=[0, 60]))
    elif name == "intl":
        s.update(next_street="Λεωφόρος Βασιλίσσης Σοφίας · 神宮前通り", media=dict(MUSIC, title="Über den Wolken – Größenwahn", artist="Ærø Straßenmusik"))
    elif name == "strava":  # switched on in RideLink, not recording yet
        s.update(strava=None, strava_start=True, speed_kmh=17)
    elif name == "apps":
        s.update(apps=[dict(name=n, kind=k) for n, k in [("CoMaps", "nav"), ("Strava", "nav"),
                 ("Spotify", "media"), ("Pocket Casts", "media")]])
    elif name == "placeask":  # a place was tapped
        s.update(display=["speed", "map", "pois", "sky", "media", "strava", "comms"],
                 pois=[dict(kind="water", dist_m=300, dir=45, id=1), dict(kind="cafe", dist_m=450, dir=270, id=2)])
    elif name == "cheer":  # half way is crossed while the display watches
        global SEEN
        SEEN += 1
        s.update(completion_percent=45 if SEEN < 2 else 52, dist_to_target="4.2 km")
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
SEEN = 0

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, body, ctype):
        self.send_response(200); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        if self.path.startswith("/turn.png"): return self.reply(ARROW, "image/png")
        self.reply(json.dumps(scene(NAME), ensure_ascii=False).encode(), "application/json; charset=utf-8")
    do_POST = do_GET

ThreadingHTTPServer(("127.0.0.1", 8766), H).serve_forever()
