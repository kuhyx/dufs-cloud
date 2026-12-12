# Copyright (c) 2026 Krzysztof Rudnicki
"""Share records: which cloud paths a link opens, for whom, and until when.

Only the SHA-256 of a link's token is kept, so a copy of the state file does
not hand out working links. The token is 256 random bits: no one guesses it.
"""

from __future__ import annotations

import dataclasses
import hashlib
import json
import os
import secrets
import threading
import time
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Callable
    from pathlib import Path

TOKEN_BYTES = 32


def hash_token(token: str) -> str:
    """Return the hex SHA-256 under which a token's share is stored."""
    return hashlib.sha256(token.encode()).hexdigest()


@dataclasses.dataclass(frozen=True)
class Share:
    """One link: the cloud paths it opens and when it stops working."""

    share_id: str
    token_hash: str
    owner: str
    paths: tuple[str, ...]
    created_at: float
    expires_at: float | None

    def expired(self, now: float) -> bool:
        """Return True once the link's time is up (never for no expiry)."""
        return self.expires_at is not None and now >= self.expires_at

    def to_owner_json(self) -> dict[str, object]:
        """Return the owner's view of the share (no token, no hash)."""
        return {
            "id": self.share_id,
            "paths": list(self.paths),
            "createdAt": _ms(self.created_at),
            "expiresAt": None if self.expires_at is None else _ms(self.expires_at),
        }


def _ms(seconds: float) -> int:
    return round(seconds * 1000)


def _share_from_json(raw: dict[str, object]) -> Share:
    expires = raw["expires_at"]
    return Share(
        share_id=str(raw["id"]),
        token_hash=str(raw["token_hash"]),
        owner=str(raw["owner"]),
        paths=tuple(str(p) for p in raw["paths"]),  # type: ignore[attr-defined]
        created_at=float(raw["created_at"]),  # type: ignore[arg-type]
        expires_at=None if expires is None else float(expires),  # type: ignore[arg-type]
    )


def _share_to_json(share: Share) -> dict[str, object]:
    return {
        "id": share.share_id,
        "token_hash": share.token_hash,
        "owner": share.owner,
        "paths": list(share.paths),
        "created_at": share.created_at,
        "expires_at": share.expires_at,
    }


class ShareStore:
    """Thread-safe set of shares, saved to one JSON file on each change."""

    def __init__(self, path: Path, clock: Callable[[], float] = time.time) -> None:
        """Load the shares saved at ``path`` (none when the file is absent)."""
        self._path = path
        self._clock = clock
        self._lock = threading.Lock()
        self._by_hash: dict[str, Share] = {}
        if path.exists():
            data = json.loads(path.read_text(encoding="utf-8"))
            for raw in data["shares"]:
                share = _share_from_json(raw)
                self._by_hash[share.token_hash] = share

    def create(
        self, owner: str, paths: tuple[str, ...], ttl_seconds: int | None
    ) -> tuple[Share, str]:
        """Add a share and return it with its token (the only time it exists)."""
        token = secrets.token_urlsafe(TOKEN_BYTES)
        now = self._clock()
        share = Share(
            share_id=secrets.token_hex(8),
            token_hash=hash_token(token),
            owner=owner,
            paths=paths,
            created_at=now,
            expires_at=None if ttl_seconds is None else now + ttl_seconds,
        )
        with self._lock:
            self._drop_expired(now)
            self._by_hash[share.token_hash] = share
            self._save()
        return share, token

    def lookup(self, token: str) -> Share | None:
        """Return the live share a token opens, or None (unknown or expired)."""
        share = self._by_hash.get(hash_token(token))
        if share is None or share.expired(self._clock()):
            return None
        return share

    def owned_by(self, owner: str) -> list[Share]:
        """Return the owner's live shares, newest first."""
        now = self._clock()
        mine = [
            s for s in self._by_hash.values() if s.owner == owner and not s.expired(now)
        ]
        return sorted(mine, key=lambda s: s.created_at, reverse=True)

    def revoke(self, owner: str, share_id: str) -> bool:
        """Delete the owner's share with this id; False when there is none."""
        with self._lock:
            for key, share in self._by_hash.items():
                if share.share_id == share_id and share.owner == owner:
                    del self._by_hash[key]
                    self._drop_expired(self._clock())
                    self._save()
                    return True
        return False

    def _drop_expired(self, now: float) -> None:
        for key in [k for k, s in self._by_hash.items() if s.expired(now)]:
            del self._by_hash[key]

    def _save(self) -> None:
        """Write the file whole and swap it in, so a crash leaves the old one."""
        payload = {"shares": [_share_to_json(s) for s in self._by_hash.values()]}
        tmp = self._path.with_name(self._path.name + ".tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(payload, f, indent=1)
            f.flush()
            os.fsync(f.fileno())
        tmp.replace(self._path)
