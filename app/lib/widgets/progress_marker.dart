/// How a grid card shows a media file's saved playback progress, mirroring
/// the web client's `setMarker` (web/src/elements/grid-tile.ts): a thin bar
/// filled to the watched share, or a done glyph once finished. No text.
/// The look lives only here, so a later change edits this one file.
library;

import 'package:design_system/design_system.dart';
import 'package:dufs_client/models/playback_progress.dart';
import 'package:material_ui/material_ui.dart';

/// Height of the bar along the card's bottom edge.
const double progressBarHeight = 4;

/// The watched share (0..1) to draw as a bar, or null for no bar: no
/// progress, a finished file (it gets [DoneMarker]) or an unknown duration.
double? progressFraction(PlaybackProgress? progress) {
  if (progress == null || progress.finished || progress.durationSec <= 0) {
    return null;
  }
  return (progress.positionSec / progress.durationSec).clamp(0.0, 1.0);
}

/// The bar: an ink track at 55 % with the accent fill to [fraction]. It
/// never takes a tap, so the card under it still opens.
class ProgressBarMarker extends StatelessWidget {
  /// Creates a bar filled to [fraction] of its width.
  const ProgressBarMarker({required this.fraction, super.key});

  /// The filled share of the width, 0..1.
  final double fraction;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ColoredBox(
        color: AppPalette.ink.withValues(alpha: 0.55),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: fraction,
            heightFactor: 1,
            child: const ColoredBox(color: AppPalette.accent),
          ),
        ),
      ),
    );
  }
}

/// The finished glyph: a 22 dp accent disc holding an ink check.
class DoneMarker extends StatelessWidget {
  /// Creates the glyph.
  const DoneMarker({super.key});

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: SizedBox.square(
        dimension: 22,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppPalette.accent,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.check,
            size: 16,
            color: AppPalette.ink,
            semanticLabel: 'Watched',
          ),
        ),
      ),
    );
  }
}
