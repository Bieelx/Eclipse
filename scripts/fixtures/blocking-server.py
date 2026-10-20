"""Loopback-only fixture: real WebKit requests, no external ads or trackers contacted."""
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path
import sys

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Type', 'text/html' if self.path.startswith('/page') else 'text/plain')
        self.end_headers()
        if not self.path.startswith('/page'):
            self.wfile.write(b'ok')
            return
        port = self.server.server_port
        self.wfile.write(('''<!doctype html><body><div id="AC_ad">ad space</div><div>normal content</div>
        <script>
        const urls = {allowed:'/allowed', ad:'/show.aspx?adid=fixture', tracker:'/probe-adobe-analytics/pixel',
          custom:'http://localhost:PORT/custom', unrelated:'/always-blocked'};
        Promise.all(Object.entries(urls).map(async ([key, url]) => {
          try { const r = await fetch(url, {cache:'no-store'}); return [key,r.ok]; }
          catch { return [key,false]; }
        })).then(values => {window.probe = Object.fromEntries(values);
          window.probe.hidden = getComputedStyle(document.getElementById('AC_ad')).display === 'none';});
        </script>'''.replace('PORT',str(port))).encode())
    def log_message(self, *_): pass

server = ThreadingHTTPServer(('127.0.0.1',0), Handler)
Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
