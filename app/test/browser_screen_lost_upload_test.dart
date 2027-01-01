// After a reinstall the queue comes back from the backup, but the picker's
// read grant does not: the app names the stuck upload and lets the file be
// picked again, then sends it.
import 'package:dufs_client/widgets/cue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'browser_screen_upload_queue_test.dart' show Server;
import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/finders.dart';
import 'support/offline_support.dart';

import 'support/wcag.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a queued upload whose file was lost is picked again and sent', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    final sources = FakeSources({
      'content://old': [1, 2, 3],
      'content://new': [1, 2, 3],
    });
    await queueOffline(tester, settings, sources, 'a.bin', 'content://old');
    expect(pendingBadge('1'), findsOneWidget);
    sources.unreadable.add('content://old');

    final server = Server();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      browserApp(
        settings,
        server.client,
        pick: () async => [sources.pickable('a.bin', 'content://new')],
        sources: sources,
      ),
    );
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(server.puts, isEmpty);
    expect(pendingBadge('1'), findsOneWidget);
    expect(spoken('1 waiting uploads need their file picked again'), findsOne);
    expect(inSnack(CueKind.error), findsOneWidget);

    await tester.tap(messageAction('Pick again'));
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(server.puts, {
      '/a.bin': [1, 2, 3],
    });
    expect(pendingBadge('1'), findsNothing);
    expect(sources.kept, isEmpty);
    await auditWcag(tester);
  });
}
