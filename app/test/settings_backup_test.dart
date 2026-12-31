import 'dart:io';

import 'package:dufs_client/models/upload_source.dart';
import 'package:dufs_client/services/backup_service.dart';
import 'package:dufs_client/services/settings.dart';
import 'package:dufs_client/services/upload_queue.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

const kBackupDir = '/sdcard/DufsClient';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String originalBackupDir;

  setUp(() {
    originalBackupDir = BackupService.baseDir;
    tempDir = Directory.systemTemp.createTempSync('settings_backup_');
    BackupService.baseDir = tempDir.path;
    SharedPreferences.setMockInitialValues({});
    installSecureStorageMock();
  });

  tearDown(() {
    BackupService.baseDir = originalBackupDir;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('save writes backup.json with url/user/pass', () async {
    final settings = await Settings.load();
    await settings.save(
      baseUrl: 'https://h',
      username: 'bob',
      password: 'secret',
    );
    final readBack = await BackupService.instance.read();
    expect(readBack, isNotNull);
    expect(readBack!['url'], 'https://h');
    expect(readBack['user'], 'bob');
    expect(readBack['pass'], 'secret');
  });

  test(
    'load into fresh prefs restores url/user/pass/sound/scoped queue',
    () async {
      final settings = await Settings.load();
      SharedPreferences.setMockInitialValues({});
      const scopedKey = 'upload.queue.v1@https://h|bob';
      await settings.prefs.setStringList(scopedKey, ['row1']);
      await settings.save(
        baseUrl: 'https://h',
        username: 'bob',
        password: 'secret',
      );
      await settings.setCompletionSound(enabled: false);
      await settings.backupNow();

      // Simulate reinstall.
      SharedPreferences.setMockInitialValues({});
      installSecureStorageMock();
      final reloaded = await Settings.load();
      expect(reloaded.baseUrl, 'https://h');
      expect(reloaded.username, 'bob');
      expect(await reloaded.password(), 'secret');
      expect(reloaded.completionSound, isFalse);
      expect(reloaded.prefs.getStringList(scopedKey), ['row1']);
    },
  );

  test(
    'a fresh load asks for all-files access before reading the backup',
    () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('flutter.baseflow.com/permissions/methods'),
            (call) async {
              calls.add(call.method);
              if (call.method == 'checkPermissionStatus') return 0;
              if (call.method == 'requestPermissions') return <int, int>{22: 1};
              return null;
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('flutter.baseflow.com/permissions/methods'),
              null,
            ),
      );
      await Settings.load();
      expect(calls, contains('requestPermissions'));
    },
  );

  test('load does not overwrite existing prefs', () async {
    SharedPreferences.setMockInitialValues({'dufs_url': 'https://existing'});
    installSecureStorageMock();
    // Seed a richer backup.
    await BackupService.instance.export({
      'url': 'https://backup',
      'user': 'x',
      'pass': 'y',
      'completion_sound': true,
      'upload_queue': <String, dynamic>{},
    });
    final settings = await Settings.load();
    expect(settings.baseUrl, 'https://existing');
  });

  test('corrupt backup ignored', () async {
    File('${tempDir.path}/backup.json').writeAsStringSync('not json');
    SharedPreferences.setMockInitialValues({});
    installSecureStorageMock();
    final settings = await Settings.load();
    expect(settings.baseUrl, '');
    expect(settings.isConfigured, isFalse);
  });

  test('empty-url export does not overwrite richer backup', () async {
    await BackupService.instance.export({
      'url': 'https://rich',
      'user': 'u',
      'pass': 'p',
      'completion_sound': true,
      'upload_queue': <String, dynamic>{},
    });
    final ok = await BackupService.instance.export({
      'url': '',
      'user': '',
      'pass': '',
      'completion_sound': true,
      'upload_queue': <String, dynamic>{},
    });
    expect(ok, isFalse);
    final readBack = await BackupService.instance.read();
    expect(readBack!['url'], 'https://rich');
  });

  test('UploadQueue onChange called after add', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final sources = _Sources();
    var called = false;
    final queue = UploadQueue(
      prefs,
      sources,
      scope: 'https://h|bob',
      onChange: () async {
        called = true;
      },
    );
    await queue.add('/d', _source('a', ref: 'r1'));
    expect(called, isTrue);
  });
}

class _Sources implements SourceStore {
  final Set<String> kept = <String>{};

  @override
  Stream<List<int>> open(String ref) => Stream.value(ref.codeUnits);

  @override
  Future<void> keep(String ref) async => kept.add(ref);

  @override
  Future<void> release(String ref) async => kept.remove(ref);
}

UploadSource _source(String name, {String? ref}) =>
    UploadSource(name: name, size: 1, open: Stream.empty, ref: ref);
