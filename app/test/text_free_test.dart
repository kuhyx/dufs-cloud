// Guard for the textgate rule: no chrome words on any screen kuhy sees.
// File names, typed values and units are content and are allow-listed.
import 'package:design_system/design_system.dart';
import 'package:dufs_client/models/transfer_progress.dart';
import 'package:dufs_client/screens/settings_screen.dart';
import 'package:dufs_client/screens/text_editor_screen.dart';
import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/cloud_index.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/ui/glyph_tip.dart';
import 'package:dufs_client/widgets/folder_picker.dart';
import 'package:dufs_client/widgets/indexing_view.dart';
import 'package:dufs_client/widgets/transfer_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/finders.dart';
import 'support/no_words.dart';

import 'support/wcag.dart';

/// File names and extensions from [rootListing], plus filter units.
const _content = {
  'Sub', 'pic.jpg', 'clip.mp4', 'doc.txt', 'data.bin', //
  'jpg', 'mp4', 'txt', 'bin', 'MB', 'https://h',
};

Widget _shell(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: buildLightTheme(),
  darkTheme: buildDarkTheme(),
  builder: hideTooltips,
  home: home,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('unconfigured browser has no words', (tester) async {
    final settings = await testSettings(configured: false);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    expectNoWords(tester);
    await auditWcag(tester);
  });

  testWidgets('listing, menus, dialogs and select bar have no words', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    expectNoWords(tester, content: _content);

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    expectNoWords(tester, content: _content);
    await tester.tap(find.byIcon(Icons.delete).last);
    await tester.pumpAndSettle();
    expectNoWords(tester, content: _content);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    await openMore(tester);
    expectNoWords(tester, content: _content);
    await tester.tap(find.byIcon(Icons.create_new_folder));
    await tester.pumpAndSettle();
    expectNoWords(tester, content: _content);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('data.bin'));
    await tester.pump();
    expectNoWords(tester, content: _content);
    await auditWcag(tester);
  });

  testWidgets('filter sheet has no words', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.filter_alt_outlined));
    await tester.pumpAndSettle();
    expectNoWords(tester, content: _content);
    await auditWcag(tester);
  });

  testWidgets('error snack has no words', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(
      browserApp(settings, browserMock(deleteFail: true)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expectNoWords(tester, content: _content);
    await auditWcag(tester);
  });

  testWidgets('settings screen has no words', (tester) async {
    final settings = await testSettings(configured: true);
    await AutoMovePrefs(
      settings.prefs,
    ).setLast(AutoMoveReport(finishedAt: DateTime.now(), moved: 3, failed: 1));
    await tester.pumpWidget(_shell(SettingsScreen(settings: settings)));
    await tester.pumpAndSettle();
    expectNoWords(tester, content: {'https://h', 'u'});
    await auditWcag(tester);
  });

  testWidgets('folder picker, indexing and transfer card have no words', (
    tester,
  ) async {
    final client = DufsClient(
      baseUrl: 'https://h',
      username: 'u',
      password: 'p',
      httpClient: browserMock(),
    );
    await tester.pumpWidget(
      _shell(FolderPicker(client: client, initialPath: '/', count: 2)),
    );
    await tester.pumpAndSettle();
    expectNoWords(tester, content: {..._content, '/'});

    await tester.pumpWidget(
      _shell(
        Scaffold(
          body: IndexingView(
            progress: const IndexProgress(folders: 3, entries: 9, path: '/'),
            onCancel: () {},
          ),
        ),
      ),
    );
    expectNoWords(tester);

    await tester.pumpWidget(
      _shell(
        Scaffold(
          body: TransferCard(
            progress: const TransferProgress(
              kind: TransferKind.upload,
              index: 1,
              total: 2,
              name: 'pic.jpg',
              done: 5,
              size: 10,
            ),
            onCancel: () {},
          ),
        ),
      ),
    );
    expectNoWords(tester, content: {'1/2 · pic.jpg'});
    await auditWcag(tester);
  });

  testWidgets('text editor error and save cue have no words', (tester) async {
    final failing = DufsClient(
      baseUrl: 'https://h',
      username: 'u',
      password: 'p',
      httpClient: MockClient((_) async => http.Response('', 500)),
    );
    await tester.pumpWidget(
      _shell(TextEditorScreen(client: failing, path: '/n.txt', title: 'n.txt')),
    );
    await tester.pumpAndSettle();
    expectNoWords(tester, content: {'n.txt'});
    await auditWcag(tester);
  });
}
