#!/bin/bash
# Phone half of deploy.sh, sourced by it: fingerprint the app, skip an
# unchanged one, else put a release build on kuhy's app store through
# phone_deploy.sh. The phone installs it from there on its own, so nothing here
# needs a phone (kuhy 2026-12-22: "make the builds use appstore by default").
# Not executable on its own.

# EXIT trap of a phone deploy: close the virtual display the install stage
# launched the app on (only when the store failed and it fell back to adb), which drops the package lease. Left open, it held the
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

# True when the store already holds a build of exactly these sources.
phone_current() {
	local stamp_fp="" via=""
	[[ -n $1 && -z ${PHONE_FORCE:-} && -f $PHONE_STAMP ]] || return 1
	read -r stamp_fp via <"$PHONE_STAMP" || true
	# The word after it: a stamp from before the store names an install time.
	[[ $stamp_fp == "$1" && $via == app-store ]]
}

# One phone build at a time. Every phone_deploy call gets the lock fd closed
# (run_stages), so a gradle daemon it forks never holds the lock forever.
build_lock() {
	mkdir -p "${PHONE_STAMP%/*}"
	exec {BUILD_LOCK_FD}>"${PHONE_STAMP%/*}/phone-build.lock"
	if ! flock -n "$BUILD_LOCK_FD"; then
		log "phone: waiting for the build lock (another phone build is running)"
		flock "$BUILD_LOCK_FD"
	fi
}

# run_stages <stage...>: one phone_deploy call per stage; returns the first
# failing stage's exit code. For a store build, prep checks, install builds.
run_stages() {
	local stage rc=0 t0 hb
	for stage in "$@"; do
		t0=$SECONDS
		log "phone: stage $stage"
		heartbeat "phone: stage $stage still running" &
		hb=$!
		ADB_SERIAL="$SERIAL" "$PHONE_DEPLOY" "$APP" --release --stage "$stage" {BUILD_LOCK_FD}>&- || rc=$?
		kill "$hb" 2>/dev/null || true
		wait "$hb" 2>/dev/null || true
		((rc == 0)) || { log "phone_deploy.sh --stage $stage exited $rc"; return "$rc"; }
		log "phone: stage $stage done in $((SECONDS - t0)) s"
	done
}

# heartbeat <text>: print "<text> (N s)" every 10 s until killed, so a long
# stage is never a silent minute (the runner files quiet stretches as stalls).
# Sleeps with a bash read on a pipe nothing writes to: no child process is left
# holding the caller's pipes when it is killed, and the build lock fd is shut.
heartbeat() {
	local t0=$SECONDS fd
	[[ -z ${BUILD_LOCK_FD:-} ]] || exec {BUILD_LOCK_FD}>&-
	exec {fd}<> <(:)
	while :; do
		read -r -t "${DUFS_HEARTBEAT_S:-10}" -u "$fd" || true
		log "$1 ($((SECONDS - t0)) s)"
	done
}

deploy_phone() {
	local fp rc=0
	fp="$(app_fingerprint)"
	build_lock
	if phone_current "$fp"; then
		log "OK phone: $PKG unchanged since its last build on the app store; build skipped"
		return 0
	fi
	# One lease owner for every stage and the cleanup: without a claude
	# session above it, phone_deploy takes a new owner per process.
	export PHONE_LEASE_OWNER="${PHONE_LEASE_OWNER:-dufs-deploy:$$}"
	trap close_display EXIT
	log "phone: release build to the app store ($PKG)"
	run_stages prep install || rc=$?
	((rc != 48)) || die "the app store failed (exit 48): fix it (~/src/app-store), then rerun"
	((rc == 0)) || die "phone build failed (exit $rc)"
	[[ -z $fp ]] || printf '%s app-store\n' "$fp" >"$PHONE_STAMP"
	log "OK phone: $PKG is on the app store; the phone installs it from there"
}
