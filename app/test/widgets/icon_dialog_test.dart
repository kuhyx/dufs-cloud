import 'package:dufs_client/widgets/icon_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('askName resolves the trimmed text on the keyboard action', (
    tester,
  ) async {
    String? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.edit, semanticLabel: 'Ask'),
            onPressed: () async {
              answer = await askName(
                context,
                icon: Icons.edit,
                spoken: 'Rename',
                initial: 'old',
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  new name  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(answer, 'new name');
  });
}
