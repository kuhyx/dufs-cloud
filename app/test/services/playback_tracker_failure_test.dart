import 'package:dufs_client/services/playback_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_app_player.dart';
import '../support/progress_server.dart';
import '../support/tracker_harness.dart';

import '../support/wcag.dart';

void main() {
  group('failure', () {
    testWidgets('flashes the warning for a moment and retries later', (
      tester,
    ) async {
      final server = ProgressServer()..failPuts = true;
      final (tracker, player) = startTracker(server);
      player.emitDuration(secs(600));
      await walk(tester, player, 0, 70);
      player
        ..emitPlaying(value: true)
        ..emitPlaying(value: false);
      await settle(tester);
      expect(tracker.warning.value, isTrue);
      await tester.pump(PlaybackTracker.defaultFlashFor);
      expect(tracker.warning.value, isFalse);

      // The failed spot does not count as written: the same spot is retried.
      server.failPuts = false;
      player
        ..emitPlaying(value: true)
        ..emitPlaying(value: false);
      await settle(tester);
      expect(server.puts, hasLength(2));
      tracker.dispose();
      await auditWcag(tester);
    });

    testWidgets('a failed save on close never touches the disposed tracker', (
      tester,
    ) async {
      final server = ProgressServer()..failPuts = true;
      final (tracker, player) = startTracker(server);
      player.emitDuration(secs(600));
      await walk(tester, player, 0, 80);
      await settle(tester);
      tracker.dispose();
      await settle(tester);
      expect(server.puts, hasLength(1));
      await auditWcag(tester);
    });
  });

  testWidgets('stamps saves with the wall clock by default', (tester) async {
    final server = ProgressServer();
    final player = FakeAppPlayer();
    final before = DateTime.now().millisecondsSinceEpoch;
    final tracker = PlaybackTracker(
      client: server.client,
      progressPath: '/a.mp3',
      player: player,
    )..start();
    player.emitDuration(secs(600));
    await walk(tester, player, 0, 20);
    tracker.dispose();
    await settle(tester);
    final at = int.parse(
      RegExp(r'"updatedAt":(\d+)').firstMatch(server.puts.single)!.group(1)!,
    );
    expect(at, greaterThanOrEqualTo(before));
    await auditWcag(tester);
  });

  testWidgets('seconds follows the position in whole seconds', (tester) async {
    final (tracker, player) = startTracker(ProgressServer());
    expect(tracker.seconds.value, 0);
    player.emitPosition(secs(12.7));
    await settle(tester);
    expect(tracker.seconds.value, 12);
    tracker.dispose();
    await auditWcag(tester);
  });
}
