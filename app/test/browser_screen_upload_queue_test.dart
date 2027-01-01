// Offline-first uploads: an upload that cannot reach the server waits in a
// persisted queue and goes out by itself once the server answers.
import 'dart:convert';

import 'package:dufs_client/screens/browser/browser_uploads.dart';
import 'package:dufs_client/widgets/cue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/browser_harness.dart';
import 'support/browser_mocks.dart';
import 'support/finders.dart';
import 'support/offline_support.dart';

import 'support/wcag.dart';

/// A server that lists the root and records every PUT body by path; it
/// fails like a dead network while [online] says false.
class Server {
  bool online = true;
  final Map<String, List<int>> puts = {};

  late final MockClient client = MockClient.streaming((req, body) async {
    if (!online) throw http.ClientException('offline');
    if (req.method == 'PUT') {
      puts[req.url.path] = await body.expand((c) => c).toList();
      return http.StreamedResponse(const Stream.empty(), 201);
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(listingXml(rootListing))),
      207,
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('an upload picked offline is kept and sent once online', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    final sources = FakeSources({
      'content://a': [1, 2, 3],
    });
    await queueOffline(tester, settings, sources, 'a.bin', 'content://a');
    expect(cueOf(CueKind.queued), findsOneWidget);
    expect(inSnack(CueKind.error), findsNothing);
    expect(pendingBadge('1'), findsOneWidget);
    expect(sources.kept, {'content://a'});

    final server = Server();
    await restart(tester, server.client, sources: sources);
    await settleIo(tester);
    expect(server.puts, {
      '/a.bin': [1, 2, 3],
    });
    expect(sources.kept, isEmpty);
    expect(pendingBadge('1'), findsNothing);
    expect(spoken('Uploaded 1'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('a cold start offline retries on its own timer', (tester) async {
    final settings = await testSettings(configured: true);
    final sources = FakeSources({
      'content://t': [4],
    });
    await queueOffline(tester, settings, sources, 't.bin', 'content://t');

    final server = Server()..online = false;
    await restart(tester, server.client, sources: sources);
    expect(pendingBadge('1'), findsOneWidget);
    server.online = true;
    await tester.pump(kUploadRetry);
    await settleIo(tester);
    expect(server.puts.keys, ['/t.bin']);
    expect(pendingBadge('1'), findsNothing);
    await auditWcag(tester);
  });

  testWidgets('a queued upload never goes to a different server', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    final sources = FakeSources({
      'content://s': [5],
    });
    await queueOffline(tester, settings, sources, 's.bin', 'content://s');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dufs_url', 'https://other');

    final other = Server();
    await restart(tester, other.client, sources: sources);
    await settleIo(tester);
    expect(other.puts, isEmpty);
    expect(pendingBadge('1'), findsNothing);
    expect(find.text('pic.jpg'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('a queued upload the server refuses is dropped and named', (
    tester,
  ) async {
    final settings = await testSettings(configured: true);
    final sources = FakeSources({
      'content://b': [9],
    });
    await queueOffline(tester, settings, sources, 'b.bin', 'content://b');

    var putCount = 0;
    final refusing = MockClient((req) async {
      if (req.method == 'PUT') {
        putCount++;
        return http.Response('', 507);
      }
      return http.Response(listingXml(rootListing), 207);
    });
    await restart(tester, refusing, sources: sources);
    await settleIo(tester);
    expect(putCount, 1);
    expect(inSnack(CueKind.error), findsOneWidget);
    expect(sources.kept, isEmpty);

    await restart(tester, refusing, sources: sources);
    await settleIo(tester);
    expect(putCount, 1, reason: 'a refused upload is not retried forever');
    await auditWcag(tester);
  });
}
