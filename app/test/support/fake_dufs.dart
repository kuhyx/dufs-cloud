import 'package:dufs_client/services/dufs_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// An in-memory dufs: PROPFIND (404 for a missing folder), PUT (parents made
/// on the fly), MOVE (overwrites, like dufs, whatever `Overwrite` says) and
/// DELETE over a `path -> bytes` map.
class FakeDufs {
  /// Files by absolute cloud path.
  final Map<String, List<int>> files = {};

  /// Every request, as `METHOD /path`.
  final List<String> log = [];

  /// Answers every request with this status when set (server down).
  int? failAll;

  /// Answers PUT with this status when set.
  int? failPut;

  /// Called on each PUT, after the body arrived.
  void Function()? onPut;

  /// When set, the cloud copy is cut to this many bytes after each PUT.
  int? truncateTo;

  /// A client over this fake.
  DufsClient client() => DufsClient(
    baseUrl: 'https://h',
    username: 'u',
    password: 'p',
    httpClient: MockClient(_handle),
  );

  Future<http.Response> _handle(http.Request req) async {
    final path = Uri.decodeComponent(req.url.path);
    log.add('${req.method} $path');
    if (failAll != null) return http.Response('', failAll!);
    switch (req.method) {
      case 'PROPFIND':
        return _propfind(path);
      case 'PUT':
        if (failPut != null) return http.Response('', failPut!);
        final body = req.bodyBytes;
        onPut?.call();
        files[path] = truncateTo == null
            ? body
            : body.sublist(0, truncateTo!.clamp(0, body.length));
        return http.Response('', 201);
      case 'MOVE':
        final dest = Uri.decodeComponent(
          Uri.parse(req.headers['destination']!).path,
        );
        final bytes = files.remove(path);
        if (bytes == null) return http.Response('', 404);
        files[dest] = bytes;
        return http.Response('', 204);
      case 'DELETE':
        files.remove(path);
        return http.Response('', 204);
    }
    return http.Response('', 405);
  }

  http.Response _propfind(String raw) {
    final dir = raw.endsWith('/') && raw != '/'
        ? raw.substring(0, raw.length - 1)
        : raw;
    final prefix = dir == '/' ? '/' : '$dir/';
    final inside = files.keys.where((p) => p.startsWith(prefix)).toList();
    if (dir != '/' && inside.isEmpty) return http.Response('', 404);
    final children = <String, int?>{};
    for (final p in inside) {
      final rest = p.substring(prefix.length);
      final slash = rest.indexOf('/');
      if (slash < 0) {
        children['$prefix$rest'] = files[p]!.length;
      } else {
        children['$prefix${rest.substring(0, slash)}/'] = null;
      }
    }
    final rows = children.entries.map((e) {
      final href = Uri.encodeFull(e.key);
      return e.value == null
          ? '<D:response><D:href>$href</D:href><D:propstat><D:prop>'
                '<D:resourcetype><D:collection/></D:resourcetype>'
                '</D:prop></D:propstat></D:response>'
          : '<D:response><D:href>$href</D:href><D:propstat><D:prop>'
                '<D:resourcetype/><D:getcontentlength>${e.value}'
                '</D:getcontentlength></D:prop></D:propstat></D:response>';
    });
    final self = Uri.encodeFull(prefix);
    final body = [
      '<D:multistatus xmlns:D="DAV:">',
      '<D:response><D:href>$self</D:href></D:response>',
      ...rows,
      '</D:multistatus>',
    ].join();
    return http.Response(body, 207);
  }
}
