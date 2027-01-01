"""refresh_matrix.http_fetch against a local server: a redirect must not carry the registry's bearer token along.

Docker Hub redirects an image config blob to a CDN with its own signed URL, and answers 400 "Only one auth mechanism
allowed" when the Authorization header comes along too (found by scan-images.yml on windows-nano-mysql).
"""

from __future__ import annotations

import threading
from collections.abc import Iterator
from http.server import BaseHTTPRequestHandler, HTTPServer

import pytest
import refresh_matrix as rm

seen: dict[str, str | None] = {}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        seen[self.path] = self.headers.get("Authorization")
        if self.path == "/blob":
            self.send_response(307)
            self.send_header("Location", "/cdn")
            self.end_headers()
        elif self.path == "/missing":
            self.send_error(404)
        else:
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"body")

    def log_message(self, *args: object) -> None:
        pass


@pytest.fixture
def server() -> Iterator[str]:
    seen.clear()
    httpd = HTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    yield f"http://127.0.0.1:{httpd.server_port}"
    httpd.shutdown()
    thread.join()


def test_a_redirect_drops_the_authorization_header(server: str) -> None:
    status, _, body = rm.http_fetch(f"{server}/blob", {"Authorization": "Bearer secret"})
    assert (status, body) == (200, b"body")
    assert seen["/blob"] == "Bearer secret", "the registry itself still gets the token"
    assert seen["/cdn"] is None, "the CDN it redirects to must not"


def test_a_plain_request_keeps_its_headers(server: str) -> None:
    status, headers, _ = rm.http_fetch(f"{server}/plain", {"Authorization": "Bearer secret"})
    assert status == 200
    assert headers["content-type"] == "text/plain"
    assert seen["/plain"] == "Bearer secret"


def test_an_error_status_is_returned_not_raised(server: str) -> None:
    status, _, _ = rm.http_fetch(f"{server}/missing", {})
    assert status == 404
