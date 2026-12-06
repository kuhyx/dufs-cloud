import 'dart:async';

import 'package:dufs_client/models/playback_progress.dart';
import 'package:dufs_client/services/app_player.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/playback_progress.dart';
import 'package:flutter/widgets.dart';

/// Remembers where a file was left off, for both the video and the audio
/// screen: [resumeAt] gives the spot to open at, and the spot is saved while
/// it plays.
///
/// Works only through [AppPlayer]'s streams and `seek`. Seeks made inside
/// media_kit's own video controls never pass through [AppPlayer], so a user
/// seek is recognised as a jump in the reported position instead.
class PlaybackTracker with WidgetsBindingObserver {
  /// Tracks [player] playing the cloud file at [progressPath] (the original
  /// path, not a proxy). [clock] gives ms since the epoch (tests pin it).
  /// [flashFor] is how long the warning glyph stays up after a failed save
  /// (default [defaultFlashFor]; tests can pass a shorter duration).
  PlaybackTracker({
    required this.client,
    required this.progressPath,
    required this.player,
    int Function()? clock,
    Duration? flashFor,
  })  : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        flashFor = flashFor ?? defaultFlashFor;

  /// How often the spot is saved while playing.
  static const saveEvery = Duration(seconds: 10);

  /// Quiet time after the last seek before saving, so dragging a slider
  /// writes once instead of once per step.
  static const seekSettle = Duration(seconds: 1);

  /// How long the warning glyph stays up after a failed save.
  /// Default value used when no custom duration is provided.
  static const defaultFlashFor = Duration(milliseconds: 1500);

  /// How long the warning glyph stays up after a failed save.
  /// Defaults to [defaultFlashFor]; tests can pass a shorter duration.
  final Duration flashFor;

  /// How long opening waits for the saved spot before starting at 0, so a
  /// slow server never holds the player.
  static const readWait = Duration(seconds: 3);

  /// A position change bigger than this between two reports is a seek.
  static const _jump = Duration(seconds: 2);

  /// Where progress is read and written.
  final DufsClient client;

  /// The original cloud path the progress is keyed on.
  final String progressPath;

  /// The player being tracked.
  final AppPlayer player;

  final int Function() _clock;

  /// Current position in whole seconds (read by the screens' Semantics).
  final ValueNotifier<int> seconds = ValueNotifier<int>(0);

  /// True while the failed-save warning glyph should show.
  final ValueNotifier<bool> warning = ValueNotifier<bool>(false);

  final List<StreamSubscription<Object?>> _subs = [];
  late final Future<PlaybackProgress?> _saved;
  Timer? _tick;
  Timer? _seekSave;
  Timer? _flash;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _disposed = false;
  Duration? _resumeJump;
  PlaybackProgress? _lastWritten;

  /// Starts reading the saved spot and listening to the player. Call before
  /// `open` so the first reports are not missed.
  void start() {
    WidgetsBinding.instance.addObserver(this);
    _saved = client.readProgress(progressPath);
    _subs.addAll([
      player.position.listen(_onPosition),
      player.duration.listen((d) => _duration = d),
      player.playing.listen(_onPlaying),
    ]);
    _tick = Timer.periodic(saveEvery, (_) {
      if (_playing) unawaited(_save());
    });
  }

  void _onPosition(Duration position) {
    final jumped = (position - _position).abs() > _jump;
    _position = position;
    seconds.value = position.inSeconds;
    if (!jumped) return;
    final resumeJump = _resumeJump;
    if (resumeJump != null && (position - resumeJump).abs() <= _jump) {
      // Our own resume seek landing, not the user's: nothing new to save.
      _resumeJump = null;
      return;
    }
    _seekSave?.cancel();
    _seekSave = Timer(seekSettle, () => unawaited(_save()));
  }

  /// The spot to open the file at: the saved one, or 0 when there is none,
  /// it is finished, or the read takes longer than [readWait]. The player
  /// opens there instead of seeking (see `AppPlayer.open`).
  Future<Duration> resumeAt() async {
    final saved = await _saved.timeout(readWait, onTimeout: () => null);
    final target = resumeTarget(saved);
    if (target > Duration.zero) {
      _resumeJump = target;
      _lastWritten = saved;
    }
    return target;
  }

  void _onPlaying(bool playing) {
    final paused = _playing && !playing;
    _playing = playing;
    if (paused) unawaited(_save());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      unawaited(_save());
    }
  }

  /// Writes the current spot unless it is under 10 s or already written.
  /// The spot counts as written as soon as the PUT starts, so the burst of
  /// lifecycle changes on backgrounding writes once; a failure undoes that.
  Future<void> _save() async {
    final progress = progressToSave(_position, _duration, _clock());
    if (progress == null || progress.sameSpot(_lastWritten)) return;
    _lastWritten = progress;
    try {
      await client.writeProgress(progressPath, progress);
    } on Exception catch (e) {
      if (identical(_lastWritten, progress)) _lastWritten = null;
      debugPrint('playback progress not saved for $progressPath: $e');
      _flashWarning();
    }
  }

  void _flashWarning() {
    if (_disposed) return;
    warning.value = true;
    _flash?.cancel();
    _flash = Timer(flashFor, () => warning.value = false);
  }

  /// Saves the spot captured right now (the player may be torn down next)
  /// and stops tracking. Safe to call more than once.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _seekSave?.cancel();
    _flash?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    unawaited(_save());
    seconds.dispose();
    warning.dispose();
  }
}
