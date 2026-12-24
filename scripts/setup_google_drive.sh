#!/bin/bash
# setup_google_drive.sh — show Google Drive as a read-only folder of the cloud.
#
# Signs rclone in to Google Drive (remote "gdrive", scope drive.readonly: it
# can read every file and change none) and installs the --user unit
# dufs-google-drive, which mounts it at "<cloud>/Google Drive". The first run
# opens the browser for Google's question; the token stays in rclone.conf on
# this PC. Proves the folder is mounted. Idempotent; no sudo.
#
# Usage:
#   scripts/setup_google_drive.sh            Install / update
#   scripts/setup_google_drive.sh --remove   Take the folder out, forget the sign-in
#   scripts/setup_google_drive.sh -h         Show help

set -euo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
readonly HERE
readonly REMOTE="gdrive"
readonly UNIT="dufs-google-drive.service"
readonly UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
readonly MOUNT="${CLOUD_ROOT:-$HOME/data/cloud}/Google Drive"
# The "Desktop app" registration at Google that kuhy's own apps share.
readonly CLIENT="${GOOGLE_CLIENT_JSON:-$HOME/.config/crdt-sync/desktop_client.json}"

log() { printf '[google-drive] %s\n' "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

sign_in() {
	if ! grep -qx "$REMOTE:" <<<"$(rclone listremotes)"; then
		[[ -r "$CLIENT" ]] || die "no Google client registration at $CLIENT"
		log "say yes to Google in the browser window"
		rclone config create "$REMOTE" drive scope=drive.readonly \
			client_id="$(jq -er .installed.client_id "$CLIENT")" \
			client_secret="$(jq -er .installed.client_secret "$CLIENT")" >/dev/null
	elif ! rclone lsd "$REMOTE:" >/dev/null 2>&1; then
		log "the sign-in no longer works: say yes to Google again"
		rclone config reconnect "$REMOTE:" --auto-confirm
	fi
	rclone lsd "$REMOTE:" >/dev/null || die "Google Drive does not answer"
}

install_mount() {
	mkdir -p "$UNIT_DIR"
	if ! mountpoint -q "$MOUNT"; then
		mkdir -p "$MOUNT"
		[[ -z "$(ls -A "$MOUNT")" ]] || die "$MOUNT holds files of its own"
	fi
	sed "s|__MOUNT__|$MOUNT|g" "$HERE/systemd/$UNIT" >"$UNIT_DIR/$UNIT"
	systemctl --user daemon-reload
	systemctl --user enable "$UNIT" >/dev/null
	systemctl --user restart "$UNIT"
	mountpoint -q "$MOUNT" || die "not mounted; see: journalctl --user -u $UNIT"
}

remove() {
	systemctl --user disable --now "$UNIT" || true
	rm -f "$UNIT_DIR/$UNIT"
	systemctl --user daemon-reload
	mountpoint -q "$MOUNT" && die "$MOUNT is still mounted"
	[[ ! -d "$MOUNT" ]] || rmdir "$MOUNT"
	rclone config delete "$REMOTE"
	log "removed"
}

main() {
	case "${1:-}" in
	-h | --help) sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; return ;;
	--remove) remove; return ;;
	"") ;;
	*) die "unknown option: $1 (see --help)" ;;
	esac
	local tool
	for tool in rclone jq fusermount3; do
		command -v "$tool" >/dev/null || die "$tool is not installed"
	done
	sign_in
	install_mount
	log "Google Drive is in the cloud: $MOUNT"
}

main "$@"
