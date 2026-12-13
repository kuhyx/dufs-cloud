import 'dart:io';

import 'package:dufs_client/services/sidecar_loader.dart';
import 'package:dufs_client/util/sidecar_subtitles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/dufs_client_harness.dart';
import '../support/fake_app_player.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('sidecar_t'));
  tearDown(() => dir.delete(recursive: true));

  const eng = SidecarSubtitle(path: '/M/Movie.eng.srt', language: 'eng');
  const sdh = SidecarSubtitle(
    path: '/M/Movie.eng-sdh.srt',
    language: 'eng',
    title: 'SDH',
  );

  test(
    'downloads each sidecar with the login and adds it as a track',
    () async {
      final auths = <String?>[];
      final client = clientWith(
        MockClient((req) async {
          auths.add(req.headers['authorization']);
          // Raw bytes, not UTF-8: a CP1250 release must reach libmpv untouched.
          return http.Response.bytes([0x31, 0x0a, 0xb9], 200);
        }),
      );
      final player = FakeAppPlayer();
      await loadSidecars(
        client: client,
        player: player,
        sidecars: [eng, sdh],
        dir: dir,
        isActive: () => true,
      );
      expect(auths, everyElement(startsWith('Basic ')));
      expect(player.addedSubtitles.map((s) => (s.title, s.language)), [
        ('English', 'eng'),
        ('SDH', 'eng'),
      ]);
      final first = File(player.addedSubtitles.first.path);
      expect(first.path, endsWith('.srt'));
      expect(await first.readAsBytes(), [0x31, 0x0a, 0xb9]);
    },
  );

  test('skips a sidecar that fails to download, keeps the rest', () async {
    final client = clientWith(
      MockClient(
        (req) async => req.url.path.contains('sdh')
            ? http.Response('', 404)
            : http.Response('1', 200),
      ),
    );
    final player = FakeAppPlayer();
    await loadSidecars(
      client: client,
      player: player,
      sidecars: [sdh, eng],
      dir: dir,
      isActive: () => true,
    );
    expect(player.addedSubtitles.single.language, 'eng');
    expect(player.addedSubtitles.single.title, 'English');
  });

  test('adds nothing once the screen has closed', () async {
    final client = clientWith(MockClient((_) async => http.Response('1', 200)));
    final player = FakeAppPlayer();
    await loadSidecars(
      client: client,
      player: player,
      sidecars: [eng],
      dir: dir,
      isActive: () => false,
    );
    expect(player.addedSubtitles, isEmpty);
  });
}
