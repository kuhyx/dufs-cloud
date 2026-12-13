/// Sidecar subtitle files (`Movie.eng.srt` beside `Movie.mkv`).
///
/// Ported from `sidecarTracks` in the web app's `src/lib/subtitles.ts` so both
/// clients pair the same files with a video and read the same language from
/// them. `scripts/sync_media_to_cloud.sh` brings movie releases' subtitles into
/// the cloud already named `<video stem>[.tag].<ext>` for exactly this lookup.
library;

import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/util/paths.dart';
import 'package:dufs_client/util/subtitle_track.dart';

/// Formats libmpv renders from a file beside the video.
const Set<String> _sidecarExts = {'ass', 'ssa', 'srt', 'vtt'};

/// Display text for qualifiers found after a sidecar's language tag.
const Map<String, String> _qualifiers = {'sdh': 'SDH', 'cc': 'CC', 'hi': 'SDH'};

/// One subtitle file found beside a video.
class SidecarSubtitle {
  /// Creates a sidecar description.
  const SidecarSubtitle({
    required this.path,
    this.language = '',
    this.title = '',
    this.isForced = false,
  });

  /// Absolute cloud path of the subtitle file.
  final String path;

  /// Language tag read from the name (`eng`, `pol`, …); may be empty.
  final String language;

  /// Qualifier read from the name (`SDH`, …); may be empty.
  final String title;

  /// Whether the name marks it forced (signs-only).
  final bool isForced;
}

/// Strips the extension; a leading dot counts, so `.ass` reduces to `''`.
String _withoutExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? name : name.substring(0, dot);
}

/// Splits a sidecar's tag into language and title: `eng-sdh` and `en.sdh` →
/// (`eng`/`en`, `SDH`); `pol` → (`pol`, ``). A tag that is itself a known
/// language (`en-us`) stays whole, and one that does not *start* with a known
/// language is kept as-is, so nothing is dropped. `forced` is left out of the
/// title because [SidecarSubtitle.isForced] already carries it.
({String language, String title}) parseSidecarTag(String tag) {
  if (tag.isEmpty || isKnownLanguage(tag)) return (language: tag, title: '');
  final words = tag.split(RegExp(r'[.\-_ ]+')).where((w) => w.isNotEmpty);
  if (words.isEmpty || !isKnownLanguage(words.first)) {
    return (language: tag, title: '');
  }
  final title = words
      .skip(1)
      .where((w) => w.toLowerCase() != 'forced')
      .map((w) => _qualifiers[w.toLowerCase()] ?? w)
      .join(' ');
  return (language: words.first, title: title);
}

/// Sidecar subtitles for [video] among its sibling directory entries.
///
/// Matches on basename prefix: `Show - 01.mkv` claims `Show - 01.ass` and
/// `Show - 01.pol.ass`, but the prefix must be followed by a `.` so that
/// `Show - 1.mkv` does not claim `Show - 10.ass`.
List<SidecarSubtitle> sidecarSubtitles(
  DirEntry video,
  Iterable<DirEntry> siblings,
) {
  final base = _withoutExtension(video.name);
  final out = <SidecarSubtitle>[];
  for (final entry in siblings) {
    if (entry.isDir || !_sidecarExts.contains(extname(entry.name))) continue;
    if (!entry.name.startsWith(base)) continue;
    final rest = _withoutExtension(entry.name.substring(base.length));
    if (rest.isNotEmpty && !rest.startsWith('.')) continue;
    final tag = parseSidecarTag(rest.isEmpty ? '' : rest.substring(1));
    out.add(
      SidecarSubtitle(
        path: entry.path,
        language: tag.language,
        title: tag.title,
        isForced: looksForcedTitle(entry.name),
      ),
    );
  }
  return out;
}

/// The track title to hand libmpv for [sub], so the picker labels it the way
/// the web client does: the qualifier (`English — SDH`), else the language
/// name alone (`English`), else a plain `External` for an untagged file.
/// A forced file keeps "forced" in its title: the player reads forcedness
/// back from the title ([looksForcedTitle]), having no other signal.
String sidecarTrackTitle(SidecarSubtitle sub) {
  final base = sub.title.isNotEmpty
      ? sub.title
      : sub.language.isNotEmpty
      ? languageName(sub.language)
      : 'External';
  return sub.isForced ? '$base forced' : base;
}
