import 'dart:io';

import 'package:dufs_client/models/playback_progress.dart';
import 'package:dufs_client/services/playback_progress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/dufs_client_harness.dart';

/// A `.progress/Media` multistatus: the folder itself, a sub-folder, two
/// progress files, a stray non-JSON file and a broken JSON file.
const _progressXml = '''
<D:multistatus xmlns:D="DAV:">
  <D:response><D:href>/.progress/Media/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype>
    </D:prop></D:propstat></D:response>
  <D:response><D:href>/.progress/Media/sub.json/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype>
    </D:prop></D:propstat></D:response>
  <D:response><D:href>/.progress/Media/a%20b.mp4.json</D:href>
    <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat></D:response>
  <D:response><D:href>/.progress/Media/song.mp3.json</D:href>
    <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat></D:response>
  <D:response><D:href>/.progress/Media/notes.txt</D:href>
    <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat></D:response>
  <D:response><D:href>/.progress/Media/bad.mkv.json</D:href>
    <D:propstat><D:prop><D:resourcetype/></D:prop></D:propstat></D:response>
</D:multistatus>
''';

void main() {
  // Writes are remembered for the in-flight overlay; start each test clean.
  setUp(resetRecentProgressWrites);

  test('progressFilePath mirrors the original path under /.progress', () {
    expect(progressFilePath('/Media/a b.mp4'), '/.progress/Media/a b.mp4.json');
    expect(
      progressFilePath('Media//x/../y.mp3'),
      '/.progress/Media/y.mp3.json',
    );
  });

  group('readProgress', () {
    test('GETs the encoded progress URL and parses it', () async {
      Uri? url;
      final client = clientWith(
        MockClient((req) async {
          url = req.url;
          expect(req.method, 'GET');
          expect(req.headers['authorization'], startsWith('Basic '));
          return http.Response(
            '{"positionSec":61.5,"durationSec":600,"updatedAt":3}',
            200,
          );
        }),
      );
      final p = await client.readProgress('/Media/a b.mp4');
      expect(url.toString(), 'https://host/.progress/Media/a%20b.mp4.json');
      expect(p!.positionSec, 61.5);
    });

    test('404, network error and bad JSON are all no progress', () async {
      for (final mock in [
        MockClient((_) async => http.Response('', 404)),
        MockClient((_) async => throw const SocketException('down')),
        MockClient((_) async => http.Response('{not json', 200)),
        MockClient((_) async => http.Response('[1]', 200)),
      ]) {
        expect(await clientWith(mock).readProgress('/a.mp4'), isNull);
      }
    });
  });

  group('writeProgress', () {
    test('PUTs the exact body to the encoded URL', () async {
      late http.Request seen;
      final client = clientWith(
        MockClient((req) async {
          seen = req;
          return http.Response('', 201);
        }),
      );
      await client.writeProgress(
        '/Media/a b.mp4',
        const PlaybackProgress.at(
          positionSec: 120,
          durationSec: 600,
          updatedAt: 9,
        ),
      );
      expect(seen.method, 'PUT');
      expect(
        seen.url.toString(),
        'https://host/.progress/Media/a%20b.mp4.json',
      );
      expect(seen.body, '{"positionSec":120,"durationSec":600,"updatedAt":9}');
    });

    test('a failed PUT throws so the player can flash', () async {
      final client = clientWith(
        MockClient((_) async => http.Response('', 500)),
      );
      await expectLater(
        client.writeProgress(
          '/a.mp4',
          const PlaybackProgress.done(updatedAt: 1),
        ),
        throwsException,
      );
    });
  });

  group('listProgress', () {
    test('one PROPFIND, then GETs only the JSON files', () async {
      final requests = <String>[];
      final client = clientWith(
        MockClient((req) async {
          requests.add('${req.method} ${req.url.path}');
          if (req.method == 'PROPFIND') {
            expect(req.headers['depth'], '1');
            return http.Response(_progressXml, 207);
          }
          return switch (req.url.path) {
            '/.progress/Media/a%20b.mp4.json' => http.Response(
              '{"positionSec":30,"durationSec":90,"updatedAt":1}',
              200,
            ),
            '/.progress/Media/song.mp3.json' => http.Response(
              '{"finished":true,"updatedAt":2}',
              200,
            ),
            _ => http.Response('nope', 200),
          };
        }),
      );
      final map = await client.listProgress('/Media');
      expect(map.keys, unorderedEquals(['/Media/a b.mp4', '/Media/song.mp3']));
      expect(map['/Media/a b.mp4']!.positionSec, 30);
      expect(map['/Media/song.mp3']!.finished, isTrue);
      expect(requests.where((r) => r.startsWith('PROPFIND')), [
        'PROPFIND /.progress/Media',
      ]);
      expect(requests.where((r) => r.startsWith('GET')), hasLength(3));
    });

    test('the root folder lists /.progress itself', () async {
      String? path;
      final client = clientWith(
        MockClient((req) async {
          path = req.url.path;
          return http.Response('', 404);
        }),
      );
      expect(await client.listProgress('/'), isEmpty);
      expect(path, '/.progress');
    });

    test('a missing folder or any failure is an empty map', () async {
      for (final mock in [
        MockClient((_) async => http.Response('', 404)),
        MockClient((_) async => http.Response('<not xml', 207)),
        MockClient((_) async => throw const SocketException('down')),
      ]) {
        expect(await clientWith(mock).listProgress('/Media'), isEmpty);
      }
    });
  });
}
