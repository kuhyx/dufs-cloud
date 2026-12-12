#!/bin/bash
# setup_share_links.sh — run the share-link service and route /_s/ to it.
#
# Installs the dufs-share --user unit (python3 -m share_links on
# 127.0.0.1:5001), then splits the cloud's Caddy site: /_s/* goes to the share
# service, the rest to dufs as before. Proves both: the service answers on
# loopback and the public /_s/ route reaches it. Idempotent; no sudo.
#
# Usage:
#   scripts/setup_share_links.sh          Install / update
#   scripts/setup_share_links.sh -h       Show help

set -euo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
readonly HERE
readonly REPO_ROOT="${HERE%/scripts}"
readonly UNIT_SRC="$HERE/systemd/dufs-share.service"
readonly UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
readonly SITE="${SHARE_CADDY_SITE:-$HOME/services/gitea/sites/kuhy-cloud.duckdns.org.caddy}"
readonly DOMAIN="${SHARE_DOMAIN:-kuhy-cloud.duckdns.org}"
readonly CADDY_CONTAINER="gitea-caddy"
readonly SHARE_URL="http://127.0.0.1:5001"

log() { printf '[share-links] %s\n' "$*"; }
die() { printf '[share-links] FAIL: %s\n' "$*" >&2; exit 1; }

install_unit() {
	mkdir -p "$UNIT_DIR"
	sed "s#__REPO__#$REPO_ROOT#g" "$UNIT_SRC" >"$UNIT_DIR/dufs-share.service"
	systemctl --user daemon-reload
	systemctl --user enable dufs-share.service >/dev/null
	systemctl --user restart dufs-share.service
	log "unit installed and (re)started"
}

# The site block Caddy needs: /_s/* to the share service, all else to dufs.
site_block() {
	cat <<EOF
# Written by scripts/setup_share_links.sh: /_s/* is the share-link service.
$DOMAIN {
	handle /_s/* {
		reverse_proxy 127.0.0.1:5001
	}
	handle {
		reverse_proxy 127.0.0.1:5000
	}
}
EOF
}

configure_caddy() {
	[[ -f $SITE ]] || die "Caddy site $SITE missing: run setup_dufs_cloud.sh first"
	if cmp -s <(site_block) "$SITE"; then
		log "Caddy already routes /_s/"
		return
	fi
	cp -f "$SITE" "$SITE.bak"
	site_block >"$SITE"
	if ! docker exec "$CADDY_CONTAINER" caddy reload --config /etc/caddy/Caddyfile; then
		cp -f "$SITE.bak" "$SITE"
		die "caddy reload failed; old site restored"
	fi
	log "Caddy routes /_s/ to the share service"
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
}

main() {
	[[ ${1:-} == -h || ${1:-} == --help ]] && { sed '/^set -euo/q' "$0" | grep -E '^#( |$)' | sed -E 's/^# ?//'; exit 0; }
	install_unit
	configure_caddy
	check
}

main "$@"
