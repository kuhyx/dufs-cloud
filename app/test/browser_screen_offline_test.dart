// Offline-first browsing: every folder listing fetched is kept on disk and
// shown at once (offline and after a restart) before the live answer.
import 'dart:async';

import 'package:dufs_client/services/settings.dart';
import 'package:dufs_client/widgets/cue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/finders.dart';
import 'support/offline_support.dart';

import 'support/wcag.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a listing seen once is shown offline after a restart', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sub'));
    await tester.pumpAndSettle();

    await restart(tester, offlineMock());
    expect(find.text('pic.jpg'), findsOneWidget);
    expect(cueOf(CueKind.error), findsNothing);
    expect(spoken('Offline'), findsOneWidget);

    // Sub was opened online too, so its (empty) listing is kept as well.
    await tester.tap(find.text('Sub'));
    await tester.pumpAndSettle();
    expect(cueOf(CueKind.error), findsNothing, reason: 'Sub was kept too');
    await auditWcag(tester);
  });

  testWidgets('the kept listing shows before the live answer arrives', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();

    final live = Completer<http.Response>();
    final slow = MockClient((req) {
      if (req.method == 'PROPFIND') return live.future;
      return Future.syncValue(http.Response('', 404));
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(browserApp(await Settings.load(), slow));
    await tester.pump();
    expect(find.text('pic.jpg'), findsOneWidget);

    live.complete(
      http.Response(listingXml(const [('/fresh.txt', false, 5)]), 207),
    );
    await tester.pumpAndSettle();
    expect(find.text('fresh.txt'), findsOneWidget);
    expect(find.text('pic.jpg'), findsNothing);
    expect(spoken('Offline'), findsNothing);
    await auditWcag(tester);
  });
}
