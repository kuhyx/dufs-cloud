# Copyright (c) 2026 Krzysztof Rudnicki
"""Byte ranges, content types and the zip of a shared folder."""

from __future__ import annotations

import mimetypes
import re
from typing import TYPE_CHECKING, BinaryIO
import urllib.parse
import zipfile

if TYPE_CHECKING:
    from pathlib import Path

_RANGE = re.compile(r"^bytes=(\d*)-(\d*)$")
_EXTRA_TYPES = {
    ".mkv": "video/x-matroska",
    ".md": "text/markdown",
    ".srt": "text/plain",
    ".ass": "text/plain",
    ".vtt": "text/vtt",
    ".heic": "image/heic",
    ".opus": "audio/ogg",
    ".flac": "audio/flac",
    ".m4a": "audio/mp4",
}
# The one active type that previews in place and runs no page script.
_NO_SANDBOX = {"application/pdf"}
_CHUNK = 1 << 20


class RangeNotSatisfiableError(ValueError):
    """The asked range lies past the end of the file."""


def parse_range(header: str | None, size: int) -> tuple[int, int] | None:
    """Return the first and last byte a ``Range`` header asks for.

    None means "send the whole file": no header, or a form this server
    does not serve (several ranges). Raises RangeNotSatisfiableError for
    a range past the end.
    """
    if header is None:
        return None
    match = _RANGE.match(header.strip())
    if match is None or match.group(1) == match.group(2) == "":
        return None
    first, last = match.group(1), match.group(2)
    if first == "":
        start, end = max(size - int(last), 0), size - 1
    else:
        start = int(first)
        end = min(int(last), size - 1) if last else size - 1
    if start >= size or start > end:
        raise RangeNotSatisfiableError(header)
    return start, end


def content_type(name: str) -> str:
    """Return the Content-Type for a file name (text gets UTF-8)."""
    suffix = name[name.rfind(".") :].lower() if "." in name else ""
    ctype = _EXTRA_TYPES.get(suffix) or mimetypes.guess_type(name)[0]
    ctype = ctype or "application/octet-stream"
    return f"{ctype}; charset=utf-8" if ctype.startswith("text/") else ctype


def guard_headers(ctype: str) -> dict[str, str]:
    """Return headers that stop a shared file running script on this site.

    A shared ``.html`` or ``.svg`` opened on its own would otherwise run as
    this origin, where the owner's browser keeps the cloud login.
    """
    out = {"X-Content-Type-Options": "nosniff"}
    if ctype.split(";", maxsplit=1)[0] not in _NO_SANDBOX:
        out["Content-Security-Policy"] = "sandbox"
    return out


def disposition(name: str, *, download: bool) -> str:
    """Return a Content-Disposition that keeps any file name intact."""
    kind = "attachment" if download else "inline"
    ascii_name = name.encode("ascii", "replace").decode().replace('"', "_")
    quoted = urllib.parse.quote(name, safe="")
    return f"{kind}; filename=\"{ascii_name}\"; filename*=UTF-8''{quoted}"


def copy_range(src: BinaryIO, dst: BinaryIO, start: int, length: int) -> None:
    """Copy ``length`` bytes of ``src`` from ``start`` into ``dst``."""
    src.seek(start)
    left = length
    while left > 0:
        chunk = src.read(min(_CHUNK, left))
        if not chunk:
            return
        dst.write(chunk)
        left -= len(chunk)


def write_zip(dst: BinaryIO, files: list[tuple[Path, str]]) -> None:
    """Stream a zip of ``files`` (path, name in zip) into ``dst``.

    Stored, not deflated: photos and videos do not shrink, and it keeps
    the CPU free. The sink cannot seek, so each entry carries its sizes after
    its data, which zipfile does on its own.
    """
    with zipfile.ZipFile(dst, "w", zipfile.ZIP_STORED, allowZip64=True) as zf:
        for path, arcname in files:
            zf.write(path, arcname)
