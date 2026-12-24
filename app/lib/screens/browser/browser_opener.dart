import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/screens/audio_screen.dart';
import 'package:dufs_client/screens/browser/browser_batch.dart';
import 'package:dufs_client/screens/image_screen.dart';
import 'package:dufs_client/screens/pdf_screen.dart'
    if (dart.library.js_interop) 'package:dufs_client/site/pdf_screen_web.dart';
import 'package:dufs_client/screens/text_editor_screen.dart';
import 'package:dufs_client/screens/video_screen.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/public_downloads.dart';
import 'package:dufs_client/util/drive_link.dart';
import 'package:dufs_client/util/sidecar_subtitles.dart';
import 'package:material_ui/material_ui.dart';

/// Opening an entry in the viewer that matches its type.
mixin BrowserOpener on BrowserBatch {
  /// Opens a folder, a viewer for media/text, or downloads anything else.
  Future<void> open(DirEntry entry) async {
    final client = dufsClient;
    if (client == null) return;
    if (entry.isDir) {
      navigate(entry.path);
    } else if (entry.isImage) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              ImageScreen(client: client, path: entry.path, title: entry.name),
        ),
      );
    } else if (entry.isVideo) {
      // Stream the original, never the browser `.mp4` remux: that one is built
      // with `-map 0:v:0 -map 0:a:0?` (generate_video_proxies.sh) and so has
      // every embedded subtitle track stripped out, which is exactly what this
      // player exists to show. libmpv handles the containers and AC3/DTS that
      // the browser proxy was made for. `MediaMeta.proxyPath` stays for the web
      // client.
      //
      // The one exception is `appProxyPath`, a Matroska remux made only for
      // audio libmpv cannot decode (TrueHD/MLP), which would otherwise play as
      // silent video. It keeps the subtitle tracks, so preferring it loses
      // nothing.
      final playbackPath = metaIndex[entry.path]?.appProxyPath ?? entry.path;
      await _play(
        client,
        VideoScreen(
          client: client,
          path: playbackPath,
          // Progress is keyed on the original, as on the web client.
          progressPath: entry.path,
          title: entry.name,
          // `Movie.eng.srt` beside `Movie.mkv`, as the web client pairs them.
          sidecars: sidecarSubtitles(entry, listing),
        ),
      );
    } else if (entry.isAudio) {
      await _play(
        client,
        AudioScreen(
          client: client,
          path: entry.path,
          progressPath: entry.path,
          title: entry.name,
        ),
      );
    } else if (entry.isPdf) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PdfScreen(client: client, path: entry.path, title: entry.name),
        ),
      );
    } else if (entry.isText) {
      if (entry.isDriveLink && await _openDoc(client, entry)) return;
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TextEditorScreen(
            client: client,
            path: entry.path,
            title: entry.name,
          ),
        ),
      );
    } else {
      await download(entry);
    }
  }

  /// Opens the Google Doc behind a link page; false leaves it to the text view.
  Future<bool> _openDoc(DufsClient client, DirEntry entry) async {
    try {
      final url = driveLinkTarget(await client.readText(entry.path));
      if (url == null) return false;
      return await (widget.publicDownloads ?? PublicDownloads()).openLink(url);
    } on Exception {
      return false;
    }
  }

  /// Shows a [player], then lists the folder's markers again. It waits for
  /// the route to be disposed, not just popped: the player's final save
  /// starts as its screen is torn down, after the pop, and the listing's
  /// overlay of in-flight writes only knows a save once it has started.
  Future<void> _play(DufsClient client, Widget player) async {
    final route = MaterialPageRoute<void>(builder: (_) => player);
    await Navigator.of(context).push(route);
    await route.completed;
    if (mounted) await loadMarkers(client);
  }
}
