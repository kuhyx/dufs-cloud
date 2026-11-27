/// Playback progress on the cloud, shared with the web client: one JSON file
/// per media file at `/.progress<original path>.json` (see
/// `models/playback_progress.dart` for the body). A plain WebDAV PUT writes
/// it (dufs creates the missing parent folders); a GET reads it.
library;

import 'dart:convert';

import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/models/playback_progress.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/util/paths.dart' as paths;
import 'package:flutter/foundation.dart';

/// The cloud folder holding every progress file; listings never show it.
const progressRoot = '/.progress';
const _ext = '.json';

/// This app run's own writes, keyed by normalized media path. The player's
/// last save is not awaited, so a listing right after it closes could still
/// read the old file; [PlaybackProgressApi.listProgress] lays these over the
/// server's answer (web: `createProgressApi`'s `recent`).
final Map<String, PlaybackProgress> _recentWrites = {};

/// Forgets every recorded write (tests start from a clean slate).
@visibleForTesting
void resetRecentProgressWrites() => _recentWrites.clear();

/// Cloud path of the progress file for the media file at [path], e.g.
/// `/Media/a b.mp4` -> `/.progress/Media/a b.mp4.json`. [DufsClient] encodes
/// it segment by segment, the same way as thumbnail URLs.
String progressFilePath(String path) =>
    '$progressRoot${paths.normalize(path)}$_ext';

/// Progress reads and writes over the client's existing authenticated calls.
extension PlaybackProgressApi on DufsClient {
  /// The saved progress of [path]; null (start at 0) on a missing file, a
  /// network error or a malformed body. Never throws.
  Future<PlaybackProgress?> readProgress(String path) =>
      _readFile(progressFilePath(path));

  /// Writes [progress] for [path] (last write wins, no read first). Throws on
  /// failure so the player can flag it; playback itself never depends on it.
  /// The write is remembered before it is sent, so [listProgress] shows it
  /// even while the PUT is still in flight.
  Future<void> writeProgress(String path, PlaybackProgress progress) {
    _recentWrites[paths.normalize(path)] = progress;
    return writeText(progressFilePath(path), progress.encode());
  }

  /// Every saved progress directly inside folder [dir], keyed by the original
  /// media path (`<dir>/<name>`). One PROPFIND of the mirrored folder, then a
  /// GET of each `*.json` file found. A missing folder or any failure of the
  /// listing is an empty map; an unreadable file is left out. This run's
  /// own writes into [dir] win over a missing or older server copy.
  Future<Map<String, PlaybackProgress>> listProgress(String dir) async {
    final out = await _listSaved(dir);
    final folder = paths.normalize(dir);
    for (final MapEntry(key: path, value: mine) in _recentWrites.entries) {
      final saved = out[path];
      if (paths.parentPath(path) == folder &&
          (saved == null || saved.updatedAt < mine.updatedAt)) {
        out[path] = mine;
      }
    }
    return out;
  }

  Future<Map<String, PlaybackProgress>> _listSaved(String dir) async {
    final List<DirEntry> entries;
    try {
      entries = await list('$progressRoot${paths.normalize(dir)}');
    } on Exception {
      return <String, PlaybackProgress>{};
    }
    final files = entries.where((e) => !e.isDir && e.name.endsWith(_ext));
    final read = await Future.wait(
      files.map((e) async {
        final name = e.name.substring(0, e.name.length - _ext.length);
        return (paths.joinPath(dir, name), await _readFile(e.path));
      }),
    );
    return <String, PlaybackProgress>{
      for (final (path, progress) in read) path: ?progress,
    };
  }

  Future<PlaybackProgress?> _readFile(String file) async {
    try {
      return PlaybackProgress.fromJson(jsonDecode(await readText(file)));
    } on Exception {
      return null;
    }
  }
}
