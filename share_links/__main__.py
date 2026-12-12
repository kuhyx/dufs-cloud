# Copyright (c) 2026 Krzysztof Rudnicki
"""Run the share-link service: ``python3 -m share_links [options]``.

The ``dufs-share`` user unit runs it on 127.0.0.1:5001, and Caddy sends it
every request under ``/_s/`` of the cloud's web name.
"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys

from share_links.cloudfs import CloudFs
from share_links.owner_auth import DufsAuth
from share_links.server import Context, make_server
from share_links.store import ShareStore

_HOME = Path.home()


def serve_path(config: Path) -> Path:
    """Return the ``serve-path`` of a dufs.yaml: the cloud folder."""
    text = config.read_text(encoding="utf-8")
    match = re.search(r"^serve-path:\s*(.+?)\s*$", text, re.MULTILINE)
    if match is None:
        msg = f"no serve-path in {config}"
        raise SystemExit(msg)
    return Path(match.group(1))


def parse_args(argv: list[str]) -> argparse.Namespace:
    """Return the options; every one has a default for this host."""
    p = argparse.ArgumentParser(prog="share_links", description=__doc__)
    p.add_argument("--dufs-config", type=Path, default=_HOME / ".config/dufs/dufs.yaml")
    p.add_argument("--dufs-url", default="http://127.0.0.1:5000")
    p.add_argument(
        "--state", type=Path, default=_HOME / ".local/state/dufs-share/shares.json"
    )
    p.add_argument(
        "--web-dir", type=Path, default=_HOME / ".local/share/dufs-share/web"
    )
    p.add_argument("--bind", default="127.0.0.1")
    p.add_argument("--port", type=int, default=5001)
    return p.parse_args(argv)


def build_context(args: argparse.Namespace) -> Context:
    """Return the shares, files and auth check the options name."""
    args.state.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    return Context(
        store=ShareStore(args.state),
        fs=CloudFs(serve_path(args.dufs_config)),
        auth=DufsAuth(args.dufs_url, args.dufs_config),
        web_dir=args.web_dir,
    )


def main(argv: list[str] | None = None) -> None:
    """Serve until stopped."""
    args = parse_args(sys.argv[1:] if argv is None else argv)
    server = make_server(build_context(args), args.bind, args.port)
    with server:
        server.serve_forever()


if __name__ == "__main__":  # pragma: no cover - the module entry
    main()
