#!/bin/bash

# ============================================================================
# gate_steps.sh -- the CLAUDE.md `test` gate as one command per line.
#
# The todoImplementer no-limit runner reads the CLAUDE.md `gate-steps` bullet
# and runs each line as its own step under a 60 s cut, at 20 % CPU (about 3
# cores). `scripts/test_changed.sh --all` as one step ran out of its 35 s
# budget and exited 75 (nolimit.red, dufs-cloud:nolimit-gate, 2026-12-14).
# On a cold cache, the suites measured at that cap were: app about 130 s
# (8 s per 4 files), bats 43 s, pytest 30 s and vitest 6 s.
# So each suite is its own step. Bats runs as BATS_SLICES slices and the app
# suite as slices of at most APP_SLICE_FILES test files. A step that finds
# its tests unchanged since their last pass skips them.
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO_DIR
readonly BATS_SLICES=3
readonly APP_SLICE_FILES=10

main() {
    local files n k
    files="$(cd "${REPO_DIR}/app" && find test -name '*_test.dart' | wc -l)"
    ((files > 0)) || {
        echo "gate_steps: no test files under ${REPO_DIR}/app/test" >&2
        exit 2
    }
    n=$(((files + APP_SLICE_FILES - 1) / APP_SLICE_FILES))
    echo "scripts/test_changed.sh --step web"
    echo "scripts/test_changed.sh --step py"
    for ((k = 1; k <= BATS_SLICES; k++)); do
        echo "scripts/test_changed.sh --step bats ${k}/${BATS_SLICES}"
    done
    for ((k = 1; k <= n; k++)); do
        echo "scripts/test_changed.sh --step app ${k}/${n}"
    done
}

main "$@"
