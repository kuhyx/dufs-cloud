import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dufs_client/services/auto_move.dart';
import 'package:dufs_client/services/auto_move_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_dufs.dart';
import '../support/secure_storage_mock.dart';

final _old = DateTime(2026, 12);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late FakeDufs dufs;

  /// A phone file at [rel] with [content], last changed long ago unless
  /// [fresh].
  File put(String rel, String content, {bool fresh = false}) {
    final f = File('${root.path}/$rel')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    if (!fresh) f.setLastModifiedSync(_old);
    return f;
  }

  AutoMover mover({
    List<String> folders = kDefaultAutoMoveFolders,
    Set<String> kept = const {},
    Duration budget = kAutoMoveBudget,
  }) => AutoMover(
    client: dufs.client(),
    folders: folders,
    kept: kept,
    storageRoot: root.path,
    budget: budget,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('auto_move');
    dufs = FakeDufs();
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('AutoMover', () {
    test('moves media to /Phone/<folder path> and off the phone', () async {
      final a = put('Download/a.jpg', 'aaa');
      final b = put('Pictures/Tachi/Chap 1/b.webp', 'bb');
      final c = put('DCIM/Camera/c.mp4', 'c');
      final r = await mover().run();
      expect(r.moved, 3);
      expect(r.bytes, 6);
      expect(r.failed, 0);
      expect(r.error, isNull);
      expect(utf8.decode(dufs.files['/Phone/Download/a.jpg']!), 'aaa');
      expect(dufs.files['/Phone/Pictures/Tachi/Chap 1/b.webp'], isNotNull);
      expect(dufs.files['/Phone/DCIM/Camera/c.mp4'], isNotNull);
      expect(dufs.files.keys.where((p) => p.endsWith('.part')), isEmpty);
      for (final f in [a, b, c]) {
        expect(f.existsSync(), isFalse);
      }
      // Upload as .part, then the rename: never a half file under the name.
      expect(dufs.log, contains('PUT /Phone/Download/.a.jpg.part'));
      expect(dufs.log, contains('MOVE /Phone/Download/.a.jpg.part'));
    });

    test('smallest first', () async {
      put('Download/big.jpg', 'xxxxxxxx');
      put('Download/small.jpg', 'x');
      await mover().run();
      final puts = dufs.log.where((l) => l.startsWith('PUT')).toList();
      expect(puts, [
        'PUT /Phone/Download/.small.jpg.part',
        'PUT /Phone/Download/.big.jpg.part',
      ]);
    });

    test('leaves non-media, hidden, fresh, empty and kept files', () async {
      final files = [
        put('Download/doc.pdf', 'pdf'),
        put('Download/.hidden.jpg', 'h'),
        put('Pictures/.thumbnails/t.jpg', 't'),
        put('Download/new.jpg', 'n', fresh: true),
        put('Download/empty.jpg', ''),
        put('Download/mine.jpg', 'm'),
        put('Music/song.jpg', 's'),
      ];
      final r = await mover(kept: {'Download/mine.jpg'}).run();
      expect(r.moved, 0);
      expect(r.waiting, 2); // the fresh one and the empty one
      for (final f in files) {
        expect(f.existsSync(), isTrue, reason: f.path);
      }
      expect(dufs.log, isEmpty, reason: 'nothing to move: no request');
    });

    test(
      'unpacked selection zips stay: their files came from the cloud',
      () async {
        final kept = [
          put('Download/dufs-selection/a.mp4', 'a'),
          put('Download/dufs-selection (2) (1)/b.webm', 'b'),
          put('Download/dufs-selection (3)/deep/c.jpg', 'c'),
        ];
        // Only a folder's name counts: a lone file so named is the user's.
        final own = put('Download/dufs-selection-own.jpg', 'o');
        final r = await mover().run();
        expect(r.moved, 1);
        for (final f in kept) {
          expect(f.existsSync(), isTrue, reason: f.path);
        }
        expect(own.existsSync(), isFalse);
        expect(
          dufs.files.keys.where((p) => p.contains('dufs-selection/')),
          isEmpty,
        );
      },
    );

    test('same name and size in the cloud: only the phone copy goes', () async {
      dufs.files['/Phone/Download/a.jpg'] = utf8.encode('aaa');
      final a = put('Download/a.jpg', 'aaa');
      final r = await mover().run();
      expect(r.deduped, 1);
      expect(r.moved, 0);
      expect(r.cleared, 1);
      expect(a.existsSync(), isFalse);
      expect(dufs.log.where((l) => l.startsWith('PUT')), isEmpty);
    });

    test('same name, other size: arrives as <stem>_1', () async {
      dufs.files['/Phone/Download/a.jpg'] = utf8.encode('old');
      dufs.files['/Phone/Download/a_1.jpg'] = utf8.encode('older');
      put('Download/a.jpg', 'new!');
      final r = await mover().run();
      expect(r.moved, 1);
      expect(utf8.decode(dufs.files['/Phone/Download/a.jpg']!), 'old');
      expect(utf8.decode(dufs.files['/Phone/Download/a_2.jpg']!), 'new!');
    });

    test('server unreachable: everything stays, error named', () async {
      dufs.failAll = 502;
      final a = put('Download/a.jpg', 'aaa');
      final r = await mover().run();
      expect(r.error, contains('cloud unreachable'));
      expect(r.waiting, 1);
      expect(a.existsSync(), isTrue);
    });

    test('failed upload keeps the phone copy', () async {
      dufs.failPut = 500;
      final a = put('Download/a.jpg', 'aaa');
      final r = await mover().run();
      expect(r.failed, 1);
      expect(a.existsSync(), isTrue);
    });

    test('a short cloud copy keeps the phone copy', () async {
      dufs.truncateTo = 1;
      final a = put('Download/a.jpg', 'aaa');
      final r = await mover().run();
      expect(r.failed, 1);
      expect(a.existsSync(), isTrue);
    });

    test('a file changed during the upload stays for the next sweep', () async {
      final a = put('Download/a.jpg', 'aaa');
      dufs.onPut = () => a.setLastModifiedSync(DateTime(2026, 12, 2));
      final r = await mover().run();
      expect(r.moved, 0);
      expect(r.waiting, 1);
      expect(a.existsSync(), isTrue);
    });

    test('over the time budget the rest waits', () async {
      put('Download/a.jpg', 'a');
      put('Download/b.jpg', 'bb');
      final r = await mover(budget: Duration.zero).run();
      expect(r.moved, 0);
      expect(r.waiting, 2);
    });

    test('missing folders are skipped', () async {
      final r = await mover(folders: ['Nope']).run();
      expect(r.cleared, 0);
      expect(r.waiting, 0);
    });
  });

  group('freeName', () {
    test('keeps a free name, numbers a taken one', () {
      expect(freeName('a.jpg', {}), 'a.jpg');
      expect(freeName('a.jpg', {'a.jpg'}), 'a_1.jpg');
      expect(freeName('a.jpg', {'a.jpg', 'a_1.jpg'}), 'a_2.jpg');
      expect(freeName('noext', {'noext'}), 'noext_1');
    });
  });

  group('parseFolders', () {
    test('splits, trims, drops slashes, blanks, dupes and ..', () {
      expect(
        parseFolders(' Download, /Pictures/ ,\nDCIM/Camera,, ../x, DCIM'),
        ['Download', 'Pictures', 'DCIM/Camera', 'DCIM'],
      );
    });
  });

  group('AutoMovePrefs', () {
    late AutoMovePrefs move;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      move = AutoMovePrefs(await SharedPreferences.getInstance());
    });

    test('defaults: on, the four folders, nothing kept or run', () {
      expect(move.enabled, isTrue);
      expect(move.folders, kDefaultAutoMoveFolders);
      expect(move.kept, isEmpty);
      expect(move.last, isNull);
      expect(move.askedAccess, isFalse);
    });

    test('stores the toggle, folders and the asked flag', () async {
      await move.setEnabled(enabled: false);
      await move.setFoldersText('Download, Pictures/Screenshots');
      await move.markAskedAccess();
      expect(move.enabled, isFalse);
      expect(move.folders, ['Download', 'Pictures/Screenshots']);
      expect(move.askedAccess, isTrue);
      await move.setFoldersText('  ');
      expect(move.folders, kDefaultAutoMoveFolders);
    });

    test('keeps and prunes kept paths', () async {
      await move.keep('Download/b.jpg');
      await move.keep('Download/a.jpg');
      expect(move.kept, {'Download/a.jpg', 'Download/b.jpg'});
      await move.pruneKept((rel) => rel == 'Download/a.jpg');
      expect(move.kept, {'Download/a.jpg'});
      await move.pruneKept((rel) => true);
      expect(move.kept, {'Download/a.jpg'});
    });

    test('round-trips the last report, drops a broken one', () async {
      final at = DateTime(2026, 12, 20, 14, 5);
      await move.setLast(
        AutoMoveReport(
          finishedAt: at,
          moved: 2,
          deduped: 1,
          failed: 3,
          waiting: 4,
          bytes: 5,
          error: 'x',
        ),
      );
      final r = move.last!;
      expect(r.finishedAt, at);
      expect(
        [r.moved, r.deduped, r.failed, r.waiting, r.bytes, r.error],
        [2, 1, 3, 4, 5, 'x'],
      );
      await move.prefs.setString('automove.last', '{');
      expect(move.last, isNull);
      expect(AutoMoveReport.fromJson('nope'), isNull);
      expect(AutoMoveReport.fromJson({'at': 'x'}), isNull);
      expect(AutoMoveReport.fromJson({'at': 1})!.moved, 0);
    });
  });

  group('withSweepLock', () {
    test('one sweep at a time; a stale lock is taken over', () async {
      final lock = '${root.path}/lock';
      final gate = Completer<void>();
      final first = withSweepLock(lock, () => gate.future.then((_) => 1));
      expect(await withSweepLock(lock, () async => 2), isNull);
      expect(
        await withSweepLock(
          lock,
          () async => 3,
          now: () => DateTime.now().add(const Duration(hours: 1)),
        ),
        3,
      );
      gate.complete();
      expect(await first, 1);
      expect(File(lock).existsSync(), isFalse);
      expect(await withSweepLock(lock, () async => 4), 4);
    });
  });

  group('runAutoMoveOnce', () {
    Future<AutoMoveReport?> run({bool force = false, bool access = true}) =>
        runAutoMoveOnce(
          force: force,
          hasAccess: () async => access,
          makeClient: (_, _, _) => dufs.client(),
          lockPath: () async => '${root.path}/lock',
          storageRoot: root.path,
        );

    void login(Map<String, Object> extra) {
      SharedPreferences.setMockInitialValues({
        'dufs_url': 'https://h',
        'dufs_user': 'u',
        ...extra,
      });
      installSecureStorageMock()['dufs_pass'] = 'p';
    }

    test('off, or no login: nothing runs', () async {
      login({'automove.enabled': false});
      expect(await run(), isNull);
      SharedPreferences.setMockInitialValues({});
      expect(await run(force: true), isNull);
      SharedPreferences.setMockInitialValues({'dufs_url': 'https://h'});
      expect(await run(force: true), isNull);
    });

    test('no all-files access: an error report, kept as the last', () async {
      login({});
      final r = await run(access: false);
      expect(r!.error, contains('access'));
      final prefs = await SharedPreferences.getInstance();
      expect(AutoMovePrefs(prefs).last!.error, r.error);
    });

    test('moves, stores the report and forgets gone kept files', () async {
      login({
        'automove.keep': ['Download/gone.jpg', 'Download/mine.jpg'],
      });
      put('Download/mine.jpg', 'm');
      final a = put('Download/a.jpg', 'aaa');
      final r = await run();
      expect(r!.moved, 1);
      expect(a.existsSync(), isFalse);
      final move = AutoMovePrefs(await SharedPreferences.getInstance());
      expect(move.last!.moved, 1);
      expect(move.kept, {'Download/mine.jpg'});
    });

    test('a held lock: no second sweep', () async {
      login({});
      File('${root.path}/lock').createSync();
      expect(await run(), isNull);
    });
  });
}
