import 'package:design_system/design_system.dart';
import 'package:dufs_client/widgets/page_footer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/finders.dart';

import 'support/wcag.dart';

void main() {
  testWidgets('the controls under the files stay over the keyboard', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    final height = tester.view.physicalSize.height;
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(TextField)).bottom,
      lessThanOrEqualTo((height - 900) / tester.view.devicePixelRatio),
    );
    expect(spoken('Upload').hitTestable(), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('the floating back button lies beside the file name', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: const Scaffold(body: SizedBox()),
      ),
    );
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push<void>(
          MaterialPageRoute(
            builder: (_) => const AppPage(
              body: Column(
                children: [
                  Expanded(child: SizedBox(key: Key('content'))),
                  PageFooter(name: 'a.pdf'),
                ],
              ),
            ),
          ),
        );
    await tester.pumpAndSettle();
    final back = tester.getRect(find.byType(BackButton));
    expect(
      back.overlaps(tester.getRect(find.byKey(const Key('content')))),
      isFalse,
    );
    expect(back.overlaps(tester.getRect(find.text('a.pdf'))), isFalse);
    await auditWcag(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
