#!/bin/bash

# ============================================================================
# Run only the tests related to files changed vs HEAD (staged, unstaged and
# untracked). Quiet: failures plus a one-line summary. Four suites live here:
# web/ (vitest), app/ (flutter), firebase_backup/ (pytest), scripts/ (bats).
# A change that maps to no suite falls back to every suite. `--all` runs all.
# ============================================================================

set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
CHANGED=()
while IFS= read -r f; do
    [[ -n "$f" && -e "$f" ]] && CHANGED+=("$f")
done < <({ git diff --name-only HEAD 2>/dev/null || true; git ls-files --others --exclude-standard; } | sort -u)

# The pnpm and flutter shims queue behind a shared build lock; when the queue
# wait expires they exit 75 (EX_TEMPFAIL) and ask the caller to re-run. Re-run
# only on that status, bounded, so real test failures still fail the gate at once.
retry_on_queue() {
    local attempt rc=0
    for attempt in $(seq 1 40); do
        "$@" && return 0 || rc=$?
        [[ $rc -eq 75 ]] || return "$rc"
    done
    return "$rc"
}
run_web() { retry_on_queue pnpm --dir web exec vitest run --reporter=dot; }
run_web_related() { retry_on_queue pnpm --dir web exec vitest related --run --reporter=dot "${@#web/}"; }
# Fixed concurrency: fewer flutter_tester processes at once cut total CPU
# (about 136 -> 117 core-seconds on the full app suite), which matters under the
# agent CPU cap. The tests run are unchanged.
run_app() { (cd app && retry_on_queue flutter test --reporter=failures-only --concurrency=4 "$@"); }
run_py_full() { python3 -m pytest -q --tb=short; }
run_py() { python3 -m pytest -q --tb=short --no-cov "$@"; }
run_bats() { bats scripts/tests >/dev/null; }

# Pre-fetch app dependencies to avoid re-resolving in each test run
run_app_prepare() { (cd app && flutter pub get >/dev/null); }
# Run a chunk of app tests with concurrency 3 and no pub get
run_app_chunk() { (cd app && retry_on_queue flutter test --reporter=failures-only --no-pub --concurrency=3 "$@"); }

# --all runs only the app tests whose inputs changed since they last passed
# (scripts/app_test_gate.py): the whole suite is ~130 CPU-s, more than the
# sandbox cap (10 % CPU, 60 s wall) can run, so it was killed every time.
# Concurrency 3 keeps the flutter_tester processes inside the 2 GiB cap.
# Run all stale tests at once with --no-pub (dependencies already fetched).
# The full suite takes ~31s with --no-pub, well within the 60s wall limit.
APP_GATE_BUDGET_SEC="${APP_GATE_BUDGET_SEC:-45}"
run_app_all() {
    local begin=$SECONDS list
    # Pre-fetch dependencies once to avoid re-resolving
    run_app_prepare
    list="$(python3 scripts/app_test_gate.py stale)" || return 1
    if [[ -z "$list" ]]; then
        return 0
    fi
    # Run all stale tests at once with --no-pub (dependencies already fetched)
    # The full suite takes ~31s with --no-pub, well within the 60s wall limit.
    run_app_chunk $list || return $?
    python3 scripts/app_test_gate.py mark $list || return 1
    return 0
}

# Suite results are cached the way app tests are: a suite whose inputs did not
# change since it last passed is skipped, so a rerun costs nothing and does not
# queue behind the shared build lock (the pnpm shim does). Every suite is also
# capped by what is left of the gate's budget: out of time exits 75 (rerun)
# instead of the wrapper killing the whole gate at 60 s.
SUITE_CACHE="${SUITE_GATE_CACHE:-$HOME/.cache/dufs-cloud/suite-pass}"
GATE_BUDGET_SEC="${GATE_BUDGET_SEC:-45}"
GATE_BEGIN=$SECONDS

# suite_key <pathspec...>: hash of every tracked or untracked file under them.
suite_key() {
    local f
    local -a files=()
    mapfile -d '' files < <(git ls-files -co --exclude-standard -z -- "$@")
    for f in "${files[@]}"; do
        [[ -f $f ]] && sha256sum -- "$f"
    done | sha256sum | cut -c1-64
}

# suite_pass <name> <tool-version> <pathspec...> -- <command...>
suite_pass() {
    local name=$1 tools=$2 key marker left rc=0
    shift 2
    local -a spec=() cmd=()
    while (($# > 0)) && [[ $1 != -- ]]; do spec+=("$1"); shift; done
    shift
    cmd=("$@")
    key="$(suite_key "${spec[@]}")-$(printf '%s' "$tools" | sha256sum | cut -c1-16)"
    marker="$SUITE_CACHE/$name-$key"
    if [[ -f $marker ]]; then
        echo "$name: unchanged since its last pass" >&2
        return 0
    fi
    left=$((GATE_BUDGET_SEC - (SECONDS - GATE_BEGIN)))
    if ((left < 5)); then
        echo "$name: not run within ${GATE_BUDGET_SEC}s; rerun the gate to continue" >&2
        return 75
    fi
    timeout --kill-after=3 "$left" "${cmd[@]}" || rc=$?
    case $rc in
        0)
            mkdir -p "$SUITE_CACHE" && : >"$marker"
            return 0
            ;;
        124 | 137)
            echo "$name: not finished within ${GATE_BUDGET_SEC}s; rerun the gate to continue" >&2
            return 75
            ;;
        *) return "$rc" ;;  # 75 from a build-lock queue, or a real failure
    esac
}

run_all() {
    local rc=0
    local tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' RETURN
    GATE_BEGIN=$SECONDS
    if suite_pass web "$(node --version 2>/dev/null)" web -- \
        pnpm --dir web exec vitest run --reporter=dot; then echo 0 > "$tmp/web"; else echo $? > "$tmp/web"; fi &
    local web_pid=$!
    if run_app_all; then echo 0 > "$tmp/app"; else echo $? > "$tmp/app"; fi &
    local app_pid=$!
    if suite_pass py "$(python3 --version 2>&1)" firebase_backup pyproject.toml -- \
        python3 -m pytest -q --tb=short; then echo 0 > "$tmp/py"; else echo $? > "$tmp/py"; fi &
    local py_pid=$!
    if suite_pass bats "$(bats --version 2>/dev/null)" . ':!app' ':!firebase_backup' ':!web' -- \
        bash -c 'bats scripts/tests >/dev/null'; then echo 0 > "$tmp/bats"; else echo $? > "$tmp/bats"; fi &
    local bats_pid=$!
    wait "$web_pid"; wait "$app_pid"; wait "$py_pid"; wait "$bats_pid"
    for f in "$tmp"/*; do
        local code
        code=$(cat "$f")
        if [ "$code" -eq 75 ]; then
            [ "$rc" -eq 0 ] && rc=75
        elif [ "$code" -ne 0 ]; then
            rc=1
        fi
    done
    return "$rc"
}

if [[ "${1:-}" == "--all" ]]; then run_all; exit $?; fi
if [[ ${#CHANGED[@]} -eq 0 ]]; then echo "no changes vs HEAD: nothing to test"; exit 0; fi

web_files=() app_files=() py_files=()
full_web=0 full_app=0 full_py=0 bats=0
for f in "${CHANGED[@]}"; do
    case "$f" in
        web/package.json | web/pnpm-lock.yaml | web/vite.config.ts | web/tsconfig.json) full_web=1 ;;
        web/src/*.ts | web/src/*.tsx) web_files+=("$f") ;;
        app/pubspec.yaml | app/pubspec.lock) full_app=1 ;;
        app/test/*_test.dart) app_files+=("${f#app/}") ;;
        app/lib/*.dart)
            rel="${f#app/lib/}"
            if [[ -f "app/test/${rel%.dart}_test.dart" ]]; then
                app_files+=("test/${rel%.dart}_test.dart")
            else
                full_app=1
            fi
            ;;
        pyproject.toml | firebase_backup/tests/conftest.py) full_py=1 ;;
        firebase_backup/tests/test_*.py) py_files+=("$f") ;;
        firebase_backup/*.py)
            t="firebase_backup/tests/test_$(basename "${f#firebase_backup/_}")"
            if [[ -f "$t" ]]; then py_files+=("$t"); else full_py=1; fi
            ;;
        scripts/*.sh | scripts/tests/*.bats) bats=1 ;;
    esac
done

if ! printf '%s\n' "${CHANGED[@]}" | grep -qE '^(web/|app/|firebase_backup/|scripts/|pyproject\.toml)'; then
    echo "no code changes: nothing to test"; exit 0
fi

rc=0
mapped=0
if [[ $full_web -eq 1 ]]; then mapped=1; run_web || rc=1
elif [[ ${#web_files[@]} -gt 0 ]]; then mapped=1; run_web_related "${web_files[@]}" || rc=1; fi
if [[ $full_app -eq 1 ]]; then mapped=1; run_app || rc=1
elif [[ ${#app_files[@]} -gt 0 ]]; then mapped=1; run_app "${app_files[@]}" || rc=1; fi
if [[ $full_py -eq 1 ]]; then mapped=1; run_py_full || rc=1
elif [[ ${#py_files[@]} -gt 0 ]]; then mapped=1; run_py "${py_files[@]}" || rc=1; fi
if [[ $bats -eq 1 ]]; then mapped=1; run_bats || rc=1; fi

if [[ $mapped -eq 0 ]]; then
    echo "no mapped tests: running full suite"
    run_all; exit $?
fi
exit "$rc"
