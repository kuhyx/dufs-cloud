import 'dart:io';

import 'package:dufs_client/services/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('backup dir is per applicationId, never shared with a slot', () {
    expect(backupDirFor('com.kuhy.dufs_client'), '/sdcard/DufsClient');
    expect(backupDirFor('com.kuhy.slot3'), '/sdcard/DufsClient.com.kuhy.slot3');
    expect(currentPackageName(), 'com.kuhy.dufs_client');
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  var originalBackupDir = '';

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('backup_test_');
    originalBackupDir = BackupService.baseDir;
    BackupService.baseDir = tempDir.path;
  });

  tearDown(() {
    BackupService.baseDir = originalBackupDir;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('BackupService.export / read roundtrip', () {
    test('writes and reads back JSON', () async {
      final data = {
        'url': 'https://example.com',
        'user': 'alice',
        'pass': 'secret',
      };
      final ok = await BackupService.instance.export(data);
      expect(ok, isTrue);

      final readBack = await BackupService.instance.read();
      expect(readBack, isNotNull);
      expect(readBack!['url'], 'https://example.com');
      expect(readBack['user'], 'alice');
      expect(readBack['pass'], 'secret');
    });

    test('read returns null for missing file', () async {
      final readBack = await BackupService.instance.read();
      expect(readBack, isNull);
    });

    test('read returns null for corrupt JSON', () async {
      final file = File('${tempDir.path}/backup.json');
      await file.writeAsString('not json {{{');
      final readBack = await BackupService.instance.read();
      expect(readBack, isNull);
    });
  });

  group('BackupService export protects richer backup', () {
    test('refuses to overwrite non-empty url with empty url', () async {
      // Write a rich backup first
      await BackupService.instance.export({
        'url': 'https://real.com',
        'user': 'u',
        'pass': 'p',
      });
      // Attempt to overwrite with empty url
      final ok = await BackupService.instance.export({
        'url': '',
        'user': '',
        'pass': '',
      });
      expect(ok, isFalse);

      // Original should remain
      final readBack = await BackupService.instance.read();
      expect(readBack!['url'], 'https://real.com');
    });

    test('allows overwrite when both have urls', () async {
      await BackupService.instance.export({
        'url': 'https://old.com',
        'user': 'u',
        'pass': 'p',
      });
      final ok = await BackupService.instance.export({
        'url': 'https://new.com',
        'user': 'u2',
        'pass': 'p2',
      });
      expect(ok, isTrue);

      final readBack = await BackupService.instance.read();
      expect(readBack!['url'], 'https://new.com');
    });

    test('allows first write with empty url', () async {
      final ok = await BackupService.instance.export({
        'url': '',
        'user': '',
        'pass': '',
      });
      expect(ok, isTrue);

      final readBack = await BackupService.instance.read();
      expect(readBack!['url'], '');
    });
  });

  group('BackupService permission handling', () {
    test('hasStoragePermission handles MissingPluginException', () async {
      // Without platform channel, this should return false, not throw
      final result = await BackupService.instance.hasStoragePermission();
      expect(result, isA<bool>());
    });

    test('requestStoragePermission handles MissingPluginException', () async {
      // Without platform channel, this should return false, not throw
      final result = await BackupService.instance.requestStoragePermission();
      expect(result, isA<bool>());
    });
  });
}
