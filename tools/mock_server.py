#!/usr/bin/env python3
"""Fake RideLink phone server for testing the KOReader plugin without a phone.

Serves GET /state like the Android companion does, cycling through a short
scripted ride so the display changes. Usage:

    python3 tools/mock_server.py [--port 8765]

Then point the plugin's phone address at this computer's IP.
"""
import argparse
import os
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
STRESS = False
SPEED = 1.0
PENDING = False
READY = False


def fmt_dist(m):
    return (f"{m} m", str(m), "m") if m < 1000 else (f"{m/1000:.1f} km", f"{m/1000:.1f}", "km")


# ---- Replay of a recorded ride (GPX), as the phone would report it ----
import math
import xml.etree.ElementTree as ET

TRACK = None  # dict: lat, lon, ele, cum (metres), t (seconds since start), total


def load_gpx(path):
    """Points of the first track, thinned to one every ~5 m, with height and distance so far."""
    root = ET.parse(path).getroot()
    ns = {"g": root.tag.split("}")[0].strip("{")}
    lat, lon, ele, cum = [], [], [], []
    for pt in root.iterfind(".//g:trkpt", ns):
        la, lo = float(pt.get("lat")), float(pt.get("lon"))
        e = pt.find("g:ele", ns)
        if lat:
            d = math.hypot((lo - lon[-1]) * 111_320 * math.cos(math.radians(la)), (la - lat[-1]) * 111_320)
            if d < 5:
                continue
            cum.append(cum[-1] + d)
        else:
            cum.append(0.0)
        lat.append(la); lon.append(lo); ele.append(float(e.text) if e is not None else 0.0)
    return dict(lat=lat, lon=lon, ele=ele, cum=cum, total=cum[-1])


def at_distance(d):
    """(lat, lon, ele) at d metres along the track."""
    c = TRACK["cum"]
    lo, hi = 0, len(c) - 1
    d = max(0.0, min(d, c[-1]))
    while lo < hi - 1:
        mid = (lo + hi) // 2
        if c[mid] <= d: lo = mid
        else: hi = mid
    span = (c[hi] - c[lo]) or 1
    f = (d - c[lo]) / span
    return tuple(TRACK[k][lo] + (TRACK[k][hi] - TRACK[k][lo]) * f for k in ("lat", "lon", "ele"))


def bearing_deg(a, b):
    dy = b[0] - a[0]
    dx = (b[1] - a[1]) * math.cos(math.radians(a[0]))
    return math.degrees(math.atan2(dx, dy)) % 360


# ---- Places along the replayed route (OpenStreetMap via Overpass, as the app does) ----
import urllib.parse
import urllib.request

PLACES = []  # dicts: kind, lat, lon, along (m on the track)
OVERPASS = ["https://ovp.dresel.systems/api/interpreter", "https://overpass.private.coffee/api/interpreter"]
KINDS = {("amenity", "drinking_water"): "water", ("amenity", "toilets"): "toilets", ("amenity", "cafe"): "cafe",
         ("amenity", "bicycle_repair_station"): "repair", ("amenity", "compressed_air"): "pump",
         ("amenity", "shelter"): "shelter", ("shop", "bakery"): "bakery", ("shop", "supermarket"): "market",
         ("shop", "bicycle"): "shop"}


def load_places(cache):
    """Places within 1 km of the track. One query, answered from `cache` (a file) when it exists."""
    import os
    if cache and os.path.exists(cache):
        raw = json.load(open(cache))
    else:
        # A corridor around points about every 500 m, rounded like the app does.
        pts, last = [], -1e9
        for i, c in enumerate(TRACK["cum"]):
            if c - last >= 500 or i == len(TRACK["cum"]) - 1:
                pts.append("%.3f,%.3f" % (TRACK["lat"][i], TRACK["lon"][i])); last = c
        near = "(around:1000," + ",".join(pts) + ")"
        q = ("[out:json][timeout:90];(nw[amenity~\"^(drinking_water|toilets|compressed_air|shelter|bicycle_repair_station)$\"]" + near
             + ";nw[shop=bicycle]" + near + ";nw[amenity=cafe]" + near + ";nw[shop~\"^(bakery|supermarket)$\"]" + near + ";);out center 20000;")
        raw, error = None, None
        for server in OVERPASS:
            try:
                req = urllib.request.Request(server + "?" + urllib.parse.urlencode({"data": q}), headers={"User-Agent": "ridelink-mock"})
                with urllib.request.urlopen(req, timeout=100) as r:
                    answer = json.loads(r.read().decode())
                if "remark" in answer:
                    raise OSError("incomplete answer")
                raw = answer["elements"]
                break
            except Exception as e:  # try the next mirror
                error = e
        if raw is None:
            print("Places not loaded:", error)
            return
        if cache:
            json.dump(raw, open(cache, "w"))
    for el in raw:
        tags = el.get("tags", {})
        kind = next((KINDS[(k, tags[k])] for k in ("amenity", "shop") if (k, tags.get(k)) in KINDS), None)
        lat = el.get("lat") or el.get("center", {}).get("lat")
        lon = el.get("lon") or el.get("center", {}).get("lon")
        if not kind or lat is None:
            continue
        # The nearest point of the track, and how far from it.
        best, along = 1e9, 0
        for i in range(len(TRACK["cum"])):
            d = math.hypot((lon - TRACK["lon"][i]) * 111_320 * math.cos(math.radians(lat)), (lat - TRACK["lat"][i]) * 111_320)
            if d < best:
                best, along = d, TRACK["cum"][i]
        if best <= 60:  # on the route, as the app's "on route" places
            PLACES.append(dict(kind=kind, lat=lat, lon=lon, along=along))
    print(f"{len(PLACES)} places on the route")


def places_ahead(here, local):
    """Per kind the nearest place 20 m to 1.5 km ahead, with its spot in the rider's picture."""
    best = {}
    for p in PLACES:
        ahead = p["along"] - here
        if 20 <= ahead <= 1500 and (p["kind"] not in best or ahead < best[p["kind"]][0]):
            best[p["kind"]] = (ahead, p)
    out = []
    for ahead, p in sorted(best.values(), key=lambda x: x[0]):
        out.append({"kind": p["kind"], "dist_m": round(ahead), "on_route": True, "at": local((p["lat"], p["lon"]))})
    return out


def gpx_fields(t, speed_factor):
    """Where the rider is `t` seconds in, and what CoMaps would say about it."""
    total = TRACK["total"]
    here = (t * 5.0 * speed_factor) % total          # about 18 km/h
    ahead = lambda m: at_distance(here + m)
    me = ahead(0)
    heading = bearing_deg(ahead(-15), ahead(25)) if here > 15 else bearing_deg(me, ahead(30))
    up = math.radians(round(heading / 15) * 15)
    sin, cos = math.sin(up), math.cos(up)

    def local(p):
        east = (p[1] - me[1]) * 111_320 * math.cos(math.radians(me[0]))
        north = (p[0] - me[0]) * 111_320
        return [round((east * cos - north * sin) / 5) * 5, round((east * sin + north * cos) / 5) * 5]

    points = [local(ahead(m)) for m in range(-40, 601, 20)]
    # The next turn: the first spot where the heading 40 m later differs by more than 35 degrees.
    turn_m, turn_angle = None, 0
    for m in range(20, 1500, 20):
        a = (bearing_deg(ahead(m - 20), ahead(m + 10)) - bearing_deg(ahead(m + 10), ahead(m + 40)) + 540) % 360 - 180
        if abs(a) > 35:
            turn_m, turn_angle = m + 10, -a   # positive = to the right
            break
    if turn_m is None:
        name, dist = "GO_STRAIGHT", 1500
    else:
        k = abs(turn_angle)
        side = "RIGHT" if turn_angle > 0 else "LEFT"
        name = ("TURN_SLIGHT_" if k < 60 else "TURN_SHARP_" if k > 120 else "TURN_") + side
        dist = turn_m
    remaining = max(0, total - here)
    heights = [at_distance(d)[2] for d in range(0, int(total), 100)]
    step = 100
    while len(heights) > 300:
        heights, step = heights[::2], step * 2
    fields = dict(
        turn=name, car_direction=name, exit_num=0,
        dist_to_turn=fmt_dist(int(dist))[0], dist_to_turn_value=fmt_dist(int(dist))[1], dist_to_turn_unit=fmt_dist(int(dist))[2],
        dist_to_target=fmt_dist(int(remaining))[0], completion_percent=int(100 * here / total),
        time_left_s=int(remaining / 5.0 / speed_factor), next_street="", current_street="",
        speed_kmh=round(18 * speed_factor), heading=round(heading),
        path={"points": points, "turn": local(ahead(turn_m)) if turn_m else None},
        profile={"h": [round(h) for h in heights], "step_m": step, "done_m": int(here // step * step)},
        pois=places_ahead(here, local),
    )
    fields["path"] = {k: v for k, v in fields["path"].items() if v is not None}
    return fields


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
    if STRESS:
        # A map that moves every second, to see what a long ride does to the reader's memory.
        k = int(t)
        shift = (k % 24) * 5
        s.update(display=["speed", "map", "pois", "sky", "media", "strava", "comms"],
                 path={"points": [[0, -40], [0, 0], [0, 60], [10 + shift % 40, 90], [110 - shift % 30, 100],
                                  [120, 125], [118, 190], [75 + shift % 20, 225], [0, 240], [-15, 280]], "turn": [10, 90]},
                 speed_kmh=14 + k % 9)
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
    if PENDING:  # a destination shared to RideLink
        s["pending"] = {"id": "7", "name": "Plaza del Ayuntamiento", "apps": [{"id": "comaps", "name": "CoMaps"}, {"id": "google", "name": "Google Maps"}]}
    if TRACK:
        s.update(gpx_fields(t, SPEED))
        s.update(display=["speed", "map", "pois", "sky", "media", "strava", "comms"])
        s.pop("docks", None)
        s["call"] = s["message"] = None
        s["eta"] = time.strftime("%H:%M", time.localtime(time.time() + s["time_left_s"]))
        s["nearby"] = []
        if PENDING:
            s["pending"] = {"id": "7", "name": "Plaza del Ayuntamiento", "apps": [{"id": "comaps", "name": "CoMaps"}, {"id": "google", "name": "Google Maps"}]}
        return s
    if STRESS:  # nothing that takes the map's place: no docks, calls or messages
        s.pop("docks", None)
        s["call"] = s["message"] = None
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
        if self.path.split("?")[0] in ("/", "/epaper"):
            page = open(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                     "../android/app/src/main/assets/epaper.html"), "rb").read()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            self.wfile.write(page)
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
    ap.add_argument("--stress", action="store_true", help="a map that moves every second (memory test)")
    ap.add_argument("--gpx", help="replay a recorded ride (GPX file); the file stays on this computer")
    ap.add_argument("--pending", action="store_true", help="pretend a place was shared to RideLink")
    ap.add_argument("--places-cache", help="file to keep the places answer in (no second request)")
    ap.add_argument("--speed", type=float, default=1.0, help="replay faster (2 = twice as fast)")
    args = ap.parse_args()
    port, GMAPS, READY, STRESS, SPEED = args.port, args.gmaps, args.ready, args.stress, args.speed
    PENDING = args.pending
    if args.gpx:
        TRACK = load_gpx(args.gpx)
        print(f"Replaying {TRACK['total'] / 1000:.1f} km, {len(TRACK['cum'])} points", flush=True)
        load_places(args.places_cache)
    print(f"Mock RideLink on http://0.0.0.0:{port}/state")
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
