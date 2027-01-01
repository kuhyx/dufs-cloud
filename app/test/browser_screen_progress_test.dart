import 'dart:async';

import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/screens/audio_screen.dart';
import 'package:dufs_client/screens/browser/browser_fields.dart';
import 'package:dufs_client/screens/browser/browser_opener.dart';
import 'package:dufs_client/screens/browser_screen.dart';
import 'package:dufs_client/services/playback_progress.dart';
import 'package:dufs_client/widgets/entry_tile.dart';
import 'package:dufs_client/widgets/progress_marker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/marker_server.dart';

import 'support/wcag.dart';

final Finder _bar = find.byType(ProgressBarMarker);
final Finder _done = find.byType(DoneMarker);

Future<MarkerServer> _open(WidgetTester tester, {MarkerServer? server}) async {
  final s = server ?? MarkerServer();
  final settings = await testSettings(configured: true);
  await tester.pumpWidget(browserApp(settings, s.client));
  await tester.pumpAndSettle();
  return s;
}

BrowserFields _state(WidgetTester tester) =>
    tester.state(find.byType(BrowserScreen)) as BrowserFields;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Opening audio pushes a real AudioScreen (libmpv), as in the open tests.
  MediaKit.ensureInitialized();

  // A player test of the same run may have left a newer spot behind.
  setUp(resetRecentProgressWrites);

  testWidgets('a folder lists its progress once and marks its tiles', (
    tester,
  ) async {
    final server = await _open(tester);
    expect(server.markerLists, ['/.progress']);
    expect(_bar, findsOneWidget);
    expect(_done, findsOneWidget);
    expect(
      find.ancestor(of: _bar, matching: find.byType(EntryTile)),
      findsOneWidget,
    );
    expect(
      tester.widget<ProgressBarMarker>(_bar).fraction,
      closeTo(0.25, 0.001),
    );
    await auditWcag(tester);
  });

  testWidgets('the root listing hides the .progress folder', (tester) async {
    await _open(tester);
    expect(find.text('.progress'), findsNothing);
    expect(find.text('Sub'), findsOneWidget);
    expect(
      _state(tester).listing.map((e) => e.name),
      unorderedEquals(['Sub', 'song.mp3', 'clip.mp4', 'note.txt']),
    );
    await auditWcag(tester);
  });

  testWidgets('a refresh lists the folder progress again', (tester) async {
    final server = await _open(tester);
    await tester.fling(find.text('song.mp3'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(server.markerLists, ['/.progress', '/.progress']);
    expect(_bar, findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('a late answer for a folder already left is dropped', (
    tester,
  ) async {
    final server = MarkerServer()..rootMarkersGate = Completer<void>();
    await _open(tester, server: server);
    expect(_bar, findsNothing);
    await tester.tap(find.text('Sub'));
    await tester.pumpAndSettle();
    expect(server.markerLists, ['/.progress', '/.progress/Sub']);
    server.rootMarkersGate!.complete();
    await tester.pumpAndSettle();
    expect(_state(tester).markers, isEmpty);
    expect(find.text('x.mp3'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('returning from the player lists the folder again, but only '
      'once the player screen is gone', (tester) async {
    final server = await _open(tester);
    await tester.tap(find.text('song.mp3'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AudioScreen), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    // Mid exit transition: the player (and its final save) still lives.
    expect(find.byType(AudioScreen), findsOneWidget);
    expect(server.markerLists, ['/.progress']);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(AudioScreen), findsNothing);
    expect(server.markerLists, ['/.progress', '/.progress']);
    await auditWcag(tester);
  });

  testWidgets('search results show no markers and never list progress', (
    tester,
  ) async {
    final server = await _open(tester);
    await tester.enterText(find.byType(TextField), 'song');
    await tester.pumpAndSettle();
    expect(find.text('song.mp3'), findsOneWidget);
    expect(find.text('clip.mp4'), findsNothing);
    expect(_bar, findsNothing);
    expect(_done, findsNothing);
    // Back from a player opened from the results: still no listing.
    await tester.tap(find.text('song.mp3'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AudioScreen), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(AudioScreen), findsNothing);
    expect(server.markerLists, ['/.progress']);
    // Leaving the results lists the folder again (the spot may have moved).
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(server.markerLists, ['/.progress', '/.progress']);
    expect(_bar, findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('back out of search results lists the folder again', (
    tester,
  ) async {
    final server = await _open(tester);
    await tester.enterText(find.byType(TextField), 'song');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('note.txt'), findsOneWidget);
    expect(server.markerLists, ['/.progress', '/.progress']);
    await auditWcag(tester);
  });

  testWidgets('open() without a client does nothing', (tester) async {
    final settings = await testSettings(configured: false);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    final opener = tester.state(find.byType(BrowserScreen)) as BrowserOpener;
    await opener.open(
      const DirEntry(
        name: 'a.mp3',
        path: '/a.mp3',
        kind: EntryKind.file,
        size: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AudioScreen), findsNothing);
    await auditWcag(tester);
  });
}
