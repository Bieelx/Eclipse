#!/usr/bin/env python3
"""Serves scripts/fixtures/media with byte ranges (AVFoundation refuses video without them)."""
import http.server, os, re, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "media")
PAGE = b"<!doctype html><title>Clip</title><video id=v src=clip.mp4 autoplay loop playsinline style='width:100%'></video>"

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def do_GET(self):
        if self.path == "/":
            body, kind = PAGE, "text/html"
        elif self.path == "/clip.mp4":
            with open(os.path.join(ROOT, "clip.mp4"), "rb") as f: body = f.read()
            kind = "video/mp4"
        else:
            self.send_error(404); return
        start, end = 0, len(body) - 1
        match = re.match(r"bytes=(\d*)-(\d*)", self.headers.get("Range", ""))
        if match and (match.group(1) or match.group(2)):
            if match.group(1):
                start = int(match.group(1))
                if match.group(2): end = min(end, int(match.group(2)))
            else:
                start = max(0, len(body) - int(match.group(2)))
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(body)}")
        else:
            self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        self.end_headers()
        self.wfile.write(body[start:end + 1])

http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
