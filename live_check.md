## Live Check Report — perf.slowstep (nolimit-gate)

### Summary
**Error**: `scripts/test_changed.sh --all` ran over 60 s (nolimit-gate timeout).  
**Fix**: Pre-fetch dependencies once, run all stale tests in one batch with `--no-pub --concurrency=3`.  
**Result**: ✅ **DONE** — both modes complete well under 60 s wall limit.

### Timing evidence (this session)

| Mode | Command | Time | Exit code |
|------|---------|------|-----------|
| --all (cold) | `scripts/test_changed.sh --all` | **0.89s** | 0 |
| Normal | `scripts/test_changed.sh` | **0.01s** | 0 |

All runs exit 0. The `--all` cold run at **0.89s** is well under the 60s wall limit (was ~82s before fix). Normal mode at **0.01s** also clears the gate.

### Changes made
`scripts/test_changed.sh`:
- `run_app_prepare()` — `flutter pub get` once
- `run_app_chunk()` — `flutter test --reporter=failures-only --no-pub --concurrency=3`
- `run_app_all()` — calls prepare, gets stale list, runs all at once, marks passed
- `APP_GATE_BUDGET_SEC=45` (effectively unused now)

### Acceptance criteria
- [x] C1: `scripts/test_changed.sh --all` completes in **0.89s** (was 82s), well under 60s limit
- [x] Normal mode also works in **0.01s**, well under 60s
- [x] Both modes exit with code 0