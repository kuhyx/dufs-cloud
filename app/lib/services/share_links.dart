/// Share links: a public URL to some cloud paths that anyone can open
/// without a login, for a set time or forever. The server side is
/// `share_links/` (owner routes under `/_s/api/shares`), shared with the web
/// client's `api/share-client.ts`.
library;

import 'dart:convert';

import 'package:dufs_client/services/dufs_client.dart';

const _api = '/_s/api/shares';

/// How long a new link works: glyph text, spoken name, seconds (null =
/// never expires). The same choices as the web share dialog.
const shareLifetimes = <(String, String, int?)>[
  ('1h', '1 hour', 3600),
  ('1d', '1 day', 86400),
  ('7d', '7 days', 7 * 86400),
  ('30d', '30 days', 30 * 86400),
  ('∞', 'Never expires', null),
];

/// One live link as the owner sees it (the server keeps no token).
class ShareLink {
  /// Builds a link from its fields.
  const ShareLink({
    required this.id,
    required this.paths,
    required this.expiresAt,
  });

  /// Parses the server's `{id, paths, expiresAt}` JSON.
  factory ShareLink.fromJson(Map<String, Object?> json) => ShareLink(
    id: json['id']! as String,
    paths: (json['paths']! as List<Object?>).cast<String>(),
    expiresAt: switch (json['expiresAt']) {
      final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
      _ => null,
    },
  );

  /// The id used to revoke it.
  final String id;

  /// The shared cloud paths.
  final List<String> paths;

  /// When it stops working; null = never.
  final DateTime? expiresAt;
}

/// The owner's share-link calls over the client's login.
extension ShareLinksApi on DufsClient {
  /// Makes a link to [paths] valid for [ttlSeconds] (null = forever) and
  /// returns its absolute URL. Only this answer ever holds the token.
  Future<String> createShare(List<String> paths, int? ttlSeconds) async {
    final res = await sendJson('POST', _api, <String, Object?>{
      'paths': paths,
      'ttlSeconds': ttlSeconds,
    });
    final body = _check(res.statusCode, res.body, 'POST')! as Map;
    final root = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return '$root${body['url']}';
  }

  /// This login's live links.
  Future<List<ShareLink>> listShares() async {
    final res = await sendJson('GET', _api);
    return (_check(res.statusCode, res.body, 'GET')! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(ShareLink.fromJson)
        .toList();
  }

  /// Revokes link [id]: it stops working at once.
  Future<void> revokeShare(String id) async {
    final res = await sendJson('DELETE', '$_api/$id');
    _check(res.statusCode, '', 'DELETE');
  }
}

Object? _check(int status, String body, String method) {
  if (status >= 400) throw Exception('$method $_api -> $status');
  return body.isEmpty ? null : jsonDecode(body);
}
