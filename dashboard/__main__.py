"""Serve the read-only Guardrails dashboard on localhost."""

from __future__ import annotations

import argparse
import json
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Lock
from time import monotonic
from urllib.parse import urlsplit

from dashboard.data import dashboard_data

STATIC = Path(__file__).with_name("static")
ASSETS = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/dashboard.css": ("dashboard.css", "text/css; charset=utf-8"),
    "/dashboard.js": ("dashboard.js", "text/javascript; charset=utf-8"),
    "/guardrails-logo.png": ("guardrails-logo.png", "image/png"),
}


class SnapshotCache:
    def __init__(self, offline: bool, benchmark_file: Path | None, demo_status: Path | None):
        self.offline = offline
        self.benchmark_file = benchmark_file
        self.demo_status = demo_status
        self.lock = Lock()
        self.expires = 0.0
        self.payload = b""

    def get(self) -> bytes:
        with self.lock:
            if monotonic() >= self.expires:
                self.payload = json.dumps(
                    dashboard_data(self.offline, self.benchmark_file, self.demo_status),
                    allow_nan=False,
                ).encode()
                self.expires = monotonic() + (1 if self.demo_status else 3)
            return self.payload


class DashboardServer(ThreadingHTTPServer):
    def __init__(self, port: int, offline: bool, benchmark_file: Path | None, demo_status: Path | None):
        self.snapshot = SnapshotCache(offline, benchmark_file, demo_status)
        super().__init__(("127.0.0.1", port), DashboardHandler)


class DashboardHandler(BaseHTTPRequestHandler):
    server: DashboardServer

    def do_GET(self) -> None:
        port = self.server.server_port
        if self.headers.get("Host") not in {f"127.0.0.1:{port}", f"localhost:{port}"}:
            self.send_error(HTTPStatus.FORBIDDEN)
            return
        if self.headers.get("Sec-Fetch-Site") == "cross-site":
            self.send_error(HTTPStatus.FORBIDDEN)
            return
        path = urlsplit(self.path).path
        if path == "/api/dashboard":
            try:
                self.send_content(self.server.snapshot.get(), "application/json")
            except (OSError, ValueError) as exc:
                self.log_error("Could not read dashboard data: %s", exc)
                self.send_error(HTTPStatus.SERVICE_UNAVAILABLE, "Dashboard data unavailable")
        elif path in ASSETS:
            filename, content_type = ASSETS[path]
            self.send_content((STATIC / filename).read_bytes(), content_type)
        elif path == "/favicon.ico":
            self.send_response(HTTPStatus.NO_CONTENT)
            self.end_headers()
        else:
            self.send_error(HTTPStatus.NOT_FOUND)

    def send_content(self, content: bytes, content_type: str) -> None:
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(content)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'none'; script-src 'self'; style-src 'self'; "
            "connect-src 'self'; img-src 'self'; frame-ancestors 'none'; base-uri 'none'",
        )
        self.end_headers()
        self.wfile.write(content)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8081)
    parser.add_argument("--offline", action="store_true", help="show the bundled audit snapshot")
    parser.add_argument("--benchmark-file", type=Path, help="read benchmark results from this CSV")
    parser.add_argument("--demo-status", type=Path, help="show the progress of a guided demo")
    args = parser.parse_args()
    if not 0 <= args.port <= 65535:
        parser.error("--port must be between 0 and 65535 (use 0 for an available port)")
    try:
        server = DashboardServer(args.port, args.offline, args.benchmark_file, args.demo_status)
    except OSError as exc:
        parser.exit(1, f"Could not start dashboard on port {args.port}: {exc.strerror}\n")
    with server:
        print(f"Guardrails dashboard: http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
