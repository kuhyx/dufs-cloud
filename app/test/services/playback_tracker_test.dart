import 'dart:async';

import 'package:dufs_client/services/playback_tracker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/progress_server.dart';
import '../support/tracker_harness.dart';

import '../support/wcag.dart';

const _saved125 = '{"positionSec":125.3,"durationSec":600,"updatedAt":1}';

void main() {
  group('resume', () {
    testWidgets('hands back the saved spot and never seeks to it', (
      tester,
    ) async {
      final server = ProgressServer(saved: _saved125);
      final (tracker, player) = startTracker(server);
      expect(await tracker.resumeAt(), secs(125.3));
      expect(server.gets, ['/.progress/Media/a%20b.mp4.json']);

      // Seeking once the duration is known raced media_kit's Android surface
      // setup, and libmpv then replayed the tail at the end of the file.
      player
        ..emitDuration(secs(600))
        ..emitDuration(secs(600.5));
      await settle(tester);
      expect(player.seeks, isEmpty);

      // Opening there is not a user seek: nothing is written back.
      player.emitPosition(secs(125.3));
      await tester.pump(PlaybackTracker.seekSettle * 2);
      expect(server.puts, isEmpty);
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('waits for a slow read', (tester) async {
      final server = ProgressServer(saved: _saved125)..readGate = Completer();
      final (tracker, _) = startTracker(server);
      Duration? at;
      unawaited(tracker.resumeAt().then((d) => at = d));
      await tester.pump(PlaybackTracker.readWait ~/ 2);
      expect(at, isNull);
      server.readGate!.complete();
      await settle(tester);
      expect(at, secs(125.3));
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('a read slower than readWait starts at 0', (tester) async {
      final server = ProgressServer(saved: _saved125)..readGate = Completer();
      final (tracker, _) = startTracker(server);
      Duration? at;
      unawaited(tracker.resumeAt().then((d) => at = d));
      await tester.pump(PlaybackTracker.readWait);
      expect(at, Duration.zero);
      server.readGate!.complete();
      await settle(tester);
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('no saved, finished or unreadable progress: start at 0', (
      tester,
    ) async {
      for (final saved in [
        null,
        '{"finished":true,"updatedAt":1}',
        'garbage',
      ]) {
        final (tracker, player) = startTracker(ProgressServer(saved: saved));
        expect(await tracker.resumeAt(), Duration.zero, reason: '$saved');
        player.emitDuration(secs(600));
        await settle(tester);
        expect(player.seeks, isEmpty, reason: '$saved');
        tracker.dispose();
      }
      await auditWcag(tester);
    });
  });

  group('save', () {
    testWidgets('every 10 s while playing, never while paused', (tester) async {
      final server = ProgressServer();
      final (tracker, player) = startTracker(server);
      player.emitDuration(secs(600));
      await walk(tester, player, 0, 30.04);
      await tester.pump(PlaybackTracker.saveEvery);
      expect(server.puts, isEmpty, reason: 'not playing yet');

      player.emitPlaying(value: true);
      await tester.pump(PlaybackTracker.saveEvery);
      expect(server.puts, [
        '{"positionSec":30,"durationSec":600,"updatedAt":42}',
      ]);
      expect(server.putPaths, ['/.progress/Media/a%20b.mp4.json']);

      // Same rounded spot on the next tick: skipped.
      player.emitPosition(secs(30.01));
      await tester.pump(PlaybackTracker.saveEvery);
      expect(server.puts, hasLength(1));

      player.emitPosition(secs(31.2));
      await tester.pump(PlaybackTracker.saveEvery);
      expect(server.puts.last, contains('"positionSec":31.2'));
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('on pause, but not under 10 s', (tester) async {
      final server = ProgressServer();
      final (tracker, player) = startTracker(server);
      player.emitDuration(secs(600));
      await walk(tester, player, 0, 9.9);
      player
        ..emitPlaying(value: true)
        ..emitPlaying(value: false);
      await settle(tester);
      expect(server.puts, isEmpty);

      player
        ..emitPosition(secs(10.5))
        ..emitPlaying(value: true)
        ..emitPlaying(value: false)
        ..emitPlaying(value: false);
      await settle(tester);
      expect(server.puts, [
        '{"positionSec":10.5,"durationSec":600,"updatedAt":42}',
      ]);
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('after a seek settles, once per drag', (tester) async {
      final server = ProgressServer();
      final (tracker, player) = startTracker(server);
      player
        ..emitDuration(secs(600))
        ..emitPosition(secs(1))
        ..emitPosition(secs(200))
        ..emitPosition(secs(300));
      await tester.pump(PlaybackTracker.seekSettle ~/ 2);
      expect(server.puts, isEmpty);
      await tester.pump(PlaybackTracker.seekSettle);
      expect(server.puts, [
        '{"positionSec":300,"durationSec":600,"updatedAt":42}',
      ]);
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('near the end writes finished', (tester) async {
      final server = ProgressServer();
      final (tracker, player) = startTracker(server);
      player.emitDuration(secs(600));
      await walk(tester, player, 0, 596);
      player
        ..emitPlaying(value: true)
        ..emitPlaying(value: false);
      await tester.pump(PlaybackTracker.seekSettle * 2);
      expect(server.puts, ['{"finished":true,"updatedAt":42}']);
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('on close, from the position captured at dispose', (
      tester,
    ) async {
      final server = ProgressServer();
      final (tracker, player) = startTracker(server);
      player.emitDuration(secs(600));
      await walk(tester, player, 0, 45);
      await settle(tester);
      tracker
        ..dispose()
        ..dispose(); // idempotent
      await player.dispose();
      await settle(tester);
      expect(server.puts, [
        '{"positionSec":45,"durationSec":600,"updatedAt":42}',
      ]);
      await auditWcag(tester);
    });

    testWidgets('when the app leaves the foreground', (tester) async {
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final server = ProgressServer();
      final (tracker, player) = startTracker(server);
      player.emitDuration(secs(600));
      await walk(tester, player, 0, 50);
      await settle(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(tester);
      expect(server.puts, hasLength(1));

      for (final (state, at) in [
        (AppLifecycleState.hidden, 51),
        (AppLifecycleState.paused, 52),
      ]) {
        player.emitPosition(secs(at));
        await settle(tester);
        tester.binding.handleAppLifecycleStateChanged(state);
        await settle(tester);
        expect(server.puts.last, contains('"positionSec":$at,'));
      }
      expect(server.puts, hasLength(3));
      tracker.dispose();
      await auditWcag(tester);
    });
  });
}
