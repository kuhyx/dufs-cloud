#!/bin/bash
# setup_google_drive.sh — show Google Drive as read-only folders of the cloud.
#
# Signs rclone in to Google Drive (remote "gdrive", scope drive.readonly: it
# can read every file and change none) and installs two --user units:
# dufs-google-drive mounts the Drive at "<cloud>/Google Drive", and
# dufs-google-drive-shared mounts its "Shared with me" at
# "<cloud>/Google Drive (shared)". The first run opens the browser for
# Google's question; the token stays in rclone.conf on this PC. Proves both
# folders are mounted. Idempotent; no sudo.
#
# Anyone can share a file with you, so setup_share_links.sh has Caddy sandbox
# the pages of the shared folder: they cannot run as the signed-in user.
#
# Usage:
#   scripts/setup_google_drive.sh            Install / update
#   scripts/setup_google_drive.sh --remove   Take the folders out, forget the sign-in
#   scripts/setup_google_drive.sh -h         Show help

set -euo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
readonly HERE
readonly REMOTE="gdrive"
readonly TEMPLATE="$HERE/systemd/dufs-google-drive.service"
readonly UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
readonly CLOUD="${CLOUD_ROOT:-$HOME/data/cloud}"
# unit | what rclone mounts | folder of the cloud
readonly FOLDERS=(
	"dufs-google-drive.service|$REMOTE:|Google Drive"
	"dufs-google-drive-shared.service|$REMOTE,shared_with_me:|Google Drive (shared)"
)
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
	local unit="$1" source="$2" mount="$CLOUD/$3"
	mkdir -p "$UNIT_DIR"
	if ! mountpoint -q "$mount"; then
		mkdir -p "$mount"
		[[ -z "$(ls -A "$mount")" ]] || die "$mount holds files of its own"
	fi
	sed -e "s|__MOUNT__|$mount|g" -e "s|__SOURCE__|$source|g" "$TEMPLATE" >"$UNIT_DIR/$unit"
	systemctl --user daemon-reload
	systemctl --user enable "$unit" >/dev/null
	systemctl --user restart "$unit"
	mountpoint -q "$mount" || die "$mount is not mounted; see: journalctl --user -u $unit"
	log "in the cloud: $mount"
}

remove_mount() {
	local unit="$1" mount="$CLOUD/$3"
	systemctl --user disable --now "$unit" || true
	rm -f "$UNIT_DIR/$unit"
	systemctl --user daemon-reload
	! mountpoint -q "$mount" || die "$mount is still mounted"
	[[ ! -d "$mount" ]] || rmdir "$mount"
}

# each_folder <command>: run it with the unit, source and folder of each.
each_folder() {
	local folder unit source name
	for folder in "${FOLDERS[@]}"; do
		IFS='|' read -r unit source name <<<"$folder"
		"$1" "$unit" "$source" "$name"
	done
}

remove() {
	each_folder remove_mount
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
	each_folder install_mount
}

main "$@"
