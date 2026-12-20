/// WorkManager wiring for auto-move (Android only): a sweep every 15 minutes
/// (WorkManager's floor for periodic work), whenever the phone has a network,
/// with the app closed. The sweep itself lives in `auto_move_runner.dart`.
library;

import 'dart:io';

import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/auto_move_runner.dart';
import 'package:dufs_client/services/backup_service.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

/// Unique WorkManager name of the periodic sweep.
const String autoMoveTaskName = 'dufs_client.auto_move';

/// WorkManager entry point. Deliberately thin: everything it does is in
/// [runAutoMoveOnce]. Checked on the device, not in unit tests.
// coverage:ignore-start
@pragma('vm:entry-point')
void autoMoveDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await runAutoMoveOnce();
    } on Object catch (e) {
      // A throw here would only make WorkManager retry at once; the next
      // periodic run is the retry.
      debugPrint('auto-move sweep failed: $e');
    }
    return true;
  });
}

/// Registers the periodic sweep when [enabled], cancels it otherwise. A
/// no-op off Android.
Future<void> scheduleAutoMove({required bool enabled}) async {
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(autoMoveDispatcher);
  if (!enabled) {
    await Workmanager().cancelByUniqueName(autoMoveTaskName);
    return;
  }
  await Workmanager().registerPeriodicTask(
    autoMoveTaskName,
    autoMoveTaskName,
    frequency: const Duration(minutes: 15),
    // Keeps the running schedule when the app starts again, but takes any
    // new constraints.
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    constraints: Constraints(
      networkType: NetworkType.connected,
      requiresBatteryNotLow: true,
    ),
  );
}

/// App start: asks once for all-files access if auto-move is on and lacks
/// it (the one tap auto-move cannot do without), then (re)registers the
/// periodic sweep. Never throws: a failure here must not stop the app.
Future<void> startAutoMove(AutoMovePrefs move) async {
  if (!Platform.isAndroid) return;
  try {
    final backup = BackupService.instance;
    if (move.enabled &&
        !move.askedAccess &&
        !await backup.hasStoragePermission()) {
      await move.markAskedAccess();
      await backup.requestStoragePermission();
    }
    await scheduleAutoMove(enabled: move.enabled);
  } on Object catch (e) {
    debugPrint('auto-move schedule failed: $e');
  }
}

// coverage:ignore-end
