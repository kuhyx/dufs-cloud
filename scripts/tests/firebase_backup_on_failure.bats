#!/usr/bin/env bats
# Tests for scripts/firebase_backup_on_failure.sh. journalctl and notify-send
# are replaced through the script's JOURNAL_CMD / NOTIFY_CMD hooks and every
# path is redirected into a temp dir, so nothing live is read or written. The
# real OnFailure path was exercised against the installed unit by hand.

SCRIPT="${BATS_TEST_DIRNAME}/../firebase_backup_on_failure.sh"

setup() {
	TMP="$(mktemp -d)"
	export STATE_DIR="${TMP}/state"
	export BACKUP_DIR="${TMP}/backups"
	export PROMPT_FILE="${TMP}/prompts/TODO-firebase-backup-failure.md"
	export JOURNAL_CMD="${TMP}/journalctl"
	export NOTIFY_CMD="${TMP}/notify-send"
	export TODO_NOTE_CMD="${TMP}/todo_note"
	mkdir -p "${BACKUP_DIR}"
	# The fake journal prints whatever the test put in journal.txt.
	printf '#!/bin/bash\ncat "%s/journal.txt"\n' "${TMP}" >"${JOURNAL_CMD}"
	printf '#!/bin/bash\necho "$*" >>"%s/notify.log"\n' "${TMP}" >"${NOTIFY_CMD}"
	# The fake todo CLI logs its args (and stdin), answers --search from
	# search.txt and prints a new id otherwise.
	cat >"${TODO_NOTE_CMD}" <<EOF
#!/bin/bash
echo "ARGS \$*" >>"${TMP}/todo.log"
case "\$1" in
  --search) cat "${TMP}/search.txt" 2>/dev/null ;;
  --set-text) cat >"${TMP}/todo_stdin.txt" ;;
  *) cat >"${TMP}/todo_stdin.txt"; echo abcd1234 ;;
esac
EOF
	chmod +x "${JOURNAL_CMD}" "${NOTIFY_CMD}" "${TODO_NOTE_CMD}"
}

teardown() {
	rm -rf "${TMP}"
}

# `! grep` does not fail a bats test (bash exempts `!` from errexit).
refute_grep() {
	if grep -q "$1" "$2"; then
		echo "unexpected match for '$1' in $2" >&2
		return 1
	fi
}

journal() {
	printf '%s\n' "$@" >"${TMP}/journal.txt"
}

@test "NO_SESSION: prompt names the seed script, notifies, logs" {
	journal "x ERROR firebase_backup: FAILED NO_SESSION no stored Firebase session"
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	grep -q '^# Fix: Firebase daily backup failed (NO_SESSION)' "${PROMPT_FILE}"
	grep -q 'seed_firebase_backup_session.sh' "${PROMPT_FILE}"
	grep -q 'last good snapshot: `none`' "${PROMPT_FILE}"
	grep -q 'critical Firebase backup FAILED (NO_SESSION)' "${TMP}/notify.log"
	grep -q 'FAILED class=NO_SESSION' "${STATE_DIR}/failures.log"
}

@test "each tagged class is classified" {
	local tag
	for tag in AUTH SHRINK EMPTY NETWORK HTTP VERIFY; do
		journal "x ERROR firebase_backup: FAILED ${tag} something"
		run "${SCRIPT}"
		[ "${status}" -eq 0 ]
		grep -q "failed (${tag})" "${PROMPT_FILE}"
	done
}

@test "SHRINK prompt forbids weakening the gate" {
	journal "x ERROR firebase_backup: FAILED SHRINK namespaces gone: todo-sync"
	run "${SCRIPT}"
	grep -q 'Never "fix" this by weakening the gate' "${PROMPT_FILE}"
}

@test "import errors and untagged crashes" {
	journal "ModuleNotFoundError: No module named 'crdt_sync'"
	run "${SCRIPT}"
	grep -q 'failed (IMPORT)' "${PROMPT_FILE}"
	grep -q 'pip install --user' "${PROMPT_FILE}"

	journal "Killed"
	run "${SCRIPT}"
	grep -q 'failed (UNKNOWN)' "${PROMPT_FILE}"
	grep -q 'python3 -m firebase_backup.backup' "${PROMPT_FILE}"
}

@test "tokens are scrubbed from the prompt and the failure log" {
	journal "GET https://db/.json?auth=eyJhbGci.eyJzdWIi.c2lnbmF0dXJl&ns=x failed" \
		"bare eyJaaa.bbb.ccc token"
	run "${SCRIPT}"
	refute_grep 'eyJ' "${PROMPT_FILE}"
	refute_grep 'eyJ' "${STATE_DIR}/failures.log"
	grep -q 'auth=<redacted>' "${PROMPT_FILE}"
	grep -q '<redacted-jwt>' "${PROMPT_FILE}"
}

@test "last good snapshot ignores pre-restore files and picks the newest" {
	touch "${BACKUP_DIR}/kuhy-syncs-2026-09-25T000000Z.json.gz"
	touch "${BACKUP_DIR}/kuhy-syncs-2026-09-26T000000Z.json.gz"
	touch "${BACKUP_DIR}/kuhy-syncs-2026-09-27T000000Z-pre-restore.json.gz"
	journal "FAILED EMPTY"
	run "${SCRIPT}"
	grep -q 'kuhy-syncs-2026-09-26T000000Z.json.gz`' "${PROMPT_FILE}"
}

@test "failures append to the log; the prompt keeps only the latest" {
	journal "x FAILED AUTH one"
	run "${SCRIPT}"
	journal "x FAILED HTTP two"
	run "${SCRIPT}"
	[ "$(grep -c '^=====' "${STATE_DIR}/failures.log")" -eq 2 ]
	grep -q 'failed (HTTP)' "${PROMPT_FILE}"
	refute_grep 'failed (AUTH)' "${PROMPT_FILE}"
}

@test "a broken notify-send does not mask the prompt" {
	printf '#!/bin/bash\necho "no dbus" >&2\nexit 1\n' >"${NOTIFY_CMD}"
	journal "x FAILED NETWORK down"
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ -f "${PROMPT_FILE}" ]
	grep -q 'no dbus' "${STATE_DIR}/failures.log"
}

@test "files a new high-priority task for this repo with the prompt as text" {
	journal "x FAILED AUTH revoked"
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	grep -q 'ARGS --repo kuhyx/dufs-cloud --new-note --by claude --priority high --done-check' "${TMP}/todo.log"
	cmp -s "${PROMPT_FILE}" "${TMP}/todo_stdin.txt"
	grep -q 'Fix prompt: todo task abcd1234' "${TMP}/notify.log"
}

@test "an open task is updated in place, not duplicated" {
	printf 'deadbeef\ttodo\thigh\tkuhyx/dufs-cloud\t# Fix: Firebase daily backup failed (AUTH)\tclaude\n' >"${TMP}/search.txt"
	journal "x FAILED HTTP 500"
	run "${SCRIPT}"
	grep -q 'ARGS --set-text deadbeef' "${TMP}/todo.log"
	refute_grep 'ARGS --repo' "${TMP}/todo.log"
	grep -q 'failed (HTTP)' "${TMP}/todo_stdin.txt"
}

@test "a failing todo CLI keeps the local prompt and says so" {
	printf '#!/bin/bash\necho "sync down" >&2\nexit 1\n' >"${TODO_NOTE_CMD}"
	journal "x FAILED NETWORK down"
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ -f "${PROMPT_FILE}" ]
	grep -q 'filing the todo task FAILED' "${TMP}/notify.log"
	grep -q 'sync down' "${STATE_DIR}/failures.log"
}

@test "a huge journal keeps the prompt small and the full excerpt in the log" {
	local i lines=()
	for i in $(seq 1 200); do lines+=("line ${i} $(printf 'x%.0s' $(seq 1 150))"); done
	lines+=("x FAILED SHRINK namespaces gone: tail-marker")
	journal "${lines[@]}"
	run "${SCRIPT}"
	[ "$(wc -c <"${PROMPT_FILE}")" -lt 8000 ]
	grep -q 'tail-marker' "${PROMPT_FILE}"
	grep -q 'line 1 ' "${STATE_DIR}/failures.log"
	refute_grep 'line 1 ' "${PROMPT_FILE}"
}

@test "never writes a TODO*.md into the repo" {
	unset PROMPT_FILE
	journal "x FAILED EMPTY"
	run "${SCRIPT}"
	[ -f "${STATE_DIR}/fix-prompt.md" ]
	[ ! -e "${BATS_TEST_DIRNAME}/../../prompts" ]
}

@test "the repo's shared note is never rewritten, even if its body matches" {
	printf 'aaaa1111\ttodo\tmedium\tkuhyx/dufs-cloud\tdufs-cloud todos\tclaude\n' >"${TMP}/search.txt"
	journal "x FAILED AUTH revoked"
	run "${SCRIPT}"
	refute_grep 'set-text' "${TMP}/todo.log"
	grep -q 'ARGS --repo kuhyx/dufs-cloud --new-note' "${TMP}/todo.log"
}
