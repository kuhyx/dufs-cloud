import 'package:design_system/design_system.dart';
import 'package:dufs_client/screens/video_screen.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/util/sidecar_subtitles.dart';
import 'package:dufs_client/util/subtitle_track.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'support/dufs_client_harness.dart';
import 'support/fake_app_player.dart';

import 'support/wcag.dart';

/// Serves any `.srt`; no saved progress; accepts progress writes.
final DufsClient _client = clientWith(
  MockClient((req) async {
    if (req.method == 'PUT') return http.Response('', 201);
    return req.url.path.endsWith('.srt')
        ? http.Response('1\n00:00:01,000 --> 00:00:02,000\nHi\n', 200)
        : http.Response('', 404);
  }),
);

const _sidecar = SidecarSubtitle(path: '/M/Film.eng.srt', language: 'eng');

/// An embedded Italian track the muxer flagged default.
const _italian = SubtitleTrackInfo(id: '1', language: 'ita', isDefault: true);

VideoScreen _screen(FakeAppPlayer player) => VideoScreen(
  client: _client,
  path: '/M/Film.mkv',
  progressPath: '/M/Film.mkv',
  title: 'Film.mkv',
  sidecars: const [_sidecar],
  playerFactory: () => player,
);

/// Lets the sidecar download (real file IO, outside the fake clock) finish.
Future<void> _settleSidecars(WidgetTester tester, FakeAppPlayer player) async {
  for (var i = 0; i < 50 && player.addedSubtitles.isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('loads the sidecar into the player as an English track', (
    tester,
  ) async {
    final player = FakeAppPlayer();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: _screen(player),
      ),
    );
    await tester.pumpAndSettle();
    await _settleSidecars(tester, player);

    final added = player.addedSubtitles.single;
    expect(added.title, 'English');
    expect(added.language, 'eng');
    await auditWcag(tester);
  });

  testWidgets('an English sidecar beats an embedded non-English default', (
    tester,
  ) async {
    final player = FakeAppPlayer();
    player.onAddSubtitle = (title, language) => player.emitTracks([
      _italian,
      SubtitleTrackInfo(id: '2', language: language, title: title),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: _screen(player),
      ),
    );
    await tester.pumpAndSettle();

    // The embedded track is demuxed first; it must not be locked in yet.
    player.emitTracks(const [_italian]);
    await tester.pumpAndSettle();
    expect(player.selections, isEmpty);

    await _settleSidecars(tester, player);
    expect(player.selections.map((t) => t?.id), ['2']);
    await auditWcag(tester);
  });

  testWidgets('falls back to the embedded default if the sidecar fails', (
    tester,
  ) async {
    // The sidecar is "added" but never listed, as when libmpv rejects it.
    final player = FakeAppPlayer();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: _screen(player),
      ),
    );
    await tester.pumpAndSettle();
    player.emitTracks(const [_italian]);
    await tester.pumpAndSettle();

    await _settleSidecars(tester, player);
    expect(player.selections.map((t) => t?.id), ['1']);
    await auditWcag(tester);
  });
}
