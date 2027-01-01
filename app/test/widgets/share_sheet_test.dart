import 'dart:convert';

import 'package:design_system/design_system.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/widgets/share_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/finders.dart';
import '../support/no_words.dart';

import '../support/wcag.dart';

final _links = <Map<String, Object?>>[
  {
    'id': 'a',
    'paths': ['/pic.jpg'],
    'createdAt': 0,
    'expiresAt': null,
  },
  {
    'id': 'b',
    'paths': ['/Sub', '/doc.txt'],
    'createdAt': 0,
    'expiresAt': DateTime(2026, 1, 2, 3, 4).millisecondsSinceEpoch,
  },
];

/// A share server: [fail] names the methods that answer 500.
DufsClient _client(List<String> calls, {Set<String> fail = const {}}) =>
    DufsClient(
      baseUrl: 'https://h',
      username: 'u',
      password: 'p',
      httpClient: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (fail.contains(req.method)) return http.Response('', 500);
        return switch (req.method) {
          'POST' => http.Response(jsonEncode({'url': '/_s/tok'}), 201),
          'DELETE' => http.Response('', 204),
          _ => http.Response(jsonEncode(_links), 200),
        };
      }),
    );

Future<void> _open(
  WidgetTester tester,
  DufsClient client,
  List<String> paths,
) async {
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showShareSheet(context, client, paths),
            child: const Icon(Icons.add),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byIcon(Icons.add));
  await tester.pumpAndSettle();
}

const _content = {'/pic.jpg', '/Sub, /doc.txt', 'https://h/_s/tok'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('expiryText', () {
    expect(expiryText(null), '∞');
    expect(expiryText(DateTime(2026, 1, 2, 3, 4)), '2026-01-02 03:04');
  });

  testWidgets('creates and copies a link, lists and revokes', (tester) async {
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final calls = <String>[];
    await _open(tester, _client(calls), ['/pic.jpg']);
    expect(find.text('/Sub, /doc.txt'), findsOneWidget);
    expect(find.text('⏳ 2026-01-02 03:04'), findsOneWidget);
    expect(find.text('⏳ ∞'), findsOneWidget);
    expectNoWords(tester, content: _content);
    await tester.tap(find.bySemanticsLabel('7 days'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('share-url')), findsOneWidget);
    expect(spoken('Link copied'), findsOneWidget);
    expect(copied, [
      {'text': 'https://h/_s/tok'},
    ]);
    expectNoWords(tester, content: _content);
    await tester.tap(spoken('Revoke link').first);
    await tester.pumpAndSettle();
    expect(calls, [
      'GET /_s/api/shares',
      'POST /_s/api/shares',
      'GET /_s/api/shares',
      'DELETE /_s/api/shares/a',
      'GET /_s/api/shares',
    ]);
    await auditWcag(tester);
  });

  testWidgets('with nothing selected only the live links show', (tester) async {
    await _open(tester, _client([]), []);
    expect(find.bySemanticsLabel('1 hour'), findsNothing);
    expect(find.byType(ListTile), findsNWidgets(2));
    await auditWcag(tester);
  });

  testWidgets('says each failure with an error glyph', (tester) async {
    await _open(tester, _client([], fail: {'POST', 'DELETE'}), ['/a']);
    await tester.tap(find.bySemanticsLabel('Never expires'));
    await tester.pumpAndSettle();
    expect(spoken('Could not create the link'), findsOneWidget);
    await tester.tap(spoken('Revoke link').first);
    await tester.pumpAndSettle();
    expect(spoken('Could not revoke the link'), findsOneWidget);
    Navigator.of(tester.element(find.byType(ShareSheet))).pop();
    await tester.pumpAndSettle();
    await _open(tester, _client([], fail: {'GET'}), ['/a']);
    expect(spoken('Could not load the shared links'), findsOneWidget);
    await auditWcag(tester);
  });
}
