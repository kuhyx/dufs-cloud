/// The server of the public browser build: the dufs WebDAV calls the app
/// makes, answered from a [CloudStore] in the page. Nothing leaves it.
library;

import 'dart:convert';

import 'package:dufs_client/site/cloud_store.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

/// The made-up origin the app is "logged in" to. Never resolved.
const String kSiteBaseUrl = 'https://cloud.invalid';

/// An [http.Client] that is its own server.
class WebCloud extends http.BaseClient {
  /// Serves [store].
  WebCloud(this.store);

  /// The files served.
  final CloudStore store;

  static const String _thumbs = '/.thumbs';

  static String _pathOf(Uri uri) =>
      '/${uri.pathSegments.where((s) => s.isNotEmpty).join('/')}';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    final path = _pathOf(request.url);
    try {
      switch (request.method) {
        case 'PROPFIND':
          return await _list(path);
        case 'GET':
          final data = await store.read(path);
          return data == null ? _status(404) : _answer(200, data);
        case 'PUT':
          if (store.node(path)?.isDir ?? false) return _status(405);
          await store.write(path, body);
          return _status(201);
        case 'MKCOL':
          if (store.node(path) != null) return _status(405);
          await store.makeDir(path);
          return _status(201);
        case 'DELETE':
          if (store.node(path) == null) return _status(404);
          await store.delete(path);
          return _status(204);
        case 'MOVE':
          final to = request.headers['destination'];
          if (to == null || store.node(path) == null) return _status(404);
          final moved = await store.move(path, _pathOf(Uri.parse(to)));
          return _status(moved ? 201 : 412);
        default:
          return _status(405);
      }
    } on Object catch (error) {
      // A full disk or a blocked database: the app reports it as a refusal.
      throw http.ClientException('browser storage: $error', request.url);
    }
  }

  Future<http.StreamedResponse> _list(String path) async {
    if (store.node(path)?.isDir != true) return _status(404);
    // dufs hides the thumbnail tree from listings, and so does this.
    final paths = [path, ...store.childrenOf(path).where((p) => p != _thumbs)];
    for (final p in paths) {
      await store.prepareUrl(p);
      await store.prepareUrl('$_thumbs$p.jpg');
    }
    final xml = XmlBuilder();
    xml.element(
      'D:multistatus',
      attributes: {'xmlns:D': 'DAV:'},
      nest: () {
        for (final p in paths) {
          final node = store.node(p)!;
          xml.element(
            'D:response',
            nest: () {
              final href = p.split('/').map(Uri.encodeComponent).join('/');
              xml
                ..element('D:href', nest: node.isDir ? '$href/' : href)
                ..element(
                  'D:propstat',
                  nest: () => xml.element(
                    'D:prop',
                    nest: () {
                      xml
                        ..element(
                          'D:resourcetype',
                          nest: () {
                            if (node.isDir) xml.element('D:collection');
                          },
                        )
                        ..element('D:getcontentlength', nest: '${node.size}')
                        // ISO 8601: `HttpDate` does not exist in a browser.
                        ..element(
                          'D:getlastmodified',
                          nest: DateTime.fromMillisecondsSinceEpoch(
                            node.mtimeMs,
                            isUtc: true,
                          ).toIso8601String(),
                        );
                    },
                  ),
                );
            },
          );
        }
      },
    );
    return _answer(207, utf8.encode(xml.buildDocument().toXmlString()));
  }

  static http.StreamedResponse _status(int code) => _answer(code, const []);

  static http.StreamedResponse _answer(int code, List<int> body) =>
      http.StreamedResponse(
        Stream.value(body),
        code,
        contentLength: body.length,
        // Without a charset `Response.body` would read text files as Latin-1.
        headers: const {'content-type': 'text/plain; charset=utf-8'},
      );
}
