import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/fake_webview_platform.dart';
import 'support/finders.dart';

import 'support/wcag.dart';

/// Polls in real time until [finder] shows: under a loaded full-suite run real
/// file I/O can take longer than any fixed delay.
Future<void> _pollFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 50 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
}

/// Taps data.bin and waits until the app says [message].
Future<void> _downloadUntil(WidgetTester tester, String message) async {
  // The download does real temp-file I/O, so drive it in the real zone.
  await tester.runAsync(() => tester.tap(find.text('data.bin')));
  await _pollFor(tester, spokenContaining(message));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // BrowserScreen pushes a real VideoScreen, which builds a MediaKitPlayer
  // (libmpv) rather than a fake — so the native library has to be loaded here
  // exactly as main.dart does it.
  MediaKit.ensureInitialized();

  setUp(() {
    WebViewPlatform.instance = FakeWebViewPlatform();
  });

  testWidgets('tapping a non-media, non-text file saves it to Download/ '
      'and offers to open it', (tester) async {
    // It used to write the file into app-private storage and say so, which
    // named a location no file manager can open. Now the bytes are staged in
    // the temp dir, moved into the public Download/ collection, and the toast
    // names the spot MediaStore actually chose (renamed on collision).
    final settings = await testSettings(configured: true);
    final downloads = FakeDownloads();
    await tester.pumpWidget(
      browserApp(settings, browserMock(), tmp: tmpDir, downloads: downloads),
    );
    await tester.pumpAndSettle();
    await _downloadUntil(tester, 'Saved to Download/');
    expect(downloads.staged.single, endsWith('data.bin'));
    expect(File(downloads.staged.single).readAsBytesSync(), [1, 2, 3]);
    expect(spoken('Saved to Download/data.bin (1)'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // snackbar slides in
    await tester.tap(messageAction('Open'));
    await tester.pumpAndSettle();
    expect(downloads.opened.single.name, 'data.bin (1)');
    expect(spokenContaining('No app can open'), findsNothing);
    await auditWcag(tester);
  });

  testWidgets('Open with no viewer says so', (tester) async {
    final settings = await testSettings(configured: true);
    final downloads = FakeDownloads(openOk: false);
    await tester.pumpWidget(
      browserApp(settings, browserMock(), tmp: tmpDir, downloads: downloads),
    );
    await tester.pumpAndSettle();
    await _downloadUntil(tester, 'Saved to Download/');
    await tester.pump(const Duration(seconds: 1)); // snackbar slides in
    await tester.tap(messageAction('Open'));
    await tester.pumpAndSettle();
    expect(spoken('No app can open data.bin (1)'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('a MediaStore failure is a download failure', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(
      browserApp(
        settings,
        browserMock(),
        tmp: tmpDir,
        downloads: FakeDownloads(failSave: true),
      ),
    );
    await tester.pumpAndSettle();
    await _downloadUntil(tester, 'Download failed');
    expect(spokenContaining('Download failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await auditWcag(tester);
  });

  testWidgets('a download shows progress and can be cancelled', (tester) async {
    final settings = await testSettings(configured: true);
    final downloads = FakeDownloads();
    // Sync: an awaited real I/O future never completes in the fake zone.
    final tmp = Directory.systemTemp.createTempSync('dufs_test');
    await tester.pumpWidget(
      browserApp(
        settings,
        slowGetMock(),
        tmp: () async => tmp,
        downloads: downloads,
      ),
    );
    await tester.pumpAndSettle();
    // pump() must stay outside runAsync, so the cancel is a second block;
    // the body keeps dribbling in real time in between.
    await tester.runAsync(() async {
      await tester.tap(find.text('data.bin'));
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tester.pump();
    expect(find.text('1/1 · data.bin'), findsOneWidget);
    expect(find.textContaining('% · '), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(spoken('Cancel'));
    });
    await _pollFor(tester, spoken('Download cancelled'));
    expect(spoken('Download cancelled'), findsOneWidget);
    expect(spoken('Cancel'), findsNothing);
    expect(downloads.staged, isEmpty);
    // The half-written staging file is gone, so nothing partial lingers.
    expect(tmp.listSync(), isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await auditWcag(tester);
  });

  testWidgets('tapping a text file opens the editor', (tester) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(browserApp(settings, browserMock()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('doc.txt'));
    await tester.pumpAndSettle();
    // The editor screen shows a Save action.
    expect(spoken('Save'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('download via the popup menu, and a download error', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    await tester.pumpWidget(
      browserApp(settings, browserMock(downloadFail: true), tmp: tmpDir),
    );
    await tester.pumpAndSettle();
    // The last tile is a file (folders sort first); open its menu.
    await tester.tap(find.byIcon(Icons.more_vert).last);
    await tester.pumpAndSettle();
    await tester.tap(spoken('Download'));
    await tester.pump();
    // Staging dir, sink close and partial delete are all real I/O.
    await settleIo(tester);
    expect(spokenContaining('Download failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await auditWcag(tester);
  });
}
