# Copyright (c) 2026 Krzysztof Rudnicki
from __future__ import annotations

from http import HTTPStatus
import io
import json
from types import SimpleNamespace
from typing import TYPE_CHECKING
import zipfile

from share_links import public_api

if TYPE_CHECKING:
    from share_links.tests.conftest import Rig


def test_link_opens_shared_items_without_login(rig: Rig) -> None:
    url = rig.share(["/Media", "/todo-images/pic.jpg"])
    status, headers, body = rig.request("GET", f"{url}/info")
    assert status == HTTPStatus.OK
    assert headers["referrer-policy"] == "no-referrer"
    info = json.loads(body)
    assert info["expiresAt"] is None
    assert [(i["name"], i["kind"], i["index"]) for i in info["items"]] == [
        ("Media", "dir", 0),
        ("pic.jpg", "file", 1),
    ]


def test_page_and_assets_load_for_any_token(rig: Rig) -> None:
    status, headers, body = rig.request("GET", "/_s/" + "A" * 43)
    assert (status, headers["cache-control"]) == (HTTPStatus.OK, "no-store")
    assert b"viewer" in body
    status, headers, _ = rig.request("GET", "/_s/assets/app.1a2b.js")
    assert status == HTTPStatus.OK
    assert "immutable" in headers["cache-control"]
    assert headers["content-type"].startswith("text/javascript")


def test_bad_asset_names_are_not_found(rig: Rig) -> None:
    for path in ["/_s/assets/missing.js", "/_s/assets/.env", "/_s/assets/a/b.js"]:
        assert rig.request("GET", path)[0] == HTTPStatus.NOT_FOUND


def test_unknown_routes_and_tokens_are_not_found(rig: Rig) -> None:
    url = rig.share(["/Media"])
    for path in [
        "/elsewhere",
        "/_s/short",
        "/_s/" + "A" * 43 + "/info",
        f"{url}/nope/0",
    ]:
        assert rig.request("GET", path)[0] == HTTPStatus.NOT_FOUND
    for path in [f"{url}/raw", f"{url}/raw/x/a.txt", f"{url}/raw/9/a.txt"]:
        assert rig.request("GET", path)[0] == HTTPStatus.NOT_FOUND
    assert rig.request("POST", f"{url}/info", {})[0] == HTTPStatus.METHOD_NOT_ALLOWED


def test_folder_listing_hides_dot_entries(rig: Rig) -> None:
    url = rig.share(["/Media"])
    status, _, body = rig.request("GET", f"{url}/list/0")
    assert status == HTTPStatus.OK
    assert [e["name"] for e in json.loads(body)] == ["sub", "a.txt"]
    status, _, body = rig.request("GET", f"{url}/list/0/sub")
    assert [e["name"] for e in json.loads(body)] == ["b.bin"]
    assert rig.request("GET", f"{url}/list/0/a.txt")[0] == HTTPStatus.NOT_FOUND


def test_traversal_and_escaping_links_open_nothing(rig: Rig) -> None:
    url = rig.share(["/Media"])
    (rig.root / "Media" / "sub" / "out").symlink_to(rig.root / "Keepass")
    for rel in [
        "..",
        "../Keepass/vault.kdbx",
        "%2E%2E/Keepass",
        "sub%2F..%2F..",
        "sub/out",
    ]:
        assert rig.request("GET", f"{url}/raw/0/{rel}")[0] == HTTPStatus.NOT_FOUND
        assert rig.request("GET", f"{url}/list/0/{rel}")[0] == HTTPStatus.NOT_FOUND
    names = [e["name"] for e in json.loads(rig.request("GET", f"{url}/list/0/sub")[2])]
    assert names == ["b.bin"]


def test_raw_serves_whole_file_and_ranges(rig: Rig) -> None:
    url = rig.share(["/Media"])
    status, headers, body = rig.request("GET", f"{url}/raw/0/a.txt")
    assert (status, body) == (HTTPStatus.OK, b"hello world")
    assert headers["content-type"] == "text/plain; charset=utf-8"
    assert headers["content-security-policy"] == "sandbox"
    assert headers["content-disposition"].startswith("inline;")
    rng = {"Range": "bytes=6-"}
    status, headers, body = rig.request("GET", f"{url}/raw/0/a.txt", headers=rng)
    assert (status, body, headers["content-range"]) == (
        HTTPStatus.PARTIAL_CONTENT,
        b"world",
        "bytes 6-10/11",
    )
    bad = {"Range": "bytes=99-"}
    status, headers, _ = rig.request("GET", f"{url}/raw/0/a.txt", headers=bad)
    assert (status, headers["content-range"]) == (
        HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE,
        "bytes */11",
    )


def test_raw_download_and_head(rig: Rig) -> None:
    url = rig.share(["/Media/sub/b.bin"])
    status, headers, _ = rig.request("GET", f"{url}/raw/0?dl=1")
    assert status == HTTPStatus.OK
    assert headers["content-disposition"].startswith("attachment;")
    status, headers, body = rig.request("HEAD", f"{url}/raw/0")
    assert (status, headers["content-length"], body) == (HTTPStatus.OK, "256", b"")
    assert rig.request("GET", f"{url}/raw/0/extra")[0] == HTTPStatus.NOT_FOUND


def test_raw_of_a_folder_is_not_found(rig: Rig) -> None:
    url = rig.share(["/Media"])
    assert rig.request("GET", f"{url}/raw/0/sub")[0] == HTTPStatus.NOT_FOUND


def test_thumbnails(rig: Rig) -> None:
    url = rig.share(["/todo-images", "/Media"])
    status, headers, body = rig.request("GET", f"{url}/thumb/0/pic.jpg")
    assert (status, headers["content-type"], body) == (
        HTTPStatus.OK,
        "image/jpeg",
        b"thumb",
    )
    assert rig.request("GET", f"{url}/thumb/1/a.txt")[0] == HTTPStatus.NOT_FOUND


def test_zip_of_folder_and_file(rig: Rig) -> None:
    url = rig.share(["/Media", "/todo-images/pic.jpg"])
    status, headers, body = rig.request("GET", f"{url}/zip/0")
    assert status == HTTPStatus.OK
    assert "Media.zip" in headers["content-disposition"]
    with zipfile.ZipFile(io.BytesIO(body)) as zf:
        assert sorted(zf.namelist()) == ["Media/a.txt", "Media/sub/b.bin"]
        assert zf.read("Media/a.txt") == b"hello world"
    with zipfile.ZipFile(io.BytesIO(rig.request("GET", f"{url}/zip/1")[2])) as zf:
        assert zf.namelist() == ["pic.jpg"]
    status, _, body = rig.request("HEAD", f"{url}/zip/0")
    assert (status, body) == (HTTPStatus.OK, b"")


def test_items_gone_from_disk_drop_out(rig: Rig) -> None:
    url = rig.share(["/Media", "/todo-images"])
    (rig.root / "todo-images" / "pic.jpg").unlink()
    (rig.root / "todo-images").rmdir()
    info = json.loads(rig.request("GET", f"{url}/info")[2])
    assert [i["name"] for i in info["items"]] == ["Media"]
    assert rig.request("GET", f"{url}/list/1")[0] == HTTPStatus.NOT_FOUND


def test_expired_link_is_not_found(rig: Rig) -> None:
    url = rig.share(["/Media"], ttl=60)
    info = json.loads(rig.request("GET", f"{url}/info")[2])
    assert isinstance(info["expiresAt"], int)
    share = rig.ctx.store.lookup(url.rsplit("/", 1)[1])
    assert share is not None
    rig.ctx.store._clock = lambda: share.expires_at or 0.0  # noqa: SLF001
    assert rig.request("GET", f"{url}/info")[0] == HTTPStatus.NOT_FOUND


def test_log_lines_hide_tokens(rig: Rig, capsys: object) -> None:
    url = rig.share(["/Media"])
    rig.request("GET", f"{url}/info")
    err = capsys.readouterr().err  # type: ignore[attr-defined]
    assert url.rsplit("/", 1)[1] not in err
    assert "/_s/<token>/info" in err


def test_head_on_json_and_page_sends_no_body(rig: Rig) -> None:
    url = rig.share(["/Media"])
    assert rig.request("HEAD", f"{url}/info")[::2] == (HTTPStatus.OK, b"")
    assert rig.request("HEAD", url)[::2] == (HTTPStatus.OK, b"")


def test_zip_skips_links_that_leave_the_folder(rig: Rig) -> None:
    (rig.root / "Media" / "v.kdbx").symlink_to(rig.root / "Keepass" / "vault.kdbx")
    url = rig.share(["/Media"])
    with zipfile.ZipFile(io.BytesIO(rig.request("GET", f"{url}/zip/0")[2])) as zf:
        assert "Media/v.kdbx" not in zf.namelist()


class _GoneSink(io.RawIOBase):
    def writable(self) -> bool:
        return True

    def write(self, _b: object) -> int:
        raise BrokenPipeError


def test_client_that_goes_away_mid_body_is_not_an_error(rig: Rig) -> None:
    target = rig.root / "Media" / "a.txt"
    h = SimpleNamespace(
        headers={},
        command="GET",
        wfile=_GoneSink(),
        close_connection=False,
        send_response=lambda *_: None,
        send_header=lambda *_: None,
        end_headers=lambda: None,
    )
    public_api._raw(h, target, download=False)  # noqa: SLF001
    assert h.close_connection is True
    h.close_connection = False
    public_api._zip(h, rig.root / "Media")  # noqa: SLF001
    assert h.close_connection is True
