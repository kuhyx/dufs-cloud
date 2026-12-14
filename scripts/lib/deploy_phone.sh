#!/bin/bash
# Phone half of deploy.sh, sourced by it: fingerprint the app, skip an
# unchanged one, build in stages, install. `prebuild` (the post-commit hook,
# scripts/prebuild_phone_bg.sh) builds without installing, so the deploy after
# a commit only installs. Not executable on its own.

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


# Serialises phone builds: a deploy waits for a running prebuild, then installs
# what it built. Every phone_deploy call gets the lock fd closed (run_stages),
# so the gradle daemon a stage may fork never inherits it and holds it forever.
build_lock() {
	mkdir -p "${PHONE_STAMP%/*}"
	exec {BUILD_LOCK_FD}>"${PHONE_STAMP%/*}/phone-build.lock"
	if ! flock -n "$BUILD_LOCK_FD"; then
		log "phone: waiting for the build lock (another phone build is running)"
		flock "$BUILD_LOCK_FD"
	fi
}

# run_stages <stage...>: one phone_deploy call per stage. Staged, never one-shot:
# a one-shot run is one multi-ABI flutter APK build holding a build slot for
# minutes (perf.heavybuild). Each stage takes the build lock alone and builds
# the Pixel's ABI only. No separate kernel/aot stages: `dart` runs that whole
# compile itself, and a kernel-only `flutter assemble` saves input hashes for
# its own targets alone, so the aot step after it rebuilt everything (11 s
# instead of 2 s, 2026-12-12). Returns the first failing stage's exit code.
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

# build_apk <fp>: a fresh release APK of these sources, recorded as prebuilt.
# phone_deploy's install gate refuses an APK older than the build start. A
# rebuild that changes nothing (same versionCode from the same phone state,
# same sources) is correctly up to date, so gradle never rewrites the APK and
# the gate reads the old file as a killed build, on every rerun. Drop the
# previous output so this run's assemble always writes a fresh one; a build
# that really died then fails as "expected APK missing", not as a stale install.
build_apk() {
	local rc=0
	rm -f "$APK" "$PHONE_BUILT"
	run_stages prep dart kotlin assemble || rc=$?
	((rc == 0)) || die "phone build failed (stage exit $rc)"
	# Sources edited mid-build: the APK may hold either version, so it is not
	# recorded, and the next deploy builds again.
	if [[ -n $1 && "$(app_fingerprint)" == "$1" ]]; then printf '%s\n' "$1" >"$PHONE_BUILT"; fi
}

# True when the APK on disk was built from sources with fingerprint $1.
prebuilt() {
	[[ -n $1 && -f $APK && -f $PHONE_BUILT && "$(<"$PHONE_BUILT")" == "$1" ]]
}

# prebuild: build the APK now, install it later. Its own lease owner, always:
# an inherited one (a claude session committing) would share that session's
# lease and display. The owner dies with this process, and so does its lease;
# no display is ever opened, so there is none to close.
prebuild_phone() {
	local fp queue_fd
	# A burst of commits (a rebase, amends) queues one build, not one each: the
	# prebuild already waiting reads the tree only once it holds the lock.
	mkdir -p "${PHONE_STAMP%/*}"
	exec {queue_fd}>"${PHONE_STAMP%/*}/phone-prebuild.queue"
	if ! flock -n "$queue_fd"; then
		log "OK prebuild: one is already queued; it builds this tree"
		return 0
	fi
	build_lock
	exec {queue_fd}>&-
	fp="$(app_fingerprint)"
	[[ -n $fp ]] || die "prebuild needs app/ in a git checkout"
	if prebuilt "$fp"; then
		log "OK prebuild: $APK already built from these sources"
		return 0
	fi
	if phone_current "$fp"; then
		log "OK prebuild: the phone already runs these sources"
		return 0
	fi
	export PHONE_LEASE_OWNER="dufs-prebuild:$$"
	log "phone: release build, no install ($PKG for $SERIAL)"
	build_apk "$fp"
	log "OK prebuild: $APK ready; deploy.sh installs it"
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
	build_lock
	# One lease owner for every stage and the cleanup: without a claude
	# session above it, phone_deploy takes a new owner per process.
	export PHONE_LEASE_OWNER="${PHONE_LEASE_OWNER:-dufs-deploy:$$}"
	trap close_display EXIT
	if prebuilt "$fp"; then
		log "phone: install of the APK built at commit ($PKG on $SERIAL)"
		# Refused by adb (say CI installed a newer versionCode since: 35) or
		# not fresh (34): build again. Any other failure (lease, phone) would
		# fail the rebuilt one too.
		run_stages install || rc=$?
		if ((rc == 34 || rc == 35)); then
			log "phone: prebuilt APK not installed; building it again"
			rc=0
			build_apk "$fp"
			run_stages install || rc=$?
		fi
	else
		log "phone: release build + install ($PKG on $SERIAL)"
		build_apk "$fp"
		run_stages install || rc=$?
	fi
	((rc == 0)) || die "phone install failed (exit $rc)"
	# The APK stays for a rerun's install, but is no longer "prebuilt": the
	# stamp below now says the phone runs it.
	rm -f "$PHONE_BUILT"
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
