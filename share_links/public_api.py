# Copyright (c) 2026 Krzysztof Rudnicki
"""Routes for whoever holds a link: no login, just the token.

An unknown, revoked and expired token all get the same 404, so the answer
tells a guesser nothing.
"""

from __future__ import annotations

from http import HTTPStatus
import posixpath
from typing import TYPE_CHECKING

from share_links.cloudfs import describe, listing, walk_files
from share_links.transfer import (
    RangeNotSatisfiableError,
    content_type,
    copy_range,
    disposition,
    guard_headers,
    parse_range,
    write_zip,
)

if TYPE_CHECKING:
    from pathlib import Path

    from share_links.server import Context, ShareHandler
    from share_links.store import Share

_MEDIA_CACHE = "private, max-age=300"
_DISCONNECTS = (BrokenPipeError, ConnectionResetError)


def route(
    h: ShareHandler,
    ctx: Context,
    token: str,
    rest: list[str],
    query: dict[str, list[str]],
) -> None:
    """Serve ``/_s/<token>/<rest>``."""
    share = ctx.store.lookup(token)
    if not rest:
        # The page loads for any token and then shows that the link is dead.
        page = ctx.web_dir / "index.html"
        h.send_static(page, "text/html; charset=utf-8", "no-store")
        return
    if share is None:
        h.send_error_json(HTTPStatus.NOT_FOUND)
        return
    action, args = rest[0], rest[1:]
    if action == "info" and not args:
        h.send_json(HTTPStatus.OK, _info(ctx, share))
        return
    target = _target(ctx, share, args)
    if target is None or action not in {"list", "raw", "thumb", "zip"}:
        h.send_error_json(HTTPStatus.NOT_FOUND)
    elif action == "list":
        _list(h, target)
    elif action == "zip":
        _zip(h, target)
    elif target.is_dir():
        h.send_error_json(HTTPStatus.NOT_FOUND)
    elif action == "thumb":
        _thumb(h, ctx, target)
    else:
        _raw(h, target, download=query.get("dl") == ["1"])


def _info(ctx: Context, share: Share) -> dict[str, object]:
    items = []
    for index, path in enumerate(share.paths):
        base = ctx.fs.item(path)
        if base is not None:
            items.append({**describe(base, posixpath.basename(path)), "index": index})
    expires = share.to_owner_json()["expiresAt"]
    return {"items": items, "expiresAt": expires}


def _target(ctx: Context, share: Share, args: list[str]) -> Path | None:
    if not args or not args[0].isdecimal():
        return None
    index = int(args[0])
    if index >= len(share.paths):
        return None
    return ctx.fs.resolve(share.paths[index], args[1:])


def _list(h: ShareHandler, target: Path) -> None:
    if not target.is_dir():
        h.send_error_json(HTTPStatus.NOT_FOUND)
        return
    h.send_json(HTTPStatus.OK, listing(target))


def _thumb(h: ShareHandler, ctx: Context, target: Path) -> None:
    thumb = ctx.fs.thumb(target)
    if thumb is None:
        h.send_error_json(HTTPStatus.NOT_FOUND)
        return
    h.send_static(thumb, "image/jpeg", _MEDIA_CACHE)


def _raw(h: ShareHandler, target: Path, *, download: bool) -> None:
    size = target.stat().st_size
    try:
        span = parse_range(h.headers.get("Range"), size)
    except RangeNotSatisfiableError:
        h.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
        h.send_header("Content-Range", f"bytes */{size}")
        h.send_header("Content-Length", "0")
        h.end_headers()
        return
    start, end = span if span is not None else (0, size - 1)
    ctype = content_type(target.name)
    h.send_response(HTTPStatus.OK if span is None else HTTPStatus.PARTIAL_CONTENT)
    h.send_header("Content-Type", ctype)
    h.send_header("Content-Length", str(end - start + 1))
    h.send_header("Accept-Ranges", "bytes")
    h.send_header("Cache-Control", _MEDIA_CACHE)
    h.send_header("Content-Disposition", disposition(target.name, download=download))
    for key, value in guard_headers(ctype).items():
        h.send_header(key, value)
    if span is not None:
        h.send_header("Content-Range", f"bytes {start}-{end}/{size}")
    h.end_headers()
    if h.command == "HEAD":
        return
    try:
        with target.open("rb") as src:
            copy_range(src, h.wfile, start, end - start + 1)
    except _DISCONNECTS:
        # A player that seeks drops the old request: normal, not an error.
        h.close_connection = True


def _zip(h: ShareHandler, target: Path) -> None:
    files = walk_files(target) if target.is_dir() else [(target, target.name)]
    h.send_response(HTTPStatus.OK)
    h.send_header("Content-Type", "application/zip")
    h.send_header("Cache-Control", "no-store")
    h.send_header(
        "Content-Disposition", disposition(f"{target.name}.zip", download=True)
    )
    h.end_headers()
    # No Content-Length: the zip is built as it goes, so the connection
    # closes to end it (this server speaks HTTP/1.0).
    if h.command == "HEAD":
        return
    try:
        write_zip(h.wfile, files)
    except _DISCONNECTS:
        h.close_connection = True
