# Shared setup for deploy.bats, deploy_phone.bats and deploy_prebuild.bats:
# pnpm, systemctl, curl, adb, phone_deploy and phone_vd stubbed on PATH, HOME
# in a temp dir.

SRC="${BATS_TEST_DIRNAME}/../deploy.sh"

setup() {
	# Run from a git hook (pre-commit), GIT_DIR and friends point at the caller's
	# repository: the git calls below would work on it, not on the temp repo.
	unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
	# CI exports CI=true (the prebuild hook then does nothing) and runners may set
	# these paths; the tests expect the defaults under their temp HOME.
	unset CI DUFS_NO_PREBUILD SHARE_WEB XDG_CONFIG_HOME
	TMP="$(mktemp -d)"
	export HOME="${TMP}"
	# The phone stamp lives here, never in the caller's real state dir.
	export XDG_STATE_HOME="${TMP}/.local/state"
	# CI runners export their own NVM_DIR, which would hide the stubbed nvm below.
	export NVM_DIR="${TMP}/.nvm"
	REPO="${TMP}/repo"
	CLOUD="${TMP}/cloud"
	mkdir -p "${REPO}/scripts/lib" "${REPO}/web" "${REPO}/app" "${CLOUD}" \
		"${TMP}/.config/dufs" "${TMP}/bin"
	cp "${SRC}" "${REPO}/scripts/deploy.sh"
	cp "${SRC%/*}/lib/deploy_phone.sh" "${REPO}/scripts/lib/"
	cp "${SRC%/*}/prebuild_phone_bg.sh" "${REPO}/scripts/"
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
printf '%s\n' "$*" >>"$HOME/pnpm.log"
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
	# phone_deploy: assemble writes the APK. STUB_FAIL_STAGE=<stage>:<rc> fails
	# just that stage; any fd still open on deploy.sh's lock file is logged.
	cat >"${TMP}/bin/phone_deploy" <<'EOF'
#!/bin/bash
echo "$*" >>"${HOME}/phone_deploy.log"
echo "${PHONE_LEASE_OWNER:-unset}" >>"${HOME}/owners.log"
for fd in /proc/$$/fd/*; do
	[[ $(readlink "$fd") != *phone-build.lock ]] || echo "$4" >>"${HOME}/lock_leaks.log"
done
[[ -z ${STUB_STAGE_SLEEP:-} ]] || sleep "$STUB_STAGE_SLEEP"
if [[ ${STUB_FAIL_STAGE:-} == "$4":* ]]; then exit "${STUB_FAIL_STAGE#*:}"; fi
if [[ $4 == assemble ]]; then
	mkdir -p "$1/build/app/outputs/flutter-apk"
	printf 'apk\n' >"$1/build/app/outputs/flutter-apk/app-release.apk"
fi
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

# app/ as a git checkout, so app_fingerprint has something to hash.
git_app() {
	mkdir -p "${REPO}/app/lib" "${REPO}/app/test"
	printf 'void main() {}\n' >"${REPO}/app/lib/main.dart"
	printf 'void main() {}\n' >"${REPO}/app/test/a_test.dart"
	printf '/build/\n' >"${REPO}/app/.gitignore"  # as the real app's
	git -C "${REPO}" init -q
}

teardown() {
	rm -rf "${TMP}"
}
