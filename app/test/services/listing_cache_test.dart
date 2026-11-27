import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/services/listing_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pic = DirEntry(
  name: 'pic.jpg',
  path: '/pic.jpg',
  kind: EntryKind.file,
  size: 10,
  mtimeMs: 7,
);
const _sub = DirEntry(name: 'Sub', path: '/Sub', kind: EntryKind.dir, size: 0);

Future<SharedPreferences> _prefs([Map<String, Object> values = const {}]) {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

void main() {
  test('a saved listing reads back entry for entry', () async {
    final cache = ListingCache(await _prefs());
    expect(cache.read('/'), isNull);
    await cache.save('/', [_sub, _pic]);
    final back = cache.read('/')!;
    expect(back.map((e) => (e.name, e.path, e.isDir, e.size, e.mtimeMs)), [
      ('Sub', '/Sub', true, 0, 0),
      ('pic.jpg', '/pic.jpg', false, 10, 7),
    ]);
  });

  test('a damaged copy reads as nothing kept', () async {
    final cache = ListingCache(
      await _prefs({
        'listing.v1:/a': 'not json',
        'listing.v1:/b': '{"n": 1}',
        'listing.v1:/c': '[{"n": "x"}]',
        'listing.v1:/d': '[{"n": "x", "p": "/x", "d": false, "s": "1"}]',
      }),
    );
    for (final dir in ['/a', '/b', '/c', '/d']) {
      expect(cache.read(dir), isNull, reason: dir);
    }
  });

  test('the least recently saved folders go first over budget', () async {
    final prefs = await _prefs();
    // One folder's JSON length, measured through a roomy cache.
    await ListingCache(prefs).save('/probe', [_pic]);
    final each = prefs.getString('listing.v1:/probe')!.length;
    final cache = ListingCache(prefs, budget: each * 2);
    await cache.save('/a', [_pic]);
    await cache.save('/b', [_pic]);
    await cache.save('/a', [_pic]); // refreshing /a makes /b the oldest
    await cache.save('/c', [_pic]);
    expect(cache.read('/a'), isNotNull);
    expect(cache.read('/b'), isNull);
    expect(cache.read('/c'), isNotNull);
    expect(cache.read('/probe'), isNull);
  });

  test('a listing larger than the whole budget is not kept', () async {
    final cache = ListingCache(await _prefs(), budget: 10);
    await cache.save('/', [_pic]);
    expect(cache.read('/'), isNull);
  });

  test('a garbled order row is skipped', () async {
    final prefs = await _prefs({
      'listing.v1.order': ['junk', '5 /x'],
    });
    await ListingCache(prefs).save('/', [_pic]);
    expect(prefs.getStringList('listing.v1.order')!.first, '5 /x');
  });

  test('the metadata index is kept, and an oversized one dropped', () async {
    final cache = ListingCache(await _prefs(), metaBudget: 100);
    expect(cache.meta(), isNull);
    await cache.saveMeta('{"entries": {"/a.mp4": {"durationMs": 5}}}');
    expect(cache.meta()!['/a.mp4']!.durationMs, 5);
    await cache.saveMeta('x' * 101);
    expect(cache.meta(), isNull);
    await cache.saveMeta('not json');
    expect(cache.meta(), isNull);
  });
}
