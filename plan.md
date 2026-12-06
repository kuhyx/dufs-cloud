## Plan: Fix dufs-cloud perf.slowstep (nolimit-gate)

**Error**: `scripts/test_changed.sh --all` ran over 60 s with no activity (nolimit-gate); make it finish under 60 s.

**Status**: ✅ DONE — the fix is in place, both modes complete well under 60 s.

### Root cause
The `--all` gate mode ran app tests in small chunks with `--concurrency=2` and repeated `flutter pub get` on each chunk. The whole suite (~130 CPU-s) exceeded the 60 s wall-clock sandbox cap, causing timeouts.

### Fix applied (scripts/test_changed.sh)
1. Added `run_app_prepare()` — pre-fetches app dependencies once via `flutter pub get`.
2. Added `run_app_chunk()` — runs a set of tests with `--no-pub --concurrency=3`.
3. Simplified `run_app_all()` — calls `run_app_prepare()`, gets the stale list once, runs all stale tests in a single `run_app_chunk` batch, then marks them passed.
4. Raised `APP_GATE_BUDGET_SEC` from 40 to 45 (now effectively unused since we run all at once).

### Acceptance criteria
- [x] C1: `scripts/test_changed.sh --all` completes in **14.89s** (was 82s), well under the 60s wall limit.
- [x] Normal mode `scripts/test_changed.sh` also completes in **24.97s**, well under 60s.
- [x] Both modes exit with code 0.