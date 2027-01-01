import 'package:design_system/design_system.dart';
import 'package:dufs_client/screens/settings_screen.dart';
import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/secure_storage_mock.dart';

import 'support/wcag.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Settings> makeSettings(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    installSecureStorageMock();
    return await Settings.load();
  }

  testWidgets('prefills, edits and saves, popping true', (tester) async {
    final settings = await makeSettings({});
    bool? popped;
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                popped = await Navigator.of(context).push<bool>(
                  MaterialPageRoute<bool>(
                    builder: (_) => SettingsScreen(settings: settings),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Default URL is prefilled when unset.
    expect(find.text('https://kuhy-cloud.duckdns.org'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'https://h');
    await tester.enterText(find.byType(TextField).at(1), 'bob');
    await tester.enterText(find.byType(TextField).at(2), 'pw');
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();

    expect(popped, isTrue);
    final reloaded = await Settings.load();
    expect(reloaded.baseUrl, 'https://h');
    expect(reloaded.username, 'bob');
    expect(await reloaded.password(), 'pw');
    await auditWcag(tester);
  });

  testWidgets('prefills existing url and password', (tester) async {
    final settings = await makeSettings({
      'dufs_url': 'https://existing',
      'dufs_user': 'alice',
    });
    await settings.save(
      baseUrl: 'https://existing',
      username: 'alice',
      password: 'stored',
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: SettingsScreen(settings: settings),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('https://existing'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('completion sound switch is on by default and persists', (
    tester,
  ) async {
    final settings = await makeSettings({});
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: SettingsScreen(settings: settings),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byType(CheckboxListTile).first;
    expect(tester.widget<CheckboxListTile>(tile).value, isTrue);

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(tile).value, isFalse);
    expect((await Settings.load()).completionSound, isFalse);

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect((await Settings.load()).completionSound, isTrue);
    await auditWcag(tester);
  });

  testWidgets('completion sound switch reflects a stored off value', (
    tester,
  ) async {
    final settings = await makeSettings({'completion_sound': false});
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: SettingsScreen(settings: settings),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byType(CheckboxListTile).first;
    expect(tester.widget<CheckboxListTile>(tile).value, isFalse);
    await auditWcag(tester);
  });

  testWidgets('shows KuhyCredit at the bottom', (tester) async {
    final settings = await makeSettings({});
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: SettingsScreen(settings: settings),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(KuhyCredit), findsOneWidget);
    await auditWcag(tester);
  });

  testWidgets('auto-move: toggle, folders, run now and the last run', (
    tester,
  ) async {
    final settings = await makeSettings({});
    final move = AutoMovePrefs(settings.prefs);
    var runs = 0;
    Future<AutoMoveReport?> run({bool force = false}) async {
      runs++;
      expect(force, isTrue);
      final r = AutoMoveReport(
        finishedAt: DateTime.now(),
        moved: 7,
        failed: 2,
        waiting: 3,
      );
      await move.setLast(r);
      return r;
    }

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: SettingsScreen(settings: settings, runAutoMove: run),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('auto_move'));
    expect(tester.widget<CheckboxListTile>(tile).value, isTrue);
    expect(find.text('Download, Pictures, DCIM, Movies'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('auto_move_folders')),
      'Download, Pictures/Screenshots',
    );
    await tester.pump();
    expect(move.folders, ['Download', 'Pictures/Screenshots']);

    await tester.tap(find.byKey(const Key('auto_move_now')));
    await tester.pumpAndSettle();
    expect(runs, 1);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(move.enabled, isFalse);
    expect(find.byKey(const Key('auto_move_folders')), findsNothing);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(move.enabled, isTrue);
    await auditWcag(tester);
  });

  testWidgets('auto-move status: an error and an older run', (tester) async {
    final at = DateTime(2026, 3, 4, 5, 6);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        home: Scaffold(
          body: Column(
            children: [
              AutoMoveStatus(
                report: AutoMoveReport(finishedAt: at, error: 'no access'),
              ),
              const AutoMoveStatus(report: null),
            ],
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('no access'), findsOneWidget);
    expect(find.text('04.03 05:06'), findsOneWidget);
    await auditWcag(tester);
  });
}
