/// Google Docs in the mounted Drive folder: rclone shows each one as a small
/// `<name>.link.html` page that leads to the Doc. Ported from the web view's
/// `src/lib/drive-link.ts`.
library;

final RegExp _href = RegExp('<a href="([^"]+)"');

/// Whether [name] is a link page to a Google Doc.
bool isDriveLink(String name) => name.toLowerCase().endsWith('.link.html');

/// The Google address a link page leads to, or null when it leads elsewhere.
Uri? driveLinkTarget(String html) {
  final href = _href.firstMatch(html)?.group(1)?.replaceAll('&amp;', '&');
  final url = Uri.tryParse(href ?? '');
  if (url == null || url.scheme != 'https') return null;
  return url.host.endsWith('.google.com') ? url : null;
}
