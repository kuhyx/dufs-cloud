import 'package:dufs_client/ui/glyph_tip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('glyphTip shows its word on long-press under hideTooltips', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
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
  });
}
