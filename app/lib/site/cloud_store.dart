/// A tree of files and folders kept in IndexedDB: the browser build's disk.
///
/// The tree is held in memory, so a listing is instant; the bytes of a file
/// are read when asked for. What the browser provides is injected, so this
/// runs under test.
library;

import 'dart:typed_data';

import 'package:idb_shim/idb.dart';

/// Makes a URL the page can show [bytes] from.
typedef MakeObjectUrl = String Function(Uint8List bytes, String mimeType);

/// One file or folder.
typedef CloudNode = ({bool isDir, int size, int mtimeMs});

const _mimeTypes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'svg': 'image/svg+xml',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'webm': 'video/webm',
  'mov': 'video/quicktime',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'ogg': 'audio/ogg',
  'opus': 'audio/ogg',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'pdf': 'application/pdf',
  'txt': 'text/plain;charset=utf-8',
  'md': 'text/plain;charset=utf-8',
};

/// The MIME type a file name stands for.
String mimeTypeOf(String path) =>
    _mimeTypes[path.substring(path.lastIndexOf('.') + 1).toLowerCase()] ??
    'application/octet-stream';

/// Absolute paths (`/a/b.txt`) to nodes; the root `/` is implied.
class CloudStore {
  CloudStore._(this._db, this._makeUrl, this._revokeUrl);

  static const _nodesName = 'nodes';
  static const _bytesName = 'bytes';

  final Database _db;
  final MakeObjectUrl _makeUrl;
  final void Function(String url) _revokeUrl;
  final Map<String, CloudNode> _nodes = {};
  final Map<String, String> _urls = {};

  /// Opens [database] and loads its tree.
  static Future<CloudStore> open(
    IdbFactory factory, {
    required MakeObjectUrl makeUrl,
    required void Function(String url) revokeUrl,
    String database = 'cloud',
  }) async {
    final db = await factory.open(
      database,
      version: 1,
      onUpgradeNeeded: (event) => event.database
        ..createObjectStore(_nodesName)
        ..createObjectStore(_bytesName),
    );
    final store = CloudStore._(db, makeUrl, revokeUrl);
    final txn = db.transaction(_nodesName, idbModeReadOnly);
    await for (final cursor
        in txn.objectStore(_nodesName).openCursor(autoAdvance: true)) {
      final value = cursor.value as Map;
      store._nodes[cursor.key as String] = (
        isDir: value['dir'] as bool,
        size: (value['size'] as num).toInt(),
        mtimeMs: (value['mtime'] as num).toInt(),
      );
    }
    await txn.completed;
    return store;
  }

  /// Whether nothing is stored.
  bool get isEmpty => _nodes.isEmpty;

  /// The node at [path], or null. The root is always a folder.
  CloudNode? node(String path) =>
      path == '/' ? (isDir: true, size: 0, mtimeMs: 0) : _nodes[path];

  /// Paths directly inside [dir].
  Iterable<String> childrenOf(String dir) {
    final prefix = dir == '/' ? '/' : '$dir/';
    return _nodes.keys.where(
      (p) => p.startsWith(prefix) && !p.substring(prefix.length).contains('/'),
    );
  }

  Iterable<String> _subtree(String path) =>
      _nodes.keys.where((p) => p == path || p.startsWith('$path/')).toList();

  static String _parent(String path) {
    final cut = path.lastIndexOf('/');
    return cut <= 0 ? '/' : path.substring(0, cut);
  }

  static Map<String, Object> _record(CloudNode n) => {
    'dir': n.isDir,
    'size': n.size,
    'mtime': n.mtimeMs,
  };

  /// Makes the folder [path] and any missing parent.
  Future<void> makeDir(String path, {DateTime? at}) async {
    if (path == '/' || _nodes[path] != null) return;
    await makeDir(_parent(path), at: at);
    final CloudNode made = (
      isDir: true,
      size: 0,
      mtimeMs: (at ?? DateTime.now()).millisecondsSinceEpoch,
    );
    final txn = _db.transaction(_nodesName, idbModeReadWrite);
    await txn.objectStore(_nodesName).put(_record(made), path);
    await txn.completed;
    _nodes[path] = made;
  }

  /// Writes the file [path], making its parents.
  Future<void> write(String path, Uint8List bytes, {DateTime? at}) async {
    await makeDir(_parent(path), at: at);
    final CloudNode made = (
      isDir: false,
      size: bytes.length,
      mtimeMs: (at ?? DateTime.now()).millisecondsSinceEpoch,
    );
    final txn = _db.transaction([_nodesName, _bytesName], idbModeReadWrite);
    await txn.objectStore(_nodesName).put(_record(made), path);
    await txn.objectStore(_bytesName).put(bytes, path);
    await txn.completed;
    _nodes[path] = made;
    _forget(path);
  }

  /// The bytes of the file [path], or null.
  Future<Uint8List?> read(String path) async {
    final txn = _db.transaction(_bytesName, idbModeReadOnly);
    final value = await txn.objectStore(_bytesName).getObject(path);
    await txn.completed;
    if (value == null) return null;
    return value is Uint8List
        ? value
        : Uint8List.fromList((value as List).cast<int>());
  }

  /// Removes [path] and everything under it.
  Future<void> delete(String path) async {
    final gone = _subtree(path);
    final txn = _db.transaction([_nodesName, _bytesName], idbModeReadWrite);
    for (final p in gone) {
      await txn.objectStore(_nodesName).delete(p);
      await txn.objectStore(_bytesName).delete(p);
    }
    await txn.completed;
    for (final p in gone) {
      _nodes.remove(p);
      _forget(p);
    }
  }

  /// Moves [from] (a file or a whole folder) to [to]. False when [to] is
  /// taken or lies inside [from].
  Future<bool> move(String from, String to) async {
    if (_nodes[to] != null || to == from || to.startsWith('$from/')) {
      return false;
    }
    await makeDir(_parent(to));
    final moved = _subtree(from);
    final txn = _db.transaction([_nodesName, _bytesName], idbModeReadWrite);
    final nodes = txn.objectStore(_nodesName);
    final bytes = txn.objectStore(_bytesName);
    for (final p in moved) {
      final next = '$to${p.substring(from.length)}';
      final data = await bytes.getObject(p);
      await nodes.put(_record(_nodes[p]!), next);
      if (data != null) await bytes.put(data, next);
      await nodes.delete(p);
      await bytes.delete(p);
    }
    await txn.completed;
    for (final p in moved) {
      _nodes['$to${p.substring(from.length)}'] = _nodes.remove(p)!;
      _forget(p);
    }
    return true;
  }

  /// The URL made for the file [path] by [prepareUrl], or null.
  String? urlOf(String path) => _urls[path];

  /// Reads the file [path] so [urlOf] can answer at once, as a build needs.
  Future<void> prepareUrl(String path) async {
    if (_urls[path] != null || _nodes[path]?.isDir != false) return;
    final data = await read(path);
    if (data == null || _urls[path] != null) return;
    _urls[path] = _makeUrl(data, mimeTypeOf(path));
  }

  void _forget(String path) {
    final url = _urls.remove(path);
    if (url != null) _revokeUrl(url);
  }
}
