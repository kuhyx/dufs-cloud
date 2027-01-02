import 'package:design_system/design_system.dart';
import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/models/playback_progress.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/widgets/entry_tile.dart';
import 'package:dufs_client/widgets/progress_marker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/finders.dart';

import '../support/wcag.dart';

DufsClient _client() => DufsClient(
  baseUrl: 'https://h',
  username: 'u',
  password: 'p',
  httpClient: MockClient((_) async => http.Response('', 404)),
);

const _entry = DirEntry(
  name: 'song.mp3',
  path: '/song.mp3',
  kind: EntryKind.file,
  size: 10,
);

Future<void> _pump(WidgetTester tester, PlaybackProgress? progress) =>
    tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 160,
              height: 200,
              child: EntryTile(
                client: _client(),
                entry: _entry,
                onTap: () {},
                onDelete: () {},
                progress: progress,
              ),
            ),
          ),
        ),
      ),
    );

PlaybackProgress _at(double pos, double dur) =>
    PlaybackProgress.at(positionSec: pos, durationSec: dur, updatedAt: 1);

final Finder _bar = find.byType(ProgressBarMarker);
final Finder _done = find.byType(DoneMarker);

/// The shared indicator inside the marker.
LinearProgressIndicator _fill(WidgetTester tester) => tester.widget(
  find.descendant(of: _bar, matching: find.byType(LinearProgressIndicator)),
);

void main() {
  testWidgets('in progress: a 4 dp bar on the card bottom edge, filled', (
    tester,
  ) async {
    await _pump(tester, _at(30, 120));
    expect(_bar, findsOneWidget);
    expect(_done, findsNothing);
    final bar = tester.getRect(_bar);
    final ink = tester.getRect(find.byType(InkWell).first);
    expect(bar.height, 4);
    expect(bar.bottom, ink.bottom);
    expect(bar.left, ink.left);
    expect(bar.width, ink.width);
    expect(_fill(tester).value, closeTo(0.25, 0.001));
    // The colours are the theme's, not the card's own.
    expect(_fill(tester).color, isNull);
    expect(_fill(tester).backgroundColor, isNull);
    await auditWcag(tester);
  });

  testWidgets('the bar never overfills and never blocks a tap', (tester) async {
    await _pump(tester, _at(500, 120));
    expect(_fill(tester).value, 1);
    expect(
      find.ancestor(of: _bar, matching: find.byType(IgnorePointer)),
      findsWidgets,
    );
    await auditWcag(tester);
  });

  testWidgets('finished: the done glyph at the preview bottom-left', (
    tester,
  ) async {
    await _pump(tester, const PlaybackProgress.done(updatedAt: 1));
    expect(_bar, findsNothing);
    expect(_done, findsOneWidget);
    expect(spoken('Watched'), findsOneWidget);
    final disc = tester.getRect(_done);
    final ink = tester.getRect(find.byType(InkWell).first);
    final name = tester.getRect(find.text('song.mp3'));
    expect(disc.left, ink.left + 4);
    // 4 dp above the preview's bottom edge, which is the name line's top.
    expect(disc.bottom, name.top - 4 - 4);
    final mark = find.descendant(of: _done, matching: find.byType(Icon));
    expect(tester.widget<Icon>(mark).icon, Icons.check);
    expect(
      tester.widget<Icon>(mark).color,
      tester.element(mark).statusColors.success,
    );
    await auditWcag(tester);
  });

  testWidgets('no progress or an unknown duration: nothing', (tester) async {
    for (final p in [null, _at(30, 0)]) {
      await _pump(tester, p);
      expect(_bar, findsNothing);
      expect(_done, findsNothing);
    }
    await auditWcag(tester);
  });

  test('progressFraction follows the web setMarker rule', () {
    expect(progressFraction(null), isNull);
    expect(progressFraction(const PlaybackProgress.done(updatedAt: 1)), isNull);
    expect(progressFraction(_at(5, 0)), isNull);
    expect(progressFraction(_at(45, 90)), 0.5);
    expect(progressFraction(_at(91, 90)), 1);
  });
}
