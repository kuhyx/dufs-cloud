import 'package:dufs_client/services/backup_service.dart';
import 'package:dufs_client/site/site_app.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists dufs connection settings: URL + username in shared preferences,
/// password in secure storage (the platform keystore).
///
/// Settings are also mirrored to a backup.json on external storage (see
/// `backupDirFor`, derived from the packageName) so they
/// survive an uninstall/reinstall. The password is deliberately included in
/// plaintext in that backup — same trade-off as workout_app: losing the
/// server login on every reinstall was worse in practice than the exposure
/// risk of a plaintext password on external storage.
class Settings {
  Settings._(this._prefs);

  static const String _kUrl = 'dufs_url';
  static const String _kUser = 'dufs_user';
  static const String _kPass = 'dufs_pass';
  static const String _kCue = 'completion_sound';
  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  final SharedPreferences _prefs;

  /// The preferences store, shared with the on-device listing cache and the
  /// upload queue.
  SharedPreferences get prefs => _prefs;

  /// Loads settings from disk, restoring from backup if the store is fresh.
  static Future<Settings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final settings = Settings._(prefs);

    // Only restore from backup into a truly fresh store (no URL saved).
    final hasUrl = prefs.getString(_kUrl)?.isNotEmpty ?? false;
    if (!hasUrl && !siteApp) {
      await settings._restoreFromBackup();
    }

    return settings;
  }

  /// Restores settings from the backup file if it contains a non-empty URL.
  Future<void> _restoreFromBackup() async {
    // A reinstall resets the all-files grant, and without it the old backup
    // is unreadable: ask on this first launch, before looking for the file.
    if (!await BackupService.instance.hasStoragePermission()) {
      await BackupService.instance.requestStoragePermission();
    }
    final backup = await BackupService.instance.read();
    if (backup == null) return;

    final url = (backup['url'] as String?)?.trim() ?? '';
    if (url.isEmpty) return; // No useful data to restore.

    final user = (backup['user'] as String?)?.trim() ?? '';
    final pass = (backup['pass'] as String?) ?? '';
    final sound = backup['completion_sound'] as bool? ?? true;
    final queueMap = backup['upload_queue'] as Map<String, dynamic>?;

    await _prefs.setString(_kUrl, url);
    await _prefs.setString(_kUser, user);
    if (pass.isNotEmpty) {
      await _secure.write(key: _kPass, value: pass);
    }
    // A sound choice already in this store is newer than the backup's.
    if (!_prefs.containsKey(_kCue)) await _prefs.setBool(_kCue, sound);
    if (queueMap != null && queueMap.isNotEmpty) {
      for (final entry in queueMap.entries) {
        final key = entry.key;
        final list = entry.value;
        if (key.startsWith('upload.queue.v1') && list is List) {
          final stringList = list.whereType<String>().toList();
          await _prefs.setStringList(key, stringList);
        }
      }
    }
  }

  /// Base URL of the dufs server, e.g. `https://kuhy-cloud.duckdns.org`.
  String get baseUrl => _prefs.getString(_kUrl) ?? '';

  /// dufs web username.
  String get username => _prefs.getString(_kUser) ?? '';

  /// Whether the minimum settings (URL + username) are present.
  bool get isConfigured => baseUrl.isNotEmpty && username.isNotEmpty;

  /// Reads the stored password (empty if unset).
  Future<String> password() async {
    return await _secure.read(key: _kPass) ?? '';
  }

  /// Persists the URL, username and password, then mirrors to backup.
  Future<void> save({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    await _prefs.setString(_kUrl, baseUrl.trim());
    await _prefs.setString(_kUser, username.trim());
    await _secure.write(key: _kPass, value: password);
    await _mirrorToBackup(password);
  }

  /// Whether a long operation plays a completion cue when it finishes
  /// (on by default).
  bool get completionSound => _prefs.getBool(_kCue) ?? true;

  /// Persists the completion-sound toggle, then mirrors to backup.
  Future<void> setCompletionSound({required bool enabled}) async {
    await _prefs.setBool(_kCue, enabled);
    await _mirrorToBackup('');
  }

  /// Writes the current settings (including all scoped upload queues) to the
  /// backup file.
  ///
  /// Called automatically after [save] and [setCompletionSound]. The password
  /// is included in plaintext — see class doc comment for the trade-off.
  Future<void> _mirrorToBackup(String currentPass) async {
    // The browser build has no file system to back up to.
    if (siteApp) return;
    final url = _prefs.getString(_kUrl) ?? '';
    final user = _prefs.getString(_kUser) ?? '';
    final pass = currentPass.isNotEmpty
        ? currentPass
        : (await _secure.read(key: _kPass) ?? '');
    final sound = _prefs.getBool(_kCue) ?? true;

    // Back up every prefs key that starts with 'upload.queue.v1' as a map
    // {key: [rows]} so each login's queue is preserved.
    final allKeys = _prefs.getKeys();
    final queueMap = <String, List<String>>{};
    for (final key in allKeys) {
      if (key.startsWith('upload.queue.v1')) {
        final list = _prefs.getStringList(key) ?? <String>[];
        if (list.isNotEmpty) {
          queueMap[key] = list;
        }
      }
    }

    await BackupService.instance.export({
      'url': url,
      'user': user,
      'pass': pass,
      'completion_sound': sound,
      'upload_queue': queueMap,
    });
  }

  /// Triggers an immediate backup of current settings and upload queue.
  ///
  /// Called by `UploadQueue` after each queue mutation so the queue survives
  /// uninstall/reinstall.
  Future<void> backupNow() async {
    await _mirrorToBackup('');
  }
}
