"""Lightweight live dashboard server querying PostgreSQL mart.v_net_sales."""
import json
import os
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from export_data import fetch_dashboard_json

PORT = int(os.environ.get("DASHBOARD_PORT", "8765"))


class DashboardHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=os.path.dirname(__file__), **kwargs)

    def do_GET(self):
        if self.path == "/api/dashboard":
            try:
                payload = json.dumps(fetch_dashboard_json()).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(payload)
            except Exception as exc:
                self.send_response(500)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps({"error": str(exc)}).encode("utf-8"))
            return
        super().do_GET()


if __name__ == "__main__":
    print(f"UST Campus Store Dashboard serving on http://localhost:{PORT}")
    ThreadingHTTPServer(("127.0.0.1", PORT), DashboardHandler).serve_forever()
