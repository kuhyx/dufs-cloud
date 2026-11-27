/// Where a media file was left off, shared with the web client through one
/// JSON file per media file under `/.progress` (see
/// `services/playback_progress.dart`). The rules here are pure so both the
/// save path and its tests can call them without a player.
library;

import 'dart:convert';

/// Positions before this many seconds are never written, so a brief peek at
/// a file never overwrites an earlier saved spot.
const double minSavedSec = 10;

/// One saved spot: either a position into the file or the "finished" flag.
class PlaybackProgress {
  /// A position [positionSec] into a [durationSec]-long file.
  const PlaybackProgress.at({
    required this.positionSec,
    required this.durationSec,
    required this.updatedAt,
  }) : finished = false;

  /// The file was played to (near) its end; the next open starts at 0.
  const PlaybackProgress.done({required this.updatedAt})
    : finished = true,
      positionSec = 0,
      durationSec = 0;

  /// Whether the file was played to the end.
  final bool finished;

  /// Saved position in seconds (0 when [finished]).
  final double positionSec;

  /// File duration in seconds as the writer knew it (0 when unknown).
  final double durationSec;

  /// When it was written, in ms since the epoch.
  final int updatedAt;

  /// Parses a decoded body with the web client's rules (`parseProgress`):
  /// a numeric `updatedAt` always, then either `finished: true` or numeric
  /// `positionSec` and `durationSec`. Anything else is no progress (null).
  static PlaybackProgress? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final at = json['updatedAt'];
    if (at is! num) return null;
    final updatedAt = at.toInt();
    if (json.containsKey('finished')) {
      return json['finished'] == true
          ? PlaybackProgress.done(updatedAt: updatedAt)
          : null;
    }
    final position = json['positionSec'];
    final duration = json['durationSec'];
    if (position is! num || duration is! num) return null;
    return PlaybackProgress.at(
      positionSec: position.toDouble(),
      durationSec: duration.toDouble(),
      updatedAt: updatedAt,
    );
  }

  /// The body as the web client writes it, keys in the same order.
  Map<String, Object> toJson() => finished
      ? <String, Object>{'finished': true, 'updatedAt': updatedAt}
      : <String, Object>{
          'positionSec': _jsNumber(positionSec),
          'durationSec': _jsNumber(durationSec),
          'updatedAt': updatedAt,
        };

  /// The JSON text, byte-identical to the web client's `JSON.stringify`.
  String encode() => jsonEncode(toJson());

  /// Whether [other] marks the same spot, ignoring when it was written.
  bool sameSpot(PlaybackProgress? other) =>
      other != null &&
      other.finished == finished &&
      other.positionSec == positionSec;
}

/// JS prints an integral number without a decimal point (`120`), Dart's
/// `jsonEncode(120.0)` with one (`120.0`): send integral values as ints.
num _jsNumber(double value) => value % 1 == 0 ? value.toInt() : value;

/// [seconds] rounded to one decimal, the way the web client rounds
/// (`Math.round(x * 10) / 10`; positions are never negative).
double roundTenth(double seconds) => (seconds * 10).round() / 10;

/// Whether [positionSec] counts as watched to the end of a [durationSec]
/// file: 99 % of it, or within its last 5 s, whichever comes first. An
/// unknown (zero) duration is never finished.
bool isFinished(double positionSec, double durationSec) =>
    durationSec > 0 &&
    (positionSec >= durationSec * 0.99 || positionSec >= durationSec - 5);

/// What to write for [position] into a [duration]-long file at [nowMs], or
/// null under [minSavedSec]. A still-unknown (zero) duration is written as 0
/// and is never finished, as on the web client.
PlaybackProgress? progressToSave(
  Duration position,
  Duration duration,
  int nowMs,
) {
  final positionSec = position.inMicroseconds / Duration.microsecondsPerSecond;
  final durationSec = duration.inMicroseconds / Duration.microsecondsPerSecond;
  if (positionSec < minSavedSec) return null;
  if (isFinished(positionSec, durationSec)) {
    return PlaybackProgress.done(updatedAt: nowMs);
  }
  return PlaybackProgress.at(
    positionSec: roundTenth(positionSec),
    durationSec: durationSec,
    updatedAt: nowMs,
  );
}

/// Where to start playback: the saved spot, or zero (no seek) when there is
/// none, it is finished, or it is not a positive position.
Duration resumeTarget(PlaybackProgress? saved) {
  if (saved == null || saved.finished || saved.positionSec <= 0) {
    return Duration.zero;
  }
  return Duration(milliseconds: (saved.positionSec * 1000).round());
}
