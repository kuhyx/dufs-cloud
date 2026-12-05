#!/bin/bash
# build_apk.sh — local release APK for ONE device ABI, inside the 60 s budget.
#
# Usage: scripts/build_apk.sh emulator|pixel
#   emulator  android-x64   (the board's emulator)
#   pixel     android-arm64 (the Pixel 6a)
#
# Why: a plain `flutter build apk --release` compiles the Dart AOT snapshot
# and native libs once per ABI. The two-ABI build held a machine build slot
# for 68 s (perf.heavybuild). One ABI runs about 13-31 s on the board when
# uncontended (the Dart kernel compile is ~15 s of that). Release lintVital runs
# only in CI (app/android/app/build.gradle.kts) for the same reason. CI still builds
# the all-ABI APK on GitHub's runners (.github/workflows/ci.yml).
#
# Prints `[build_apk] <target>: <N> s (queued <Q> s)` and exits 3 when the
# build ran past BUILD_BUDGET_SEC (default 60), so a slow build is never
# silent. The budget is the build-slot hold: on the board, the flutter shim
# first queues on the machine-wide build lock (stderr "waiting for build
# lock ..."), and that wait is not the build's. `--verbose` makes flutter
# print at once when it starts, which marks the end of the wait. The full
# log is app/build/build_apk.log; the APK is
# app/build/app/outputs/flutter-apk/app-release.apk.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO
readonly BUDGET="${BUILD_BUDGET_SEC:-60}"
readonly LOG="$REPO/app/build/build_apk.log"
readonly LOCK="${BUILD_LOCK:-/tmp/flutter-build.lock}"
QUEUED=0

die() { printf '[build_apk] %s\n' "$2" >&2; exit "$1"; }

abi_for() {
	case "${1:-}" in
	emulator) echo android-x64 ;;
	pixel) echo android-arm64 ;;
	*) die 2 "usage: build_apk.sh emulator|pixel" ;;
	esac
}

# run_build <abi>: build into $LOG; adds to QUEUED the seconds spent waiting
# for the build lock (the gap between its "waiting" line and the next line).
run_build() {
	local line now wait_from=0 rc=1
	while IFS= read -r line; do
		printf -v now '%(%s)T' -1
		if [[ $line == *"waiting for build lock"* ]]; then
			((wait_from)) || wait_from=$now
			printf '%s\n' "$line" >&2
		elif ((wait_from)); then
			QUEUED=$((QUEUED + now - wait_from))
			wait_from=0
		fi
		if [[ $line == __build_apk_rc=* ]]; then rc="${line#*=}"; continue; fi
		printf '%s\n' "$line" >>"$LOG"
	done < <(
		cd "$REPO/app" && flutter --verbose build apk --release --target-platform "$1" 2>&1
		echo "__build_apk_rc=$?"
	)
	return "$rc"
}

main() {
	local target="${1:-}" abi start secs t0
	abi="$(abi_for "$target")"
	mkdir -p "$(dirname "$LOG")"
	: >"$LOG"
	start="$(date +%s)"
	# Overlapping build_apk.sh runs take turns on $LOCK; the wait is queue time.
	t0="$(date +%s)"
	exec 9>"$LOCK"
	flock 9
	QUEUED=$((QUEUED + $(date +%s) - t0))
	if ! run_build "$abi"; then
		tail -n 40 "$LOG" >&2
		die 1 "flutter build failed ($target, $abi); full log: $LOG"
	fi
	secs=$(($(date +%s) - start - QUEUED))
	printf '[build_apk] %s: %d s (queued %d s)\n' "$target" "$secs" "$QUEUED"
	((secs <= BUDGET)) || die 3 "$target build took $secs s, over the $BUDGET s budget"
}

main "$@"; exit $?
