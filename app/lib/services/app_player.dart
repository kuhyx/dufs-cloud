/// The video-playback seam.
///
/// [AppPlayer] is the whole surface `VideoScreen` is allowed to touch, so the
/// screen's tests can drive a plain Dart fake instead of booting libmpv.
/// [MediaKitPlayer] is the only implementation that talks to the plugin, and
/// it stays deliberately thin: pure delegation, no logic worth testing twice.
library;

import 'package:dufs_client/util/subtitle_track.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Builds the player backing the video screen; injectable for tests.
typedef AppPlayerFactory = AppPlayer Function();

/// A video player able to stream authenticated HTTP and switch between the
/// subtitle tracks embedded in the file.
abstract class AppPlayer {
  /// Starts playing [uri] at [start], sending [headers] (dufs Basic auth)
  /// with it. Resuming goes through [start], never a [seek] after open: on
  /// Android that seek races media_kit's surface setup, and libmpv then
  /// replays everything from the keyframe before it at the end of the file.
  Future<void> open(
    Uri uri,
    Map<String, String> headers, {
    Duration start = Duration.zero,
  });

  /// Emits the file's embedded subtitle tracks as they are demuxed.
  ///
  /// Matroska tracks are not known at open time, so this fires later — and
  /// more than once — rather than resolving with the first frame.
  Stream<List<SubtitleTrackInfo>> get subtitleTracks;

  /// Selects [track], or turns subtitles off when it is null.
  Future<void> setSubtitleTrack(SubtitleTrackInfo? track);

  /// Adds the local subtitle file at [filePath] as one more selectable track,
  /// without selecting it: it then arrives on [subtitleTracks] like an
  /// embedded one, so the picker and the automatic choice treat both alike.
  /// Waits for the file opened by [open] to load first, and completes only
  /// once the new track has been listed on [subtitleTracks].
  Future<void> addSubtitleFile(
    String filePath, {
    required String title,
    required String language,
  });

  /// Playback position, as it advances.
  Stream<Duration> get position;

  /// Total duration, once the demuxer knows it.
  Stream<Duration> get duration;

  /// Whether playback is currently running.
  Stream<bool> get playing;

  /// Resumes playback.
  Future<void> play();

  /// Pauses playback.
  Future<void> pause();

  /// Jumps to [to].
  Future<void> seek(Duration to);

  /// The video surface widget. Not used by audio-only playback.
  Widget buildSurface();

  /// Releases the native player.
  Future<void> dispose();
}

/// [AppPlayer] backed by media_kit (libmpv + libass), which renders the
/// library's embedded ASS subtitles with their original styling.
class MediaKitPlayer implements AppPlayer {
  /// Creates the underlying libmpv player, attaching a video output unless
  /// [attachVideo] is false.
  ///
  /// Pass false for audio-only playback, which needs no video texture, and in
  /// tests: the video output registers a native texture, and once attached
  /// every subsequent `open` blocks on a platform channel a `flutter test`
  /// host does not have. It must stay true for video — media_kit requires the
  /// output to be attached *before* `open` for the picture to render at all.
  MediaKitPlayer({bool attachVideo = true}) {
    _player = Player(configuration: _libassConfig);
    if (attachVideo) _controller = VideoController(_player);
  }

  /// libass renders the library's ASS tracks with their own styling,
  /// positioning and karaoke timing. Without this media_kit falls back to
  /// drawing plain Flutter text — mpv is even started with
  /// `sub-visibility: no` — which loses all of that.
  ///
  /// On Android fontconfig cannot see the system fonts, so libass needs a real
  /// font file bundled as an asset or it renders nothing at all.
  static const _libassConfig = PlayerConfiguration(
    libass: true,
    libassAndroidFont: 'assets/fonts/subfont.ttf',
    libassAndroidFontName: 'DejaVu Sans',
  );

  late final Player _player;
  late final VideoController _controller;

  /// libmpv options set before every open.
  ///
  /// `demuxer-seekable-cache=no`: on Android, media_kit attaches the video
  /// surface after playback starts and then seeks to the current spot. That
  /// seek, served from the demuxer cache right after the track refresh, made
  /// the libmpv bundled for Android replay everything from the keyframe
  /// before it once the file ended (the Pixel's player jumped 149.9 -> 116.7,
  /// or back to 0 for a file played from the start).
  static const mpvOptions = {'demuxer-seekable-cache': 'no'};

  @override
  Future<void> open(
    Uri uri,
    Map<String, String> headers, {
    Duration start = Duration.zero,
  }) async {
    // A browser plays with its own <video>, which has no libmpv to set.
    if (!kIsWeb) {
      final native = _player.platform! as NativePlayer;
      for (final MapEntry(:key, :value) in mpvOptions.entries) {
        await native.setProperty(key, value);
      }
    }
    await _player.open(
      Media(
        uri.toString(),
        httpHeaders: headers,
        start: start > Duration.zero ? start : null,
      ),
    );
  }

  /// Reads libmpv property [name] (tests check [mpvOptions] took effect).
  @visibleForTesting
  Future<String> mpvProperty(String name) =>
      (_player.platform! as NativePlayer).getProperty(name);

  @override
  Stream<List<SubtitleTrackInfo>> get subtitleTracks =>
      _player.stream.tracks.map(subtitleInfosFrom);

  @override
  Future<void> setSubtitleTrack(SubtitleTrackInfo? track) =>
      _player.setSubtitleTrack(
        track == null
            ? SubtitleTrack.no()
            : SubtitleTrack(track.id, track.title, track.language),
      );

  @override
  Future<void> addSubtitleFile(
    String filePath, {
    required String title,
    required String language,
  }) async {
    // `sub-add` fails while no file is loaded, and `open` returns before mpv
    // has loaded it; a real (non-placeholder) video track means it has.
    bool loaded(Tracks t) => t.video.any((v) => v.id != 'auto' && v.id != 'no');
    final ready =
        loaded(_player.state.tracks) ||
        // `any`, not `firstWhere`: it answers false rather than throwing when
        // the screen closes (and the stream with it) mid-wait.
        await _player.stream.tracks
            .any(loaded)
            .timeout(const Duration(seconds: 30));
    final native = _player.platform! as NativePlayer;
    if (!ready || native.disposed) return;
    final before = _player.state.tracks.subtitle.length;
    // `auto`, not media_kit's `select`: the screen chooses the track.
    await native.command([
      'sub-add',
      filePath,
      'auto',
      title,
      if (language.isNotEmpty) language,
    ]);
    // mpv lists the track a moment after `sub-add` returns; a caller that
    // re-reads the list right away (the screen's automatic choice) needs it.
    if (_player.state.tracks.subtitle.length > before) return;
    await _player.stream.tracks
        .any((t) => t.subtitle.length > before)
        .timeout(const Duration(seconds: 5), onTimeout: () => false);
  }

  @override
  Stream<Duration> get position => _player.stream.position;

  @override
  Stream<Duration> get duration => _player.stream.duration;

  @override
  Stream<bool> get playing => _player.stream.playing;

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration to) => _player.seek(to);

  @override
  Widget buildSurface() => Video(
    controller: _controller,
    // libass draws the subtitles into the video frame itself, so
    // media_kit's Flutter subtitle widget would render them a second time
    // — unstyled, and stranded in the letterbox below the picture.
    subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
  );

  @override
  Future<void> dispose() => _player.dispose();
}

/// The real, user-selectable subtitle tracks in [tracks].
///
/// A named function rather than an inline closure so it can be exercised
/// directly: the underlying mpv stream only emits when the track list
/// *changes*, which never happens for a file that fails to load.
List<SubtitleTrackInfo> subtitleInfosFrom(Tracks tracks) => tracks.subtitle
    .where((t) => !isPlaceholderTrack(t))
    .map(toTrackInfo)
    .toList();

/// Flattens a media_kit [SubtitleTrack] into the plugin-free
/// [SubtitleTrackInfo].
///
/// mpv's synthetic `no`/`auto` entries are kept out by the caller; `forced` is
/// inferred from the title because media_kit does not expose the flag (see
/// [looksForcedTitle]).
SubtitleTrackInfo toTrackInfo(SubtitleTrack track) => SubtitleTrackInfo(
  id: track.id,
  language: track.language ?? '',
  title: track.title ?? '',
  isDefault: track.isDefault ?? false,
  isForced: looksForcedTitle(track.title ?? ''),
);

/// Whether [track] is one of mpv's synthetic placeholder entries rather than a
/// real embedded track. The picker renders its own "Off" entry instead.
bool isPlaceholderTrack(SubtitleTrack track) =>
    track.id == 'no' || track.id == 'auto';
