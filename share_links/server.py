# Copyright (c) 2026 Krzysztof Rudnicki
"""The HTTP face of share links: every route under ``/_s/``.

Public, for whoever holds a link (``<token>`` is 43 URL-safe characters)::

    GET /_s/<token>                       the viewer page
    GET /_s/<token>/info                  the shared items and the expiry
    GET /_s/<token>/list/<i>/<path>       a folder inside item i
    GET /_s/<token>/raw/<i>/<path>[?dl=1] a file's bytes (Range for seeking)
    GET /_s/<token>/thumb/<i>/<path>      a file's generated thumbnail
    GET /_s/<token>/zip/<i>/<path>        a folder (or file) as one zip
    GET /_s/assets/<file>                 the viewer's scripts and styles

For the owner, behind the dufs login: see ``owner_api``.
"""

from __future__ import annotations

import dataclasses
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import re
from typing import TYPE_CHECKING, ClassVar
import urllib.parse

from share_links import owner_api, public_api
from share_links.transfer import content_type

if TYPE_CHECKING:
    from pathlib import Path

    from share_links.cloudfs import CloudFs
    from share_links.owner_auth import DufsAuth
    from share_links.store import ShareStore

PREFIX = "/_s/"
TOKEN = re.compile(r"^[A-Za-z0-9_-]{43}$")
_ASSET = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
_TOKEN_IN_TEXT = re.compile(r"[A-Za-z0-9_-]{43}")


@dataclasses.dataclass(frozen=True)
class Context:
    """What every request needs: the shares, the files and the auth check."""

    store: ShareStore
    fs: CloudFs
    auth: DufsAuth
    web_dir: Path


class ShareHandler(BaseHTTPRequestHandler):
    """Routes one request; see the module doc for the URL map."""

    server_version = "dufs-share"
    sys_version = ""
    ctx: ClassVar[Context]

    def do_GET(self) -> None:
        """Serve a public route, an asset or the owner's list."""
        self._route()

    def do_HEAD(self) -> None:
        """Serve the headers of a GET route."""
        self._route()

    def do_POST(self) -> None:
        """Create a share (owner only)."""
        self._route()

    def do_DELETE(self) -> None:
        """Revoke a share (owner only)."""
        self._route()

    def end_headers(self) -> None:
        """Add the headers every answer carries, then end the head."""
        # The token is in the URL: no Referer may carry it to another site.
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Robots-Tag", "noindex, nofollow")
        super().end_headers()

    def log_message(self, format: str, *args: object) -> None:  # noqa: A002
        """Log as http.server does, with every token blanked out."""
        text = format % args
        # Python 3.15 logs a request from self.requestline, not from the text
        # passed in, so blank the token there too while the line is written.
        line = self.requestline
        self.requestline = _TOKEN_IN_TEXT.sub("<token>", line)
        try:
            super().log_message("%s", _TOKEN_IN_TEXT.sub("<token>", text))
        finally:
            self.requestline = line

    def send_json(self, status: int, body: object) -> None:
        """Answer with a JSON body that no cache keeps."""
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def send_error_json(self, status: HTTPStatus) -> None:
        """Answer with ``{"error": <phrase>}``."""
        self.send_json(status, {"error": status.phrase})

    def send_static(self, path: Path, ctype: str, cache: str) -> None:
        """Answer with a whole file of the viewer."""
        data = path.read_bytes()
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", cache)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def _route(self) -> None:
        url = urllib.parse.urlsplit(self.path)
        if not url.path.startswith(PREFIX):
            self.send_error_json(HTTPStatus.NOT_FOUND)
            return
        parts = [urllib.parse.unquote(p) for p in url.path[len(PREFIX) :].split("/")]
        head, rest = parts[0], [p for p in parts[1:] if p]
        if head == "api":
            owner_api.route(self, self.ctx, rest)
        elif self.command not in {"GET", "HEAD"}:
            self.send_error_json(HTTPStatus.METHOD_NOT_ALLOWED)
        elif head == "assets":
            self._asset(rest)
        elif TOKEN.match(head) is None:
            self.send_error_json(HTTPStatus.NOT_FOUND)
        else:
            query = urllib.parse.parse_qs(url.query)
            public_api.route(self, self.ctx, head, rest, query)

    def _asset(self, rest: list[str]) -> None:
        if len(rest) != 1 or _ASSET.match(rest[0]) is None:
            self.send_error_json(HTTPStatus.NOT_FOUND)
            return
        path = self.ctx.web_dir / "assets" / rest[0]
        if not path.is_file():
            self.send_error_json(HTTPStatus.NOT_FOUND)
            return
        # Hashed names: a new build gets new names, so keep these for good.
        self.send_static(
            path, content_type(rest[0]), "public, max-age=31536000, immutable"
        )


def make_server(ctx: Context, bind: str, port: int) -> ThreadingHTTPServer:
    """Return a server (not yet serving) that answers with ``ctx``."""
    handler = type("BoundShareHandler", (ShareHandler,), {"ctx": ctx})
    server = ThreadingHTTPServer((bind, port), handler)
    server.daemon_threads = True
    return server
