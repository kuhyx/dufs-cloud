# Copyright (c) 2026 Krzysztof Rudnicki
from __future__ import annotations

import http.client
from http.server import ThreadingHTTPServer
import io
import json
import stat
from typing import TYPE_CHECKING

import pytest

from share_links import __main__ as entry
from share_links.cloudfs import CloudFs, normalize, within
from share_links.owner_auth import DufsAuth, basic_user, parse_scopes
from share_links.store import ShareStore, hash_token
from share_links.tests.conftest import basic
from share_links.transfer import (
    RangeNotSatisfiableError,
    content_type,
    copy_range,
    disposition,
    guard_headers,
    parse_range,
)

if TYPE_CHECKING:
    from pathlib import Path


def test_store_survives_restart_and_drops_expired(tmp_path: Path) -> None:
    now = [1000.0]
    path = tmp_path / "s.json"
    store = ShareStore(path, clock=lambda: now[0])
    short, short_token = store.create("kuhy", ("/a",), 60)
    _, keep_token = store.create("kuhy", ("/b",), None)
    owner_only = 0o600
    assert stat.S_IMODE(path.stat().st_mode) == owner_only
    assert short_token not in path.read_text()
    assert hash_token(short_token) in path.read_text()
    again = ShareStore(path, clock=lambda: now[0])
    assert again.lookup(short_token) == short
    now[0] += 60
    assert again.lookup(short_token) is None
    assert [s.paths for s in again.owned_by("kuhy")] == [("/b",)]
    again.create("kuhy", ("/c",), None)
    saved = json.loads(path.read_text())["shares"]
    assert {tuple(s["paths"]) for s in saved} == {("/b",), ("/c",)}
    assert again.lookup(keep_token) is not None
    assert again.revoke("someone", again.owned_by("kuhy")[0].share_id) is False


def test_normalize_and_within() -> None:
    assert normalize("/a//b/") == "/a/b"
    for bad in ("", "a", "/", "//", "/a/../b", "/./a", "/a\x00", "/a\\b"):
        assert normalize(bad) is None
    assert within("/x/y", "/")
    assert within("/x", "/x")
    assert within("/x/y", "/x")
    assert not within("/xy", "/x")


def test_cloudfs_item_outside_root(tmp_path: Path) -> None:
    root = tmp_path / "root"
    root.mkdir()
    (tmp_path / "outside").mkdir()
    (root / "link").symlink_to(tmp_path / "outside")
    fs = CloudFs(root)
    assert fs.item("/link") is None
    assert fs.item("/missing") is None
    assert fs.resolve("/missing", []) is None


def test_basic_user() -> None:
    assert basic_user(basic("kuhy")) == "kuhy"
    for bad in (None, "Bearer x", "Basic !!!", "Basic " + "gA==", "Basic Om5v"):
        assert basic_user(bad) is None


def test_parse_scopes() -> None:
    text = """auth:
  - "kuhy:$6$x@/:rw"
  - "app:$6$x@/A:rw,/B/c:ro, /D"
  - "@/public"
  - "broken"
  - "bad:$6$x@../up:rw"
other: "x"
"""
    assert parse_scopes(text) == {"kuhy": ["/"], "app": ["/A", "/B/c", "/D"]}


def test_dufs_down_means_no_login(tmp_path: Path) -> None:
    auth = DufsAuth("http://127.0.0.1:1", tmp_path / "none.yaml")
    assert auth.valid(basic("kuhy")) is False
    assert DufsAuth("http://", tmp_path)._port == http.client.HTTP_PORT  # noqa: SLF001


@pytest.mark.parametrize(
    ("header", "want"),
    [
        (None, None),
        ("bytes=0-4", (0, 4)),
        ("bytes=5-", (5, 9)),
        ("bytes=-3", (7, 9)),
        ("bytes=-30", (0, 9)),
        ("bytes=2-99", (2, 9)),
        ("bytes=-", None),
        ("bytes=0-1,4-5", None),
        ("items=0-1", None),
    ],
)
def test_parse_range(header: str | None, want: tuple[int, int] | None) -> None:
    assert parse_range(header, 10) == want


@pytest.mark.parametrize("header", ["bytes=10-", "bytes=5-2", "bytes=0-"])
def test_parse_range_unsatisfiable(header: str) -> None:
    size = 0 if header == "bytes=0-" else 10
    with pytest.raises(RangeNotSatisfiableError):
        parse_range(header, size)


def test_content_types_and_guards() -> None:
    assert content_type("x.MKV") == "video/x-matroska"
    assert content_type("x.md") == "text/markdown; charset=utf-8"
    assert content_type("x.png") == "image/png"
    assert content_type("noext") == "application/octet-stream"
    assert "Content-Security-Policy" not in guard_headers("application/pdf")
    assert guard_headers("text/html; charset=utf-8")["Content-Security-Policy"]


def test_disposition_keeps_any_name() -> None:
    got = disposition('zdjęcie "1".jpg', download=True)
    assert got.startswith('attachment; filename="zdj?cie _1_.jpg"')
    assert got.endswith("filename*=UTF-8''zdj%C4%99cie%20%221%22.jpg")


def test_copy_range_stops_at_end_of_file() -> None:
    out = io.BytesIO()
    copy_range(io.BytesIO(b"abcdef"), out, 2, 99)
    assert out.getvalue() == b"cdef"


def test_main_builds_context_from_dufs_config(tmp_path: Path) -> None:
    config = tmp_path / "dufs.yaml"
    config.write_text(f"bind: x\nserve-path: {tmp_path}  \n")
    args = entry.parse_args(
        ["--dufs-config", str(config), "--state", str(tmp_path / "st" / "s.json")]
    )
    ctx = entry.build_context(args)
    assert ctx.fs.root == tmp_path.resolve()
    assert (tmp_path / "st").is_dir()
    config.write_text("bind: x\n")
    with pytest.raises(SystemExit, match="no serve-path"):
        entry.serve_path(config)


def test_main_serves_until_stopped(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    config = tmp_path / "dufs.yaml"
    config.write_text(f"serve-path: {tmp_path}\n")
    served: list[int] = []

    def fake_serve(self: object) -> None:
        served.append(self.server_address[1])  # type: ignore[attr-defined]

    monkeypatch.setattr(ThreadingHTTPServer, "serve_forever", fake_serve)
    entry.main(
        [
            "--dufs-config",
            str(config),
            "--state",
            str(tmp_path / "s.json"),
            "--port",
            "0",
        ]
    )
    assert len(served) == 1
