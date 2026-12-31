/// Shared setup for the PlaybackTracker tests.
library;

import 'package:dufs_client/services/playback_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_app_player.dart';
import 'progress_server.dart';

/// [seconds] as a Duration.
Duration secs(num seconds) => Duration(milliseconds: (seconds * 1000).round());

/// A started tracker over a fresh fake player and [server].
/// [flashFor] how long the warning glyph stays up (default 1 ms for fast
/// tests).
(PlaybackTracker, FakeAppPlayer) startTracker(
  ProgressServer server, {
  Duration flashFor = const Duration(milliseconds: 1),
}) {
  final player = FakeAppPlayer();
  final tracker = PlaybackTracker(
    client: server.client,
    progressPath: '/Media/a b.mp4',
    player: player,
    clock: () => 42,
    flashFor: flashFor,
  )..start();
  return (tracker, player);
}

/// Plays from [from] to [to] seconds in 1 s steps, as a real player reports
/// it: no jump, so nothing reads as a user seek. Waits until every report
/// is delivered (each stream delivers one event per microtask, so events on
/// other streams would otherwise interleave with the walk).
Future<void> walk(WidgetTester tester, FakeAppPlayer player, num from, num to) {
  for (var t = from; t < to; t += 1) {
    player.emitPosition(secs(t));
  }
  player.emitPosition(secs(to));
  return settle(tester);
}

/// Lets queued stream events and mock HTTP calls finish.
Future<void> settle(WidgetTester tester) => tester.pump(Duration.zero);
