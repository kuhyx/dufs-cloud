#!/usr/bin/env bats
# Tests for scripts/sync_media_to_cloud.sh: videos move into the cloud and take
# their subtitles along, renamed so the web player's sidecar lookup pairs them.

SCRIPT="${BATS_TEST_DIRNAME}/../sync_media_to_cloud.sh"

setup() {
	command -v fd >/dev/null || command -v fdfind >/dev/null || skip "fd not installed"
	TMP="$(mktemp -d)"
	export HOME="${TMP}"
	export CLOUD_ROOT="${TMP}/cloud"
	export MEDIA_SYNC_STATE="${TMP}/state"
	DL="${TMP}/Downloads"
	mkdir -p "${DL}"
}

teardown() {
	rm -rf "${TMP}"
}

# make <path> [content]: create a file old enough to pass the quiesce window.
make() {
	mkdir -p "$(dirname "$1")"
	printf '%s' "${2:-x}" >"$1"
	touch -d '2026-08-01 12:00' "$1"
}

media() { printf '%s' "${CLOUD_ROOT}/Media/2026/08"; }

@test "a release folder's oddly named .srt follows its video, tagged by language" {
	make "${DL}/Leben (2006) [X]/Das Leben der Anderen .m4v"
	make "${DL}/Leben (2006) [X]/Das Leben der Anderen - ENG .srt" subs
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ -f "$(media)/Das Leben der Anderen .m4v" ]
	[ -f "$(media)/Das Leben der Anderen .eng.srt" ]
	[ ! -e "${DL}/Leben (2006) [X]/Das Leben der Anderen - ENG .srt" ]
}

@test "a same-stem .srt keeps its exact name" {
	make "${DL}/Avengers/The.Avengers.2012.YIFY.mp4"
	make "${DL}/Avengers/The.Avengers.2012.YIFY.srt" subs
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ -f "$(media)/The.Avengers.2012.YIFY.srt" ]
}

@test "Subs/ folder subtitles move, SDH kept distinct" {
	make "${DL}/Sully 2016/Sully 2016.mkv"
	make "${DL}/Sully 2016/Subs/English.srt" a
	make "${DL}/Sully 2016/Subs/English(SDH).srt" b
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ "$(cat "$(media)/Sully 2016.eng.srt")" = a ]
	[ "$(cat "$(media)/Sully 2016.eng-sdh.srt")" = b ]
}

@test "episodes claim only their own Subs/<stem>/ and prefixed subtitles" {
	make "${DL}/Show S01/Show - 1.mkv" v1
	make "${DL}/Show S01/Show - 10.mkv" v10
	make "${DL}/Show S01/Show - 1.pol.ass" p1
	make "${DL}/Show S01/Show - 10.pol.ass" p10
	make "${DL}/Show S01/Subs/Show - 1/2_English.srt" e1
	make "${DL}/Show S01/Subs/Show - 10/2_English.srt" e10
	make "${DL}/Show S01/English.srt" ambiguous
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ "$(cat "$(media)/Show - 1.pol.ass")" = p1 ]
	[ "$(cat "$(media)/Show - 10.pol.ass")" = p10 ]
	[ "$(cat "$(media)/Show - 1.eng.srt")" = e1 ]
	[ "$(cat "$(media)/Show - 10.eng.srt")" = e10 ]
	# Two videos shared the folder, so an untagged sub belongs to neither.
	[ -f "${DL}/Show S01/English.srt" ]
}

@test "loose videos in Downloads root do not grab unrelated subtitles" {
	make "${DL}/clip.mp4"
	make "${DL}/Other.Movie.srt"
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ -f "$(media)/clip.mp4" ]
	[ -f "${DL}/Other.Movie.srt" ]
}

@test "subtitles follow a renamed (collision-suffixed) video" {
	make "$(media)/Movie.mp4" different-and-longer
	make "${DL}/Movie/Movie.mp4" new
	make "${DL}/Movie/Movie.srt" subs
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ -f "$(media)/Movie_1.mp4" ]
	[ "$(cat "$(media)/Movie_1.srt")" = subs ]
}

@test "subtitles still move when the video is a duplicate already in the cloud" {
	make "$(media)/Movie.mp4" same
	make "${DL}/Movie/Movie.mp4" same
	make "${DL}/Movie/Movie.srt" subs
	run "${SCRIPT}"
	[ "${status}" -eq 0 ]
	[ ! -e "${DL}/Movie/Movie.mp4" ]
	[ "$(cat "$(media)/Movie.srt")" = subs ]
}
