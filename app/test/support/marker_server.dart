import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'browser_harness.dart';

/// A fake dufs for the folder progress markers: the root holds the
/// `.progress` folder, a sub-folder, two media files with saved progress
/// (`song.mp3` half-way at 30 of 120 s, `clip.mp4` finished) and a text file.
class MarkerServer {
  /// When set, the PROPFIND of `/.progress` (the root's markers) waits on it.
  Completer<void>? rootMarkersGate;

  /// URL paths of every PROPFIND under `/.progress`, in order.
  final List<String> markerLists = [];

  /// The fake network.
  late final http.Client client = MockClient(_handle);

  Future<http.Response> _handle(http.Request req) async {
    final path = Uri.decodeComponent(req.url.path);
    if (req.method == 'PROPFIND') return await _propfind(path);
    return switch (path) {
      '/.progress/song.mp3.json' => http.Response(
        '{"positionSec":30,"durationSec":120,"updatedAt":1}',
        200,
      ),
      '/.progress/clip.mp4.json' => http.Response(
        '{"finished":true,"updatedAt":1}',
        200,
      ),
      _ => http.Response('', 404),
    };
  }

  Future<http.Response> _propfind(String path) async {
    if (path.startsWith('/.progress')) {
      markerLists.add(path);
      if (path != '/.progress') return http.Response('', 404);
      final gate = rootMarkersGate;
      if (gate != null) await gate.future;
      return http.Response(
        listingXml([
          ('/.progress/song.mp3.json', false, 60),
          ('/.progress/clip.mp4.json', false, 40),
        ]),
        207,
      );
    }
    if (path == '/Sub') {
      return http.Response(listingXml([('/Sub/x.mp3', false, 5)]), 207);
    }
    return http.Response(
      listingXml([
        ('/.progress/', true, 0),
        ('/Sub/', true, 0),
        ('/song.mp3', false, 10),
        ('/clip.mp4', false, 20),
        ('/note.txt', false, 30),
      ]),
      207,
    );
  }
}
