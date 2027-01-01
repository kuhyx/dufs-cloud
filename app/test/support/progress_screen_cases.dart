import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:dufs_client/services/playback_tracker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_app_player.dart';
import 'no_words.dart';
import 'progress_server.dart';

/// Builds the player screen under test for [server] and [player].
typedef ScreenBuilder =
    Widget Function(ProgressServer server, FakeAppPlayer player);

const _saved125 = '{"positionSec":125.3,"durationSec":600,"updatedAt":1}';

Duration _s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

/// Plays to [to] seconds in 1 s steps (no jump, so no seek is inferred).
Future<void> _walk(WidgetTester tester, FakeAppPlayer player, num to) async {
  for (var t = 0; t < to; t++) {
    player.emitPosition(_s(t));
  }
  player.emitPosition(_s(to));
  // Deliver the reports, then build the frame that shows them.
  await tester.pump();
  await tester.pump();
}

Future<FakeAppPlayer> _open(
  WidgetTester tester,
  ProgressServer server,
  ScreenBuilder build,
) async {
  final player = FakeAppPlayer();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: build(server, player),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

/// The resume/save/flash/semantics cases every player screen must pass.
/// [progressFile] is the URL path of the screen's progress file; [title] is
/// the one string the screen may paint.
void progressScreenCases(
  ScreenBuilder build, {
  required String progressFile,
  required String title,
}) {
  testWidgets('opens at the saved spot and never seeks to it', (tester) async {
    final server = ProgressServer(saved: _saved125);
    final player = await _open(tester, server, build);
    expect(server.gets, contains(progressFile));
    expect(player.starts, [_s(125.3)]);
    player.emitDuration(_s(600));
    await tester.pumpAndSettle();
    expect(player.seeks, isEmpty);
    await expectWcagAaa(tester);
  });

  testWidgets('opens at 0 when nothing is saved', (tester) async {
    final player = await _open(tester, ProgressServer(), build);
    expect(player.starts, [Duration.zero]);
    await expectWcagAaa(tester);
  });

  testWidgets('saves the spot when the screen is left', (tester) async {
    final server = ProgressServer();
    final player = await _open(tester, server, build);
    player.emitDuration(_s(600));
    await _walk(tester, player, 45);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: const SizedBox(),
      ),
    );
    await tester.pumpAndSettle();
    expect(server.puts, hasLength(1));
    expect(
      server.puts.single,
      startsWith('{"positionSec":45,"durationSec":600,"updatedAt":'),
    );
    expect(server.putPaths, [progressFile]);
    expect(player.disposed, isTrue);
    await expectWcagAaa(tester);
  });

  testWidgets('a failed save flashes one glyph and no words', (tester) async {
    final server = ProgressServer()..failPuts = true;
    final player = await _open(tester, server, build);
    player.emitDuration(_s(600));
    await _walk(tester, player, 70);
    player
      ..emitPlaying(value: true)
      ..emitPlaying(value: false);
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.warning_amber), findsOneWidget);
    expectNoWords(tester, content: {title});
    await tester.pump(PlaybackTracker.defaultFlashFor);
    expect(find.byIcon(Icons.warning_amber), findsNothing);
    await expectWcagAaa(tester);
  });

  testWidgets('exposes the live position as a semantics value', (tester) async {
    final semantics = tester.ensureSemantics();
    final player = await _open(tester, ProgressServer(), build);
    await _walk(tester, player, 12);
    expect(tester.getSemantics(_valued('12')), isSemantics(value: '12'));
    player.emitPosition(_s(13.4));
    await tester.pump();
    await tester.pump();
    expect(_valued('12'), findsNothing);
    expect(tester.getSemantics(_valued('13')), isSemantics(value: '13'));
    semantics.dispose();
    await expectWcagAaa(tester);
  });
}

/// The Semantics node carrying [value] as its value.
Finder _valued(String value) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.value == value,
  description: 'Semantics valued "$value"',
);
