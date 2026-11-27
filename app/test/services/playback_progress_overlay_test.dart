import 'dart:async';

import 'package:dufs_client/models/playback_progress.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/playback_progress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/dufs_client_harness.dart';

/// A `/.progress/Media` listing with one file, `a.mp4`.
const _listing = '''
<D:multistatus xmlns:D="DAV:">
  <D:response><D:href>/.progress/Media/a.mp4.json</D:href>
    <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat></D:response>
</D:multistatus>
''';

/// A server holding `/Media/a.mp4` at 30 s, written at [savedAt]; every PUT
/// waits on [putGate] when it is set.
DufsClient _server({int? savedAt, Completer<void>? putGate}) => clientWith(
  MockClient((req) async {
    if (req.method == 'PUT') {
      if (putGate != null) await putGate.future;
      return http.Response('', 201);
    }
    if (savedAt == null) return http.Response('', 404);
    if (req.method == 'PROPFIND') return http.Response(_listing, 207);
    return http.Response(
      '{"positionSec":30,"durationSec":90,"updatedAt":$savedAt}',
      200,
    );
  }),
);

PlaybackProgress _at(double pos, int updatedAt) => PlaybackProgress.at(
  positionSec: pos,
  durationSec: 90,
  updatedAt: updatedAt,
);

void main() {
  setUp(resetRecentProgressWrites);

  test('a write still in flight already shows in its folder', () async {
    final gate = Completer<void>();
    final client = _server(putGate: gate);
    final put = client.writeProgress('Media//a.mp4', _at(40, 5));
    final map = await client.listProgress('/Media/');
    expect(map.keys, ['/Media/a.mp4']);
    expect(map['/Media/a.mp4']!.positionSec, 40);
    gate.complete();
    await put;
  });

  test('a newer local write beats the server copy', () async {
    final client = _server(savedAt: 3);
    await client.writeProgress('/Media/a.mp4', _at(50, 4));
    expect(
      (await client.listProgress('/Media'))['/Media/a.mp4']!.positionSec,
      50,
    );
  });

  test('an equal or newer server copy wins over the local write', () async {
    for (final savedAt in [4, 9]) {
      resetRecentProgressWrites();
      final client = _server(savedAt: savedAt);
      await client.writeProgress('/Media/a.mp4', _at(50, 4));
      final map = await client.listProgress('/Media');
      expect(map['/Media/a.mp4']!.positionSec, 30);
    }
  });

  test('only writes directly inside the listed folder count', () async {
    final client = _server();
    await client.writeProgress('/Media/sub/b.mp4', _at(20, 1));
    await client.writeProgress('/c.mp4', _at(20, 1));
    expect(await client.listProgress('/Media'), isEmpty);
    expect((await client.listProgress('/')).keys, ['/c.mp4']);
  });

  test('a write that failed still shows (as on the web client)', () async {
    final client = clientWith(
      MockClient((req) async => http.Response('', 500)),
    );
    await expectLater(
      client.writeProgress('/d.mp4', const PlaybackProgress.done(updatedAt: 2)),
      throwsException,
    );
    expect((await client.listProgress('/'))['/d.mp4']!.finished, isTrue);
  });

  test('resetRecentProgressWrites forgets every write', () async {
    final client = _server();
    await client.writeProgress('/e.mp4', _at(20, 1));
    resetRecentProgressWrites();
    expect(await client.listProgress('/'), isEmpty);
  });
}
