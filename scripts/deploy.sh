#!/bin/bash
# deploy.sh — deploy this checkout everywhere it runs, then prove it landed.
#
#   deploy.sh [all|web|phone|prebuild]   (default: all)
#
# web:   build web/ and copy dist/ into the dufs cloud root. dufs serves the
#        files straight from disk, so no restart. Check: dufs.service active,
#        dufs answers on 127.0.0.1:5000 (200 or the auth gate's 401), the served
#        index.html is byte-equal to the build and every asset it names exists.
#        Then the share-link viewer (web build:share) goes to the share
#        service's web dir and the service restarts, once
#        setup_share_links.sh has installed it. Check: it answers on
#        127.0.0.1:5001 (404 for a missing asset) and serves the new page.
# phone: release build + `adb install -r` of app/ onto the Pixel through
#        phone_deploy.sh (no uninstall, no pm clear: that script has neither).
#        Check: the package's lastUpdateTime is newer than this run's start on
#        the phone's clock, and the app is running after the launch.
#        Skipped when nothing the APK is built from changed since the last
#        good install and the phone still has that install (PHONE_FORCE=1
#        builds anyway). Check: the phone's lastUpdateTime is the recorded one.
#        An APK `prebuild` made from these exact sources is installed as is.
# prebuild: the phone build without the install (the post-commit hook runs it
#        in the background: scripts/prebuild_phone_bg.sh). Phone builds share
#        one lock, so a deploy started mid-prebuild waits and then installs.
#
# Idempotent: a rerun rebuilds and re-copies the same bytes. Exits non-zero on
# the first failed step or check; prints one OK line per verified target.

set -Eeuo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
readonly HERE
readonly REPO_ROOT="${HERE%/scripts}"
readonly WEB="$REPO_ROOT/web"
readonly APP="$REPO_ROOT/app"
readonly DUFS_YAML="$HOME/.config/dufs/dufs.yaml"
readonly DUFS_URL="${DUFS_URL:-http://127.0.0.1:5000/}"
readonly SHARE_UNIT="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/dufs-share.service"
readonly SHARE_WEB="${SHARE_WEB:-$HOME/.local/share/dufs-share/web}"
readonly SHARE_URL="${SHARE_URL:-http://127.0.0.1:5001}"
readonly PKG="com.kuhy.dufs_client"
readonly SERIAL="${ADB_SERIAL:-23181JEGR08034}"
readonly PHONE_DEPLOY="${PHONE_DEPLOY:-$HOME/.claude/scripts/phone_deploy.sh}"
readonly PHONE_VD="${PHONE_VD:-$HOME/.claude/scripts/phone_vd.sh}"
readonly PHONE_STAMP="${XDG_STATE_HOME:-$HOME/.local/state}/dufs-cloud/phone-deployed"
readonly PHONE_BUILT="${PHONE_STAMP%/*}/phone-built"
readonly WEB_STAMP="${PHONE_STAMP%/*}/web-built"
readonly APK="$APP/build/app/outputs/flutter-apk/app-release.apk"
# Ship's PATH puts an old nvm node first; the system (pacman) node is the one
# kept at CI's pin, so the web build runs with it first on PATH.
readonly NODE_BIN_DIR="${NODE_BIN_DIR:-/usr/bin}"

log() { printf '[deploy] %s\n' "$*"; }
die() { printf '[deploy] FAIL: %s\n' "$*" >&2; exit 1; }
# A bare non-zero exit (a build, pnpm, curl) said nothing but its code; name the
# line and the command, so a red deploy explains itself (dufs-cloud:nolimit-deploy).
trap 'rc=$?; printf "[deploy] FAIL: exit %s at %s line %s after %s s: %s\n" \
	"$rc" "${BASH_SOURCE[0]##*/}" "$LINENO" "$SECONDS" "$BASH_COMMAND" >&2' ERR

# timed <label> <command...>: run it, then say how long it took.
timed() {
	local label="$1" t0=$SECONDS rc=0
	shift
	"$@" || rc=$?
	if ((rc != 0)); then
		printf '[deploy] FAIL: %s exited %s after %s s: %s\n' "$label" "$rc" "$((SECONDS - t0))" "$*" >&2
		exit "$rc"
	fi
	log "$label: $((SECONDS - t0)) s"
}

cloud_root() {
	local sp=""
	[[ -f "$DUFS_YAML" ]] && sp="$(sed -nE 's/^serve-path:[[:space:]]*//p' "$DUFS_YAML" | head -1)"
	printf '%s' "${sp:-$HOME/data/cloud}"
}

# Copy dist/ in. New assets land beside the old ones and index.html goes last,
# so a page loaded mid-deploy never points at a missing file.
publish_web() {
	local root="$1" dist="$WEB/dist"
	mkdir -p "$root/assets"
	cp -r "$dist/assets/." "$root/assets/"
	cp -f "$dist/index.html" "$root/index.html.new"
	mv -f "$root/index.html.new" "$root/index.html"
	# Drop assets the new build no longer ships (old hashed bundles).
	local f
	for f in "$root/assets"/*; do
		[[ -e "$dist/assets/${f##*/}" ]] || rm -rf -- "$f"
	done
}

check_web() {
	local root="$1" code ref
	systemctl is-active --quiet dufs.service || die "dufs.service is not active"
	code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$DUFS_URL" || true)"
	[[ $code == 200 || $code == 401 ]] || die "dufs at $DUFS_URL answered '$code', want 200 or 401"
	cmp -s "$WEB/dist/index.html" "$root/index.html" || die "served index.html differs from the build"
	while read -r ref; do
		[[ -f "$root/$ref" ]] || die "index.html names $ref, missing from $root"
	done < <(grep -oE '/assets/[^"'"'"' )>]+' "$root/index.html" | sed 's#^/##' | sort -u)
	log "OK web: $(sha256sum "$root/index.html" | cut -c1-12) served from $root"
}

# Fail before building unless a node with CI's major is first on PATH. Use
# NODE_BIN_DIR when it has that major; otherwise the newest nvm-installed node of
# that major (the system node is often older than CI's pin).
use_pinned_node() {
	local pin major dir have sys
	pin="$(sed -nE 's/^[[:space:]]*node-version:[[:space:]]*"?([0-9][0-9.]*)"?.*/\1/p' \
		"$REPO_ROOT/.github/workflows/ci.yml" | head -1)"
	[[ -n $pin ]] || die "no node-version pin in .github/workflows/ci.yml"
	major="${pin%%.*}"
	dir="$NODE_BIN_DIR"
	sys="$("$dir/node" -v 2>/dev/null || echo none)"
	if [[ $sys != v"$major".* ]]; then
		dir="$(ls -d "${NVM_DIR:-$HOME/.nvm}"/versions/node/v"$major".*/bin 2>/dev/null | sort -V | tail -1 || true)"
		[[ -n $dir ]] || die "node $sys in $NODE_BIN_DIR, CI pins $pin: upgrade node"
	fi
	export PATH="$dir:$PATH"
	have="$(node -v)"
	[[ ${have#v} == "$major".* ]] || die "node $have in $dir, CI pins $pin: upgrade node"
}

# The share viewer: the service reads index.html and assets/ from disk on
# each request. Same order as publish_web: assets first, the page last.
deploy_share() {
	local dist="$WEB/dist-share" code _
	if [[ ! -f $SHARE_UNIT ]]; then
		log "share links not installed (scripts/setup_share_links.sh): viewer skipped"
		return
	fi
	[[ -f "$dist/index.html" ]] || die "build:share produced no $dist/index.html"
	mkdir -p "$SHARE_WEB/assets"
	cp -R "$dist/assets/." "$SHARE_WEB/assets/"
	cp -f "$dist/index.html" "$SHARE_WEB/index.html.new"
	mv -f "$SHARE_WEB/index.html.new" "$SHARE_WEB/index.html"
	# Restart too: a pull may have changed the service's own code.
	systemctl --user restart dufs-share.service || die "dufs-share.service did not restart"
	for _ in $(seq 1 20); do
		code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$SHARE_URL/_s/assets/probe-missing" || true)"
		[[ $code == 404 ]] && break
		sleep 0.5
	done
	[[ $code == 404 ]] || die "share service at $SHARE_URL answered '$code', want 404"
	log "OK share viewer: $(sha256sum "$SHARE_WEB/index.html" | cut -c1-12) in $SHARE_WEB"
}

# What the web builds are made from: every file git sees under web/ (tracked or
# new, not ignored) plus the node that builds it. Empty outside git, which never
# matches, so the build always runs there.
web_fingerprint() {
	git -C "$WEB" rev-parse --git-dir >/dev/null 2>&1 || return 0
	{
		git -C "$WEB" ls-files -z --cached --others --exclude-standard -- . \
			| (cd "$WEB" && xargs -0 -r sha256sum -- 2>/dev/null) || true
		node -v
	} | sha256sum | cut -d' ' -f1
}

# Build both web bundles, or keep the last ones when nothing they are built
# from changed (the build is most of the web half). Publishing and every
# check still run, so a served page that drifted is still caught.
build_web() {
	local fp stamp=""
	fp="$(web_fingerprint)"
	[[ -f $WEB_STAMP ]] && stamp="$(<"$WEB_STAMP")"
	if [[ -n $fp && $fp == "$stamp" && -z ${WEB_FORCE:-} && -f $WEB/dist/index.html ]] \
		&& { [[ ! -f $SHARE_UNIT ]] || [[ -f $WEB/dist-share/index.html ]]; }; then
		log "web: sources unchanged since the last build; build skipped"
		return
	fi
	rm -f "$WEB_STAMP"
	log "web: build (node $(node -v))"
	timed "web: install" pnpm --dir "$WEB" install --frozen-lockfile
	timed "web: build" pnpm --dir "$WEB" run build
	[[ -f "$WEB/dist/index.html" ]] || die "build produced no $WEB/dist/index.html"
	if [[ -f $SHARE_UNIT ]]; then
		timed "web: share build" pnpm --dir "$WEB" run build:share
		[[ -f "$WEB/dist-share/index.html" ]] || die "build:share produced no $WEB/dist-share/index.html"
	fi
	if [[ -n $fp ]]; then
		mkdir -p "${WEB_STAMP%/*}"
		printf '%s\n' "$fp" >"$WEB_STAMP"
	fi
}

deploy_web() {
	local root; root="$(cloud_root)"
	use_pinned_node
	build_web
	publish_web "$root"
	check_web "$root"
	deploy_share
}

# shellcheck source=lib/deploy_phone.sh
source "$HERE/lib/deploy_phone.sh"

main() {
	local target="${1:-all}"
	case "$target" in
		all) deploy_all ;;
		web) deploy_web ;;
		phone) deploy_phone ;;
		prebuild) prebuild_phone ;;
		*) printf 'usage: %s [all|web|phone|prebuild]\n' "$0" >&2; exit 2 ;;
	esac
	log "done in $SECONDS s"
}

# Web and phone share nothing (node against gradle and the phone), so they run
# side by side: the deploy takes as long as the slower half, not both. Each half
# is a subshell, so use_pinned_node's PATH stays out of the phone build
# (/usr/bin holds a different flutter than ~/.local/bin). Both are waited for,
# and either failing fails the deploy.
deploy_all() {
	local web_pid phone_pid web_rc=0 phone_rc=0
	(deploy_web) & web_pid=$!
	(deploy_phone) & phone_pid=$!
	wait "$web_pid" || web_rc=$?
	wait "$phone_pid" || phone_rc=$?
	((web_rc == 0)) || log "web half failed (exit $web_rc)"
	((phone_rc == 0)) || log "phone half failed (exit $phone_rc)"
	((web_rc == 0 && phone_rc == 0)) || exit 1
}

main "$@"
