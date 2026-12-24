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
	cp "${BATS_TEST_DIRNAME}/../systemd/dufs-share.service" \
		"${BATS_TEST_DIRNAME}/../systemd/dufs-apps-public.service" "${REPO}/scripts/systemd/"
	mkdir -p "${HOME}/.config/dufs"
	printf 'serve-path: %s/cloud\nport: 5000\n' "${TMP}" >"${HOME}/.config/dufs/dufs.yaml"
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
	# Loopback probe vs the public route through Caddy; the share service
	# answers 404 for a missing asset, the public shelf 200 for its listing.
	cat >"${TMP}/bin/curl" <<'EOF'
#!/bin/bash
if [[ $* == */apps/public/* ]]; then
	if [[ $* == *--resolve* ]]; then printf '%s' "${STUB_APPS_PUBLIC:-200}"; else printf '%s' "${STUB_APPS_LOCAL:-200}"; fi
elif [[ $* == *--resolve* ]]; then printf '%s' "${STUB_PUBLIC:-404}"; else printf '%s' "${STUB_LOCAL:-404}"; fi
EOF
	printf '#!/bin/bash\n' >"${TMP}/bin/sleep"
	chmod +x "${TMP}/bin/"*
	export PATH="${TMP}/bin:${PATH}"
}

teardown() {
	rm -rf "${TMP}"
}

UNIT() { printf '%s' "${HOME}/.config/systemd/user/dufs-share.service"; }
APPS_UNIT() { printf '%s' "${HOME}/.config/systemd/user/dufs-apps-public.service"; }

@test "installs the unit with the repo path and starts it" {
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -eq 0 ]
	grep -q "WorkingDirectory=${REPO}$" "$(UNIT)"
	[ "$(grep -c __REPO__ "$(UNIT)")" -eq 0 ]
	grep -q -- '--user restart dufs-share.service' "${HOME}/systemctl.log"
	[[ $output == *"OK: share service up"* ]]
}

@test "installs the public shelf unit on the cloud's apps/public and starts it" {
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -eq 0 ]
	grep -q "ExecStart=.*dufs ${TMP}/cloud/apps/public --bind 127.0.0.1 --port 5002 --path-prefix /apps/public$" "$(APPS_UNIT)"
	[ "$(grep -c __SHELF__ "$(APPS_UNIT)")" -eq 0 ]
	# Read-only: no upload, delete or archive flag.
	[ "$(grep -c -e allow -e '-A' "$(APPS_UNIT)")" -eq 0 ]
	grep -q -- '--user restart dufs-apps-public.service' "${HOME}/systemctl.log"
	[[ $output == *"OK: public shelf up"* ]]
}

@test "routes /apps/public/ to the public shelf ahead of dufs" {
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -eq 0 ]
	grep -q 'handle /apps/public/\*' "${SHARE_CADDY_SITE}"
	grep -q 'reverse_proxy 127.0.0.1:5002' "${SHARE_CADDY_SITE}"
	# Caddy picks the first matching handle: the catch-all must come last.
	[ "$(grep -n 'handle /apps/public' "${SHARE_CADDY_SITE}" | cut -d: -f1)" -lt "$(grep -n 'handle {' "${SHARE_CADDY_SITE}" | cut -d: -f1)" ]
}

@test "a page a stranger shared runs in a sandbox, a PDF still shows" {
	run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -eq 0 ]
	grep -qF 'path "/Google Drive (shared)/*"' "${SHARE_CADDY_SITE}"
	grep -qF 'not path *.pdf' "${SHARE_CADDY_SITE}"
	grep -qF 'header @shared Content-Security-Policy sandbox' "${SHARE_CADDY_SITE}"
}

@test "a public shelf route that still reaches dufs fails" {
	STUB_APPS_PUBLIC=401 run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -ne 0 ]
	[[ $output == *"want 200 from the public shelf"* ]]
}

@test "a public shelf that does not answer fails" {
	STUB_APPS_LOCAL=000 run bash "${REPO}/scripts/setup_share_links.sh"
	[ "$status" -ne 0 ]
	[[ $output == *"127.0.0.1:5002"* ]]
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
