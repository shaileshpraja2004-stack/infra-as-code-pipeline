import os
from http.server import BaseHTTPRequestHandler, HTTPServer

VERSION = os.environ.get("APP_VERSION", "dev")
PORT = int(os.environ.get("PORT", "80"))
FAIL_HEALTH = os.environ.get("FAIL_HEALTH", "0") == "1"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/health":
            if FAIL_HEALTH:
                self._send(500, "unhealthy")
            else:
                self._send(200, "ok")
        elif self.path == "/":
            self._send(200, f"Zero-touch deployment works! version={VERSION}")
        else:
            self._send(404, "not found")

    def _send(self, code, body):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt, *args):
        print(fmt % args, flush=True)


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
