import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The line under a full-page viewer: the [name] of the thing on the page and
/// its own button. Where [AppPage] floats a back button (a window, a web
/// page), the line is as tall as that button, so it lies over no content.
class PageFooter extends StatelessWidget {
  /// Creates the line for [name].
  const PageFooter({required this.name, this.action, super.key});

  /// The name of the thing on the page.
  final String name;

  /// A button that belongs to that thing, before the name.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final floatingBack =
        (kIsWeb || defaultTargetPlatform != TargetPlatform.android) &&
        (ModalRoute.of(context)?.impliesAppBarDismissal ?? false);
    final end = floatingBack ? AppPage.room.bottom : AppSpacing.md;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(left: AppSpacing.md, right: end),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: floatingBack ? AppPage.room.bottom : 0,
          ),
          child: Row(
            children: [
              ?action,
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
