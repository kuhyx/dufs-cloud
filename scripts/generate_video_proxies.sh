#!/bin/bash
# generate_video_proxies.sh — generate browser-safe MP4 proxies for videos
# that would otherwise fail to play in the web gallery: browsers cannot
# reliably play arbitrary MKV/AVI/etc. *containers* via <video> even when the
# codecs inside are fine, and they do not decode AC3/DTS-family audio (common
# in videos muxed for TVs/home theatre — e.g. Google Drive phone backups with
# AC3 audio).
#
# These are for the WEB client only. The Flutter app plays the original file
# via libmpv, which handles those containers and codecs natively — and must,
# because the proxy below maps only the first video and audio stream, so every
# embedded subtitle track is dropped from it.
#
# Tier 1 (default, cheap): for videos whose audio codec is in a known-broken
# set, remux to MP4 copying the video stream as-is and transcoding ONLY the
# audio track to AAC. No video re-encode, so this stays fast at scale.
#
# Tier 2 (--force-remux-container, opt-in): also container-remux videos
# whose audio/video codecs are already fine but whose raw non-mp4/webm
# container might still not play in some browsers. Still stream-copy only
# (no re-encode) — just widens the container-safety net. Not run by default
# because it would touch every non-mp4/webm video in the library.
#
# Tier 3 (--re-encode, opt-in, EXPENSIVE): re-encode the video stream to H.264
# for codecs no browser decodes in any container (HEVC, MPEG-4 ASP, VC-1).
# Remuxing cannot help these — the stream itself is undecodable — so this is
# the only way to make them play in the web client, at minutes of CPU per file
# and a much larger proxy. Measured with canPlayType() on this host, not
# assumed: AV1 and VP8 play fine and are deliberately NOT on the list.
#
# Corrupted/unreadable files (ffprobe exits non-zero) are logged and
# skipped — no proxy can fix a bad download.
#
# Output mirrors `.thumbs/`: $CLOUD_ROOT/.proxies/<relpath>.mp4
# (idempotent: skipped if the proxy is newer than the source).
#
# CLOUD_ROOT comes from the dufs serve-path (~/.config/dufs/dufs.yaml), else
# ~/cloud. Usage:
#   generate_video_proxies.sh [--force-remux-container] [--re-encode] [ROOT_DIR]

set -euo pipefail

log() { printf '[video-proxies] %s\n' "$*" >&2; }

FORCE_REMUX=0
RE_ENCODE=0
ROOT_ARG=""
for arg in "$@"; do
	case "$arg" in
	--force-remux-container) FORCE_REMUX=1 ;;
	--re-encode) RE_ENCODE=1 ;;
	*) ROOT_ARG="$arg" ;;
	esac
done
readonly FORCE_REMUX
readonly RE_ENCODE

CLOUD_ROOT="${CLOUD_ROOT:-}"
if [[ -z "$CLOUD_ROOT" && -f "$HOME/.config/dufs/dufs.yaml" ]]; then
	CLOUD_ROOT="$(sed -nE 's/^serve-path:[[:space:]]*//p' "$HOME/.config/dufs/dufs.yaml" | head -1)"
fi
CLOUD_ROOT="${CLOUD_ROOT:-$HOME/data/cloud}"
ROOT="${ROOT_ARG:-$CLOUD_ROOT}"
readonly PROXIES="$CLOUD_ROOT/.proxies"

FD="$(command -v fd || command -v fdfind || true)"
[[ -n "$FD" ]] || { log "ERROR: fd (fd-find) not installed"; exit 1; }
command -v ffmpeg >/dev/null || { log "ERROR: ffmpeg not installed"; exit 1; }
command -v ffprobe >/dev/null || { log "ERROR: ffprobe not installed"; exit 1; }
command -v jq >/dev/null || { log "ERROR: jq not installed"; exit 1; }

readonly VID_EXTS=(mp4 avi mkv mov wmv flv webm m4v 3gp ogv mpg mpeg mts m2ts vob)
readonly SAFE_CONTAINER_EXTS=(mp4 webm)
readonly BAD_AUDIO_CODECS=(ac3 eac3 dts dts-hd truehd mp2)
# Audio the Flutter app's libmpv build cannot decode at all. Verified against
# the shipped library: `ff_ac3_decoder`, `ff_eac3_decoder` and `ff_dca_decoder`
# are present in lib/*/libmpv.so, `ff_truehd_decoder` and `ff_mlp_decoder` are
# not — so a TrueHD file shows picture and plays silence. Those get a second,
# app-only proxy below (see APP_PROXY_SUFFIX).
readonly UNDECODABLE_AUDIO_CODECS=(truehd mlp)
# Video codecs this host's Chromium cannot decode in ANY container. Measured
# with canPlayType(), not assumed — AV1 and VP8 were on this list until the
# probe said "probably" for both, and only HEVC/MPEG-4-ASP/VC-1 actually fail:
#   mkv hevc/mpeg4/vc1 -> ""   mkv h264/av1/vp8 -> "probably"
# Unlike the audio cases above these cannot be fixed by remuxing; the video
# stream itself must be re-encoded, which is why it is opt-in (--re-encode).
readonly UNPLAYABLE_VIDEO_CODECS=(hevc h265 mpeg4 msmpeg4v3 wmv3 vc1)
# Matroska, not MP4, because the app-side proxy exists to keep the file
# playable *without* giving up the embedded ASS subtitle tracks — and MP4
# cannot carry ASS.
readonly APP_PROXY_SUFFIX=.app.mkv
FD_ARGS=()
for e in "${VID_EXTS[@]}"; do FD_ARGS+=(-e "$e"); done

STATE_DIR="${THUMB_STATE:-$HOME/.local/state/media-cloud-sync}"
mkdir -p "$STATE_DIR" "$PROXIES"
exec 9>"$STATE_DIR/video-proxies.lock"
flock -n 9 || { log "another video-proxy run is in progress — skipping"; exit 0; }

readonly REPORT="$STATE_DIR/video-proxies-failures.log"
: >"$REPORT"

is_safe_container() {
	local ext="${1##*.}"
	ext="${ext,,}"
	for s in "${SAFE_CONTAINER_EXTS[@]}"; do [[ "$ext" == "$s" ]] && return 0; done
	return 1
}

is_bad_audio() {
	local codec="$1"
	for b in "${BAD_AUDIO_CODECS[@]}"; do [[ "$codec" == "$b" ]] && return 0; done
	return 1
}

is_undecodable_audio() {
	local codec="$1"
	for b in "${UNDECODABLE_AUDIO_CODECS[@]}"; do [[ "$codec" == "$b" ]] && return 0; done
	return 1
}

# Whether an existing proxy was built by the current version of this script.
#
# Checked by comparing stream counts against the source rather than by stamping
# a version somewhere: proxies made before the multi-audio fix carry exactly one
# audio track, and the artifact itself is the honest record of what it contains.
# Without this, every existing proxy is newer than its source and would be
# skipped forever, so the fix would silently reach nothing.
proxy_is_current() {
	local dst="$1" src_tracks="$2" have
	have="$(ffprobe -v error -select_streams a -show_entries stream=index \
		-of csv=p=0 "$dst" 2>/dev/null | grep -c . || true)"
	[[ "$have" -ge "$src_tracks" ]]
}

is_unplayable_video() {
	local codec="$1"
	for b in "${UNPLAYABLE_VIDEO_CODECS[@]}"; do [[ "$codec" == "$b" ]] && return 0; done
	return 1
}

# Transcode only the audio into a Matroska copy, keeping every video and
# subtitle stream as-is. Used when the app could not otherwise produce sound.
make_app_proxy() {
	local src="$1" dst="$2"
	mkdir -p "$(dirname "$dst")"
	ffmpeg -y -loglevel error -i "$src" \
		-map 0:v -map 0:a? -map 0:s? \
		-c:v copy -c:s copy -c:a aac -b:a 192k \
		"$dst" </dev/null 2>/dev/null
}

made=0 skipped=0 corrupted=0 failed=0
while IFS= read -r src; do
	[[ -f "$src" ]] || continue
	rel="${src#"$CLOUD_ROOT"}"
	dst="$PROXIES${rel}.mp4"
	# Deliberately no early "the .mp4 is current, skip the probe" shortcut:
	# it would also skip the app proxy below, so deleting just that artifact
	# would never regenerate it. The shortcut only ever fired for files that
	# already have a proxy — a handful — so probing them costs nothing.

	if ! probe="$(ffprobe -v error -print_format json \
		-show_entries stream=codec_type,codec_name \
		"$src" 2>/dev/null)"; then
		log "corrupted, skipping: $src"
		printf '%s\n' "$src" >>"$REPORT"
		corrupted=$((corrupted + 1))
		continue
	fi

	audio_codec="$(jq -r \
		'[.streams[]? | select(.codec_type=="audio") | .codec_name][0] // empty' \
		<<<"$probe")"
	video_codec="$(jq -r \
		'[.streams[]? | select(.codec_type=="video") | .codec_name][0] // empty' \
		<<<"$probe")"

	# The app plays originals, so it only needs an artifact when the audio is
	# undecodable for it; that artifact keeps the subtitle tracks.
	if [[ -n "$audio_codec" ]] && is_undecodable_audio "$audio_codec"; then
		app_dst="$PROXIES${rel}${APP_PROXY_SUFFIX}"
		if [[ -f "$app_dst" && "$app_dst" -nt "$src" ]]; then
			:
		elif make_app_proxy "$src" "$app_dst"; then
			made=$((made + 1))
		else
			log "ffmpeg failed (app proxy): $src"
			printf '%s\n' "$src" >>"$REPORT"
			failed=$((failed + 1))
		fi
	fi

	needs_proxy=0
	audio_args=(-c:a copy)
	video_args=(-c:v copy)
	if [[ -n "$audio_codec" ]] && is_bad_audio "$audio_codec"; then
		needs_proxy=1
		audio_args=(-c:a aac -b:a 192k)
	elif ((FORCE_REMUX)) && ! is_safe_container "$src"; then
		needs_proxy=1
	fi

	# The expensive tier: re-encoding the video stream, minutes per file rather
	# than seconds, so it never runs unless asked for. Audio is normalised to
	# AAC at the same time — a file needing a video re-encode gains nothing from
	# keeping an audio codec the browser may also refuse.
	if ((RE_ENCODE)) && [[ -n "$video_codec" ]] && is_unplayable_video "$video_codec"; then
		needs_proxy=1
		video_args=(-c:v libx264 -preset medium -crf 20 -pix_fmt yuv420p)
		audio_args=(-c:a aac -b:a 192k)
	fi
	src_audio_tracks="$(jq -r \
		'[.streams[]? | select(.codec_type=="audio")] | length' <<<"$probe")"
	if ((!needs_proxy)) || { [[ -f "$dst" && "$dst" -nt "$src" ]] &&
		proxy_is_current "$dst" "$src_audio_tracks"; }; then
		skipped=$((skipped + 1))
		continue
	fi

	mkdir -p "$(dirname "$dst")"
	# Every audio track, not just the first: this library is dual-audio anime,
	# and mapping 0:a:0 silently forced the English dub while the Japanese
	# track existed in the source and in the app proxy. MP4 carries multiple
	# AAC tracks, and audio here is already AAC, so the extra tracks are a
	# stream copy in the remux tiers and one cheap AAC encode each otherwise.
	if ffmpeg -y -loglevel error -i "$src" -map 0:v:0 -map 0:a? \
		"${video_args[@]}" "${audio_args[@]}" -movflags +faststart \
		"$dst" </dev/null 2>/dev/null; then
		made=$((made + 1))
	else
		log "ffmpeg failed: $src"
		printf '%s\n' "$src" >>"$REPORT"
		failed=$((failed + 1))
	fi
done < <("$FD" "${FD_ARGS[@]}" --type f --one-file-system \
	--exclude .thumbs --exclude .proxies --exclude _thumbs \
	. "$ROOT" 2>/dev/null || true)

log "done: $made made, $skipped current/skipped, $corrupted corrupted, $failed failed → $PROXIES"
((corrupted > 0 || failed > 0)) && log "see $REPORT for the list"
exit 0
