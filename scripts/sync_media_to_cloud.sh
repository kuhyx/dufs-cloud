#!/bin/bash
# sync_media_to_cloud.sh — MOVE organized images/videos into the dufs cloud,
# unzipped and browsable, so they're viewable from anywhere (web + app) without
# duplicating them. The file LEAVES ~/Downloads and lives only in the cloud
# folder (which is on local disk and served by dufs) — so the cloud is the
# single storage; there is no separate local copy or zip duplicate.
#
# For each Downloads image/video it moves the file to $CLOUD_ROOT/Media/YYYY/MM/
# (by file mtime) with `mv`: an atomic rename on the same filesystem (instant,
# no extra disk), or a copy-then-remove-source across filesystems (mv removes
# the source only after a successful copy, so an interruption never loses data).
# The destination name is pre-checked to be free, so nothing is clobbered. Files
# modified in the last 2 minutes are skipped (they may still be downloading), as
# are files another program holds open or that start blank (see
# still_downloading). A
# file identical to one already in the cloud is de-duplicated (source removed).
# Collisions with a different file get a numeric suffix. flock-guarded.
# A video's subtitles (beside it, or in Subs/) move with it, renamed to
# "<video stem>[.lang].<ext>" so the player pairs them (see move_subtitles).
#
# CLOUD_ROOT is taken from the dufs serve-path (~/.config/dufs/dufs.yaml),
# falling back to ~/cloud. Self-contained; runs on Arch or Ubuntu.
#
# Usage: sync_media_to_cloud.sh [SOURCE_DIR ...]   (default: ~/Downloads)

set -euo pipefail

log() { printf '[media-cloud-sync] %s\n' "$*" >&2; }

readonly QUIESCE_SECONDS=120   # skip files modified within this window (still downloading)

# --- where does the cloud live? -----------------------------------------------
CLOUD_ROOT="${CLOUD_ROOT:-}"
if [[ -z "$CLOUD_ROOT" && -f "$HOME/.config/dufs/dufs.yaml" ]]; then
	CLOUD_ROOT="$(sed -nE 's/^serve-path:[[:space:]]*//p' "$HOME/.config/dufs/dufs.yaml" | head -1)"
fi
CLOUD_ROOT="${CLOUD_ROOT:-$HOME/data/cloud}"
readonly MEDIA_DEST="$CLOUD_ROOT/Media"

SOURCES=("$@")
[[ ${#SOURCES[@]} -eq 0 ]] && SOURCES=("$HOME/Downloads")

FD="$(command -v fd || command -v fdfind || true)"
[[ -n "$FD" ]] || { log "ERROR: fd (fd-find) not installed"; exit 1; }

# Same media extensions as organize_downloads.sh.
readonly EXTS=(jpg jpeg png gif bmp tiff tif webp raw cr2 nef orf arw dng heic heif \
	mp4 avi mkv mov wmv flv webm m4v 3gp ogv mpg mpeg mts m2ts vob)
FD_EXT_ARGS=()
for e in "${EXTS[@]}"; do FD_EXT_ARGS+=(-e "$e"); done

# --- subtitles travel with their video ----------------------------------------
# A release folder often carries its subtitles beside the video, or in Subs/ or
# Subs/<video stem>/. Moving only the video strands them in Downloads, so each
# moved video takes its subtitles along, renamed to "<video stem>[.tag].<ext>":
# the only shape the web player's sidecar lookup (web/src/lib/subtitles.ts)
# accepts, where the tag is read as the language.
readonly SUB_EXTS=(srt ass ssa vtt sub idx sup smi)
VIDEO_FD_ARGS=()
for e in mp4 avi mkv mov wmv flv webm m4v 3gp ogv mpg mpeg mts m2ts vob; do
	VIDEO_FD_ARGS+=(-e "$e")
done
SUB_FD_ARGS=()
for e in "${SUB_EXTS[@]}"; do SUB_FD_ARGS+=(-e "$e"); done
declare -A VIDEO_DIRS_SEEN=()

is_source_root() {  # is_source_root <dir>
	local s
	for s in "${SOURCES[@]}"; do
		[[ "$(readlink -f "$1")" == "$(readlink -f "$s")" ]] && return 0
	done
	return 1
}

# Language tag from what a subtitle's name adds beyond the video's: "- ENG ",
# "English(SDH)", "2_English", ".pol" → "eng", "eng-sdh", "eng", "pol".
sub_tag() {
	local raw="${1,,}" w out=()
	raw="${raw//[^a-z0-9]/ }"
	for w in $raw; do
		[[ "$w" =~ ^[0-9]+$ ]] && continue   # RARBG-style "2_English" numbering
		case "$w" in
			en|eng|english) w=eng ;;
			pl|pol|polish) w=pol ;;
			de|ger|deu|german) w=ger ;;
			it|ita|italian) w=ita ;;
			fr|fre|fra|french) w=fre ;;
			es|spa|spanish) w=spa ;;
			ja|jp|jpn|japanese) w=jpn ;;
		esac
		out+=("$w")
	done
	local IFS=-
	printf '%s' "${out[*]}"
}

# move_subtitles <video-src> <video-dest>: move the video's subtitles beside
# <video-dest>, named after it. Owned subtitles are those whose name starts with
# the video's stem + "." (so "Ep 1" never claims "Ep 10.srt"), those in
# Subs/<stem>/, and — when the video sits alone in its own release folder (not
# a source root) — every subtitle in that folder and its Subs/ dir.
move_subtitles() {
	local vsrc="$1" vdest="$2"
	local dir stem dstem alone=0 s sname sstem rest tag ext target n
	dir="$(dirname "$vsrc")"
	stem="$(basename "$vsrc")"; stem="${stem%.*}"
	dstem="$(basename "$vdest")"; dstem="${dstem%.*}"
	# "Alone" = no other video in the folder now, nor one moved out of it earlier
	# this run (else the last episode of a season would claim untagged subs).
	if ! is_source_root "$dir" && [[ -z "${VIDEO_DIRS_SEEN[$dir]:-}" ]] \
		&& ! grep -qvxF -- "$vsrc" < <("$FD" "${VIDEO_FD_ARGS[@]}" --type f --max-depth 1 . "$dir" 2>/dev/null); then
		alone=1
	fi
	VIDEO_DIRS_SEEN[$dir]=1
	while IFS= read -r s; do
		[[ -f "$s" ]] || continue
		sname="$(basename "$s")"; sstem="${sname%.*}"; ext="${sname##*.}"; ext="${ext,,}"
		if [[ "$sstem" == "$stem" || "$sstem" == "$stem".* ]]; then
			rest="${sstem#"$stem"}"
		elif [[ "$(basename "$(dirname "$s")")" == "$stem" ]]; then
			rest="$sstem"                      # Subs/<stem>/2_English.srt
		elif (( alone )); then
			rest="${sstem#"$stem"}"            # "X - ENG .srt", Subs/English.srt
		else
			continue
		fi
		tag="$(sub_tag "$rest")"
		target="$(dirname "$vdest")/$dstem${tag:+.$tag}.$ext"
		if [[ -e "$target" ]]; then
			if cmp -s "$s" "$target"; then rm -f "$s"; continue; fi
			n=2
			while [[ -e "$(dirname "$vdest")/$dstem.${tag:+$tag-}$n.$ext" ]]; do n=$((n + 1)); done
			target="$(dirname "$vdest")/$dstem.${tag:+$tag-}$n.$ext"
		fi
		if mv -f "$s" "$target" 2>/dev/null; then
			subs=$((subs + 1))
		else
			log "WARNING: failed to move subtitle $s (left in Downloads)"
		fi
	done < <(
		# Beside the video, plus any Subs/ (or Subtitles/) folder in its directory.
		"$FD" "${SUB_FD_ARGS[@]}" --type f --max-depth 1 . "$dir" 2>/dev/null || true
		"$FD" -i --type d --max-depth 1 '^sub(s|titles?)$' "$dir" 2>/dev/null | while IFS= read -r sd; do
			"$FD" "${SUB_FD_ARGS[@]}" --type f --max-depth 2 . "$sd" 2>/dev/null || true
		done
	)
}

# still_downloading <file>: a stalled torrent can sit untouched past the quiesce
# window, so also skip a file another process still holds open (the client), or
# whose first 64 KiB are all zero bytes (preallocated, piece never written — no
# real image/video starts like that; an empty file counts too).
still_downloading() {
	local f="$1" size n
	[[ "$f" == /* ]] || f="./$f"   # fuser takes no "--"; never let a name look like a flag
	if command -v fuser >/dev/null; then
		fuser -s "$f" 2>/dev/null && return 0
	elif command -v lsof >/dev/null; then
		lsof "$f" >/dev/null 2>&1 && return 0
	fi
	size="$(stat -c%s "$f" 2>/dev/null || echo 0)"
	(( size == 0 )) && return 0
	n=$(( size < 65536 ? size : 65536 ))
	cmp -s -n "$n" "$f" /dev/zero
}

# --- serialize ---------------------------------------------------------------
STATE_DIR="${MEDIA_SYNC_STATE:-$HOME/.local/state/media-cloud-sync}"
mkdir -p "$STATE_DIR" "$MEDIA_DEST"
exec 9>"$STATE_DIR/lock"
flock -n 9 || { log "another sync is running — skipping"; exit 0; }

now="$(date +%s)"
moved=0 deduped=0 skipped=0 subs=0
for src in "${SOURCES[@]}"; do
	[[ -e "$src" ]] || continue
	if [[ -f "$src" ]]; then
		mapfile -t FILES < <(printf '%s\n' "$src")
	else
		mapfile -t FILES < <(
			"$FD" "${FD_EXT_ARGS[@]}" --type f \
				--exclude 'media_archive_*' --exclude '*media_organize_*' \
				--exclude '.git' --exclude 'node_modules' \
				. "$src" 2>/dev/null || true
		)
	fi
	for f in "${FILES[@]}"; do
		[[ -f "$f" ]] || continue
		# Skip files still being written (recently modified → maybe downloading).
		mtime="$(stat -c%Y "$f" 2>/dev/null || echo 0)"
		if (( now - mtime < QUIESCE_SECONDS )); then
			log "skip (modified <${QUIESCE_SECONDS}s ago, may be downloading): $f"
			skipped=$((skipped + 1)); continue
		fi
		if still_downloading "$f"; then
			log "skip (open in another program or starts blank, likely incomplete): $f"
			skipped=$((skipped + 1)); continue
		fi
		ext="${f##*.}"; ext="${ext,,}"
		sub="$(date -r "$f" +%Y/%m 2>/dev/null || echo unknown)"
		dest_dir="$MEDIA_DEST/$sub"
		base="$(basename "$f")"
		dest="$dest_dir/$base"
		if [[ -e "$dest" ]]; then
			if [[ "$(stat -c%s "$f")" == "$(stat -c%s "$dest" 2>/dev/null)" ]]; then
				# Identical already in cloud: still bring its subtitles along.
				move_subtitles "$f" "$dest"
				rm -f "$f"; deduped=$((deduped + 1)); continue
			fi
			stem="${base%.*}"; n=1
			while [[ -e "$dest_dir/${stem}_${n}.${ext}" ]]; do n=$((n + 1)); done
			dest="$dest_dir/${stem}_${n}.${ext}"
		fi
		mkdir -p "$dest_dir"
		# $dest is a pre-checked free name, so mv won't clobber. mv is atomic on
		# the same filesystem and safe (copy-then-unlink) across filesystems.
		if mv -f "$f" "$dest" 2>/dev/null; then
			moved=$((moved + 1))
			# Only videos carry subtitles; the video is already gone from $f, but
			# its directory and stem are all move_subtitles reads from it.
			case "$ext" in
				jpg|jpeg|png|gif|bmp|tiff|tif|webp|raw|cr2|nef|orf|arw|dng|heic|heif) ;;
				*) move_subtitles "$f" "$dest" ;;
			esac
		else
			log "WARNING: failed to move $f (left in Downloads)"
		fi
	done
done

log "done: $moved moved, $subs subtitles moved, $deduped duplicates dropped, $skipped skipped → $MEDIA_DEST"
