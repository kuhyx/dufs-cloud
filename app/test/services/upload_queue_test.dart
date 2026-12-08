import 'package:dufs_client/models/upload_source.dart';
import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/services/network_error.dart';
import 'package:dufs_client/services/upload_queue.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sources implements SourceStore {
  final Set<String> kept = <String>{};

  final Set<String> unreadable = <String>{};

  @override
  Stream<List<int>> open(String ref) => unreadable.contains(ref)
      ? Stream.error(PlatformException(code: 'denied'))
      : Stream.value(ref.codeUnits);

  @override
  Future<void> keep(String ref) async => kept.add(ref);

  @override
  Future<void> release(String ref) async => kept.remove(ref);
}

UploadSource _file(String name, {String? ref}) =>
    UploadSource(name: name, size: 1, open: Stream.empty, ref: ref);

DufsClient _client(Future<http.Response> Function(http.Request) handler) =>
    DufsClient(
      baseUrl: 'https://h',
      username: 'u',
      password: 'p',
      httpClient: MockClient(handler),
    );

void main() {
  late SharedPreferences prefs;
  late _Sources sources;
  late UploadQueue queue;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sources = _Sources();
    queue = UploadQueue(prefs, sources);
  });

  test('a file with no reopen handle cannot wait', () async {
    expect(await queue.add('/', _file('a')), isFalse);
    expect(queue.pending, isEmpty);
  });

  test('queued files survive a new queue and keep their grant', () async {
    expect(await queue.add('/d', _file('a', ref: 'r1')), isTrue);
    final again = UploadQueue(prefs, sources);
    expect(again.pending, [(dir: '/d', name: 'a', size: 1, ref: 'r1')]);
    expect(sources.kept, {'r1'});
  });

  test('a network failure keeps the rest for the next run', () async {
    await queue.add('/', _file('a', ref: 'r1'));
    await queue.add('/', _file('b', ref: 'r2'));
    var calls = 0;
    final flaky = _client((req) async {
      if (calls++ == 0) return http.Response('', 201);
      throw http.ClientException('gone');
    });
    final (:sent, :refused, lost: _) = await queue.drain(flaky);
    expect(sent.map((i) => i.name), ['a']);
    expect(refused, isEmpty);
    expect(queue.pending.map((i) => i.name), ['b']);
    expect(sources.kept, {'r2'});
  });

  test('a refused upload is dropped and reported', () async {
    await queue.add('/', _file('a', ref: 'r1'));
    final full = _client((_) async => http.Response('', 507));
    final (:sent, :refused, lost: _) = await queue.drain(full);
    expect(sent, isEmpty);
    expect(refused.map((i) => i.name), ['a']);
    expect(queue.pending, isEmpty);
    expect(sources.kept, isEmpty);
  });

  test('a file the device cannot open stays queued, the rest go', () async {
    await queue.add('/', _file('a', ref: 'r1'));
    await queue.add('/', _file('b', ref: 'r2'));
    sources.unreadable.add('r1');
    final ok = _client((_) async => http.Response('', 201));
    final (:sent, :refused, :lost) = await queue.drain(ok);
    expect(sent.map((i) => i.name), ['b']);
    expect(refused, isEmpty);
    expect(lost.map((i) => i.name), ['a']);
    expect(queue.pending.map((i) => i.name), ['a']);
    expect(sources.kept, {'r1'});
  });

  test('a lost file picked again is sent with its fresh grant', () async {
    await queue.add('/d', _file('a', ref: 'old'));
    sources.unreadable.add('old');
    final ok = _client((_) async => http.Response('', 201));
    expect((await queue.drain(ok)).lost.map((i) => i.name), ['a']);
    expect(await queue.refind(_file('a', ref: 'new')), isTrue);
    expect(queue.pending, [(dir: '/d', name: 'a', size: 1, ref: 'new')]);
    expect(sources.kept, {'new'});
    final (:sent, refused: _, :lost) = await queue.drain(ok);
    expect(sent.map((i) => i.name), ['a']);
    expect(lost, isEmpty);
    expect(queue.pending, isEmpty);
  });

  test('a picked file no upload waits for is not queued', () async {
    await queue.add('/', _file('a', ref: 'r1'));
    expect(await queue.refind(_file('b', ref: 'r2')), isFalse);
    expect(await queue.refind(_file('a')), isFalse);
    expect(queue.pending.map((i) => i.ref), ['r1']);
  });

  test('a second drain while one runs does nothing', () async {
    await queue.add('/', _file('a', ref: 'r1'));
    var puts = 0;
    final slow = _client((_) async {
      puts++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return http.Response('', 201);
    });
    final first = queue.drain(slow);
    final second = await queue.drain(slow);
    expect(second.sent, isEmpty);
    expect((await first).sent.length, 1);
    expect(puts, 1);
  });

  test('a damaged queue row is skipped', () async {
    await prefs.setStringList('upload.queue.v1', [
      'not json',
      '[1]',
      '{"dir": "/", "name": "a", "size": "1", "ref": "r"}',
      '{"dir": 1, "name": "a", "size": 1, "ref": "r"}',
      '{"dir": "/", "name": "a", "size": 1, "ref": "r"}',
    ]);
    expect(queue.pending, [(dir: '/', name: 'a', size: 1, ref: 'r')]);
  });

  test('only a dead connection counts as a network error', () {
    expect(isNetworkError(http.ClientException('x')), isTrue);
    expect(isNetworkError(Exception('PUT / -> 500')), isFalse);
  });
}
