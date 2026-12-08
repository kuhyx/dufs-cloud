/// Backup service: mirrors the settings (URL, user, password, completion sound,
/// upload queue) as a JSON file on external storage so they survive uninstall/
/// reinstall on Android 11+, where internal storage — including the Keystore-
/// backed secure storage the password normally lives in — is wiped.
///
/// Mirroring the password here is a deliberate, explicit trade-off: it moves
/// the password from Keystore-only secrecy to plaintext on external storage,
/// which is readable by any app holding storage permission or by plugging the
/// phone into a PC. That's a real credential-exposure increase over apps that
/// keep their secrets Keystore-only and do not survive reinstall — accepted
/// here because losing the server login and queued uploads on every reinstall
/// during active development was worse in practice than the exposure risk.
library;

import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:permission_handler/permission_handler.dart';

/// The production applicationId. Its backup directory keeps the plain name;
/// any other build (a `com.kuhy.slotN` test slot) gets its own directory so it
/// never reads or overwrites kuhy's real backup.
const String kProdPackageName = 'com.kuhy.dufs_client';

/// Directory backups live in on external storage for the production app.
const String kBackupDir = '/sdcard/DufsClient';

/// The running app's applicationId, which Android uses as the process name
/// (first NUL-separated field of /proc/self/cmdline). Falls back to
/// [kProdPackageName] where that is unreadable (desktop, tests).
String currentPackageName() {
  try {
    final raw = File('/proc/self/cmdline').readAsBytesSync();
    final name = utf8.decode(raw.takeWhile((b) => b != 0).toList());
    final base = name.split(':').first;
    if (RegExp(r'^com\.kuhy\.[A-Za-z0-9_]+$').hasMatch(base)) return base;
  } on Object catch (_) {
    // Not Android, or the file is unreadable: use the production name.
  }
  return kProdPackageName;
}

/// Backup directory derived from [packageName]: [kBackupDir] for production,
/// `kBackupDir.<packageName>` for any other applicationId.
String backupDirFor(String packageName) =>
    packageName == kProdPackageName ? kBackupDir : '$kBackupDir.$packageName';

/// Service that exports/imports a JSON backup to/from external storage.
class BackupService {
  BackupService._();

  /// Singleton instance.
  static final BackupService instance = BackupService._();

  /// Mutable base directory (used by tests to redirect to a temp dir).
  static String baseDir = backupDirFor(currentPackageName());

  /// Path to the backup file.
  String get backupPath => '$baseDir/backup.json';

  /// Writes [data] to the backup path as pretty-printed JSON.
  ///
  /// Never throws — a failed backup must not crash the app — but it is NOT
  /// silent: a backup that quietly stops working is invisible until the
  /// reinstall that needed it.
  ///
  /// Refuses to overwrite a file that has a non-empty `url` with data whose
  /// `url` is empty — we never want to replace a richer backup with seeded
  /// defaults.
  ///
  /// Returns true if the backup was written.
  Future<bool> export(Map<String, dynamic> data) async {
    try {
      final dir = Directory(baseDir);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }

      final file = File(backupPath);
      if (file.existsSync()) {
        try {
          final existing =
              jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
          final existingUrl = (existing['url'] as String?) ?? '';
          final newUrl = (data['url'] as String?) ?? '';
          if (existingUrl.isNotEmpty && newUrl.isEmpty) {
            debugPrint(
              'BackupService.export: refusing to overwrite '
              'non-empty url with empty',
            );
            return false;
          }
        } on Exception catch (_) {
          // If we can't read the existing file, proceed with the write.
        }
      }

      final jsonStr = const JsonEncoder.withIndent('  ').convert(data);
      // Sync IO: the file is a few hundred bytes, and a write that finishes
      // before export returns cannot be lost to an app kill mid-await.
      file.writeAsStringSync(jsonStr, flush: true);
      return true;
    } on Exception catch (e) {
      debugPrint('BackupService.export failed: $e');
      return false;
    }
  }

  /// Reads and decodes the backup JSON.
  ///
  /// Returns the decoded map, or null if the file is missing, unreadable,
  /// or contains invalid JSON.
  Future<Map<String, dynamic>?> read() async {
    try {
      final file = File(backupPath);
      if (!file.existsSync()) {
        return null;
      }
      final jsonStr = file.readAsStringSync();
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return null;
    } on Exception catch (e) {
      debugPrint('BackupService.read failed: $e');
      return null;
    }
  }

  /// Returns true if MANAGE_EXTERNAL_STORAGE is granted.
  ///
  /// In tests (no platform channel), returns false gracefully.
  Future<bool> hasStoragePermission() async {
    try {
      return await Permission.manageExternalStorage.isGranted;
    } on MissingPluginException {
      return false;
    }
  }

  /// Requests MANAGE_EXTERNAL_STORAGE permission.
  ///
  /// On Android 11+ this opens the All files access system settings screen.
  /// In tests (no platform channel), returns false gracefully.
  Future<bool> requestStoragePermission() async {
    try {
      final result = await Permission.manageExternalStorage.request();
      return result.isGranted;
    } on MissingPluginException {
      return false;
    }
  }
}
