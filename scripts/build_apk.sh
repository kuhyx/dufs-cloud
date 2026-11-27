#!/bin/bash
# build_apk.sh — local release APK for ONE device ABI, inside the 60 s budget.
#
# Usage: scripts/build_apk.sh emulator|pixel
#   emulator  android-x64   (the board's emulator)
#   pixel     android-arm64 (the Pixel 6a)
#
# Why: a plain `flutter build apk --release` compiles the Dart AOT snapshot
# and native libs once per ABI. The two-ABI build held a machine build slot
# for 68 s (perf.heavybuild); one ABI measured 52 s. Release lintVital runs
# only in CI (app/android/app/build.gradle.kts) for the same reason. CI still builds
# the all-ABI APK on GitHub's runners (.github/workflows/ci.yml).
#
# Prints `[build_apk] <target>: <N> s` and exits 3 when the build ran past
# BUILD_BUDGET_SEC (default 60), so a slow build is never silent. The APK is
# app/build/app/outputs/flutter-apk/app-release.apk.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO
readonly BUDGET="${BUILD_BUDGET_SEC:-60}"

die() { printf '[build_apk] %s\n' "$2" >&2; exit "$1"; }

abi_for() {
	case "${1:-}" in
	emulator) echo android-x64 ;;
	pixel) echo android-arm64 ;;
	*) die 2 "usage: build_apk.sh emulator|pixel" ;;
	esac
}

main() {
	local target="${1:-}" abi start secs
	abi="$(abi_for "$target")"
	start="$(date +%s)"
	(cd "$REPO/app" && flutter build apk --release --target-platform "$abi") ||
		die 1 "flutter build failed ($target, $abi)"
	secs=$(($(date +%s) - start))
	printf '[build_apk] %s: %d s\n' "$target" "$secs"
	((secs <= BUDGET)) || die 3 "$target build took $secs s, over the $BUDGET s budget"
}

main "$@"; exit $?
