/// Uploads that could not reach the server, kept until it answers
/// (offline-first, `~/.claude/rules/offline-first.instructions.md`). The
/// queue holds a reopenable handle per file, never a copy of its bytes: a
/// queued 4 GB video costs a few bytes of preferences, not 4 GB of storage.
library;

import 'dart:convert';
import 'dart:developer';

import 'package:dufs_client/models/upload_source.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/network_error.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:shared_preferences/shared_preferences.dart';

/// Reopens a picked file by its [UploadSource.ref] and holds the read grant
/// that lets it be reopened after a restart.
abstract interface class SourceStore {
  /// A fresh byte stream over the file behind [ref].
  Stream<List<int>> open(String ref);

  /// Keeps the right to read [ref] across restarts.
  Future<void> keep(String ref);

  /// Gives that right back once [ref] is no longer queued.
  Future<void> release(String ref);
}

/// One upload waiting for the server: `name` into folder `dir`.
typedef QueuedUpload = ({String dir, String name, int size, String ref});

/// What one `UploadQueue.drain` did: uploads `sent`, the ones the server
/// `refused`, and the ones still queued because the device could not open
/// their file (`lost`: the read grant did not survive a reinstall).
typedef DrainResult = ({
  List<QueuedUpload> sent,
  List<QueuedUpload> refused,
  List<QueuedUpload> lost,
});

/// The persisted queue of uploads started while the server was unreachable.
class UploadQueue {
  /// Creates the queue over [prefs], reopening files through [sources]. A
  /// non-empty [scope] (one server login) keeps each login's queue apart.
  /// Optional `onChange` is called after each queue mutation so callers can
  /// mirror the queue to backup storage.
  UploadQueue(this.prefs, this.sources, {String scope = '', this._onChange})
    : _key = scope.isEmpty ? 'upload.queue.v1' : 'upload.queue.v1@$scope';

  /// The app's preferences.
  final SharedPreferences prefs;

  /// Reopens queued files.
  final SourceStore sources;

  final String _key;

  final Future<void> Function()? _onChange;

  bool _draining = false;

  /// The uploads still waiting, oldest first.
  List<QueuedUpload> get pending {
    final rows = prefs.getStringList(_key) ?? const <String>[];
    return [for (final row in rows) ?_decode(row)];
  }

  /// Queues [file] for folder [dir]; false when it has no [UploadSource.ref]
  /// and so cannot be reopened later.
  Future<bool> add(String dir, UploadSource file) async {
    final ref = file.ref;
    if (ref == null) return false;
    await sources.keep(ref);
    final item = (dir: dir, name: file.name, size: file.size, ref: ref);
    await _write([...pending, item]);
    return true;
  }

  /// Sends the queue in order through [client]. A network failure stops the
  /// run and keeps the rest for the next one; an upload the server refuses
  /// is dropped and returned in `refused`, as an online upload would fail. A
  /// file the device cannot open (a lost read grant) stays queued and is
  /// returned in `lost`, so the user can pick it again ([refind]).
  /// A second call while one runs returns at once with nothing done.
  Future<DrainResult> drain(DufsClient client) async {
    final sent = <QueuedUpload>[];
    final refused = <QueuedUpload>[];
    final lost = <QueuedUpload>[];
    if (_draining) return (sent: sent, refused: refused, lost: lost);
    _draining = true;
    try {
      for (final item in pending) {
        try {
          final data = sources.open(item.ref);
          await client.upload(item.dir, item.name, data, item.size);
          sent.add(item);
        } on PlatformException catch (e) {
          // The device would not open the file (e.g. the read grant did not
          // survive a reinstall). The upload was never refused by the
          // server, so keep the row rather than lose it silently.
          log('UploadQueue.drain: cannot open ${item.name}: $e');
          lost.add(item);
          continue;
        } on Exception catch (e) {
          if (isNetworkError(e)) break;
          refused.add(item);
        }
        await _remove(item);
      }
    } finally {
      _draining = false;
    }
    return (sent: sent, refused: refused, lost: lost);
  }

  /// Points the waiting upload of [file] (same name and size) at the file
  /// just picked again, whose grant is fresh; false when none waits for it.
  /// After a reinstall the old content URI is unreadable, so this is how a
  /// queued upload restored from the backup gets sent at all.
  Future<bool> refind(UploadSource file) async {
    final ref = file.ref;
    if (ref == null) return false;
    final rows = pending;
    final at = rows.indexWhere(
      (i) => i.name == file.name && i.size == file.size && i.ref != ref,
    );
    if (at < 0) return false;
    final old = rows[at];
    await sources.keep(ref);
    rows[at] = (dir: old.dir, name: old.name, size: old.size, ref: ref);
    await _write(rows);
    try {
      await sources.release(old.ref);
    } on PlatformException catch (e) {
      // The old grant is usually gone already (that is why it was lost).
      log('UploadQueue.refind: release ${old.name}: $e');
    }
    return true;
  }

  Future<void> _remove(QueuedUpload item) async {
    await _write(pending..remove(item));
    await sources.release(item.ref);
  }

  Future<void> _write(List<QueuedUpload> items) async {
    await prefs.setStringList(_key, [
      for (final i in items)
        jsonEncode({
          'dir': i.dir,
          'name': i.name,
          'size': i.size,
          'ref': i.ref,
        }),
    ]);
    if (_onChange != null) {
      try {
        await _onChange();
      } on Exception catch (e) {
        // Backup failures must not break queue operations.
        log('UploadQueue._write onChange failed: $e');
      }
    }
  }

  static QueuedUpload? _decode(String row) {
    final Object? json;
    try {
      json = jsonDecode(row);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final (dir, name, size, ref) = (
      json['dir'],
      json['name'],
      json['size'],
      json['ref'],
    );
    if (dir is! String || name is! String) return null;
    if (size is! int || ref is! String) return null;
    return (dir: dir, name: name, size: size, ref: ref);
  }
}
