/// Fills an empty cloud with the invented files of `web_sample/`, which the
/// site build serves beside the app as `sample/`.
library;

import 'dart:typed_data';

import 'package:dufs_client/site/cloud_store.dart';

/// Cloud path to the file under `sample/`.
const Map<String, String> kSampleFiles = {
  '/Photos/Mountain lake.jpg': 'mountain-lake.jpg',
  '/Photos/Night city.jpg': 'night-city.jpg',
  '/Photos/Sunset.jpg': 'sunset.jpg',
  '/Videos/Bouncing shapes.mp4': 'shapes.mp4',
  '/.thumbs/Videos/Bouncing shapes.mp4.jpg': 'shapes-thumb.jpg',
  '/Music/Morning scale.mp3': 'morning-scale.mp3',
  '/Music/Slow chords.mp3': 'slow-chords.mp3',
  '/Documents/Trip plan.pdf': 'trip-plan.pdf',
  '/Documents/Packing list.txt': 'packing-list.txt',
  '/Welcome.md': 'DOCS-welcome.md',
};

/// Writes every sample file [fetch] can give into [store], dated a few days
/// apart before [now].
Future<void> seedSamples(
  CloudStore store,
  Future<Uint8List?> Function(String name) fetch, {
  required DateTime now,
}) async {
  var age = 1;
  for (final MapEntry(key: path, value: name) in kSampleFiles.entries) {
    final bytes = await fetch(name);
    if (bytes == null) continue;
    await store.write(path, bytes, at: now.subtract(Duration(days: age++)));
  }
}
