#!/usr/bin/env python3
"""Pick the app tests that need a run for `scripts/test_changed.sh --all`.

Why: the whole app suite is about 130 CPU-seconds. A gate run inside the
sandbox cap (10 % of the CPU, 60 s wall clock) cannot finish that, so it was
killed (exit 143) every time. Re-running everything is therefore not an option;
only tests whose inputs changed should run.

A test is skipped only when it already passed on exactly the same inputs:
its own file, every app/lib and app/test/support file it imports (transitively),
pubspec.yaml, pubspec.lock, .fvmrc, app/assets and the Flutter version. Any
other change re-runs it. Passes are recorded per content key under
APP_GATE_CACHE (default ~/.cache/dufs-cloud/app-test-pass), so a worktree with
the same inputs reuses them.

Usage, from the repo root:
  scripts/app_test_gate.py stale [K/N]  print the test files (relative to app/)
                                        that need a run, one per line; with
                                        K/N, only those in slice K of N
  scripts/app_test_gate.py mark FILE... record FILE... as passed on the current inputs
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
APP = REPO / "app"
CACHE = Path(
    os.environ.get("APP_GATE_CACHE")
    or Path.home() / ".cache/dufs-cloud/app-test-pass"
)
PKG = "package:dufs_client/"
IMPORT_RE = re.compile(
    r"""^\s*(?:import|export|part)\s+['"]([^'"]+)['"]""", re.MULTILINE
)
GLOBAL_FILES = ("pubspec.yaml", "pubspec.lock", ".fvmrc")


def sha_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def digest(pairs: list[tuple[str, str]]) -> str:
    h = hashlib.sha256()
    for name, value in pairs:
        h.update(f"{name}\0{value}\n".encode())
    return h.hexdigest()


def rel(path: Path) -> str:
    return str(path.relative_to(REPO))


def _sdk_version_files() -> list[Path]:
    """Candidate flutter.version.json files: FLUTTER_ROOT, then each `flutter` on PATH."""
    roots: list[Path] = []
    if os.environ.get("FLUTTER_ROOT"):
        roots.append(Path(os.environ["FLUTTER_ROOT"]))
    for d in os.environ.get("PATH", "").split(os.pathsep):
        exe = Path(d or ".") / "flutter"
        if exe.is_file():
            real = exe.resolve()
            roots.extend([real.parent.parent, real.parent])
    return [r / "bin/cache/flutter.version.json" for r in roots]


def flutter_version() -> str:
    """Framework version/engine revision, without a build-slot `flutter` call.

    `flutter --version --machine` has two arguments, so the build shim queues it
    behind the build lock like a build (one call held a slot for 73 s). The SDK
    writes the same JSON to bin/cache/flutter.version.json: read that. If it is
    nowhere to be found, fall back to a plain `flutter --version`, the one form
    the shim never queues.
    """
    for path in _sdk_version_files():
        try:
            info = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        if info.get("frameworkVersion"):
            return f"{info['frameworkVersion']}/{info.get('engineRevision')}"
    return subprocess.run(
        ["flutter", "--version"],
        cwd=APP,
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()


def global_key(fv: str) -> str:
    pairs = [("flutter", fv)]
    for name in GLOBAL_FILES:
        if (APP / name).is_file():
            pairs.append((name, sha_file(APP / name)))
    assets = APP / "assets"
    if assets.is_dir():
        for path in sorted(p for p in assets.rglob("*") if p.is_file()):
            pairs.append((rel(path), sha_file(path)))
    return digest(pairs)


def closure(test: Path) -> list[Path]:
    """The test plus every app/lib or test-support file it reaches by import."""
    seen: set[Path] = set()
    todo = [test.resolve()]
    while todo:
        cur = todo.pop()
        if cur in seen or not cur.is_file():
            continue
        seen.add(cur)
        text = cur.read_text(encoding="utf-8", errors="replace")
        for uri in IMPORT_RE.findall(text):
            if uri.startswith(PKG):
                target = APP / "lib" / uri[len(PKG) :]
            elif ":" in uri:  # dart:, or another package (pinned by pubspec.lock)
                continue
            else:
                target = cur.parent / uri
            todo.append(target.resolve())
    return sorted(seen)


def test_key(test: Path, gkey: str, memo: dict[Path, str]) -> str:
    pairs = [("global", gkey)]
    for path in closure(test):
        if path not in memo:
            memo[path] = sha_file(path)
        pairs.append((rel(path), memo[path]))
    return digest(pairs)


def marker(test_rel: str) -> Path:
    return CACHE / hashlib.sha256(test_rel.encode()).hexdigest()


def all_tests() -> list[Path]:
    return sorted(APP.glob("test/**/*_test.dart"))


def parse_slice(spec: str) -> tuple[int, int] | None:
    """`K/N` as (K, N) with 1 <= K <= N, else None."""
    match = re.fullmatch(r"([1-9][0-9]*)/([1-9][0-9]*)", spec)
    if not match:
        return None
    k, n = int(match[1]), int(match[2])
    return (k, n) if k <= n else None


def slice_tests(tests: list[Path], k: int, n: int) -> list[Path]:
    """Slice K of N: consecutive runs of ceil(len/N) tests, so none holds more."""
    size = -(-len(tests) // n)
    return tests[(k - 1) * size : k * size]


def cmd_stale(part: tuple[int, int] | None = None) -> int:
    gkey = global_key(flutter_version())
    memo: dict[Path, str] = {}
    stale: list[str] = []
    tests = all_tests()
    if part is not None:
        tests = slice_tests(tests, *part)
    for test in tests:
        name = str(test.relative_to(APP))
        key = test_key(test, gkey, memo)
        mark = marker(name)
        if not mark.is_file() or mark.read_text().strip() != key:
            stale.append(name)
    if stale:
        print("\n".join(stale))
    print(
        f"app tests: {len(tests)} total, {len(stale)} changed since their last pass",
        file=sys.stderr,
    )
    return 0


def cmd_mark(names: list[str]) -> int:
    gkey = global_key(flutter_version())
    memo: dict[Path, str] = {}
    CACHE.mkdir(parents=True, exist_ok=True)
    for name in names:
        test = APP / name
        if not test.is_file():
            print(f"app_test_gate: no such test: {name}", file=sys.stderr)
            return 2
        marker(name).write_text(test_key(test, gkey, memo) + "\n")
    return 0


def main(argv: list[str]) -> int:
    if argv[:1] == ["stale"] and len(argv) == 1:
        return cmd_stale()
    if argv[:1] == ["stale"] and len(argv) == 2 and parse_slice(argv[1]):
        return cmd_stale(parse_slice(argv[1]))
    if argv[:1] == ["mark"] and len(argv) > 1:
        return cmd_mark(argv[1:])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
