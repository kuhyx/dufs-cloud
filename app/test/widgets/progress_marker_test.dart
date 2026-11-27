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

/// The fill's share of the track's width.
double _filled(WidgetTester tester) {
  final track = tester.getSize(_bar);
  final fill = tester.getSize(
    find.descendant(of: _bar, matching: find.byType(ColoredBox)).last,
  );
  return fill.width / track.width;
}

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
    expect(_filled(tester), closeTo(0.25, 0.001));
    final colors = tester
        .widgetList<ColoredBox>(
          find.descendant(of: _bar, matching: find.byType(ColoredBox)),
        )
        .map((b) => b.color)
        .toList();
    expect(colors, [AppPalette.ink.withValues(alpha: 0.55), AppPalette.accent]);
  });

  testWidgets('the bar never overfills and never blocks a tap', (tester) async {
    await _pump(tester, _at(500, 120));
    expect(_filled(tester), 1);
    expect(
      find.ancestor(of: _bar, matching: find.byType(IgnorePointer)),
      findsWidgets,
    );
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
    expect(disc.size, const Size(22, 22));
    expect(disc.left, ink.left + 4);
    // 4 dp above the preview's bottom edge, which is the name line's top.
    expect(disc.bottom, name.top - 4 - 4);
    final check = tester.widget<Icon>(find.byIcon(Icons.check));
    expect(check.size, 16);
    expect(check.color, AppPalette.ink);
  });

  testWidgets('no progress or an unknown duration: nothing', (tester) async {
    for (final p in [null, _at(30, 0)]) {
      await _pump(tester, p);
      expect(_bar, findsNothing);
      expect(_done, findsNothing);
    }
  });

  test('progressFraction follows the web setMarker rule', () {
    expect(progressFraction(null), isNull);
    expect(progressFraction(const PlaybackProgress.done(updatedAt: 1)), isNull);
    expect(progressFraction(_at(5, 0)), isNull);
    expect(progressFraction(_at(45, 90)), 0.5);
    expect(progressFraction(_at(91, 90)), 1);
  });
}
