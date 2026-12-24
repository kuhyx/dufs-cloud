import 'package:material_ui/material_ui.dart';

/// `MaterialApp.builder` that never paints tooltips. Framework widgets
/// (BackButton, PopupMenuButton) add worded tooltips on long-press; the
/// textgate rule allows no visible chrome words, while semantics keep them.
Widget hideTooltips(BuildContext context, Widget? child) =>
    TooltipVisibility(visible: false, child: child ?? const SizedBox.shrink());

/// One-word hover / long-press name for an unclear glyph (textgate's
/// one-word tooltip exception). Re-enables tooltips under [hideTooltips].
Widget glyphTip(String word, Widget child) => TooltipVisibility(
  visible: true,
  child: Tooltip(message: word, child: child),
);
