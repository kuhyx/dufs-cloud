# Copyright (c) 2026 Krzysztof Rudnicki
"""Routes for the owner, behind the dufs login (Basic auth that dufs checks).

The routes::

    POST   /_s/api/shares        {"paths": [...], "ttlSeconds": n | null}
    GET    /_s/api/shares        the caller's live links
    DELETE /_s/api/shares/<id>   revoke one

The browser sends its cached dufs login with every same-site request, so a
POST must carry ``Content-Type: application/json`` and any ``Origin`` must be
this host: a form on another site can do neither without a CORS preflight,
which this server never grants.
"""

from __future__ import annotations

from http import HTTPStatus
import json
from typing import TYPE_CHECKING
import urllib.parse

from share_links.cloudfs import normalize
from share_links.owner_auth import basic_user

if TYPE_CHECKING:
    from share_links.server import Context, ShareHandler

MAX_BODY = 1 << 20
MAX_PATHS = 1000
MIN_TTL_S = 60
MAX_TTL_S = 100 * 365 * 24 * 3600
_SHARE_ID_ROUTE = 2  # ["shares", <id>]


def route(h: ShareHandler, ctx: Context, rest: list[str]) -> None:
    """Serve ``/_s/api/<rest>`` for a logged-in owner."""
    if not _same_origin(h):
        h.send_error_json(HTTPStatus.FORBIDDEN)
        return
    header = h.headers.get("Authorization")
    user = basic_user(header)
    if header is None or user is None or not ctx.auth.valid(header):
        h.send_response(HTTPStatus.UNAUTHORIZED)
        # The realm dufs uses, so the browser offers the login it has.
        h.send_header("WWW-Authenticate", 'Basic realm="DUFS"')
        h.send_header("Content-Length", "0")
        h.end_headers()
        return
    if rest == ["shares"] and h.command == "GET":
        shares = [s.to_owner_json() for s in ctx.store.owned_by(user)]
        h.send_json(HTTPStatus.OK, shares)
    elif rest == ["shares"] and h.command == "POST":
        _create(h, ctx, user)
    elif len(rest) == _SHARE_ID_ROUTE and rest[0] == "shares" and h.command == "DELETE":
        if ctx.store.revoke(user, rest[1]):
            h.send_response(HTTPStatus.NO_CONTENT)
            h.end_headers()
        else:
            h.send_error_json(HTTPStatus.NOT_FOUND)
    else:
        h.send_error_json(HTTPStatus.NOT_FOUND)


def _same_origin(h: ShareHandler) -> bool:
    origin = h.headers.get("Origin")
    if origin is None:
        return True
    return urllib.parse.urlsplit(origin).netloc == h.headers.get("Host")


def _create(h: ShareHandler, ctx: Context, user: str) -> None:
    try:
        paths, ttl = parse_request(_read_json(h))
    except ValueError:
        h.send_error_json(HTTPStatus.BAD_REQUEST)
        return
    if not all(ctx.auth.may_share(user, p) for p in paths):
        h.send_error_json(HTTPStatus.FORBIDDEN)
        return
    if any(ctx.fs.item(p) is None for p in paths):
        h.send_error_json(HTTPStatus.NOT_FOUND)
        return
    share, token = ctx.store.create(user, paths, ttl)
    h.send_json(HTTPStatus.CREATED, {**share.to_owner_json(), "url": f"/_s/{token}"})


def _read_json(h: ShareHandler) -> object:
    """Return the JSON body; raises ValueError for anything else."""
    ctype = h.headers.get("Content-Type", "")
    if ctype.split(";")[0].strip().lower() != "application/json":
        raise ValueError(ctype)
    length = int(h.headers.get("Content-Length", ""))
    if not 0 < length <= MAX_BODY:
        raise ValueError(length)
    return json.loads(h.rfile.read(length))


def parse_request(body: object) -> tuple[tuple[str, ...], int | None]:
    """Return (unique normalized paths, ttl seconds or None for no expiry).

    Raises:
        ValueError: the body is not ``{"paths": [...], "ttlSeconds": ...}``
            with 1 to MAX_PATHS cloud paths (not the root) and a ttl in range.
    """
    if not isinstance(body, dict):
        raise ValueError(body)  # noqa: TRY004 - one error for every bad body
    raw_paths, ttl = body.get("paths"), body.get("ttlSeconds")
    if ttl is not None and (
        isinstance(ttl, bool)
        or not isinstance(ttl, int)
        or not MIN_TTL_S <= ttl <= MAX_TTL_S
    ):
        raise ValueError(ttl)
    if not isinstance(raw_paths, list) or not 0 < len(raw_paths) <= MAX_PATHS:
        raise ValueError(raw_paths)
    norm = [normalize(p) if isinstance(p, str) else None for p in raw_paths]
    if None in norm:
        raise ValueError(raw_paths)
    return tuple(dict.fromkeys(p for p in norm if p is not None)), ttl
