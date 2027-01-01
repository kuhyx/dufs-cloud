import 'package:design_system/design_system.dart';
import 'package:dufs_client/widgets/extension_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/finders.dart';

import '../support/wcag.dart';

void main() {
  testWidgets('cycles off → include → exclude → off', (tester) async {
    List<String>? inc;
    List<String>? exc;
    Widget host(List<String> includes, List<String> excludes) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: Scaffold(
        body: ExtensionPicker(
          available: const ['jpg', 'png'],
          includes: includes,
          excludes: excludes,
          onChanged: (i, e) {
            inc = i;
            exc = e;
          },
        ),
      ),
    );

    await tester.pumpWidget(host(const [], const []));
    await tester.tap(find.text('jpg'));
    expect(inc, ['jpg']);
    expect(exc, isEmpty);

    await tester.pumpWidget(host(const ['jpg'], const []));
    await tester.tap(find.text('jpg'));
    expect(inc, isEmpty);
    expect(exc, ['jpg']);

    await tester.pumpWidget(host(const [], const ['jpg']));
    await tester.tap(find.text('jpg'));
    expect(inc, isEmpty);
    expect(exc, isEmpty);
    await auditWcag(tester);
  });

  testWidgets('shows a hint when there are no extensions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: const Scaffold(
          body: ExtensionPicker(
            available: [],
            includes: [],
            excludes: [],
            onChanged: _noop,
          ),
        ),
      ),
    );
    expect(spoken('No extensions in view'), findsOneWidget);
    await auditWcag(tester);
  });
}

void _noop(List<String> a, List<String> b) {}
