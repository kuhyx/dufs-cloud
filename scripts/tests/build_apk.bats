#!/usr/bin/env bats
# Tests for scripts/build_apk.sh, plus the gate for its bug class: a local
# release build for every ABI held a build slot for 68 s (perf.heavybuild).
# flutter is stubbed on PATH, so this runs in CI without an Android SDK.

REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
SRC="${REPO_ROOT}/scripts/build_apk.sh"

setup() {
	TMP="$(mktemp -d)"
	mkdir -p "${TMP}/repo/scripts" "${TMP}/repo/app" "${TMP}/bin"
	cp "${SRC}" "${TMP}/repo/scripts/build_apk.sh"
	# The stub records its argv and cwd, and sleeps STUB_SLEEP seconds.
	cat >"${TMP}/bin/flutter" <<'EOF'
#!/bin/bash
# STUB_QUEUE: seconds "waiting" for the board's build lock, as the shim
# reports it on stderr before the real flutter starts.
if [[ -n ${STUB_QUEUE:-} ]]; then
	echo "waiting for build lock held by other-card (flutter test); 1 ahead" >&2
	sleep "${STUB_QUEUE}"
fi
printf '%s\n' "$PWD" "$*" >"${STUB_LOG}"
echo "[  +12 ms] executing: flutter build"
sleep "${STUB_SLEEP:-0}"
exit "${STUB_RC:-0}"
EOF
	chmod +x "${TMP}/bin/flutter"
	export PATH="${TMP}/bin:${PATH}" STUB_LOG="${TMP}/flutter.args"
}

teardown() { rm -rf "${TMP}"; }

run_build() { run bash "${TMP}/repo/scripts/build_apk.sh" "$@"; }

@test "emulator builds the x64 ABI only, in app/" {
	run_build emulator
	[ "$status" -eq 0 ]
	[ "$(sed -n 1p "${STUB_LOG}")" = "${TMP}/repo/app" ]
	[ "$(sed -n 2p "${STUB_LOG}")" = "--verbose build apk --release --target-platform android-x64" ]
	[[ "$output" == *"[build_apk] emulator: "*" s"* ]]
}

@test "pixel builds the arm64 ABI only" {
	run_build pixel
	[ "$status" -eq 0 ]
	[ "$(sed -n 2p "${STUB_LOG}")" = "--verbose build apk --release --target-platform android-arm64" ]
}

@test "an unknown or missing target is a usage error and builds nothing" {
	run_build all
	[ "$status" -eq 2 ]
	[ ! -e "${STUB_LOG}" ]
	run_build
	[ "$status" -eq 2 ]
}

@test "a failed flutter build fails loudly" {
	STUB_RC=1 run_build pixel
	[ "$status" -eq 1 ]
	[[ "$output" == *"flutter build failed"* ]]
}

@test "a build over the budget fails with the measured seconds" {
	BUILD_BUDGET_SEC=0 STUB_SLEEP=1 run_build emulator
	[ "$status" -eq 3 ]
	[[ "$output" == *"over the 0 s budget"* ]]
}

# The 60 s budget is the build-slot hold; time queued behind other builds on
# the machine-wide lock is not the build's (C15 failed: 81 s, 3 ahead).
@test "time waiting for the build lock does not count against the budget" {
	BUILD_BUDGET_SEC=1 STUB_QUEUE=3 run_build emulator
	[ "$status" -eq 0 ]
	[[ "$output" == *"[build_apk] emulator: "?" s (queued "[34]" s)"* ]]
}

# Two build_apk.sh runs must not overlap: the second waits on the repo lock,
# and that wait is queue time, not the build's.
@test "a build waits for the repo build lock; that wait is not counted" {
	flock "${TMP}/lock" -c 'sleep 3' >/dev/null 2>&1 &
	sleep 0.5
	BUILD_LOCK="${TMP}/lock" BUILD_BUDGET_SEC=1 run_build emulator
	wait
	[ "$status" -eq 0 ]
	[[ "$output" == *"[build_apk] emulator: "?" s (queued "[23]" s)"* ]]
}

@test "a slow build after a queue still fails the budget" {
	BUILD_BUDGET_SEC=1 STUB_QUEUE=2 STUB_SLEEP=3 run_build emulator
	[ "$status" -eq 3 ]
}

@test "the full build log is kept and its tail shown on failure" {
	STUB_RC=1 run_build pixel
	[ "$status" -eq 1 ]
	[[ "$output" == *"executing: flutter build"* ]]
	grep -q "executing: flutter build" "${TMP}/repo/app/build/build_apk.log"
}

# Bug-class gate: local commands and docs must not run a multi-ABI
# `flutter build apk`; they go through build_apk.sh. CI (.github/) builds the
# fat APK on GitHub's runners, outside the local build slots.
@test "no local script or doc runs flutter build apk directly" {
	run grep -rnE 'flutter build apk' "${REPO_ROOT}/scripts" "${REPO_ROOT}"/*.md \
		"${REPO_ROOT}/app"/*.md --include='*.sh' --include='*.md'
	hits="$(printf '%s\n' "$output" | grep -v '/scripts/build_apk.sh:' | grep -v '/plan.md:' | grep -v '/live_check.md:' || true)"
	[ -z "$hits" ] || { printf 'direct build: %s\n' "$hits"; false; }
}
