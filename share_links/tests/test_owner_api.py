# Copyright (c) 2026 Krzysztof Rudnicki
from __future__ import annotations

from http import HTTPStatus
import http.client
import json
from typing import TYPE_CHECKING

import pytest

from share_links.owner_api import parse_request
from share_links.tests.conftest import basic

if TYPE_CHECKING:
    from share_links.tests.conftest import Rig

API = "/_s/api/shares"
TOKEN_CHARS = 43  # 32 random bytes in URL-safe base64


def _auth(user: str = "kuhy", password: str | None = None) -> dict[str, str]:
    return {"Authorization": basic(user, password)}


def test_create_returns_link_once_and_stores_only_hash(rig: Rig) -> None:
    status, _, body = rig.request("POST", API, {"paths": ["/Media"]}, _auth())
    assert status == HTTPStatus.CREATED
    made = json.loads(body)
    token = made["url"].removeprefix("/_s/")
    assert len(token) == TOKEN_CHARS
    assert made["paths"] == ["/Media"]
    assert made["expiresAt"] is None
    saved = (rig.root.parent / "shares.json").read_text()
    assert token not in saved


def test_list_and_revoke_own_shares(rig: Rig) -> None:
    url = rig.share(["/Media"], ttl=3600)
    rig.share(["/todo-images"], user="todo")
    status, _, body = rig.request("GET", API, headers=_auth())
    mine = json.loads(body)
    assert status == HTTPStatus.OK
    assert [s["paths"] for s in mine] == [["/Media"]]
    share_id = mine[0]["id"]
    assert (
        rig.request("DELETE", f"{API}/{share_id}", headers=_auth("todo"))[0]
        == HTTPStatus.NOT_FOUND
    )
    assert (
        rig.request("DELETE", f"{API}/{share_id}", headers=_auth())[0]
        == HTTPStatus.NO_CONTENT
    )
    assert rig.request("GET", f"{url}/info")[0] == HTTPStatus.NOT_FOUND
    assert (
        rig.request("DELETE", f"{API}/{share_id}", headers=_auth())[0]
        == HTTPStatus.NOT_FOUND
    )


def test_login_is_required_and_checked_by_dufs(rig: Rig) -> None:
    status, headers, _ = rig.request("GET", API)
    assert (status, headers["www-authenticate"]) == (
        HTTPStatus.UNAUTHORIZED,
        'Basic realm="DUFS"',
    )
    wrong = _auth(password="wrong")  # noqa: S106 - a test login
    assert rig.request("GET", API, headers=wrong)[0] == HTTPStatus.UNAUTHORIZED
    bad = {"Authorization": "Bearer x"}
    assert rig.request("GET", API, headers=bad)[0] == HTTPStatus.UNAUTHORIZED


def test_scoped_login_shares_only_inside_its_folder(rig: Rig) -> None:
    rig.share(["/todo-images/pic.jpg"], user="todo")
    for paths in (["/Media"], ["/Keepass"], ["/todo-images", "/Media"]):
        body = {"paths": paths}
        assert rig.request("POST", API, body, _auth("todo"))[0] == HTTPStatus.FORBIDDEN


def test_missing_path_is_not_found(rig: Rig) -> None:
    assert (
        rig.request("POST", API, {"paths": ["/nope"]}, _auth())[0]
        == HTTPStatus.NOT_FOUND
    )


@pytest.mark.parametrize(
    "body",
    [
        {"paths": []},
        {"paths": ["/"]},
        {"paths": ["Media"]},
        {"paths": ["/Media/../Keepass"]},
        {"paths": [7]},
        {"paths": "/Media"},
        {"paths": ["/Media"], "ttlSeconds": 5},
        {"paths": ["/Media"], "ttlSeconds": True},
        {"paths": ["/Media"], "ttlSeconds": "1h"},
        ["/Media"],
    ],
)
def test_bad_bodies_are_rejected(rig: Rig, body: object) -> None:
    assert rig.request("POST", API, body, _auth())[0] == HTTPStatus.BAD_REQUEST


def test_form_posts_and_foreign_origins_are_refused(rig: Rig) -> None:
    form = {**_auth(), "Content-Type": "text/plain"}
    assert (
        rig.request("POST", API, {"paths": ["/Media"]}, form)[0]
        == HTTPStatus.BAD_REQUEST
    )
    evil = {**_auth(), "Origin": "https://evil.example"}
    assert (
        rig.request("POST", API, {"paths": ["/Media"]}, evil)[0] == HTTPStatus.FORBIDDEN
    )
    same = {**_auth(), "Origin": f"http://127.0.0.1:{rig.port}"}
    assert (
        rig.request("POST", API, {"paths": ["/Media"]}, same)[0] == HTTPStatus.CREATED
    )


def test_bad_lengths_and_json_are_rejected(rig: Rig) -> None:
    for length, data in (("", b"{}"), ("0", b""), ("5", b"{nope")):
        conn = http.client.HTTPConnection("127.0.0.1", rig.port, timeout=10)
        conn.putrequest("POST", API)
        conn.putheader("Authorization", basic("kuhy"))
        conn.putheader("Content-Type", "application/json")
        if length:
            conn.putheader("Content-Length", length)
        conn.endheaders(data)
        assert conn.getresponse().status == HTTPStatus.BAD_REQUEST
        conn.close()


def test_unknown_api_route(rig: Rig) -> None:
    assert (
        rig.request("GET", "/_s/api/other", headers=_auth())[0] == HTTPStatus.NOT_FOUND
    )
    assert rig.request("DELETE", API, headers=_auth())[0] == HTTPStatus.NOT_FOUND


def test_parse_request_dedupes_and_normalizes() -> None:
    body = {"paths": ["/a//b/", "/a/b", "/c"], "ttlSeconds": 60}
    assert parse_request(body) == (("/a/b", "/c"), 60)
