#!/usr/bin/env bats
# Tests for scripts/deploy.sh phone: phone_deploy, adb and phone_vd are
# stubbed on PATH (deploy_helpers.bash), so no phone or flutter is needed.

load deploy_helpers

@test "phone: release build via phone_deploy, never an uninstall" {
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	grep -q "${REPO}/app --release" "${HOME}/phone_deploy.log"
}

# perf.heavybuild: a one-shot `phone_deploy --release` is one fat multi-ABI
# `flutter build apk` holding a build slot for minutes. Every call must be a
# single --stage (each takes the build lock alone and builds the Pixel's ABI).
@test "phone: phone_deploy runs staged, one build-lock hold per stage" {
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	stages="$(sed -nE 's/.* --stage ([a-z]+).*/\1/p' "${HOME}/phone_deploy.log" | tr '\n' ' ')"
	[ "$stages" = "prep dart kotlin assemble install " ]
	[ "$(grep -vc -- '--stage ' "${HOME}/phone_deploy.log")" -eq 0 ]
}

@test "phone: the previous release APK is removed before the staged build" {
	apk="${REPO}/app/build/app/outputs/flutter-apk/app-release.apk"
	mkdir -p "$(dirname "$apk")"
	printf 'stale\n' >"$apk"
	# assemble fails, so no new APK replaces it: the old one must be gone.
	STUB_FAIL_STAGE=assemble:34 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
	[ ! -e "$apk" ]
}

@test "phone: a failed stage stops the deploy there" {
	STUB_PHONE_RC=34 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
	[ "$(wc -l <"${HOME}/phone_deploy.log")" -eq 1 ]
	[[ "$output" == *"--stage prep exited 34"* ]]
}

@test "phone: an unreachable phone fails the deploy" {
	STUB_PHONE_RC=30 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
}

@test "phone: an install older than the run fails the deploy" {
	STUB_UPDATED="2026-11-02 21:15:30" run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
}

@test "phone: the app not running after launch fails the deploy" {
	STUB_NOT_RUNNING=1 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
}

# A deploy left the app on its virtual display, holding the package lease for
# minutes, and every stage leased under a different owner: the next deploy
# waited 120 s and failed with exit 40 (2026-11-27).
@test "phone: every stage leases as one owner, and the display is closed after" {
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[ "$(sort -u "${HOME}/owners.log" | wc -l)" -eq 1 ]
	[ "$(head -1 "${HOME}/owners.log")" != unset ]
	[ "$(cat "${HOME}/phone_vd.log")" = "stop $(head -1 "${HOME}/owners.log")" ]
}

@test "phone: a failed stage still closes the display" {
	STUB_PHONE_RC=34 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
	grep -q '^stop ' "${HOME}/phone_vd.log"
}

@test "phone: a display that will not close fails the deploy loudly" {
	STUB_VD_RC=1 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
	[[ $output == *"lease"* ]]
}

# Skip an unchanged app (git_app: deploy_helpers.bash). The stubbed phone
# keeps reporting the install time the first deploy recorded, as the real one
# does until something reinstalls.

# deploy_twice <cmd...>: deploy, run <cmd> between, deploy again.
deploy_twice() {
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	rm -f "${HOME}/phone_deploy.log"
	"$@"
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
}

@test "phone: an unchanged app is not rebuilt" {
	git_app
	deploy_twice true
	[ ! -e "${HOME}/phone_deploy.log" ]
	[[ $output == *"build skipped"* ]]
}

@test "phone: a changed app file is rebuilt" {
	git_app
	deploy_twice sh -c "printf '// x\n' >>'${REPO}/app/lib/main.dart'"
	[ -s "${HOME}/phone_deploy.log" ]
}

@test "phone: a new app file is rebuilt" {
	git_app
	deploy_twice sh -c "printf 'x\n' >'${REPO}/app/lib/new.dart'"
	[ -s "${HOME}/phone_deploy.log" ]
}

@test "phone: a test-only change is not rebuilt" {
	git_app
	deploy_twice sh -c "printf '// x\n' >>'${REPO}/app/test/a_test.dart'"
	[ ! -e "${HOME}/phone_deploy.log" ]
}

@test "phone: anything installed since the last deploy is replaced" {
	git_app
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	rm -f "${HOME}/phone_deploy.log"
	STUB_UPDATED="2026-11-11 15:30:00" run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[ -s "${HOME}/phone_deploy.log" ]
}

@test "phone: PHONE_FORCE=1 rebuilds an unchanged app" {
	git_app
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	rm -f "${HOME}/phone_deploy.log"
	PHONE_FORCE=1 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[ -s "${HOME}/phone_deploy.log" ]
}

@test "phone: a failed deploy records nothing, so the rerun builds" {
	git_app
	STUB_PHONE_RC=34 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
	rm -f "${HOME}/phone_deploy.log"
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[ -s "${HOME}/phone_deploy.log" ]
}

@test "phone: a long stage prints a heartbeat line while it runs" {
	DUFS_HEARTBEAT_S=1 STUB_STAGE_SLEEP=3 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[[ $output == *"stage prep still running ("*" s)"* ]]
}
