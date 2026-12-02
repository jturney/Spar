# A loopback server for the desktop hosts' cookie tests: it serves a page that fetches a file and
# opens a WebSocket at /session, and writes the Cookie header of every request it gets, as a line
# of JSON, to the log file it's given. Its first line names the port it listens on.
#
#   python3 cookie-probe.py <log>

import base64
import hashlib
import http.server
import json
import sys

PAGE = b"""<!doctype html>
<html><head><meta charset="utf-8"><title>Probe</title></head>
<body><p>Probe page</p>
<script>
fetch('/probe.txt').then(() => {
  const socket = new WebSocket('ws://' + location.host + '/session');
  socket.onopen = () => { document.title = 'Socket open'; };
  socket.onerror = () => { document.title = 'Socket failed'; };
});
</script>
</body></html>
"""

log = open(sys.argv[1], "a", encoding="utf-8")


def record(entry):
    log.write(json.dumps(entry) + "\n")
    log.flush()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *arguments):
        pass

    def do_GET(self):
        upgrade = self.headers.get("Upgrade", "").lower() == "websocket"
        record({"path": self.path, "upgrade": upgrade, "cookie": self.headers.get("Cookie", "")})
        if upgrade:
            key = self.headers.get("Sec-WebSocket-Key", "")
            accept = base64.b64encode(
                hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
            ).decode()
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", accept)
            self.end_headers()
            self.wfile.flush()
            try:
                while self.rfile.read(1):
                    pass
            except OSError:
                pass
            self.close_connection = True
            return
        body = PAGE if self.path == "/" else b"probe"
        self.send_response(200)
        self.send_header("Content-Type", "text/html" if self.path == "/" else "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
server.daemon_threads = True
record({"port": server.server_address[1]})
server.serve_forever()
