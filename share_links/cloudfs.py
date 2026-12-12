# Copyright (c) 2026 Krzysztof Rudnicki
"""Reads from the cloud folder, held inside each shared item.

Every path a visitor names is resolved (symlinks too) and must stay inside
the item the link shares, so ``..`` or a link out of the folder opens nothing.
"""

from __future__ import annotations

import os
from pathlib import Path


def normalize(path: str) -> str | None:
    """Return ``/a/b`` for a cloud path, or None for the root or a bad path."""
    if not path.startswith("/"):
        return None
    parts = [p for p in path.split("/") if p]
    if not parts or any(_bad_part(p) for p in parts):
        return None
    return "/" + "/".join(parts)


def _bad_part(part: str) -> bool:
    return part in {".", ".."} or "\x00" in part or "\\" in part


def within(path: str, scope: str) -> bool:
    """Return True when cloud ``path`` is ``scope`` or lies under it."""
    if scope == "/":
        return True
    return path == scope or path.startswith(scope + "/")


class CloudFs:
    """The cloud folder, as a share sees it."""

    def __init__(self, root: Path) -> None:
        """Serve the files under ``root`` (resolved once, here)."""
        self.root = root.resolve()

    def item(self, cloud_path: str) -> Path | None:
        """Return the real path of a shared item, or None when it is gone."""
        base = Path(os.path.realpath(self.root / cloud_path.lstrip("/")))
        if not base.is_relative_to(self.root) or not base.exists():
            return None
        return base

    def resolve(self, cloud_path: str, rel: list[str]) -> Path | None:
        """Return ``rel`` inside the shared item, or None when it leaves it."""
        base = self.item(cloud_path)
        if base is None or any(_bad_part(p) or "/" in p for p in rel):
            return None
        target = Path(os.path.realpath(base.joinpath(*rel)))
        if not target.is_relative_to(base) or not target.exists():
            return None
        return target

    def thumb(self, target: Path) -> Path | None:
        """Return the generated thumbnail of a file, or None (see thumbnails)."""
        rel = target.relative_to(self.root)
        thumb = self.root / ".thumbs" / f"{rel}.jpg"
        return thumb if thumb.is_file() else None


def describe(path: Path, name: str | None = None) -> dict[str, object]:
    """Return the JSON a visitor sees for one entry."""
    st = path.stat()
    is_dir = path.is_dir()
    return {
        "name": name if name is not None else path.name,
        "kind": "dir" if is_dir else "file",
        "size": 0 if is_dir else st.st_size,
        "mtime": round(st.st_mtime * 1000),
    }


def listing(folder: Path) -> list[dict[str, object]]:
    """Return a folder's entries, folders first, hiding dot entries.

    Dot entries hold the server's own data (thumbnails, subtitle tracks).
    A link pointing out of the folder is left out too.
    """
    out: list[dict[str, object]] = []
    for child in folder.iterdir():
        if child.name.startswith("."):
            continue
        real = Path(os.path.realpath(child))
        if not real.is_relative_to(folder) or not real.exists():
            continue
        out.append(describe(real, child.name))
    out.sort(key=lambda e: (e["kind"] != "dir", str(e["name"]).casefold()))
    return out


def walk_files(folder: Path) -> list[tuple[Path, str]]:
    """Return every file under ``folder`` with its zip name, dot entries left out."""
    out: list[tuple[Path, str]] = []
    for dirpath, dirnames, filenames in os.walk(folder):
        dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
        here = Path(dirpath)
        for name in sorted(filenames):
            if name.startswith("."):
                continue
            real = Path(os.path.realpath(here / name))
            if real.is_relative_to(folder) and real.is_file():
                out.append((real, str((here / name).relative_to(folder.parent))))
    return out
