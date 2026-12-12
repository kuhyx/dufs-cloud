#!/bin/bash
# deploy.sh — deploy this checkout everywhere it runs, then prove it landed.
#
#   deploy.sh [all|web|phone]   (default: all)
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
#
# Idempotent: a rerun rebuilds and re-copies the same bytes. Exits non-zero on
# the first failed step or check; prints one OK line per verified target.

set -euo pipefail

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
# Ship's PATH puts an old nvm node first; the system (pacman) node is the one
# kept at CI's pin, so the web build runs with it first on PATH.
readonly NODE_BIN_DIR="${NODE_BIN_DIR:-/usr/bin}"

log() { printf '[deploy] %s\n' "$*"; }
die() { printf '[deploy] FAIL: %s\n' "$*" >&2; exit 1; }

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
	pnpm --dir "$WEB" run build:share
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

deploy_web() {
	local root; root="$(cloud_root)"
	use_pinned_node
	log "web: build (node $(node -v))"
	pnpm --dir "$WEB" install --frozen-lockfile
	pnpm --dir "$WEB" run build
	[[ -f "$WEB/dist/index.html" ]] || die "build produced no $WEB/dist/index.html"
	publish_web "$root"
	check_web "$root"
	deploy_share
}

# EXIT trap of a phone deploy: close the virtual display the install stage
# launched the app on, which drops the package lease. Left open, it held the
# lease for minutes and the next deploy failed with exit 40. Runs on failure
# too; a deploy that cannot close it fails, since the lease blocks the next.
close_display() {
	local rc=$?
	if ! "$PHONE_VD" stop >/dev/null 2>&1; then
		printf '[deploy] FAIL: virtual display not closed; %s stays leased\n' "$PKG" >&2
		((rc != 0)) || rc=1
	fi
	exit "$rc"
}

phone_now() { adb -s "$SERIAL" shell date "'+%Y-%m-%d %H:%M:%S'" | tr -d '\r'; }

phone_updated() {
	adb -s "$SERIAL" shell dumpsys package "$PKG" \
		| sed -nE 's/^[[:space:]]*lastUpdateTime=//p' | head -1 | tr -d '\r'
}

# What the APK is built from: every file git sees under app/ (tracked or new,
# not ignored) except the tests, plus the Flutter engine. Empty outside git,
# which never matches, so the build always runs there.
app_fingerprint() {
	git -C "$APP" rev-parse --git-dir >/dev/null 2>&1 || return 0
	local sdk
	sdk="$(sed -n 's/^flutter\.sdk=//p' "$APP/android/local.properties" 2>/dev/null || true)"
	{
		git -C "$APP" ls-files -z --cached --others --exclude-standard -- . \
			':!test' ':!integration_test' | (cd "$APP" && xargs -0 -r sha256sum -- 2>/dev/null) || true
		cat "$sdk/bin/cache/engine.stamp" 2>/dev/null || true
	} | sha256sum | cut -d' ' -f1
}

# True when the phone already runs a build of exactly these sources: the stamp
# of the last good install names this fingerprint and the install time the
# phone still reports (anything installed since, by hand or by CI, differs).
phone_current() {
	local fp="$1" stamp_fp stamp_time
	[[ -n $fp && -z ${PHONE_FORCE:-} && -f $PHONE_STAMP ]] || return 1
	read -r stamp_fp stamp_time <"$PHONE_STAMP" || true
	[[ $stamp_fp == "$fp" && -n $stamp_time ]] || return 1
	[[ "$(phone_updated | tr ' ' T)" == "$stamp_time" ]]
}

deploy_phone() {
	local start updated fp rc=0
	start="$(phone_now)" || die "phone $SERIAL unreachable"
	[[ -n $start ]] || die "phone $SERIAL gave no clock"
	fp="$(app_fingerprint)"
	if phone_current "$fp"; then
		log "OK phone: $PKG unchanged since its install at $(phone_updated); build skipped"
		return 0
	fi
	log "phone: release build + install ($PKG on $SERIAL)"
	# One lease owner for every stage and the cleanup: without a claude
	# session above it, phone_deploy takes a new owner per process.
	export PHONE_LEASE_OWNER="${PHONE_LEASE_OWNER:-dufs-deploy:$$}"
	trap close_display EXIT
	# phone_deploy's install gate refuses an APK older than the build start. A
	# rebuild that changes nothing (same versionCode from the same phone state,
	# same sources) is correctly up to date, so gradle never rewrites the APK and
	# the gate reads the old file as a killed build, on every rerun. Drop the
	# previous output so this run's assemble always writes a fresh one; a build
	# that really died then fails as "expected APK missing", not as a stale install.
	rm -f "$APP/build/app/outputs/flutter-apk/app-release.apk"
	# Staged, never one-shot: a one-shot run is one multi-ABI `flutter build
	# apk` holding a build slot for minutes (perf.heavybuild). Each stage
	# takes the build lock alone and builds the Pixel's ABI only. No separate
	# kernel/aot stages: `dart` runs that whole compile itself, and a kernel-only
	# `flutter assemble` saves input hashes for its own targets alone, so the
	# aot step after it rebuilt everything (11 s instead of 2 s, 2026-12-12).
	local stage
	for stage in prep dart kotlin assemble install; do
		ADB_SERIAL="$SERIAL" "$PHONE_DEPLOY" "$APP" --release --stage "$stage" || rc=$?
		((rc == 0)) || die "phone_deploy.sh --stage $stage exited $rc"
	done
	updated="$(phone_updated)"
	[[ -n $updated && ! $updated < $start ]] \
		|| die "$PKG lastUpdateTime '$updated' is older than this run ($start)"
	[[ -n "$(adb -s "$SERIAL" shell pidof "$PKG" | tr -d '\r')" ]] \
		|| die "$PKG is not running after the launch"
	if [[ -n $fp ]]; then
		mkdir -p "${PHONE_STAMP%/*}"
		printf '%s %s\n' "$fp" "${updated// /T}" >"$PHONE_STAMP"
	fi
	log "OK phone: $PKG installed $updated and running"
}

main() {
	local target="${1:-all}"
	case "$target" in
		# Subshell: use_pinned_node's PATH must not reach the phone build
		# (/usr/bin holds a different flutter than ~/.local/bin).
		all) (deploy_web); deploy_phone ;;
		web) deploy_web ;;
		phone) deploy_phone ;;
		*) printf 'usage: %s [all|web|phone]\n' "$0" >&2; exit 2 ;;
	esac
}

main "$@"
