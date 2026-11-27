import 'dart:async';

import 'package:dufs_client/services/dufs_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A fake dufs that serves one saved progress body and records every PUT,
/// for the playback-progress tracker and player-screen tests.
class ProgressServer {
  /// Serves [saved] (a JSON body) on GET, or 404 when null.
  ProgressServer({this.saved});

  /// The saved progress body; null answers 404.
  String? saved;

  /// When set, GETs wait on it (a slow read).
  Completer<void>? readGate;

  /// Makes every PUT fail with a 500.
  bool failPuts = false;

  /// URL paths of every GET.
  final List<String> gets = [];

  /// Bodies of every PUT, in order.
  final List<String> puts = [];

  /// URL paths of every PUT.
  final List<String> putPaths = [];

  /// A client backed by this server.
  late final DufsClient client = DufsClient(
    baseUrl: 'https://host',
    username: 'u',
    password: 'p',
    httpClient: MockClient(_handle),
  );

  Future<http.Response> _handle(http.Request req) async {
    if (req.method == 'PUT') {
      puts.add(req.body);
      putPaths.add(req.url.path);
      return http.Response('', failPuts ? 500 : 201);
    }
    gets.add(req.url.path);
    if (readGate != null) await readGate!.future;
    final body = saved;
    return body == null ? http.Response('', 404) : http.Response(body, 200);
  }
}
