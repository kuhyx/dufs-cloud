## Live Check Report — perf.slowstep (nolimit-gate)

### Summary
**Error**: `scripts/test_changed.sh --all` ran over 60 s (nolimit-gate timeout).  
**Fix**: Pre-fetch dependencies once, run all stale tests in one batch with `--no-pub --concurrency=3`.  
**Result**: ✅ **DONE** — both modes complete well under 60 s wall limit.

### Timing evidence (this session)

| Mode | Command | Time | Exit code |
|------|---------|------|-----------|
| `--all` cold (cache reset) | `python3 scripts/app_test_gate.py reset && scripts/test_changed.sh --all` | **14.947s** | 0 |
| Normal (no changes) | `scripts/test_changed.sh` | **0.009s** | 0 |

Both runs exit 0 and complete well under the 60s wall limit.