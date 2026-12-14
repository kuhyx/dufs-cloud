#!/bin/bash
# prebuild_phone_bg.sh: post-commit / post-rewrite / post-merge hook. Starts
# `deploy.sh prebuild` detached and returns at once, so the phone APK is
# being built while you get on with things and the next `deploy.sh` only
# installs it. Output goes to $XDG_STATE_HOME/dufs-cloud/prebuild.log.
#
# Does nothing in CI, with DUFS_NO_PREBUILD=1, mid-rebase (post-rewrite runs
# once it ends) or in a linked worktree (deploy.sh installs the main
# checkout's APK, and phone_deploy refuses worktree builds).
set -euo pipefail

# A git hook runs with GIT_DIR / GIT_INDEX_FILE / GIT_WORK_TREE of the repo that
# fired it; `git -C $REPO_ROOT` must look at $REPO_ROOT's own repository instead.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX

HERE="$(dirname "$(readlink -f "$0")")"
readonly HERE
readonly REPO_ROOT="${HERE%/scripts}"
readonly LOG="${XDG_STATE_HOME:-$HOME/.local/state}/dufs-cloud/prebuild.log"
readonly LOG_KEEP_LINES=2000

main() {
	[[ -z ${CI:-} && -z ${DUFS_NO_PREBUILD:-} ]] || exit 0
	[[ -d $REPO_ROOT/.git ]] || exit 0
	local git_dir
	git_dir="$(git -C "$REPO_ROOT" rev-parse --absolute-git-dir)"
	# Each picked commit of a rebase fires post-commit; skip those. post-rewrite
	# (PRE_COMMIT_REWRITE_COMMAND set) fires once at the end, rebase dir and all.
	if [[ -z ${PRE_COMMIT_REWRITE_COMMAND:-} ]] \
		&& [[ -d $git_dir/rebase-merge || -d $git_dir/rebase-apply ]]; then
		exit 0
	fi
	mkdir -p "${LOG%/*}"
	if [[ -f $LOG ]]; then
		tail -n "$LOG_KEEP_LINES" "$LOG" >"$LOG.tmp" && mv -f "$LOG.tmp" "$LOG"
	fi
	printf '\n== %(%F %T)T prebuild after %s ==\n' -1 \
		"$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo none)" >>"$LOG"
	# Every std stream off the hook's pipes, or pre-commit waits for the build.
	setsid nohup "$HERE/deploy.sh" prebuild >>"$LOG" 2>&1 </dev/null &
	printf 'phone APK prebuild started in the background (log: %s)\n' "$LOG"
}

main "$@"
