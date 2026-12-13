/// Loading a video's sidecar subtitle files into the player.
///
/// Each sidecar is fetched through [DufsClient], with the dufs login, into a
/// temp file and handed to the player as a local path, rather than leaving
/// libmpv to fetch the URL with whatever headers it happens to hold.
library;

import 'dart:io';

import 'package:dufs_client/services/app_player.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/util/paths.dart';
import 'package:dufs_client/util/sidecar_subtitles.dart';
import 'package:flutter/foundation.dart';

/// Downloads each of [sidecars] into [dir] and adds it to [player] as a
/// selectable track. One that fails to download or load is skipped (logged):
/// a broken subtitle file must not cost the video its other tracks. Stops
/// early once [isActive] turns false (the screen was closed).
Future<void> loadSidecars({
  required DufsClient client,
  required AppPlayer player,
  required List<SidecarSubtitle> sidecars,
  required Directory dir,
  required bool Function() isActive,
}) async {
  for (final (i, sub) in sidecars.indexed) {
    if (!isActive()) return;
    try {
      // Index-named: the cloud name can be long and carry any character; the
      // extension stays so libmpv picks the right subtitle parser.
      final file = File('${dir.path}/$i.${extname(sub.path)}');
      final sink = file.openWrite();
      try {
        await client.download(sub.path, onChunk: sink.add);
      } finally {
        await sink.close();
      }
      if (!isActive()) return;
      await player.addSubtitleFile(
        file.path,
        title: sidecarTrackTitle(sub),
        language: sub.language,
      );
    } on Exception catch (e) {
      debugPrint('sidecar subtitle ${sub.path} skipped: $e');
    }
  }
}
