/// The app's own [DufsClient] over [WebCloud]. Only the URLs differ: images
/// and players load `blob:` URLs, as no server answers for a path.
library;

import 'package:dufs_client/services/dufs_client.dart';
import 'package:dufs_client/site/web_cloud.dart';
import 'package:dufs_client/util/paths.dart' as paths;

/// A [DufsClient] whose files are in the page.
class SiteClient extends DufsClient {
  /// Creates a client of [cloud].
  SiteClient(this.cloud)
    : super(
        baseUrl: kSiteBaseUrl,
        username: 'visitor',
        password: '',
        httpClient: cloud,
      );

  /// The in-page server.
  final WebCloud cloud;

  /// Fails to decode without a request, so a tile falls back to its icon.
  static final Uri _none = Uri.parse('data:,');

  @override
  Map<String, String> get authHeaders => const {};

  @override
  Uri fileUri(String path) {
    final url = cloud.store.urlOf(paths.normalize(path));
    return url == null ? _none : Uri.parse(url);
  }

  @override
  Uri thumbUri(String path) {
    final thumb = cloud.store.urlOf('/.thumbs${paths.normalize(path)}.jpg');
    if (thumb != null) return Uri.parse(thumb);
    // A picture is its own thumbnail; a video without one keeps its icon.
    final image = RegExp(r'\.(jpe?g|png|gif|webp|bmp)$', caseSensitive: false);
    return image.hasMatch(path) ? fileUri(path) : _none;
  }
}
