"""A stand-in for the morca UI's login API, for tests/test_console_editor.mojo.

    python3 tests/fake_morca_ui.py PORT_FILE

POST /api/login takes the password "right" for any name and gives the token
"tok-<name>"; GET /api/system answers 200 to a live bearer token, else 401;
POST /api/logout revokes the token it is sent with. POST
/pipelines/weekly_publish/runs with a live token queues a run once per
partition and refuses the next, as the UI does while the first is live.
"""

import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REVOKED = set()
LIVE = set()


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, obj):
        d = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(d)))
        self.end_headers()
        self.wfile.write(d)

    def _token(self):
        a = self.headers.get("Authorization", "")
        return a[7:] if a.startswith("Bearer ") else ""

    def do_GET(self):
        t = self._token()
        if self.path == "/api/system" and t.startswith("tok-") and t not in REVOKED:
            self._send(200, {"ok": True})
        else:
            self._send(401, {"error": "this token is unknown"})

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0) or 0)
        body = self.rfile.read(n)
        if self.path == "/api/login":
            v = json.loads(body)
            if v.get("password") != "right":
                self._send(401, {"error": "Wrong name or password."})
                return
            self._send(200, {"user": v["name"], "token": "tok-" + v["name"], "expires": "2027-01-01"})
        elif self.path == "/api/logout":
            REVOKED.add(self._token())
            self._send(200, {"ok": True})
        elif self.path == "/pipelines/weekly_publish/runs":
            if not self._token().startswith("tok-") or self._token() in REVOKED:
                self._send(401, {"error": "log in first"})
                return
            week = json.loads(body)["partitions"]
            if week in LIVE:
                self._send(409, {"error": week + " is in run 7, which is queued or running", "confirm": False})
                return
            LIVE.add(week)
            self._send(200, {"run": 7})
        else:
            self._send(404, {"error": "no"})


s = ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(sys.argv[1] + ".tmp", "w") as f:
    f.write(str(s.server_address[1]))
import os

os.rename(sys.argv[1] + ".tmp", sys.argv[1])
s.serve_forever()
