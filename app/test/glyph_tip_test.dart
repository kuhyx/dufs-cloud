import 'package:design_system/design_system.dart';
import 'package:dufs_client/ui/glyph_tip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/wcag.dart';

void main() {
  testWidgets('glyphTip shows its word on long-press under hideTooltips', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        builder: hideTooltips,
        home: Scaffold(
          body: Center(
            child: glyphTip(
              'Move',
              IconButton(
                icon: const Icon(Icons.drive_file_move, semanticLabel: 'Move'),
                onPressed: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.longPress(find.byIcon(Icons.drive_file_move));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Move'), findsOneWidget);
    await auditWcag(tester);
  });
}
