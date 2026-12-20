/// Runs one auto-move sweep with the saved login, from the app or from the
/// WorkManager isolate. Kept free of the `workmanager` import so it is unit
/// testable.
library;

import 'dart:io';

import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/backup_service.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/settings.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the app may read and delete files in shared storage. Injectable
/// for tests.
typedef AccessCheck = Future<bool> Function();

/// Builds a client for the saved login. Injectable for tests.
typedef ClientFactory =
    DufsClient Function(String baseUrl, String user, String password);

DufsClient _defaultClient(String baseUrl, String user, String password) =>
    DufsClient(baseUrl: baseUrl, username: user, password: password);

Future<String> _defaultLockPath() async =>
    '${(await getApplicationSupportDirectory()).path}/auto_move.lock';

/// Runs one sweep if auto-move is on and a login is saved, stores its report
/// and returns it. Returns null when nothing ran: auto-move is off, no login
/// is saved, or another sweep holds the lock.
///
/// [force] runs even when auto-move is off (the settings screen's button).
Future<AutoMoveReport?> runAutoMoveOnce({
  bool force = false,
  AccessCheck? hasAccess,
  ClientFactory makeClient = _defaultClient,
  Future<String> Function() lockPath = _defaultLockPath,
  String storageRoot = kPhoneStorageRoot,
  Duration quiet = kAutoMoveQuiet,
}) async {
  final prefs = await SharedPreferences.getInstance();
  // The other isolate may have written since this one cached the store.
  await prefs.reload();
  final move = AutoMovePrefs(prefs);
  if (!force && !move.enabled) return null;
  // Settings.load() would try to restore from the backup (and ask for
  // access) in a fresh store: never from here.
  if ((prefs.getString('dufs_url') ?? '').isEmpty) return null;
  final settings = await Settings.load();
  if (!settings.isConfigured) return null;

  final access = hasAccess ?? BackupService.instance.hasStoragePermission;
  if (!await access()) {
    final report = AutoMoveReport(
      finishedAt: DateTime.now(),
      error: 'no all-files access',
    );
    await move.setLast(report);
    return report;
  }

  await move.pruneKept((rel) => File('$storageRoot/$rel').existsSync());
  final client = makeClient(
    settings.baseUrl,
    settings.username,
    await settings.password(),
  );
  try {
    final report = await withSweepLock(
      await lockPath(),
      () => AutoMover(
        client: client,
        folders: move.folders,
        kept: move.kept,
        storageRoot: storageRoot,
        quiet: quiet,
      ).run(),
    );
    if (report != null) await move.setLast(report);
    return report;
  } finally {
    client.close();
  }
}
