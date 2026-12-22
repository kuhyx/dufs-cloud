import 'dart:convert';
import 'dart:typed_data';

import 'package:dufs_client/site/cloud_store.dart';
import 'package:dufs_client/site/sample.dart';
import 'package:dufs_client/site/site_client.dart';
import 'package:dufs_client/site/web_cloud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:idb_shim/idb_shim.dart';

void main() {
  late CloudStore store;
  late SiteClient client;
  late IdbFactory factory;

  Future<CloudStore> open() => CloudStore.open(
    factory,
    makeUrl: (bytes, type) => 'blob:$type/${bytes.length}',
    revokeUrl: (_) {},
  );

  setUp(() async {
    factory = newIdbFactoryMemory();
    store = await open();
    client = SiteClient(WebCloud(store));
  });

  Future<void> put(String dir, String name, String text) {
    final bytes = utf8.encode(text);
    return client.upload(dir, name, Stream.value(bytes), bytes.length);
  }

  Future<List<String>> names(String dir) async =>
      [for (final e in await client.list(dir)) e.name]..sort();

  test('hides the thumbnail tree and still serves its pictures', () async {
    await put('/Videos', 'a.mp4', 'video');
    await put('/.thumbs/Videos', 'a.mp4.jpg', 'picture');
    client = SiteClient(WebCloud(await open()));

    expect(await names('/'), ['Videos']);
    await names('/Videos');
    expect(client.thumbUri('/Videos/a.mp4').toString(), startsWith('blob:'));
  });

  test('uploads, moves, renames and deletes, and keeps it', () async {
    await client.createDir('/Docs');
    await put('/', 'zażółć 100%.txt', 'hello');
    expect(await names('/'), ['Docs', 'zażółć 100%.txt']);

    await client.move('/zażółć 100%.txt', '/Docs');
    await client.rename('/Docs/zażółć 100%.txt', 'b.txt');
    await client.rename('/Docs', 'Papers');
    expect(await client.readText('/Papers/b.txt'), 'hello');

    // A second open reads the same tree: what a reload does.
    client = SiteClient(WebCloud(await open()));
    expect(await names('/Papers'), ['b.txt']);

    await client.delete('/Papers');
    expect(await names('/'), isEmpty);
    expect(await client.listOrNull('/Papers'), isNull);
  });

  test('edits text and downloads the bytes', () async {
    await put('/', 'a.txt', 'one');
    await client.writeText('/a.txt', 'dwa ąę');
    expect(await client.readText('/a.txt'), 'dwa ąę');
    final got = <int>[];
    await client.download('/a.txt', onChunk: got.addAll);
    expect(utf8.decode(got), 'dwa ąę');
  });

  test('a move never overwrites', () async {
    await put('/', 'a.txt', 'a');
    await put('/', 'b.txt', 'b');
    await expectLater(client.rename('/a.txt', 'b.txt'), throwsException);
    expect(await client.readText('/b.txt'), 'b');
  });

  test('a listed picture gets its own URL, gone with the file', () async {
    await put('/', 'p.png', 'xx');
    await client.list('/');
    expect('${client.fileUri('/p.png')}', 'blob:image/png/2');
    expect(client.thumbUri('/p.png'), client.fileUri('/p.png'));
    await client.delete('/p.png');
    expect('${client.fileUri('/p.png')}', 'data:,');
  });

  test('seeds every sample it can fetch', () async {
    await seedSamples(
      store,
      (name) async => name.endsWith('.mp4') ? null : Uint8List(1),
      now: DateTime(2026, 6),
    );
    // `.thumbs` is stored but never listed, as on the server.
    expect(await names('/'), ['Documents', 'Music', 'Photos', 'Welcome.md']);
    expect(await names('/Photos'), hasLength(3));
  });
}
