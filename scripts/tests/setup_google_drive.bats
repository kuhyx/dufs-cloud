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
	SHARED="$CLOUD_ROOT/Google Drive (shared)"
	UNITS="$T/config/systemd/user"
	UNIT="$UNITS/dufs-google-drive.service"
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
# The folder of the unit named last, as its ExecStart gives it.
mount="$(sed -n 's/^ExecStart=[^"]*"\([^"]*\)".*/\1/p' "$XDG_CONFIG_HOME/systemd/user/${!#}" 2>/dev/null)"
case "$*" in
*restart*) [[ "${!#}" == "$(cat "$T/mount-fails" 2>/dev/null)" ]] || echo "$mount" >>"$T/mounted" ;;
*disable*) grep -vxF "$mount" "$T/mounted" >"$T/left"; mv "$T/left" "$T/mounted" ;;
esac
F
	printf '#!/bin/bash\ngrep -qxF "$2" "$T/mounted" 2>/dev/null\n' >"$T/bin/mountpoint"
	printf '#!/bin/bash\n' >"$T/bin/fusermount3"
	chmod +x "$T/bin/"*
	export PATH="$T/bin:$PATH"
}

@test "the first run signs in read-only and mounts both folders" {
	run "$SCRIPT"
	[ "$status" -eq 0 ]
	grep -q 'config create gdrive drive scope=drive.readonly client_id=ID client_secret=SECRET' "$T/calls"
	grep -qF "ExecStart=/usr/bin/rclone mount gdrive: \"$MOUNT\" --read-only" "$UNIT"
	grep -qF "ExecStart=/usr/bin/rclone mount gdrive,shared_with_me: \"$SHARED\" --read-only" "$UNITS/dufs-google-drive-shared.service"
	# The fast listing misses most of the shared files.
	[ "$(grep -l '^ExecStart=.* --disable ListR ' "$UNITS"/*.service | wc -l)" -eq 2 ]
	run ! grep -rqE '__[A-Z]+__' "$UNITS"
	[ "$(cat "$T/mounted")" = "$MOUNT"$'\n'"$SHARED" ]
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
	for unit in dufs-google-drive dufs-google-drive-shared; do
		echo "$unit.service" >"$T/mount-fails"
		rm -f "$T/mounted"
		run "$SCRIPT"
		[ "$status" -eq 1 ]
		[[ "$output" == *"not mounted"*"-u $unit.service"* ]]
	done
}

@test "no Google registration is an error" {
	rm "$T/client.json"
	run "$SCRIPT"
	[ "$status" -eq 1 ]
	[[ "$output" == *"no Google client registration"* ]]
}

@test "--remove takes out the folders, the units and the sign-in" {
	"$SCRIPT"
	run "$SCRIPT" --remove
	[ "$status" -eq 0 ]
	[ -z "$(ls -A "$CLOUD_ROOT")" ]
	[ -z "$(ls -A "$UNITS")" ]
	[ ! -e "$T/remote" ]
}

@test "an unknown option is an error" {
	run "$SCRIPT" --nope
	[ "$status" -eq 1 ]
}
