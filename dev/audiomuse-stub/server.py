#!/usr/bin/env python3
"""A stub AudioMuse-AI (v3.8's two calls) for Magpie's XCUITests (Round 41 A3). Dev only, never shipped in the app.

Answers as MagpieTestSupport's StubAudioMuse does: `POST /auth` (JSON `{"user","password"}` with `X-Requested-With:
XMLHttpRequest`; a 200 with `Set-Cookie: audiomuse_jwt=…`) and `GET /api/similar_tracks?item_id&n&eliminate_duplicates&
radius_similarity` (401 without the cookie; no query is the probe: 400 once signed in). Python standard library only.
Listens on 127.0.0.1 only (default port 3921, `AUDIOMUSE_STUB_PORT`); nothing else is served.

The songs it knows are given by the test runner, never guessed: `GET /__stub/songs?ids=a,b,c` (the library's
own song ids, in the order to answer). Songs like X are every other id, starting after X's own place and wrapping, so
each seed's answer is different and complete. A song not in the list answers 404, as AudioMuse-AI does for one it hasn't
heard. Control (never sent by the app): GET /__stub/ping, GET /__stub/log (requests seen, "METHOD /path"), GET /__stub/reset.
Username `jordan`, password `stub-muse-password`.
"""
import hashlib
import json
import os
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(os.environ.get("AUDIOMUSE_STUB_PORT", "3921"))
USER, PASSWORD = "jordan", "stub-muse-password"
COOKIE = "audiomuse_jwt=stub.session.signature"
SOURCE = hashlib.sha256(open(__file__, "rb").read()).hexdigest()
lock = threading.Lock()
state = {"ids": [], "log": []}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):  # quiet
        pass

    def send(self, status, body=b"{}", headers=None):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def say(self, status, value=None, headers=None):
        self.send(status, json.dumps(value if value is not None else {"error": "x"}).encode(), headers)

    def note(self, url):
        with lock:
            state["log"].append(f"{self.command} {url.path}")

    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/__stub/ping":
            return self.say(200, {"ok": True, "source": SOURCE})
        if url.path == "/__stub/log":
            with lock:
                return self.say(200, {"requests": list(state["log"])})
        if url.path == "/__stub/songs":  # a GET, so a test runner needs no write verb: ?ids=a,b,c
            with lock:
                state["ids"] = [i for i in (parse_qs(url.query).get("ids") or [""])[0].split(",") if i][:1000]
            return self.say(200, {"ok": True})
        if url.path == "/__stub/reset":
            with lock:
                state["ids"], state["log"] = [], []
            return self.say(200, {"ok": True})
        self.note(url)
        if url.path != "/api/similar_tracks":
            return self.say(404)
        if COOKIE not in (self.headers.get("Cookie") or ""):
            return self.say(401)
        query = parse_qs(url.query)
        if not query:
            return self.say(400)  # the probe: may be asked
        seed = (query.get("item_id") or [""])[0]
        n = max(1, min(200, int((query.get("n") or ["10"])[0] or 10)))
        with lock:
            ids = list(state["ids"])
        if seed not in ids:
            return self.say(404)
        at = ids.index(seed)
        others = ids[at + 1:] + ids[:at]
        rows = [{"item_id": i, "title": "", "author": "", "album": "", "distance": 0.1 + k / 1000} for k, i in enumerate(others[:n])]
        self.say(200, rows)

    def do_POST(self):
        url = urlparse(self.path)
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        self.note(url)
        if url.path != "/auth":
            return self.say(404)
        if self.headers.get("X-Requested-With") != "XMLHttpRequest":
            return self.send(302, b"", {"Location": "/login"})
        try:
            body = json.loads(raw or b"{}")
        except ValueError:
            return self.say(400)
        if body.get("user") != USER or body.get("password") != PASSWORD:
            return self.say(401)
        self.say(200, {"status": "ok"}, {"Set-Cookie": COOKIE + "; HttpOnly; Path=/; SameSite=Strict"})


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
