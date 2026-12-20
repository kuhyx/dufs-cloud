/// Auto-move: images and videos on the phone go to the cloud and leave the
/// phone, with no tap needed.
///
/// A sweep walks the chosen phone folders (`Download`, `Pictures`, `DCIM`,
/// `Movies` by default) and, for each image or video, uploads it to
/// `/Phone/<the same folder path>` in the cloud, checks the cloud copy has the
/// file's size, and only then deletes the phone copy. WorkManager runs a sweep
/// every 15 minutes (`auto_move_task.dart`); the settings screen can start one
/// at once.
///
/// Safety rules, each one guarding against losing the only copy:
/// - The upload goes to a hidden `.<name>.part` file and is renamed to the
///   real name only once complete. A sweep killed mid-upload (WorkManager
///   stops a worker after 10 minutes) leaves a `.part` file the next sweep
///   overwrites, never a truncated file with the real name.
/// - dufs ignores `Overwrite: F` on MOVE, so the free name is picked from a
///   fresh listing taken right before the upload. A cloud file of the same
///   name and size counts as the same file: the phone copy is just deleted.
///   A cloud file of the same name and another size keeps its name, and the
///   phone file arrives as `<stem>_1.<ext>`.
/// - The phone copy is deleted only after a second fresh listing shows the
///   cloud copy with the right size, and only if the phone file has not
///   changed since the upload started.
/// - Files changed in the last 2 minutes (still downloading or being written)
///   and empty files wait for a later sweep. Hidden files and folders
///   (`.thumbnails`, MediaStore's `.trashed-*` and `.pending-*`) are skipped.
/// - Files this app itself saved to `Download/` are kept on the phone: they
///   were fetched from the cloud on purpose. So is everything inside a
///   `dufs-selection…` folder, which is what unpacking the app's selection
///   zip makes: the cloud already has those files, and moving them back
///   made duplicates under `/Phone/Download/dufs-selection…`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/util/paths.dart' as paths;
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's shared storage root, where `Download/`, `DCIM/` and the rest
/// live.
const String kPhoneStorageRoot = '/storage/emulated/0';

/// Cloud folder the phone's files land in, keeping their phone folder path.
const String kAutoMoveCloudRoot = '/Phone';

/// Phone folders swept when the user has not chosen any.
const List<String> kDefaultAutoMoveFolders = [
  'Download',
  'Pictures',
  'DCIM',
  'Movies',
];

/// Name the app gives a zip of selected cloud files (`dufs-selection.zip`);
/// unpacking it makes a `dufs-selection` folder (or `dufs-selection (2)`, …).
const String kSelectionZipStem = 'dufs-selection';

/// How long a file must sit unchanged before it is moved.
const Duration kAutoMoveQuiet = Duration(minutes: 2);

/// One sweep stops starting new uploads after this long, inside WorkManager's
/// 10-minute limit for a worker. The rest waits for the next sweep.
const Duration kAutoMoveBudget = Duration(minutes: 8);

/// What one sweep did.
class AutoMoveReport {
  /// Creates a report.
  const AutoMoveReport({
    required this.finishedAt,
    this.moved = 0,
    this.deduped = 0,
    this.failed = 0,
    this.waiting = 0,
    this.bytes = 0,
    this.error,
  });

  /// Decodes [toJson] output; null for anything else.
  static AutoMoveReport? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['at'];
    if (at is! int) return null;
    int n(String k) => json[k] is int ? json[k] as int : 0;
    return AutoMoveReport(
      finishedAt: DateTime.fromMillisecondsSinceEpoch(at),
      moved: n('moved'),
      deduped: n('deduped'),
      failed: n('failed'),
      waiting: n('waiting'),
      bytes: n('bytes'),
      error: json['error'] is String ? json['error'] as String : null,
    );
  }

  /// When the sweep ended.
  final DateTime finishedAt;

  /// Files uploaded and then deleted from the phone.
  final int moved;

  /// Files the cloud already had (same name and size), deleted from the phone.
  final int deduped;

  /// Files that could not be moved this time; they stay on the phone.
  final int failed;

  /// Files left for a later sweep: too fresh, or over the time budget.
  final int waiting;

  /// Bytes uploaded.
  final int bytes;

  /// Why the sweep did not run at all (no login, no storage access, server
  /// unreachable), or null.
  final String? error;

  /// Files that left the phone.
  int get cleared => moved + deduped;

  /// The JSON form kept in preferences.
  Map<String, Object> toJson() => {
    'at': finishedAt.millisecondsSinceEpoch,
    'moved': moved,
    'deduped': deduped,
    'failed': failed,
    'waiting': waiting,
    'bytes': bytes,
    'error': ?error,
  };
}

/// The auto-move choices and last result, kept in shared preferences so the
/// WorkManager isolate and the app read the same values.
class AutoMovePrefs {
  /// Wraps [prefs].
  AutoMovePrefs(this.prefs);

  /// The backing store.
  final SharedPreferences prefs;

  static const String _kEnabled = 'automove.enabled';
  static const String _kFolders = 'automove.folders';
  static const String _kKeep = 'automove.keep';
  static const String _kLast = 'automove.last';
  static const String _kAsked = 'automove.asked_access';

  /// Whether sweeps run (on unless turned off: kuhy asked for no taps).
  bool get enabled => prefs.getBool(_kEnabled) ?? true;

  /// Turns sweeps on or off.
  Future<void> setEnabled({required bool enabled}) =>
      prefs.setBool(_kEnabled, enabled);

  /// Phone folders (relative to the storage root) that are swept.
  List<String> get folders =>
      prefs.getStringList(_kFolders) ?? kDefaultAutoMoveFolders;

  /// Sets the swept folders from free text: comma or newline separated,
  /// trimmed, without leading or trailing slashes. Empty text restores the
  /// defaults.
  Future<void> setFoldersText(String text) async {
    final list = parseFolders(text);
    if (list.isEmpty) {
      await prefs.remove(_kFolders);
    } else {
      await prefs.setStringList(_kFolders, list);
    }
  }

  /// Phone paths (relative to the storage root) this app saved and that
  /// must stay on the phone.
  Set<String> get kept => (prefs.getStringList(_kKeep) ?? const []).toSet();

  /// Marks [relativePath] (e.g. `Download/x.jpg`) as kept on the phone.
  Future<void> keep(String relativePath) async {
    final set = kept..add(relativePath);
    await prefs.setStringList(_kKeep, set.toList()..sort());
  }

  /// Forgets kept paths that are no longer on the phone.
  Future<void> pruneKept(bool Function(String relativePath) exists) async {
    final all = kept;
    final live = all.where(exists).toList()..sort();
    if (live.length != all.length) await prefs.setStringList(_kKeep, live);
  }

  /// The last sweep's report, if any.
  AutoMoveReport? get last {
    final raw = prefs.getString(_kLast);
    if (raw == null) return null;
    try {
      return AutoMoveReport.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  /// Stores [report] as the last sweep's.
  Future<void> setLast(AutoMoveReport report) =>
      prefs.setString(_kLast, jsonEncode(report.toJson()));

  /// Whether the app already asked for all-files access for auto-move.
  bool get askedAccess => prefs.getBool(_kAsked) ?? false;

  /// Records that the app asked for all-files access.
  Future<void> markAskedAccess() => prefs.setBool(_kAsked, true);
}

/// Splits folder text into clean relative folder names.
List<String> parseFolders(String text) => text
    .split(RegExp('[,\n]'))
    .map((s) => s.trim().replaceAll(RegExp(r'^/+|/+$'), ''))
    .where((s) => s.isNotEmpty && !s.split('/').contains('..'))
    .toSet()
    .toList();

/// A phone file waiting to move.
class _Candidate {
  _Candidate(this.file, this.relativePath, this.size, this.modified);

  final File file;
  final String relativePath;
  final int size;
  final DateTime modified;
}

/// Runs one sweep: phone folders to the cloud.
class AutoMover {
  /// Creates a mover over [client]. [storageRoot], [now], [quiet] and
  /// [budget] are injectable for tests.
  AutoMover({
    required this.client,
    required this.folders,
    this.kept = const {},
    this.storageRoot = kPhoneStorageRoot,
    this.cloudRoot = kAutoMoveCloudRoot,
    this.quiet = kAutoMoveQuiet,
    this.budget = kAutoMoveBudget,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// The cloud client.
  final DufsClient client;

  /// Phone folders to sweep, relative to [storageRoot].
  final List<String> folders;

  /// Relative paths never moved.
  final Set<String> kept;

  /// Phone storage root.
  final String storageRoot;

  /// Cloud folder the files land in.
  final String cloudRoot;

  /// Minimum age of a file's last change.
  final Duration quiet;

  /// Time after which no new upload starts.
  final Duration budget;

  final DateTime Function() _now;

  /// Sweeps once and reports what happened. Never throws for a single file:
  /// a file that fails stays on the phone and is counted in
  /// [AutoMoveReport.failed].
  Future<AutoMoveReport> run() async {
    final start = _now();
    var waiting = 0;
    final candidates = <_Candidate>[];
    for (final folder in folders) {
      final dir = Directory('$storageRoot/$folder');
      if (!dir.existsSync()) continue;
      final files = dir
          .list(recursive: true, followLinks: false)
          // An unreadable subfolder must not end the walk of the rest.
          .handleError((Object _) {})
          .where((e) => e is File)
          .cast<File>();
      await for (final file in files) {
        final rel = file.path.substring(storageRoot.length + 1);
        if (!_eligible(rel)) continue;
        final FileStat stat;
        try {
          stat = file.statSync();
        } on FileSystemException {
          continue;
        }
        if (stat.size == 0 || start.difference(stat.modified) < quiet) {
          waiting++;
          continue;
        }
        candidates.add(_Candidate(file, rel, stat.size, stat.modified));
      }
    }
    // Small files first: one huge video must not hold back the rest.
    candidates.sort((a, b) => a.size.compareTo(b.size));

    if (candidates.isNotEmpty) {
      // Unreachable server: nothing to try, say so once.
      try {
        await client.list('/');
      } on Exception catch (e) {
        return AutoMoveReport(
          finishedAt: _now(),
          waiting: waiting + candidates.length,
          error: 'cloud unreachable: $e',
        );
      }
    }

    var moved = 0;
    var deduped = 0;
    var failed = 0;
    var bytes = 0;
    for (final (i, c) in candidates.indexed) {
      if (_now().difference(start) >= budget) {
        waiting += candidates.length - i;
        break;
      }
      try {
        switch (await _moveOne(c)) {
          case _Outcome.moved:
            moved++;
            bytes += c.size;
          case _Outcome.deduped:
            deduped++;
          case _Outcome.changed:
            waiting++;
        }
      } on Exception {
        failed++;
      }
    }
    return AutoMoveReport(
      finishedAt: _now(),
      moved: moved,
      deduped: deduped,
      failed: failed,
      waiting: waiting,
      bytes: bytes,
    );
  }

  bool _eligible(String rel) {
    if (kept.contains(rel)) return false;
    final parts = rel.split('/');
    if (parts.any((s) => s.startsWith('.'))) return false;
    // Unpacked selection zip: copies of cloud files, keep them here.
    final folders = parts.sublist(0, parts.length - 1);
    if (folders.any((s) => s.startsWith(kSelectionZipStem))) return false;
    return paths.isImage(rel) || paths.isVideo(rel);
  }

  Future<Map<String, int>> _cloudFiles(String dir) async {
    final entries = await client.listOrNull(dir) ?? const <DirEntry>[];
    return {
      for (final e in entries)
        if (!e.isDir) e.name: e.size,
    };
  }

  Future<_Outcome> _moveOne(_Candidate c) async {
    final dir = paths.joinPath(cloudRoot, paths.parentPath(c.relativePath));
    final name = paths.basename(c.relativePath);
    final cloud = await _cloudFiles(dir);
    if (cloud[name] == c.size) {
      await c.file.delete();
      return _Outcome.deduped;
    }
    final target = freeName(name, cloud.keys.toSet());
    final part = '.$target.part';
    await client.upload(dir, part, c.file.openRead(), c.size);
    await client.rename(paths.joinPath(dir, part), target);
    final after = await _cloudFiles(dir);
    if (after[target] != c.size) {
      throw Exception('cloud copy of ${c.relativePath} has the wrong size');
    }
    final stat = c.file.statSync();
    if (stat.size != c.size || stat.modified != c.modified) {
      // Changed while uploading: the cloud has the old version, keep this
      // one for the next sweep.
      return _Outcome.changed;
    }
    await c.file.delete();
    return _Outcome.moved;
  }
}

enum _Outcome { moved, deduped, changed }

/// [name] if no entry of [taken] has it, else the first free
/// `<stem>_<n>.<ext>`.
String freeName(String name, Set<String> taken) {
  if (!taken.contains(name)) return name;
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var n = 1; ; n++) {
    final candidate = '${stem}_$n$ext';
    if (!taken.contains(candidate)) return candidate;
  }
}

/// One sweep at a time across the app and the WorkManager isolate: both live
/// in one process, so a file lock (per process) cannot tell them apart, but
/// an exclusive create of [lockPath] can. A lock older than [stale] is left
/// over from a killed sweep and is taken over.
Future<T?> withSweepLock<T>(
  String lockPath,
  Future<T> Function() body, {
  Duration stale = const Duration(minutes: 15),
  DateTime Function() now = DateTime.now,
}) async {
  final lock = File(lockPath);
  try {
    lock.createSync(exclusive: true);
  } on FileSystemException {
    final age = now().difference(lock.statSync().modified);
    if (age < stale) return null;
    lock.writeAsStringSync('');
  }
  try {
    return await body();
  } finally {
    if (lock.existsSync()) lock.deleteSync();
  }
}
