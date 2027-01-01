import 'package:design_system/design_system.dart';
import 'package:dufs_client/services/playback_tracker.dart';
import 'package:material_ui/material_ui.dart';

/// Wraps a player's surface with the progress tracker's two outputs: an
/// invisible semantics value holding the live position in whole seconds (an
/// accessibility dump can read it; nothing is painted) and the warning glyph
/// that flashes after a failed save.
class PlaybackOverlay extends StatelessWidget {
  /// Overlays [tracker]'s position and warning on [child].
  const PlaybackOverlay({
    required this.tracker,
    required this.child,
    super.key,
  });

  /// The tracker for the file playing in [child].
  final PlaybackTracker tracker;

  /// The player surface or controls.
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      ValueListenableBuilder<int>(
        valueListenable: tracker.seconds,
        // container: a node of its own, so the value is not merged away
        // into an ancestor's.
        builder: (context, seconds, surface) =>
            Semantics(container: true, value: '$seconds', child: surface),
        child: child,
      ),
      Positioned(
        top: AppSpacing.md,
        right: AppSpacing.md,
        child: ValueListenableBuilder<bool>(
          valueListenable: tracker.warning,
          builder: (context, failed, _) => failed
              // Its own ground: the video under it can be any colour.
              ? AppCard(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  child: Icon(
                    Icons.warning_amber,
                    color: context.statusColors.warning,
                    semanticLabel: 'Progress not saved',
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    ],
  );
}
