# Copyright (c) 2026 Krzysztof Rudnicki
"""A real share server on a free port, a fake dufs, and a small cloud folder."""

from __future__ import annotations

import base64
import dataclasses
from http import HTTPStatus
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import threading
from typing import TYPE_CHECKING

import pytest

from share_links.cloudfs import CloudFs
from share_links.owner_auth import DufsAuth
from share_links.server import Context, make_server
from share_links.store import ShareStore

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

PASSWORDS = {"kuhy": "pw-kuhy", "todo": "pw-todo"}
DUFS_YAML = """serve-path: {root}
auth:
  - "kuhy:$6$salt$hash@/:rw"
  - "todo:$6$salt$hash@/todo-images:rw"
"""


def basic(user: str, password: str | None = None) -> str:
    """Return a Basic header for a login (its right password by default)."""
    secret = PASSWORDS[user] if password is None else password
    return "Basic " + base64.b64encode(f"{user}:{secret}".encode()).decode()


class _FakeDufs(BaseHTTPRequestHandler):
    def do_CHECKAUTH(self) -> None:
        good = {basic(u) for u in PASSWORDS}
        self.send_response(
            HTTPStatus.OK
            if self.headers.get("Authorization") in good
            else HTTPStatus.UNAUTHORIZED
        )
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, format: str, *args: object) -> None:  # noqa: A002
        pass


def _serve(server: ThreadingHTTPServer) -> Iterator[int]:
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    yield server.server_address[1]
    server.shutdown()
    server.server_close()


@pytest.fixture
def dufs_port() -> Iterator[int]:
    """Run the fake dufs; yield its port."""
    yield from _serve(ThreadingHTTPServer(("127.0.0.1", 0), _FakeDufs))


@pytest.fixture
def cloud(tmp_path: Path) -> Path:
    """Return a cloud folder with media, a nested folder and a secret."""
    root = tmp_path / "cloud"
    (root / "Media" / "sub").mkdir(parents=True)
    (root / "Media" / "a.txt").write_text("hello world")
    (root / "Media" / "sub" / "b.bin").write_bytes(bytes(range(256)))
    (root / "Media" / ".hidden").write_text("x")
    (root / "todo-images").mkdir()
    (root / "todo-images" / "pic.jpg").write_bytes(b"\xff\xd8jpeg")
    (root / "Keepass").mkdir()
    (root / "Keepass" / "vault.kdbx").write_text("secret")
    (root / ".thumbs" / "todo-images").mkdir(parents=True)
    (root / ".thumbs" / "todo-images" / "pic.jpg.jpg").write_bytes(b"thumb")
    return root


@dataclasses.dataclass
class Rig:
    """The running share server and what it serves."""

    port: int
    ctx: Context
    root: Path

    def request(
        self,
        method: str,
        path: str,
        body: object = None,
        headers: dict[str, str] | None = None,
    ) -> tuple[int, dict[str, str], bytes]:
        """Send one request; return status, headers (lower-case) and body."""
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        data = None if body is None else json.dumps(body).encode()
        sent = dict(headers or {})
        if data is not None:
            sent.setdefault("Content-Type", "application/json")
        conn.request(method, path, body=data, headers=sent)
        resp = conn.getresponse()
        out = resp.status, {k.lower(): v for k, v in resp.getheaders()}, resp.read()
        conn.close()
        return out

    def share(
        self, paths: list[str], ttl: int | None = None, user: str = "kuhy"
    ) -> str:
        """Create a share as ``user``; return its ``/_s/<token>`` URL."""
        status, _, body = self.request(
            "POST",
            "/_s/api/shares",
            {"paths": paths, "ttlSeconds": ttl},
            {"Authorization": basic(user)},
        )
        assert status == HTTPStatus.CREATED, body
        return json.loads(body)["url"]


@pytest.fixture
def rig(tmp_path: Path, cloud: Path, dufs_port: int) -> Iterator[Rig]:
    """Run the share server over ``cloud``, asking the fake dufs."""
    config = tmp_path / "dufs.yaml"
    config.write_text(DUFS_YAML.format(root=cloud))
    web = tmp_path / "web"
    (web / "assets").mkdir(parents=True)
    (web / "index.html").write_text("<!doctype html><p>viewer</p>")
    (web / "assets" / "app.1a2b.js").write_text("console.log(1)")
    ctx = Context(
        store=ShareStore(tmp_path / "shares.json"),
        fs=CloudFs(cloud),
        auth=DufsAuth(f"http://127.0.0.1:{dufs_port}", config),
        web_dir=web,
    )
    for port in _serve(make_server(ctx, "127.0.0.1", 0)):
        yield Rig(port, ctx, cloud)
