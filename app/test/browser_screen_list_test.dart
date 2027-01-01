import 'package:dufs_client/screens/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/fake_webview_platform.dart';
import 'support/finders.dart';

import 'support/wcag.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // BrowserScreen pushes a real VideoScreen, which builds a MediaKitPlayer
  // (libmpv) rather than a fake — so the native library has to be loaded here
  // exactly as main.dart does it.
  MediaKit.ensureInitialized();

  setUp(() {
    WebViewPlatform.instance = FakeWebViewPlatform();
  });

  testWidgets('unconfigured shows a hint and no upload button', (tester) async {
    final settings = await testSettings(configured: false);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    expect(spokenContaining('Tap the gear'), findsOneWidget);
    expect(uploadButton, findsNothing);
    await auditWcag(tester);
  });

  testWidgets('lists entries with icons and sizes', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    expect(find.text('Sub'), findsOneWidget);
    expect(find.text('pic.jpg'), findsOneWidget);
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.text('doc.txt'), findsOneWidget);
    expect(find.text('30 B'), findsOneWidget);
    expect(find.byIcon(Icons.folder), findsOneWidget);
    expect(find.byIcon(Icons.insert_drive_file), findsOneWidget);
    expect(uploadButton, findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('opening a folder, then going up', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sub'));
    await tester.pumpAndSettle();
    expect(spoken('This folder is empty'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await tester.pumpAndSettle();
    expect(find.text('pic.jpg'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('a listing error is surfaced', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock(listFail: true)));
    await tester.pumpAndSettle();
    expect(spokenContaining('Exception'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('retry after a listing error lists the folder again', (
    tester,
  ) async {
    var fail = true;
    final mock = MockClient((req) async {
      if (req.method != 'PROPFIND') return http.Response('', 404);
      if (fail) return http.Response('', 500);
      return http.Response(listingXml(rootListing), 207);
    });
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, mock));
    await tester.pumpAndSettle();
    expect(find.text('pic.jpg'), findsNothing);
    fail = false;
    await tester.tap(spoken('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('pic.jpg'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('opening settings and saving re-bootstraps', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await openMore(tester);
    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    // Back on the browser after re-bootstrap.
    expect(find.text('pic.jpg'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('closing settings without saving keeps the listing', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await openMore(tester);
    await tester.tap(find.byIcon(Icons.settings));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('pic.jpg'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('pull to refresh reloads the listing', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await tester.fling(find.text('pic.jpg'), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(find.text('pic.jpg'), findsOneWidget);
    await auditWcag(tester);
  });
}
