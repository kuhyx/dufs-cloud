import 'package:dufs_client/screens/text_editor_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';

import 'support/wcag.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> tapDoc(
    WidgetTester tester,
    FakeDownloads downloads, {
    String url = 'https://docs.google.com/d/1',
    int status = 200,
  }) async {
    final settings = await testSettings(configured: true);
    final mock = MockClient((req) async {
      if (req.method == 'PROPFIND') {
        return http.Response(listingXml([('/Plan.link.html', false, 5)]), 207);
      }
      return req.url.path == '/Plan.link.html'
          ? http.Response('<a href="$url">Plan</a>', status)
          : http.Response('', 404);
    });
    await tester.pumpWidget(browserApp(settings, mock, downloads: downloads));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plan.link.html'));
    await tester.pumpAndSettle();
  }

  testWidgets('a Google Doc opens at Google', (tester) async {
    final downloads = FakeDownloads();
    await tapDoc(tester, downloads);
    expect(downloads.links, [Uri.parse('https://docs.google.com/d/1')]);
    expect(find.byType(TextEditorScreen), findsNothing);
    await auditWcag(tester);
  });

  testWidgets('a link page that leads elsewhere shows as text', (tester) async {
    final downloads = FakeDownloads();
    await tapDoc(tester, downloads, url: 'https://evil.example/');
    expect(downloads.links, isEmpty);
    expect(find.byType(TextEditorScreen), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('a link page that cannot be read shows as text', (tester) async {
    await tapDoc(tester, FakeDownloads(), status: 500);
    expect(find.byType(TextEditorScreen), findsOneWidget);
    await auditWcag(tester);
  });
}
