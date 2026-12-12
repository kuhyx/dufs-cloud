#!/usr/bin/env bats
# Tests for scripts/deploy.sh. pnpm, systemctl, curl, adb and phone_deploy are
# stubbed on PATH so this runs in CI without dufs, node or a phone; the real
# path is the `- deploy:` line in CLAUDE.md, run by hand and by Ship.

SRC="${BATS_TEST_DIRNAME}/../deploy.sh"

setup() {
	TMP="$(mktemp -d)"
	export HOME="${TMP}"
	# CI runners export their own NVM_DIR, which would hide the stubbed nvm below.
	export NVM_DIR="${TMP}/.nvm"
	REPO="${TMP}/repo"
	CLOUD="${TMP}/cloud"
	mkdir -p "${REPO}/scripts" "${REPO}/web" "${REPO}/app" "${CLOUD}" \
		"${TMP}/.config/dufs" "${TMP}/bin"
	cp "${SRC}" "${REPO}/scripts/deploy.sh"
	mkdir -p "${REPO}/.github/workflows" "${TMP}/sysbin"
	printf '          node-version: "26.13.0"\n' >"${REPO}/.github/workflows/ci.yml"
	printf 'serve-path: %s\nport: 5000\n' "${CLOUD}" >"${TMP}/.config/dufs/dufs.yaml"
	printf 'old-ui\n' >"${CLOUD}/index.html"

	# Ship's PATH puts an old nvm node first; the system one matches CI's pin.
	printf '#!/bin/bash\necho v22.18.0\n' >"${TMP}/bin/node"
	printf '#!/bin/bash\necho %s\n' "${STUB_SYS_NODE:-v26.13.0}" >"${TMP}/sysbin/node"
	chmod +x "${TMP}/sysbin/node"
	export NODE_BIN_DIR="${TMP}/sysbin"
	# pnpm "build" writes a dist with one asset, or fails on STUB_BUILD_FAIL or
	# when the node it finds is older than Astro's floor (as the real one does).
	cat >"${TMP}/bin/pnpm" <<'EOF'
#!/bin/bash
if [[ " $* " == *" build:share "* ]]; then
	mkdir -p "$2/dist-share/assets"
	printf '<script src="/_s/assets/v.js"></script>\n' >"$2/dist-share/index.html"
	printf 'v\n' >"$2/dist-share/assets/v.js"
	exit 0
fi
[[ " $* " == *" build "* ]] || exit 0
[[ -z ${STUB_BUILD_FAIL:-} ]] || exit 1
[[ $(node -v) == v26.* ]] || { echo "Node.js $(node -v) is not supported by Astro!"; exit 1; }
dist="$2/dist"
mkdir -p "$dist/assets"
printf '<script src="/assets/app.js"></script>\n' >"$dist/index.html"
printf 'js\n' >"$dist/assets/app.js"
EOF
	cat >"${TMP}/bin/systemctl" <<'EOF'
#!/bin/bash
echo "$*" >>"${HOME}/systemctl.log"
[[ -z ${STUB_DUFS_DOWN:-} ]]
EOF
	cat >"${TMP}/bin/curl" <<'EOF'
#!/bin/bash
# The share service (port 5001) answers its probe on its own.
if [[ $* == *:5001/* ]]; then printf '%s' "${STUB_SHARE_HTTP:-404}"; else printf '%s' "${STUB_HTTP:-401}"; fi
EOF
	# adb: `date` gives the deploy start, dumpsys the install time, pidof the pid.
	cat >"${TMP}/bin/adb" <<'EOF'
#!/bin/bash
case "$*" in
	*" date "*) echo "2026-11-11 15:00:00" ;;
	*dumpsys*) echo "    lastUpdateTime=${STUB_UPDATED:-2026-11-11 15:02:00}" ;;
	*pidof*) [[ -n ${STUB_NOT_RUNNING:-} ]] || echo 4242 ;;
esac
EOF
	cat >"${TMP}/bin/phone_deploy" <<'EOF'
#!/bin/bash
echo "$*" >>"${HOME}/phone_deploy.log"
echo "${PHONE_LEASE_OWNER:-unset}" >>"${HOME}/owners.log"
exit "${STUB_PHONE_RC:-0}"
EOF
	cat >"${TMP}/bin/phone_vd" <<'EOF'
#!/bin/bash
echo "$* ${PHONE_LEASE_OWNER:-unset}" >>"${HOME}/phone_vd.log"
exit "${STUB_VD_RC:-0}"
EOF
	chmod +x "${TMP}/bin/"*
	export PATH="${TMP}/bin:${PATH}"
	export PHONE_DEPLOY="${TMP}/bin/phone_deploy"
	export PHONE_VD="${TMP}/bin/phone_vd"
}

teardown() {
	rm -rf "${TMP}"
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

@test "web: builds with the CI-pinned node, not the first one on PATH" {
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -eq 0 ]
}

@test "web: a system node older than CI's pin fails before the build" {
	printf '#!/bin/bash\necho v24.18.0\n' >"${TMP}/sysbin/node"
	run bash "${REPO}/scripts/deploy.sh" web
	[ "$status" -ne 0 ]
	[[ $output == *"node v24.18.0"*"26"* ]]
	grep -q old-ui "${CLOUD}/index.html"
}

@test "web: a system node older than CI's pin uses an nvm node of that major" {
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
	[ "$stages" = "prep kernel aot dart kotlin assemble install " ]
	[ "$(grep -vc -- '--stage ' "${HOME}/phone_deploy.log")" -eq 0 ]
}

@test "phone: the previous release APK is removed before the staged build" {
	apk="${REPO}/app/build/app/outputs/flutter-apk/app-release.apk"
	mkdir -p "$(dirname "$apk")"
	printf 'stale\n' >"$apk"
	run bash "${REPO}/scripts/deploy.sh" phone
	[ "$status" -eq 0 ]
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

@test "all: runs web then phone" {
	run bash "${REPO}/scripts/deploy.sh"
	[ "$status" -eq 0 ]
	[ -f "${CLOUD}/assets/app.js" ]
	[ -f "${HOME}/phone_deploy.log" ]
}

@test "an unknown target is a usage error" {
	run bash "${REPO}/scripts/deploy.sh" bogus
	[ "$status" -eq 2 ]
}

@test "all: a failed web check stops before the phone" {
	STUB_DUFS_DOWN=1 run bash "${REPO}/scripts/deploy.sh"
	[ "$status" -ne 0 ]
	[ ! -f "${HOME}/phone_deploy.log" ]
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
