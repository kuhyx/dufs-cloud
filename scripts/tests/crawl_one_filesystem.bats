#!/usr/bin/env bats
# The jobs that crawl the cloud must stay off the mounted Google Drive folder:
# reading a file there downloads it.

SCRIPTS="${BATS_TEST_DIRNAME}/.."

@test "the media index leaves out a mounted folder" {
	command -v fd >/dev/null || skip "no fd here"
	unshare -rm true 2>/dev/null || skip "no user namespaces here"
	mkdir -p "$BATS_TEST_TMPDIR/cloud/Google Drive"
	touch "$BATS_TEST_TMPDIR/cloud/own.jpg"
	run unshare -rm bash -c '
		mount -t tmpfs none "$1/Google Drive" && touch "$1/Google Drive/far.jpg"
		VIDEO_RE="[.]mp4$" IMAGE_RE="[.]jpg$"; . "$2/lib/media_index_probe.sh"
		collect_media "$1"; printf "%s\n" "${media[@]}"
	' _ "$BATS_TEST_TMPDIR/cloud" "$SCRIPTS"
	[[ "$output" == *"own.jpg"* ]]
	[[ "$output" != *"far.jpg"* ]]
}

@test "every crawl of the cloud stays on one filesystem" {
	for f in extract_subtitles generate_dash_streams generate_thumbnails generate_video_proxies; do
		grep -q -- '"${FD_ARGS\[@\]}" --type f --one-file-system' "$SCRIPTS/$f.sh"
	done
}
