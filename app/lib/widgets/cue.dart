import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// What happened, shown as a tinted glyph instead of a sentence.
enum CueKind {
  /// The action finished.
  success,

  /// The action failed.
  error,

  /// The user stopped the action.
  cancelled,

  /// The action waits for the server and runs by itself once it answers.
  queued,
}

/// A status glyph: shape and colour differ per [kind], and [spoken] is the
/// screen-reader label (never painted).
class CueGlyph extends StatelessWidget {
  /// Creates the glyph for [kind].
  const CueGlyph({
    required this.kind,
    this.spoken,
    this.size = 24,
    this.color,
    super.key,
  });

  /// Which outcome this shows.
  final CueKind kind;

  /// Screen-reader label, e.g. the old error sentence.
  final String? spoken;

  /// Icon size.
  final double size;

  /// Takes the place of the colour of [kind], on a bar of that colour.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, tint) = switch (kind) {
      CueKind.success => (Icons.check_circle, scheme.primary),
      CueKind.error => (Icons.error, scheme.error),
      CueKind.cancelled => (Icons.cancel, scheme.onSurfaceVariant),
      CueKind.queued => (Icons.schedule_send, scheme.tertiary),
    };
    return Icon(icon, color: color ?? tint, size: size, semanticLabel: spoken);
  }
}

/// A full-area failure state: a large error glyph, plus [onRetry] as a
/// refresh button when the action can be repeated.
class ErrorState extends StatelessWidget {
  /// Creates the state; [spoken] carries the error for screen readers.
  const ErrorState({required this.spoken, this.onRetry, super.key});

  /// Screen-reader label (the error message).
  final String spoken;

  /// Retries the failed action, when there is one.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CueGlyph(kind: CueKind.error, spoken: spoken, size: 48),
        if (onRetry != null)
          IconButton(
            icon: const Icon(Icons.refresh, semanticLabel: 'Retry'),
            onPressed: onRetry,
          ),
      ],
    ),
  );
}

/// Shows the shared floating message: a [CueGlyph], optional [detail]
/// (content only: file names, counts) and an optional icon [action], whose
/// [spoken] text is for a screen reader. Errors also buzz.
void showCue(
  BuildContext context,
  CueKind kind, {
  required String spoken,
  String? detail,
  ({IconData icon, String spoken, VoidCallback onPressed})? action,
}) {
  final error = kind == CueKind.error;
  if (error) HapticFeedback.heavyImpact().ignore();
  // The red bar keeps the colour it was shown with, so its ink does too.
  final fixed = error ? context.statusColors.onStatus : null;
  showMark(
    context,
    // Reads the theme as it is now: showMark takes its ink once, so a bar left
    // up while the theme turns would keep light words on a light bar.
    Builder(
      builder: (context) {
        // The ink of the bar, for the glyph too: its shape says the kind.
        final ink = fixed ?? Theme.of(context).colorScheme.onInverseSurface;
        return Row(
          children: [
            CueGlyph(kind: kind, spoken: spoken, color: ink),
            if (detail != null) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  detail,
                  style: TextStyle(color: ink),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        );
      },
    ),
    error: error,
    action: action == null
        ? null
        : (
            icon: action.icon,
            label: action.spoken,
            onPressed: action.onPressed,
          ),
  );
}
