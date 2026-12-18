#!/bin/bash

# ============================================================================
# Run only the tests related to files changed vs HEAD (staged, unstaged and
# untracked). Quiet: failures plus a one-line summary. Four suites live here:
# web/ (vitest), app/ (flutter), firebase_backup/ + share_links/ (pytest), scripts/ (bats).
# A change that maps to no suite falls back to every suite. `--all` runs all.
# `--step web|py|bats K/N|app K/N` runs one piece of `--all`: the no-limit
# runner's gate steps, listed by scripts/gate_steps.sh.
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

# Pre-fetch app dependencies to avoid re-resolving in each test run. `flutter pub
# get` takes a build slot and, cold or behind the queue, held one for 68 s. So it
# is skipped when the resolution on disk is already current (package_config.json
# newer than pubspec.yaml and pubspec.lock), tried --offline first (the pub cache
# usually has every pinned package), and only then goes to the network.
run_app_prepare() {
    local cfg=app/.dart_tool/package_config.json
    if [[ -f "$cfg" && -f app/pubspec.lock && "$cfg" -nt app/pubspec.yaml && "$cfg" -nt app/pubspec.lock ]]; then
        return 0
    fi
    (cd app && { flutter pub get --offline || flutter pub get; } >/dev/null)
}

# The whole app suite is ~130 CPU-s, more than one build slot may hold (60 s).
# So every full-suite run (--all, or a pubspec/uncovered-lib change) goes through
# scripts/app_test_gate.py: only tests whose inputs changed since they last passed
# run, in chunks of APP_GATE_CHUNK files. Each chunk is its own `flutter test`
# call (its own build slot) capped by what is left of APP_GATE_BUDGET_SEC, and its
# passes are recorded at once. Out of budget exits 75 (rerun): the rerun resumes
# with the tests still stale, so a cold cache converges in a few runs and a warm
# one costs nothing. Concurrency 3 keeps flutter_tester inside the 2 GiB cap.
APP_GATE_BUDGET_SEC="${APP_GATE_BUDGET_SEC:-35}"
APP_GATE_CHUNK="${APP_GATE_CHUNK:-4}"
run_app_all() {
    local begin=$SECONDS list left rc
    local -a stale=() chunk=()
    run_app_prepare
    list="$(python3 scripts/app_test_gate.py stale "$@")" || return 1
    [[ -n "$list" ]] || return 0
    mapfile -t stale <<<"$list"
    while ((${#stale[@]} > 0)); do
        left=$((APP_GATE_BUDGET_SEC - (SECONDS - begin)))
        if ((left < 8)); then
            echo "app: ${#stale[@]} tests still to run; rerun the gate to continue" >&2
            return 75
        fi
        chunk=("${stale[@]:0:APP_GATE_CHUNK}")
        stale=("${stale[@]:APP_GATE_CHUNK}")
        rc=0
        timeout --kill-after=3 "$left" bash -c \
            'cd app && flutter test --reporter=failures-only --no-pub --concurrency=3 "$@"' _ "${chunk[@]}" || rc=$?
        case $rc in
            0) python3 scripts/app_test_gate.py mark "${chunk[@]}" || return 1 ;;
            124 | 137)
                echo "app: chunk not finished within ${left}s; rerun the gate to continue" >&2
                return 75
                ;;
            *) return "$rc" ;;
        esac
    done
    return 0
}

# Suite results are cached the way app tests are: a suite whose inputs did not
# change since it last passed is skipped, so a rerun costs nothing and does not
# queue behind the shared build lock (the pnpm shim does). Every suite is also
# capped by what is left of the gate's budget: out of time exits 75 (rerun)
# instead of the wrapper killing the whole gate at 60 s.
SUITE_CACHE="${SUITE_GATE_CACHE:-$HOME/.cache/dufs-cloud/suite-pass}"
GATE_BUDGET_SEC="${GATE_BUDGET_SEC:-35}"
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

suite_web() {
    suite_pass web "$(node --version 2>/dev/null)" web -- pnpm --dir web exec vitest run --reporter=dot
}
suite_py() {
    suite_pass py "$(python3 --version 2>&1)" firebase_backup share_links pyproject.toml -- \
        python3 -m pytest -q --tb=short
}
# suite_bats [K/N]: every bats file, or slice K of N of them (sorted, in
# consecutive runs of ceil(files/N)); each slice keeps its own pass marker.
suite_bats() {
    local name=bats k n size
    local -a files=(scripts/tests/*.bats)
    if (($# > 0)); then
        k=${1%/*} n=${1#*/}
        size=$(((${#files[@]} + n - 1) / n))
        files=("${files[@]:(k - 1) * size:size}")
        name="bats-$k-$n"
    fi
    suite_pass "$name" "$(bats --version 2>/dev/null)" . ':!app' ':!firebase_backup' ':!share_links' ':!web' -- \
        bash -c 'bats "$@" >/dev/null' _ "${files[@]}"
}

# --step: one suite, or one slice of one, as its own call. The no-limit runner
# cuts each step at 60 s, so a step gets STEP_BUDGET_SEC rather than the
# 35 s that all four suites share under --all.
STEP_BUDGET_SEC="${STEP_BUDGET_SEC:-50}"
run_step() {
    local suite=${1:-} part=${2:-} sliced=0
    if [[ $part =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] && ((BASH_REMATCH[1] <= BASH_REMATCH[2])); then
        sliced=1
    fi
    GATE_BUDGET_SEC=$STEP_BUDGET_SEC APP_GATE_BUDGET_SEC=$STEP_BUDGET_SEC GATE_BEGIN=$SECONDS
    case "$suite:$#:$sliced" in
        web:1:0) suite_web ;;
        py:1:0) suite_py ;;
        bats:2:1) suite_bats "$part" ;;
        app:2:1) run_app_all "$part" ;;
        *)
            echo "usage: $0 --step web|py|bats K/N|app K/N" >&2
            return 2
            ;;
    esac
}

run_all() {
    local rc=0
    local tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' RETURN
    GATE_BEGIN=$SECONDS
    if suite_web; then echo 0 > "$tmp/web"; else echo $? > "$tmp/web"; fi &
    local web_pid=$!
    if run_app_all; then echo 0 > "$tmp/app"; else echo $? > "$tmp/app"; fi &
    local app_pid=$!
    if suite_py; then echo 0 > "$tmp/py"; else echo $? > "$tmp/py"; fi &
    local py_pid=$!
    if suite_bats; then echo 0 > "$tmp/bats"; else echo $? > "$tmp/bats"; fi &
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
if [[ "${1:-}" == "--step" ]]; then
    shift
    run_step "$@"
    exit $?
fi
if [[ ${#CHANGED[@]} -eq 0 ]]; then echo "no changes vs HEAD: nothing to test"; exit 0; fi

web_files=() app_files=() py_files=()
full_web=0 full_app=0 full_py=0 bats=0
for f in "${CHANGED[@]}"; do
    case "$f" in
        web/package.json | web/pnpm-lock.yaml | web/vite.config.ts | web/tsconfig.json | web/astro.share.config.mjs) full_web=1 ;;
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
        # share_links tests cover the package as a whole, not file by file.
        share_links/*.py) full_py=1 ;;
        firebase_backup/tests/test_*.py) py_files+=("$f") ;;
        firebase_backup/*.py)
            t="firebase_backup/tests/test_$(basename "${f#firebase_backup/_}")"
            if [[ -f "$t" ]]; then py_files+=("$t"); else full_py=1; fi
            ;;
        scripts/*.sh | scripts/tests/*.bats | scripts/tests/*.bash) bats=1 ;;
    esac
done

if ! printf '%s\n' "${CHANGED[@]}" | grep -E '^(web/|app/|firebase_backup/|share_links/|scripts/|pyproject\.toml)' >/dev/null; then
    echo "no code changes: nothing to test"; exit 0
fi

rc=0
mapped=0
if [[ $full_web -eq 1 ]]; then mapped=1; run_web || rc=1
elif [[ ${#web_files[@]} -gt 0 ]]; then mapped=1; run_web_related "${web_files[@]}" || rc=1; fi
if [[ $full_app -eq 1 ]]; then mapped=1; run_app_all || rc=$?
elif [[ ${#app_files[@]} -gt 0 ]]; then mapped=1; run_app "${app_files[@]}" || rc=1; fi
if [[ $full_py -eq 1 ]]; then mapped=1; run_py_full || rc=1
elif [[ ${#py_files[@]} -gt 0 ]]; then mapped=1; run_py "${py_files[@]}" || rc=1; fi
if [[ $bats -eq 1 ]]; then mapped=1; run_bats || rc=1; fi

if [[ $mapped -eq 0 ]]; then
    echo "no mapped tests: running full suite"
    run_all; exit $?
fi
exit "$rc"
