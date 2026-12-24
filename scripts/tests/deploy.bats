#!/usr/bin/env bats
# Tests for scripts/deploy.sh. pnpm, systemctl, curl, adb and phone_deploy are
# stubbed on PATH so this runs without dufs, node or a phone; the real
# path is the `- deploy:` line in CLAUDE.md, run by hand and by Ship.

load deploy_helpers

# The node pin deploy.sh reads. Here and not in the shared helper: only these
# tests build the web half.
eval "shared_$(declare -f setup)"
setup() {
	shared_setup
	printf '26.13.0\n' >"${REPO}/.nvmrc"
}

@test "web: builds, copies into the cloud root and passes its check" {
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	grep -q 'assets/app.js' "${CLOUD}/index.html"
	[ -f "${CLOUD}/assets/app.js" ]
}

@test "web: a second run is a no-op that still passes" {
	bash "${REPO}/scripts/deploy.sh" web
	first="$(sha256sum "${CLOUD}/index.html" "${CLOUD}/assets/app.js")"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	[ "$(sha256sum "${CLOUD}/index.html" "${CLOUD}/assets/app.js")" = "${first}" ]
}

@test "web: a failed build leaves the live UI alone and fails" {
	STUB_BUILD_FAIL=1 run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
	grep -q old-ui "${CLOUD}/index.html"
}

@test "web: builds with the pinned node, not the first one on PATH" {
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
}

@test "web: a system node older than the pin fails before the build" {
	printf '#!/bin/bash\necho v24.18.0\n' >"${TMP}/sysbin/node"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
	[[ $output == *"node v24.18.0"*"26"* ]]
	grep -q old-ui "${CLOUD}/index.html"
}

@test "web: a system node older than the pin uses an nvm node of that major" {
	printf '#!/bin/bash\necho v24.18.0\n' >"${TMP}/sysbin/node"
	mkdir -p "${TMP}/.nvm/versions/node/v26.13.0/bin"
	printf '#!/bin/bash\necho v26.13.0\n' >"${TMP}/.nvm/versions/node/v26.13.0/bin/node"
	chmod +x "${TMP}/.nvm/versions/node/v26.13.0/bin/node"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	[[ $output == *"build (node v26.13.0)"* ]]
}

@test "web: dufs.service down fails the deploy" {
	STUB_DUFS_DOWN=1 run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
}

@test "web: dufs answering 502 fails the deploy" {
	STUB_HTTP=502 run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
}

@test "web: without the share service the viewer is skipped" {
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	[[ $output == *"viewer skipped"* ]]
	[ ! -e "${HOME}/.local/share/dufs-share" ]
}

@test "web: with the share service the viewer is copied and the service restarted" {
	mkdir -p "${HOME}/.config/systemd/user"
	touch "${HOME}/.config/systemd/user/dufs-share.service"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	grep -q '_s/assets/v.js' "${HOME}/.local/share/dufs-share/web/index.html"
	[ -f "${HOME}/.local/share/dufs-share/web/assets/v.js" ]
	grep -q -- '--user restart dufs-share.service' "${HOME}/systemctl.log"
	[[ $output == *"OK share viewer"* ]]
}

@test "web: a share service that does not answer fails the deploy" {
	mkdir -p "${HOME}/.config/systemd/user"
	touch "${HOME}/.config/systemd/user/dufs-share.service"
	printf '#!/bin/bash\n' >"${TMP}/bin/sleep"
	chmod +x "${TMP}/bin/sleep"
	STUB_SHARE_HTTP=000 run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
	[[ $output == *"want 404"* ]]
}

@test "all: runs web and phone" {
	run bash "${REPO}/scripts/deploy.sh"
	[ "$status" -eq 0 ]
	[ -f "${CLOUD}/assets/app.js" ]
	[ -f "${HOME}/phone_deploy.log" ]
}

@test "an unknown target is a usage error" {
	run bash "${REPO}/scripts/deploy.sh" bogus
	[ "$status" -eq 2 ]
}

@test "all: a failed web check fails the deploy" {
	STUB_DUFS_DOWN=1 run bash "${REPO}/scripts/deploy.sh"
	[ "$status" -ne 0 ]
	[[ $output == *"web half failed"* ]]
}

@test "all: a failed phone half fails the deploy and the web half still lands" {
	STUB_FAIL_STAGE=prep:7 run bash "${REPO}/scripts/deploy.sh"
	[ "$status" -ne 0 ]
	[[ $output == *"phone half failed"* ]]
	[ -f "${CLOUD}/assets/app.js" ]
}

@test "all: prints each step with its seconds and a total" {
	run bash "${REPO}/scripts/deploy.sh"
	[ "$status" -eq 0 ]
	[[ $output == *"web: build: "*" s"* ]]
	[[ $output == *"phone: stage install done in "*" s"* ]]
	[[ $output == *"[deploy] done in "*" s"* ]]
}

@test "a failing build names the step and the command" {
	STUB_BUILD_FAIL=1 run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
	[[ $output == *"FAIL: web: build exited 1 after "*"pnpm"* ]]
}

web_repo() {
	git -C "${REPO}" init -q
	git -C "${REPO}" config user.email t@t
	git -C "${REPO}" config user.name t
	printf 'dist\ndist-share\n' >"${REPO}/web/.gitignore"
	printf 'page\n' >"${REPO}/web/page.txt"
	git -C "${REPO}" add web
	git -C "${REPO}" commit -qm web
}

@test "web: unchanged sources skip the build but still publish and check" {
	web_repo
	bash "${REPO}/scripts/deploy.sh" web
	rm -f "${CLOUD}/index.html"
	: >"${HOME}/pnpm.log"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	[[ $output == *"build skipped"* ]]
	[ ! -s "${HOME}/pnpm.log" ]
	grep -q 'assets/app.js' "${CLOUD}/index.html"
}

@test "web: a changed source builds again" {
	web_repo
	bash "${REPO}/scripts/deploy.sh" web
	printf 'more\n' >>"${REPO}/web/page.txt"
	: >"${HOME}/pnpm.log"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	grep -q 'run build' "${HOME}/pnpm.log"
}

@test "web: a failed build is not recorded, so the next run builds again" {
	web_repo
	STUB_BUILD_FAIL=1 run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
	: >"${HOME}/pnpm.log"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
	grep -q 'run build' "${HOME}/pnpm.log"
}

@test "a failing bare command names its line and command" {
	printf 'not a dir\n' >"${CLOUD}/assets"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
	[[ $output == *"FAIL: exit 1 at deploy.sh line "*"mkdir -p"* ]]
}
