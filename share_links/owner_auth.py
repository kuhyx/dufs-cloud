# Copyright (c) 2026 Krzysztof Rudnicki
"""Who may make a link for which path: dufs decides.

dufs checks the password (its ``CHECKAUTH`` method). The login's own rules in
``dufs.yaml`` set which paths it may share. A PROPFIND is not enough on its own:
dufs answers 207 for the parents of a scoped login's folder, and a link to a
parent would open far more than that login can read.
"""

from __future__ import annotations

import base64
import binascii
import http.client
import re
from typing import TYPE_CHECKING
import urllib.parse

from share_links.cloudfs import normalize, within

if TYPE_CHECKING:
    from pathlib import Path

_RULE = re.compile(r'^\s*-\s*"([^"]*)"\s*$')
_TIMEOUT_S = 10


def basic_user(header: str | None) -> str | None:
    """Return the user name in a Basic ``Authorization`` header, or None."""
    if header is None or not header.startswith("Basic "):
        return None
    try:
        raw = base64.b64decode(header[6:], validate=True).decode()
    except binascii.Error, UnicodeDecodeError:
        return None
    user, sep, _ = raw.partition(":")
    return user if sep and user else None


def parse_scopes(text: str) -> dict[str, list[str]]:
    """Return each login's paths from the ``auth:`` rules of a dufs.yaml.

    A rule reads ``user:hash@/path:rw,/other:ro``. A rule with no user
    (``@/public``) is for anyone and grants no share rights.
    """
    scopes: dict[str, list[str]] = {}
    for line in text.splitlines():
        match = _RULE.match(line)
        if match is None:
            continue
        cred, sep, paths = match.group(1).partition("@")
        user = cred.partition(":")[0]
        if not sep or not user:
            continue
        for item in paths.split(","):
            path = re.sub(r":(rw|ro)$", "", item.strip())
            scope = "/" if path == "/" else normalize(path)
            if scope is not None:
                scopes.setdefault(user, []).append(scope)
    return scopes


class DufsAuth:
    """Checks an owner's credentials against the running dufs."""

    def __init__(self, dufs_url: str, config: Path) -> None:
        """Ask the dufs at ``dufs_url``; read login scopes from ``config``."""
        parsed = urllib.parse.urlsplit(dufs_url)
        self._host = parsed.hostname or "127.0.0.1"
        self._port = parsed.port or 80
        self._config = config

    def valid(self, header: str) -> bool:
        """Return True when dufs accepts this ``Authorization`` header."""
        conn = http.client.HTTPConnection(self._host, self._port, timeout=_TIMEOUT_S)
        try:
            conn.request("CHECKAUTH", "/", headers={"Authorization": header})
            return conn.getresponse().status == http.client.OK
        except OSError:
            return False
        finally:
            conn.close()

    def may_share(self, user: str, path: str) -> bool:
        """Return True when ``user``'s rules let it read all of ``path``."""
        scopes = parse_scopes(self._config.read_text(encoding="utf-8"))
        return any(within(path, s) for s in scopes.get(user, []))
