import 'package:dufs_client/models/dir_entry.dart';
import 'package:dufs_client/util/sidecar_subtitles.dart';
import 'package:flutter_test/flutter_test.dart';

DirEntry _file(String name) =>
    DirEntry(name: name, path: '/Media/$name', kind: EntryKind.file, size: 1);

void main() {
  const video = DirEntry(
    name: 'Show - 01.mkv',
    path: '/Media/Show - 01.mkv',
    kind: EntryKind.file,
    size: 1,
  );

  group('sidecarSubtitles', () {
    test('pairs a bare and a language-tagged sidecar, nothing else', () {
      final got = sidecarSubtitles(video, [
        video,
        _file('Show - 01.srt'),
        _file('Show - 01.pol.ass'),
        _file('Show - 01.txt'),
        _file('Other - 01.srt'),
        const DirEntry(
          name: 'Show - 01.srt',
          path: '/Media/Show - 01.srt/',
          kind: EntryKind.dir,
          size: 0,
        ),
      ]);
      expect(got.map((s) => s.path), [
        '/Media/Show - 01.srt',
        '/Media/Show - 01.pol.ass',
      ]);
      expect(got.map((s) => s.language), ['', 'pol']);
    });

    test('does not let a longer-numbered episode claim a shorter one', () {
      final one = _file('Show - 1.mkv');
      expect(sidecarSubtitles(one, [_file('Show - 10.srt')]), isEmpty);
    });

    test('reads eng-sdh as English with an SDH title', () {
      final got = sidecarSubtitles(video, [_file('Show - 01.eng-sdh.srt')]);
      expect(got.single.language, 'eng');
      expect(got.single.title, 'SDH');
      expect(sidecarTrackTitle(got.single), 'SDH');
    });

    test('flags a forced sidecar and keeps that in its track title', () {
      final got = sidecarSubtitles(video, [_file('Show - 01.eng.forced.ass')]);
      expect(got.single.isForced, isTrue);
      expect(got.single.title, '');
      expect(sidecarTrackTitle(got.single), 'English forced');
    });
  });

  group('parseSidecarTag', () {
    test('keeps a whole known tag and an unknown one as the language', () {
      expect(parseSidecarTag('en-us'), (language: 'en-us', title: ''));
      expect(parseSidecarTag('foo-bar'), (language: 'foo-bar', title: ''));
      expect(parseSidecarTag(''), (language: '', title: ''));
    });

    test('splits dotted qualifiers and two-letter codes', () {
      expect(parseSidecarTag('en.sdh'), (language: 'en', title: 'SDH'));
      expect(parseSidecarTag('pl.cc'), (language: 'pl', title: 'CC'));
    });
  });

  group('sidecarTrackTitle', () {
    test('names the language, or says External for an untagged file', () {
      expect(
        sidecarTrackTitle(const SidecarSubtitle(path: '/a', language: 'pol')),
        'Polish',
      );
      expect(sidecarTrackTitle(const SidecarSubtitle(path: '/a')), 'External');
    });
  });
}
