import 'package:dufs_client/widgets/share_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/finders.dart';

import 'support/wcag.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the browse bar opens the live links', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await openMore(tester);
    await tester.tap(spoken('Shared links'));
    await tester.pumpAndSettle();
    final sheet = tester.widget<ShareSheet>(find.byType(ShareSheet));
    expect(sheet.paths, isEmpty);
    await auditWcag(tester);
  });

  testWidgets('the select bar shares the selected paths', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('data.bin'));
    await tester.pump();
    await tester.tap(find.text('doc.txt'));
    await tester.pump();
    await tester.tap(spoken('Share link'));
    await tester.pumpAndSettle();
    final sheet = tester.widget<ShareSheet>(find.byType(ShareSheet));
    expect(sheet.paths, unorderedEquals(['/data.bin', '/doc.txt']));
    await auditWcag(tester);
  });
}
