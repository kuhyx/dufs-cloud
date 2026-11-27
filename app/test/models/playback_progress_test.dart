import 'package:dufs_client/models/playback_progress.dart';
import 'package:flutter_test/flutter_test.dart';

const _now = 1700000000000;

Duration _s(double seconds) =>
    Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round());

void main() {
  group('PlaybackProgress.encode (byte-for-byte with the web client)', () {
    test('an integral position is written without a decimal point', () {
      const p = PlaybackProgress.at(
        positionSec: 120,
        durationSec: 3600.5,
        updatedAt: _now,
      );
      expect(
        p.encode(),
        '{"positionSec":120,"durationSec":3600.5,"updatedAt":1700000000000}',
      );
    });

    test('a fractional position keeps its one decimal', () {
      const p = PlaybackProgress.at(
        positionSec: 12.5,
        durationSec: 60,
        updatedAt: 1,
      );
      expect(p.encode(), '{"positionSec":12.5,"durationSec":60,"updatedAt":1}');
    });

    test('finished is only the flag and the time', () {
      const p = PlaybackProgress.done(updatedAt: _now);
      expect(p.encode(), '{"finished":true,"updatedAt":1700000000000}');
    });
  });

  group('PlaybackProgress.fromJson', () {
    test('reads an in-progress body, ints or doubles', () {
      final p = PlaybackProgress.fromJson(<String, Object?>{
        'positionSec': 42,
        'durationSec': 99.5,
        'updatedAt': 7,
      })!;
      expect(p.finished, isFalse);
      expect(p.positionSec, 42.0);
      expect(p.durationSec, 99.5);
      expect(p.updatedAt, 7);
    });

    test('reads a finished body', () {
      final p = PlaybackProgress.fromJson(<String, Object?>{
        'finished': true,
        'updatedAt': 9,
      })!;
      expect(p.finished, isTrue);
      expect(p.updatedAt, 9);
    });

    test('malformed bodies are no progress', () {
      expect(PlaybackProgress.fromJson(null), isNull);
      expect(PlaybackProgress.fromJson(<Object?>[1, 2]), isNull);
      expect(PlaybackProgress.fromJson('x'), isNull);
      expect(PlaybackProgress.fromJson(<String, Object?>{}), isNull);
      // Same narrowing as the web client's parseProgress.
      for (final body in <Map<String, Object?>>[
        {'positionSec': 12, 'durationSec': 60},
        {'positionSec': 12, 'durationSec': 60, 'updatedAt': '1'},
        {'positionSec': '12', 'durationSec': 60, 'updatedAt': 1},
        {'positionSec': 12, 'updatedAt': 1},
        {'finished': false, 'updatedAt': 1},
        {'finished': 'yes', 'positionSec': 3, 'durationSec': 9, 'updatedAt': 1},
      ]) {
        expect(PlaybackProgress.fromJson(body), isNull, reason: '$body');
      }
    });

    test('round-trips through encode', () {
      const p = PlaybackProgress.at(
        positionSec: 75.3,
        durationSec: 200,
        updatedAt: 5,
      );
      final back = PlaybackProgress.fromJson(p.toJson())!;
      expect(back.sameSpot(p), isTrue);
    });
  });

  group('rules', () {
    test('roundTenth rounds half up to one decimal', () {
      expect(roundTenth(12.34), 12.3);
      expect(roundTenth(12.35), closeTo(12.4, 1e-9));
      expect(roundTenth(12.96), 13.0);
    });

    test('isFinished: 99 % or the last 5 s, whichever comes first', () {
      // Long file: 99 % of 3600 is 3564, earlier than the last 5 s (3595).
      expect(isFinished(3563, 3600), isFalse);
      expect(isFinished(3564, 3600), isTrue);
      // Short file: 99 % of 100 is 99, the last 5 s starts at 95.
      expect(isFinished(94.9, 100), isFalse);
      expect(isFinished(95, 100), isTrue);
      // Unknown duration: never finished.
      expect(isFinished(500, 0), isFalse);
    });

    test('under 10 s is never written', () {
      expect(progressToSave(_s(9.99), _s(600), _now), isNull);
      // Not even when the finished rule would fire on a short clip.
      expect(progressToSave(_s(6), _s(6), _now), isNull);
    });

    test('an unknown duration is written as 0, never finished', () {
      expect(
        progressToSave(_s(30), Duration.zero, _now)!.encode(),
        '{"positionSec":30,"durationSec":0,"updatedAt":1700000000000}',
      );
    });

    test('in progress: position rounded to one decimal', () {
      final p = progressToSave(_s(123.456), _s(600.04), _now)!;
      expect(p.finished, isFalse);
      expect(p.positionSec, 123.5);
      expect(p.durationSec, 600.04);
      expect(p.updatedAt, _now);
    });

    test('near the end the finished flag is written instead', () {
      final p = progressToSave(_s(596), _s(600), _now)!;
      expect(p.finished, isTrue);
      expect(p.encode(), '{"finished":true,"updatedAt":1700000000000}');
    });

    test('sameSpot ignores the time and compares the rounded spot', () {
      const a = PlaybackProgress.at(
        positionSec: 10.5,
        durationSec: 60,
        updatedAt: 1,
      );
      const b = PlaybackProgress.at(
        positionSec: 10.5,
        durationSec: 60,
        updatedAt: 2,
      );
      const c = PlaybackProgress.at(
        positionSec: 10.6,
        durationSec: 60,
        updatedAt: 1,
      );
      const done1 = PlaybackProgress.done(updatedAt: 1);
      const done2 = PlaybackProgress.done(updatedAt: 2);
      expect(a.sameSpot(b), isTrue);
      expect(a.sameSpot(c), isFalse);
      expect(a.sameSpot(done1), isFalse);
      expect(done1.sameSpot(done2), isTrue);
      expect(a.sameSpot(null), isFalse);
    });

    test('resumeTarget: saved spot, else zero', () {
      const saved = PlaybackProgress.at(
        positionSec: 125.3,
        durationSec: 600,
        updatedAt: 1,
      );
      expect(resumeTarget(saved), const Duration(milliseconds: 125300));
      expect(resumeTarget(null), Duration.zero);
      expect(
        resumeTarget(const PlaybackProgress.done(updatedAt: 1)),
        Duration.zero,
      );
      expect(
        resumeTarget(
          const PlaybackProgress.at(
            positionSec: -4,
            durationSec: 0,
            updatedAt: 1,
          ),
        ),
        Duration.zero,
      );
    });
  });
}
