#!/usr/bin/env bats
# Tests for `deploy.sh prebuild` (the build without the install, started by
# the post-commit hook) and the deploy that installs what it built.
# phone_deploy, adb and phone_vd are stubbed (deploy_helpers.bash).

load deploy_helpers

stages() { sed -nE 's/.* --stage ([a-z]+).*/\1/p' "${HOME}/phone_deploy.log" | tr '\n' ' '; }

prebuild() {
	run bash "${REPO}/scripts/deploy.sh" prebuild
	[ "$status" -eq 0 ]
}

@test "prebuild: builds every stage but install, and opens no display" {
	git_app
	prebuild
	[ "$(stages)" = "prep dart kotlin assemble " ]
	[ ! -e "${HOME}/phone_vd.log" ]
	[ -s "${XDG_STATE_HOME}/dufs-cloud/phone-built" ]
}

@test "prebuild: a deploy after it only installs" {
	git_app
	prebuild
	rm -f "${HOME}/phone_deploy.log"
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[ "$(stages)" = "install " ]
	[[ $output == *"built at commit"* ]]
}

@test "prebuild: a second one for the same sources builds nothing" {
	git_app
	prebuild
	rm -f "${HOME}/phone_deploy.log"
	prebuild
	[ ! -e "${HOME}/phone_deploy.log" ]
}

@test "prebuild: nothing to build when the phone already runs these sources" {
	git_app
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	rm -f "${HOME}/phone_deploy.log"
	prebuild
	[ ! -e "${HOME}/phone_deploy.log" ]
}

@test "prebuild: sources changed since, so the deploy builds again" {
	git_app
	prebuild
	printf '// x\n' >>"${REPO}/app/lib/main.dart"
	rm -f "${HOME}/phone_deploy.log"
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[ "$(stages)" = "prep dart kotlin assemble install " ]
}

@test "prebuild: an install adb refuses rebuilds once and installs that" {
	git_app
	prebuild
	rm -f "${HOME}/phone_deploy.log"
	# The stub fails every install, so the rebuilt one fails too.
	STUB_FAIL_STAGE=install:35 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
	[ "$(stages)" = "install prep dart kotlin assemble install " ]
}

@test "prebuild: a leased phone fails the install without a rebuild" {
	git_app
	prebuild
	rm -f "${HOME}/phone_deploy.log"
	STUB_FAIL_STAGE=install:40 run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -ne 0 ]
	[ "$(stages)" = "install " ]
}

@test "prebuild: a failed build records nothing" {
	git_app
	STUB_FAIL_STAGE=kotlin:34 run bash "${REPO}/scripts/deploy.sh" prebuild
	[ "$status" -ne 0 ]
	[ ! -e "${XDG_STATE_HOME}/dufs-cloud/phone-built" ]
}

@test "prebuild: always its own lease owner, never the caller's" {
	git_app
	PHONE_LEASE_OWNER="claude:1" run bash "${REPO}/scripts/deploy.sh" prebuild
	[ "$status" -eq 0 ]
	[ "$(grep -vc '^dufs-prebuild:' "${HOME}/owners.log")" -eq 0 ]
}

# A gradle daemon forked by a stage outlives deploy.sh: holding the lock fd,
# it would block every later deploy.
@test "prebuild: no phone_deploy call inherits the build lock" {
	git_app
	prebuild
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
	[ ! -e "${HOME}/lock_leaks.log" ]
}

@test "prebuild: a deploy waits while a prebuild holds the build lock" {
	git_app
	lock="${XDG_STATE_HOME}/dufs-cloud/phone-build.lock"
	mkdir -p "${lock%/*}"
	flock "$lock" sleep 3 3>&- &
	sleep 0.5
	run timeout 1 bash "${REPO}/scripts/deploy.sh" phone
	wait
	[ "$status" -eq 124 ]
	[ ! -e "${HOME}/phone_deploy.log" ]
}

# The hook: deploy.sh swapped for a stub that records its arguments.
hook_stub() {
	printf '#!/bin/bash\necho "$*" >"${HOME}/bg.log"\n' >"${REPO}/scripts/deploy.sh"
}

# wait_for <file>: up to 5 s for the detached stub to write it.
wait_for() {
	local _
	for _ in $(seq 1 50); do [[ -e $1 ]] && return 0; sleep 0.1; done
	return 1
}

@test "hook: starts deploy.sh prebuild detached and logs where" {
	git_app
	hook_stub
	run bash "${REPO}/scripts/prebuild_phone_bg.sh"
	[ "$status" -eq 0 ]
	[[ $output == *"prebuild.log"* ]]
	wait_for "${HOME}/bg.log"
	[ "$(cat "${HOME}/bg.log")" = prebuild ]
}

@test "hook: does nothing in CI or with DUFS_NO_PREBUILD=1" {
	git_app
	hook_stub
	CI=true run bash "${REPO}/scripts/prebuild_phone_bg.sh"
	[ "$status" -eq 0 ]
	DUFS_NO_PREBUILD=1 run bash "${REPO}/scripts/prebuild_phone_bg.sh"
	[ "$status" -eq 0 ]
	sleep 0.5
	[ ! -e "${HOME}/bg.log" ]
}

@test "hook: mid-rebase only post-rewrite starts the build" {
	git_app
	hook_stub
	mkdir -p "${REPO}/.git/rebase-merge"
	run bash "${REPO}/scripts/prebuild_phone_bg.sh"
	[ "$status" -eq 0 ]
	sleep 0.5
	[ ! -e "${HOME}/bg.log" ]
	PRE_COMMIT_REWRITE_COMMAND=rebase run bash "${REPO}/scripts/prebuild_phone_bg.sh"
	[ "$status" -eq 0 ]
	wait_for "${HOME}/bg.log"
}
