#!/bin/bash
# setup_share_links.sh — run the cloud's two public routes and point Caddy at them.
#
# Installs two --user units: dufs-share (python3 -m share_links on
# 127.0.0.1:5001) and dufs-apps-public (a read-only dufs on 127.0.0.1:5002 that
# serves only <cloud>/apps/public, the app store's public shelf; kuhy
# 2026-12-16: "password should be required only for private projects, public
# ones should be always shown"). Then it splits the cloud's Caddy site: /_s/*
# goes to the share service, /apps/public/* to the public shelf, the rest to
# dufs and its logins as before. Pages in "Google Drive (shared)" get a sandbox:
# strangers can put files there, and theirs must not run as the signed-in user.
# Proves each: the service answers on loopback
# and its public route reaches it. Idempotent; no sudo.
#
# Usage:
#   scripts/setup_share_links.sh          Install / update
#   scripts/setup_share_links.sh -h       Show help

set -euo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
readonly HERE
readonly REPO_ROOT="${HERE%/scripts}"
readonly UNITS=(dufs-share dufs-apps-public)
readonly UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
readonly SITE="${SHARE_CADDY_SITE:-$HOME/services/gitea/sites/kuhy-cloud.duckdns.org.caddy}"
readonly DOMAIN="${SHARE_DOMAIN:-kuhy-cloud.duckdns.org}"
readonly CADDY_CONTAINER="gitea-caddy"
readonly SHARE_URL="http://127.0.0.1:5001"
readonly APPS_URL="http://127.0.0.1:5002"
readonly APPS_PATH="/apps/public/"

log() { printf '[share-links] %s\n' "$*"; }
die() { printf '[share-links] FAIL: %s\n' "$*" >&2; exit 1; }

# The dufs serve-path (dufs.yaml), where the app store keeps its shelf.
cloud_root() {
	local cfg="${HOME}/.config/dufs/dufs.yaml" root=""
	[[ -f $cfg ]] && root="$(sed -n 's/^serve-path:[[:space:]]*//p' "$cfg" | head -n 1)"
	printf '%s' "${root:-${HOME}/data/cloud}"
}

install_units() {
	local unit shelf
	shelf="$(cloud_root)/apps/public"
	mkdir -p "$UNIT_DIR"
	for unit in "${UNITS[@]}"; do
		sed -e "s#__REPO__#$REPO_ROOT#g" -e "s#__SHELF__#$shelf#g" \
			"$HERE/systemd/$unit.service" >"$UNIT_DIR/$unit.service"
	done
	systemctl --user daemon-reload
	for unit in "${UNITS[@]}"; do
		systemctl --user enable "$unit.service" >/dev/null
		systemctl --user restart "$unit.service"
	done
	log "units installed and (re)started: ${UNITS[*]}"
}

# The site block Caddy needs: /_s/* to the share service, /apps/public/* to the
# public shelf, all else to dufs. The sandbox leaves out PDFs: Chrome shows no
# PDF in a sandbox, and a PDF cannot run as the user.
site_block() {
	cat <<EOF
# Written by scripts/setup_share_links.sh: /_s/* is the share-link service,
# /apps/public/* the app store's public shelf (no login, read-only).
$DOMAIN {
	handle /_s/* {
		reverse_proxy 127.0.0.1:5001
	}
	handle /apps/public/* {
		reverse_proxy 127.0.0.1:5002
	}
	handle {
		@shared {
			path "/Google Drive (shared)/*"
			not path *.pdf
		}
		header @shared Content-Security-Policy sandbox
		reverse_proxy 127.0.0.1:5000
	}
}
EOF
}

configure_caddy() {
	[[ -f $SITE ]] || die "Caddy site $SITE missing: run setup_dufs_cloud.sh first"
	if cmp -s <(site_block) "$SITE"; then
		log "Caddy already routes /_s/ and /apps/public/"
		return
	fi
	cp -f "$SITE" "$SITE.bak"
	site_block >"$SITE"
	if ! docker exec "$CADDY_CONTAINER" caddy reload --config /etc/caddy/Caddyfile; then
		cp -f "$SITE.bak" "$SITE"
		die "caddy reload failed; old site restored"
	fi
	log "Caddy routes /_s/ to the share service and /apps/public/ to the public shelf"
}

# A missing viewer asset: the share service answers 404, dufs would say 401.
readonly PROBE="/_s/assets/probe-missing"

check() {
	local code _
	for _ in $(seq 1 20); do
		code="$(curl -s -o /dev/null -w '%{http_code}' "$SHARE_URL$PROBE" || true)"
		[[ $code == 404 ]] && break
		sleep 0.5
	done
	[[ $code == 404 ]] || die "share service on $SHARE_URL answered '$code', want 404"
	code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
		--resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN$PROBE" || true)"
	[[ $code == 404 ]] || die "https://$DOMAIN/_s/ answered '$code', want 404 from the share service"
	log "OK: share service up, https://$DOMAIN/_s/ reaches it"
	# The shelf's folder listing: 200 from the public shelf, 401 from dufs.
	for _ in $(seq 1 20); do
		code="$(curl -s -o /dev/null -w '%{http_code}' "$APPS_URL$APPS_PATH" || true)"
		[[ $code == 200 ]] && break
		sleep 0.5
	done
	[[ $code == 200 ]] || die "public shelf on $APPS_URL answered '$code', want 200"
	code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
		--resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN$APPS_PATH" || true)"
	[[ $code == 200 ]] || die "https://$DOMAIN$APPS_PATH answered '$code', want 200 from the public shelf"
	log "OK: public shelf up, https://$DOMAIN$APPS_PATH reaches it with no login"
}

main() {
	[[ ${1:-} == -h || ${1:-} == --help ]] && { sed '/^set -euo/q' "$0" | grep -E '^#( |$)' | sed -E 's/^# ?//'; exit 0; }
	install_units
	configure_caddy
	check
}

main "$@"
