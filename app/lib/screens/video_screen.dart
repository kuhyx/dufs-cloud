import 'dart:async';
import 'dart:io';

import 'package:design_system/design_system.dart';
import 'package:dufs_client/services/app_player.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/playback_tracker.dart';
import 'package:dufs_client/services/sidecar_loader.dart';
import 'package:dufs_client/site/site_app.dart';
import 'package:dufs_client/util/sidecar_subtitles.dart';
import 'package:dufs_client/util/subtitle_track.dart';
import 'package:dufs_client/widgets/cue.dart';
import 'package:dufs_client/widgets/page_footer.dart';
import 'package:dufs_client/widgets/playback_overlay.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen video player streaming over authenticated HTTP (with seeking
/// via HTTP Range).
///
/// Backed by media_kit (libmpv) rather than the platform player so that the
/// library's embedded ASS subtitle tracks render with their original styling
/// and can be switched at runtime.
class VideoScreen extends StatefulWidget {
  /// Creates a player for [path] using [client], remembering where it was
  /// left off under [progressPath].
  const VideoScreen({
    required this.client,
    required this.path,
    required this.progressPath,
    required this.title,
    this.sidecars = const [],
    this.playerFactory,
    this.flashFor,
    super.key,
  });

  /// The dufs client (supplies the URL and auth headers).
  final DufsClient client;

  /// Absolute cloud path of the stream played (may be a proxy remux).
  final String path;

  /// The original file's cloud path, which playback progress is keyed on.
  final String progressPath;

  /// The file's name, shown under the video.
  final String title;

  /// Subtitle files beside the video, loaded as extra tracks once it opens.
  final List<SidecarSubtitle> sidecars;

  /// Overrides how the player is built (tests inject a fake).
  final AppPlayerFactory? playerFactory;

  /// How long the warning glyph stays up after a failed save
  /// (default: [PlaybackTracker.defaultFlashFor]; tests can pass a
  /// shorter duration).
  final Duration? flashFor;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  AppPlayer? _player;
  PlaybackTracker? _tracker;
  StreamSubscription<List<SubtitleTrackInfo>>? _tracksSub;
  List<SubtitleTrackInfo> _tracks = const [];
  SubtitleTrackInfo? _selected;
  String? _error;

  /// Where [VideoScreen.sidecars] are downloaded to; deleted on dispose.
  Directory? _sidecarDir;

  /// Whether the automatic track choice has already been applied. Matroska
  /// tracks arrive after playback starts and the stream fires repeatedly, so
  /// without this the player would keep overriding a manual selection.
  bool _autoSelected = false;

  /// Whether sidecar tracks are still on their way. Until they are in, only
  /// an English choice is final, so an embedded non-English default does not
  /// beat an English sidecar (the web client, seeing both at once, would not
  /// let it).
  late bool _sidecarsPending = widget.sidecars.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    final player = (widget.playerFactory ?? MediaKitPlayer.new)();
    final tracker = _tracker = PlaybackTracker(
      client: widget.client,
      progressPath: widget.progressPath,
      player: player,
      flashFor: widget.flashFor,
    )..start();
    try {
      _tracksSub = player.subtitleTracks.listen(_onTracks);
      await player.open(
        widget.client.fileUri(widget.path),
        widget.client.authHeaders,
        start: await tracker.resumeAt(),
      );
      if (!mounted) {
        await player.dispose();
        return;
      }
      setState(() => _player = player);
    } on Exception catch (e) {
      tracker.dispose();
      await player.dispose();
      if (mounted) setState(() => _error = '$e');
      return;
    }
    unawaited(_loadSidecars(player));
  }

  /// Adds [VideoScreen.sidecars] as tracks. Outside [_init]'s error handling
  /// on purpose: a subtitle problem must never stop a video that plays.
  Future<void> _loadSidecars(AppPlayer player) async {
    // The browser build has no temporary folder to hand them to the player.
    if (widget.sidecars.isEmpty || siteApp) return;
    try {
      final dir = _sidecarDir = await Directory.systemTemp.createTemp('subs');
      if (!mounted) return unawaited(_deleteSidecarDir());
      await loadSidecars(
        client: widget.client,
        player: player,
        sidecars: widget.sidecars,
        dir: dir,
        isActive: () => mounted,
      );
    } on FileSystemException catch (e) {
      debugPrint('sidecar subtitles unavailable: $e');
    } finally {
      _sidecarsPending = false;
      // Settle the automatic choice now, whether or not a sidecar loaded:
      // a failed one never triggers another track-list emission.
      if (mounted) _onTracks(_tracks);
    }
  }

  void _onTracks(List<SubtitleTrackInfo> tracks) {
    if (!mounted) return;
    setState(() => _tracks = tracks);
    if (_autoSelected || tracks.isEmpty) return;
    final pick = pickDefaultSubtitle(tracks);
    // Latch only once something was actually chosen. Matroska tracks arrive
    // progressively, so an early emission can hold nothing worth selecting
    // (e.g. only the forced signs/songs track) while the English default is
    // still to come — burning the latch there would leave subtitles off for
    // the whole file.
    if (pick == null) return;
    if (_sidecarsPending && !isEnglish(pick.language)) return;
    _autoSelected = true;
    unawaited(_select(pick));
  }

  Future<void> _select(SubtitleTrackInfo? track) async {
    final player = _player;
    setState(() => _selected = track);
    if (player != null) await player.setSubtitleTrack(track);
  }

  @override
  void dispose() {
    unawaited(_tracksSub?.cancel());
    // Before the player goes: the tracker saves the spot it holds right now.
    _tracker?.dispose();
    unawaited(_player?.dispose());
    unawaited(_deleteSidecarDir());
    super.dispose();
  }

  /// libmpv reads a sidecar in full when it is added, so the copies can go
  /// as soon as the screen does.
  Future<void> _deleteSidecarDir() async {
    try {
      await _sidecarDir?.delete(recursive: true);
    } on FileSystemException catch (_) {
      // Already gone or never written; the OS clears its temp dir anyway.
    }
  }

  /// Menu value meaning "no subtitles".
  ///
  /// The menu is keyed by track id rather than by [SubtitleTrackInfo?] because
  /// `PopupMenuButton` reports a null selection as a *dismissal*
  /// (`onCanceled`), so an "Off" entry carrying a null value could never fire.
  static const _offValue = '';

  /// The track carrying [id], or null for [_offValue] — and for an id that is
  /// no longer in the list, which turns subtitles off rather than silently
  /// swapping in an unrelated language.
  SubtitleTrackInfo? _trackById(String id) {
    for (final track in _tracks) {
      if (track.id == id) return track;
    }
    return null;
  }

  /// Subtitle picker; hidden until the demuxer reports at least one track.
  Widget? _subtitleButton() {
    if (_tracks.isEmpty) return null;
    return PopupMenuButton<String>(
      icon: Icon(
        _selected == null ? Icons.subtitles_off_outlined : Icons.subtitles,
        semanticLabel: 'Subtitles',
      ),
      onSelected: (id) => unawaited(_select(_trackById(id))),
      itemBuilder: (context) => [
        CheckedPopupMenuItem<String>(
          value: _offValue,
          checked: _selected == null,
          child: const Icon(Icons.subtitles_off, semanticLabel: 'Off'),
        ),
        for (final track in _tracks)
          CheckedPopupMenuItem<String>(
            value: track.id,
            checked: _selected?.id == track.id,
            child: Text(subtitleLabel(track)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final subtitles = _subtitleButton();
    // Always dark regardless of the app's own theme — see the matching
    // comment in image_screen.dart.
    return Theme(
      data: buildDarkTheme(),
      child: AppPage(
        name: widget.title,
        body: Column(
          children: [
            Expanded(
              child: Center(
                child: _error != null
                    ? ErrorState(spoken: 'Could not play: $_error')
                    : player == null
                    ? const AppProgress()
                    : PlaybackOverlay(
                        tracker: _tracker!,
                        child: player.buildSurface(),
                      ),
              ),
            ),
            PageFooter(name: widget.title, action: subtitles),
          ],
        ),
      ),
    );
  }
}
