#!/usr/bin/env bats
# Tests for scripts/setup_share_links.sh. systemctl, docker, curl and sleep are
# stubbed on PATH, and the Caddy site is a temp file, so this runs in CI
# without systemd, Caddy or the share service.

SRC="${BATS_TEST_DIRNAME}/../setup_share_links.sh"

setup() {
	TMP="$(mktemp -d)"
	export HOME="${TMP}"
	unset XDG_CONFIG_HOME
	REPO="${TMP}/repo"
	mkdir -p "${REPO}/scripts/systemd" "${TMP}/bin"
	cp "${SRC}" "${REPO}/scripts/setup_share_links.sh"
	cp "${BATS_TEST_DIRNAME}/../systemd/dufs-share.service" "${REPO}/scripts/systemd/"
	export SHARE_CADDY_SITE="${TMP}/cloud.caddy"
	printf 'kuhy-cloud.duckdns.org {\n\treverse_proxy 127.0.0.1:5000\n}\n' >"${SHARE_CADDY_SITE}"
	cat >"${TMP}/bin/systemctl" <<'EOF'
#!/bin/bash
echo "$*" >>"${HOME}/systemctl.log"
EOF
	cat >"${TMP}/bin/docker" <<'EOF'
#!/bin/bash
echo "$*" >>"${HOME}/docker.log"
exit "${STUB_RELOAD_RC:-0}"
EOF
	# Loopback probe vs the public route through Caddy.
	cat >"${TMP}/bin/curl" <<'EOF'
#!/bin/bash
if [[ $* == *--resolve* ]]; then printf '%s' "${STUB_PUBLIC:-404}"; else printf '%s' "${STUB_LOCAL:-404}"; fi
EOF
	printf '#!/bin/bash\n' >"${TMP}/bin/sleep"
	chmod +x "${TMP}/bin/"*
	export PATH="${TMP}/bin:${PATH}"
}

teardown() {
	rm -rf "${TMP}"
}

UNIT() { printf '%s' "${HOME}/.config/systemd/user/dufs-share.service"; }

@test "installs the unit with the repo path and starts it" {
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -eq 0 ]
	grep -q "WorkingDirectory=${REPO}$" "$(UNIT)"
	[ "$(grep -c __REPO__ "$(UNIT)")" -eq 0 ]
	grep -q -- '--user restart dufs-share.service' "${HOME}/systemctl.log"
	[[ $output == *"OK: share service up"* ]]
}

@test "routes /_s/ to the share service and the rest to dufs, then reloads" {
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -eq 0 ]
	grep -q 'handle /_s/\*' "${SHARE_CADDY_SITE}"
	grep -q 'reverse_proxy 127.0.0.1:5001' "${SHARE_CADDY_SITE}"
	grep -q 'reverse_proxy 127.0.0.1:5000' "${SHARE_CADDY_SITE}"
	grep -q 'caddy reload' "${HOME}/docker.log"
}

@test "a second run leaves Caddy alone" {
	bash "${REPO}/scripts/setup_share_links.sh"
	rm "${HOME}/docker.log"
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -eq 0 ]
	[[ $output == *"already routes"* ]]
	[ ! -e "${HOME}/docker.log" ]
}

@test "a failed reload restores the old site and fails" {
	before="$(cat "${SHARE_CADDY_SITE}")"
	STUB_RELOAD_RC=1 run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -ne 0 ]
	[ "$(cat "${SHARE_CADDY_SITE}")" = "${before}" ]
}

@test "a missing Caddy site fails" {
	rm "${SHARE_CADDY_SITE}"
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -ne 0 ]
	[[ $output == *"missing"* ]]
}

@test "a service that does not answer fails" {
	STUB_LOCAL=000 run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -ne 0 ]
	[[ $output == *"127.0.0.1:5001"* ]]
}

@test "a public route that still reaches dufs fails" {
	STUB_PUBLIC=401 run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -ne 0 ]
	[[ $output == *"want 404 from the share service"* ]]
}

@test "-h prints the usage" {
	run bash "${REPO}/scripts/setup_share_links.sh" -h
	[ "$status" -eq 0 ]
	[[ $output == *"Install / update"* ]]
	[ ! -e "${HOME}/systemctl.log" ]
}
