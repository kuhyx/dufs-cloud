import 'dart:convert';

import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/share_links.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

DufsClient _client(MockClientHandler handler, {String base = 'https://h'}) =>
    DufsClient(
      baseUrl: base,
      username: 'u',
      password: 'p',
      httpClient: MockClient(handler),
    );

void main() {
  test(
    'createShare posts JSON with the login and returns the full URL',
    () async {
      final seen = <http.Request>[];
      for (final base in ['https://h', 'https://h/']) {
        final client = _client((req) async {
          seen.add(req);
          return http.Response(
            jsonEncode({
              'id': 'i',
              'paths': ['/a'],
              'createdAt': 1,
              'expiresAt': null,
              'url': '/_s/tok',
            }),
            201,
          );
        }, base: base);
        expect(await client.createShare(['/a'], 3600), 'https://h/_s/tok');
      }
      final req = seen.first;
      expect(req.method, 'POST');
      expect(req.url.toString(), 'https://h/_s/api/shares');
      expect(req.headers['authorization'], startsWith('Basic '));
      expect(req.headers['content-type'], startsWith('application/json'));
      expect(jsonDecode(req.body), {
        'paths': ['/a'],
        'ttlSeconds': 3600,
      });
    },
  );

  test('listShares parses links; revokeShare deletes by id', () async {
    final methods = <String>[];
    final client = _client((req) async {
      methods.add('${req.method} ${req.url.path} ${req.body.isEmpty}');
      if (req.method == 'DELETE') return http.Response('', 204);
      return http.Response(
        jsonEncode([
          {
            'id': 'a',
            'paths': ['/x', '/y'],
            'createdAt': 0,
            'expiresAt': 5000,
          },
          {
            'id': 'b',
            'paths': ['/z'],
            'createdAt': 0,
            'expiresAt': null,
          },
        ]),
        200,
      );
    });
    final links = await client.listShares();
    expect(links.map((l) => l.id), ['a', 'b']);
    expect(links.first.paths, ['/x', '/y']);
    expect(links.first.expiresAt, DateTime.fromMillisecondsSinceEpoch(5000));
    expect(links.last.expiresAt, isNull);
    await client.revokeShare('a');
    expect(methods, [
      'GET /_s/api/shares true',
      'DELETE /_s/api/shares/a true',
    ]);
  });

  test('a refused call throws', () async {
    final client = _client((_) async => http.Response('', 403));
    await expectLater(
      client.createShare(['/Media'], null),
      throwsA(isA<Exception>()),
    );
    await expectLater(client.listShares(), throwsA(isA<Exception>()));
    await expectLater(client.revokeShare('a'), throwsA(isA<Exception>()));
  });

  test('lifetimes run from an hour to forever', () {
    expect(shareLifetimes.map((l) => l.$1), ['1h', '1d', '7d', '30d', '∞']);
    expect(shareLifetimes.last.$3, isNull);
  });
}
