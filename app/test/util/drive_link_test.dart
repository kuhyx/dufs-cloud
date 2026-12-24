import 'package:dufs_client/util/drive_link.dart';
import 'package:flutter_test/flutter_test.dart';

String _page(String url) =>
    '<meta http-equiv="refresh" content="0; url=$url" /> '
    'Loading <a href="$url">Plan</a>';

void main() {
  test('knows a link page by its name', () {
    expect(isDriveLink('Plan.link.html'), isTrue);
    expect(isDriveLink('index.html'), isFalse);
  });

  test('reads the Google address out of the page', () {
    expect(
      '${driveLinkTarget(_page('https://docs.google.com/d/1?a=1&amp;b=2'))}',
      'https://docs.google.com/d/1?a=1&b=2',
    );
  });

  test('refuses any other address', () {
    for (final html in [
      _page('https://docs.google.com.evil.example/'),
      _page('http://docs.google.com/'),
      _page('https://[bad'),
      'no link',
    ]) {
      expect(driveLinkTarget(html), isNull);
    }
  });
}
