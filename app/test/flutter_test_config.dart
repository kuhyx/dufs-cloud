// Every test file runs with two seams in place:
// - the backup goes to a temp folder, never the real /sdcard: a widget test
//   that saves settings or queues an upload mirrors them through
//   BackupService, which on a desktop test run cannot create /sdcard;
// - permission_handler answers "denied" at once. Settings.load asks for
//   all-files access on a fresh store (to restore the backup), and an
//   unanswered platform call left the widget tests waiting until timeout.
import 'dart:async';
import 'dart:io';

import 'package:dufs_client/services/backup_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// permission_handler's method channel.
const permissionChannel = MethodChannel(
  'flutter.baseflow.com/permissions/methods',
);

const _denied = 0;

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Set before each test, not once: several files may run in one process, where
  // a test that ends by removing its own permission answer, or that leaves a
  // backup for the next Settings.load to restore, would change later files.
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissionChannel, (call) async {
          return switch (call.method) {
            'checkPermissionStatus' => _denied,
            'requestPermissions' => <int, int>{
              for (final p in call.arguments as List<Object?>)
                p! as int: _denied,
            },
            _ => null,
          };
        });
    dir = Directory.systemTemp.createTempSync('dufs_backup_');
    BackupService.baseDir = dir.path;
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  await testMain();
}
