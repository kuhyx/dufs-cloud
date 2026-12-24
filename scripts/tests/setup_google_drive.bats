#!/usr/bin/env bats
# setup_google_drive.sh against fake rclone, systemctl and mountpoint: the
# fakes keep their state as files in $T.

bats_require_minimum_version 1.5.0

setup() {
	T="$BATS_TEST_TMPDIR"
	SCRIPT="$BATS_TEST_DIRNAME/../setup_google_drive.sh"
	export T CLOUD_ROOT="$T/cloud" XDG_CONFIG_HOME="$T/config"
	export GOOGLE_CLIENT_JSON="$T/client.json"
	MOUNT="$CLOUD_ROOT/Google Drive"
	UNIT="$T/config/systemd/user/dufs-google-drive.service"
	mkdir -p "$T/bin" "$CLOUD_ROOT"
	echo '{"installed":{"client_id":"ID","client_secret":"SECRET"}}' >"$T/client.json"
	cat >"$T/bin/rclone" <<'F'
#!/bin/bash
echo "rclone $*" >>"$T/calls"
case "$1 ${2:-}" in
listremotes*) [[ ! -e $T/remote ]] || echo gdrive: ;;
"config create") touch "$T/remote" "$T/signed-in" ;;
"config reconnect") touch "$T/signed-in" ;;
"config delete") rm -f "$T/remote" "$T/signed-in" ;;
lsd*) [[ -e $T/signed-in ]] ;;
esac
F
	cat >"$T/bin/systemctl" <<'F'
#!/bin/bash
echo "systemctl $*" >>"$T/calls"
case "$*" in
*restart*) [[ -e $T/mount-fails ]] || touch "$T/mounted" ;;
*disable*) rm -f "$T/mounted" ;;
esac
F
	printf '#!/bin/bash\n[[ -e $T/mounted ]]\n' >"$T/bin/mountpoint"
	printf '#!/bin/bash\n' >"$T/bin/fusermount3"
	chmod +x "$T/bin/"*
	export PATH="$T/bin:$PATH"
}

@test "the first run signs in read-only and mounts the folder" {
	run "$SCRIPT"
	[ "$status" -eq 0 ]
	grep -q 'config create gdrive drive scope=drive.readonly client_id=ID client_secret=SECRET' "$T/calls"
	grep -qF "ExecStart=/usr/bin/rclone mount gdrive: \"$MOUNT\" --read-only" "$UNIT"
	run ! grep -q __MOUNT__ "$UNIT"
	[ -d "$MOUNT" ]
}

@test "a second run asks Google nothing" {
	"$SCRIPT"
	: >"$T/calls"
	run "$SCRIPT"
	[ "$status" -eq 0 ]
	run ! grep -qE 'config (create|reconnect)' "$T/calls"
}

@test "an ended sign-in is renewed, not made anew" {
	touch "$T/remote"
	run "$SCRIPT"
	[ "$status" -eq 0 ]
	grep -q 'config reconnect gdrive:' "$T/calls"
	run ! grep -q 'config create' "$T/calls"
}

@test "files already in the folder stop the mount from hiding them" {
	mkdir -p "$MOUNT"
	touch "$MOUNT/mine.txt"
	run "$SCRIPT"
	[ "$status" -eq 1 ]
	[[ "$output" == *"holds files of its own"* ]]
	[ ! -e "$T/mounted" ]
}

@test "a mount that does not come up is an error" {
	touch "$T/mount-fails"
	run "$SCRIPT"
	[ "$status" -eq 1 ]
	[[ "$output" == *"not mounted"* ]]
}

@test "no Google registration is an error" {
	rm "$T/client.json"
	run "$SCRIPT"
	[ "$status" -eq 1 ]
	[[ "$output" == *"no Google client registration"* ]]
}

@test "--remove takes out the folder, the unit and the sign-in" {
	"$SCRIPT"
	run "$SCRIPT" --remove
	[ "$status" -eq 0 ]
	[ ! -e "$MOUNT" ]
	[ ! -e "$UNIT" ]
	[ ! -e "$T/remote" ]
}

@test "an unknown option is an error" {
	run "$SCRIPT" --nope
	[ "$status" -eq 1 ]
}
