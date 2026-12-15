"""The phone's own ride view (the web page in the Velin app) with made-up scenes, rendered in headless Chrome.
Usage: phone.py <outdir> [chrome]   -> phone-ride.png, phone-sos.png, phone-bike.png (520 px wide, like the phone's panel)"""
import json, os, subprocess, sys, tempfile, threading, importlib.util
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
WEB = os.path.join(HERE, "..", "..", "android", "app", "src", "main", "assets", "web")
sys.argv_saved = sys.argv
out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "..", "docs", "screenshots")
chrome = sys.argv[2] if len(sys.argv) > 2 else "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

# scenes.py starts a server when imported as a script: load its scene() without running that part.
src = open(os.path.join(HERE, "scenes.py")).read().split("ThreadingHTTPServer(")[0].replace("NAME", "NAME_UNUSED", 0)
ns = {"__name__": "scenes"}
exec(compile(src, "scenes.py", "exec"), ns)
current = {"name": "map"}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/state":
            body, ctype = json.dumps(ns["scene"](current["name"]), ensure_ascii=False).encode(), "application/json"
        elif path in ("/", "/index.html"):
            body, ctype = open(os.path.join(WEB, "index.html"), "rb").read(), "text/html"
        elif path.startswith("/assets/"):
            f = os.path.join(WEB, path[len("/assets/"):])
            if not os.path.isfile(f): self.send_response(404); self.end_headers(); return
            body = open(f, "rb").read()
            ctype = "image/svg+xml" if f.endswith(".svg") else "text/javascript" if f.endswith(".js") else "text/plain"
        else:
            self.send_response(404); self.end_headers(); return
        self.send_response(200); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    do_POST = do_GET

srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
for scene, name in [("map", "phone-ride.png"), ("sosbutton", "phone-sos-ready.png"), ("soscountdown", "phone-sos.png"), ("bike", "phone-ready.png")]:
    current["name"] = scene
    prof = tempfile.mkdtemp()
    subprocess.run([chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--user-data-dir=" + prof,
                    "--window-size=520,900", "--virtual-time-budget=6000", "--screenshot=" + os.path.join(out, name),
                    "http://127.0.0.1:%d/" % srv.server_port], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print("made", name)
