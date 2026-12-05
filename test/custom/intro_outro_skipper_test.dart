import 'package:absorb/custom/intro_outro_skipper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('IntroOutroSkipper storage', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('saves, reads, isolates by itemId, and clears configs', () async {
      expect(await IntroOutroSkipper.getConfig('book-1'), isNull);

      const cfg1 = IntroOutroConfig(introSeconds: 15, outroSeconds: 20);
      const cfg2 = IntroOutroConfig(introSeconds: 0, outroSeconds: 12);
      await IntroOutroSkipper.saveConfig('book-1', cfg1);
      await IntroOutroSkipper.saveConfig('book-2', cfg2);

      expect(await IntroOutroSkipper.getConfig('book-1'), cfg1);
      expect(await IntroOutroSkipper.getConfig('book-2'), cfg2);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(IntroOutroSkipper.storageKey);
      expect(raw, isNotNull);
      expect(raw, contains('"book-1":{"intro":15,"outro":20}'));

      await IntroOutroSkipper.clearConfig('book-1');
      expect(await IntroOutroSkipper.getConfig('book-1'), isNull);
      expect(await IntroOutroSkipper.getConfig('book-2'), cfg2);
    });

    test('saving 0/0 removes the stored entry', () async {
      await IntroOutroSkipper.saveConfig(
        'book-1',
        const IntroOutroConfig(introSeconds: 10, outroSeconds: 5),
      );
      await IntroOutroSkipper.saveConfig(
        'book-1',
        const IntroOutroConfig(introSeconds: 0, outroSeconds: 0),
      );

      expect(await IntroOutroSkipper.getConfig('book-1'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(IntroOutroSkipper.storageKey), isNull);
    });
  });

  group('IntroOutroSkipEngine.resolveSegments', () {
    test('uses chapters when available', () {
      final segments = IntroOutroSkipEngine.resolveSegments(
        chapters: const [
          {'start': 0, 'end': 300},
          {'start': 300, 'end': 650},
        ],
        trackStartOffsets: const [0.0, 650.0],
        totalDuration: 650.0,
      );

      expect(segments.length, 2);
      expect(segments[0].startSec, 0.0);
      expect(segments[0].endSec, 300.0);
      expect(segments[1].startSec, 300.0);
      expect(segments[1].endSec, 650.0);
    });

    test('falls back to trackStartOffsets when chapters are empty', () {
      final segments = IntroOutroSkipEngine.resolveSegments(
        chapters: const [],
        trackStartOffsets: const [0.0, 120.0, 260.0, 400.0],
        totalDuration: 400.0,
      );

      expect(segments.length, 3);
      expect(segments[0].startSec, 0.0);
      expect(segments[0].endSec, 120.0);
      expect(segments[1].startSec, 120.0);
      expect(segments[1].endSec, 260.0);
      expect(segments[2].startSec, 260.0);
      expect(segments[2].endSec, 400.0);
    });

    test('falls back to totalDuration when no chapters or track offsets exist', () {
      final segments = IntroOutroSkipEngine.resolveSegments(
        chapters: const [],
        trackStartOffsets: const [],
        totalDuration: 180.0,
      );

      expect(segments.length, 1);
      expect(segments[0].startSec, 0.0);
      expect(segments[0].endSec, 180.0);
    });
  });

  group('IntroOutroSkipEngine.evaluate', () {
    final t0 = DateTime(2026, 1, 1, 12, 0, 0);
    const segments = [
      SkipSegment(index: 0, startSec: 0, endSec: 300),
      SkipSegment(index: 1, startSec: 300, endSec: 600),
      SkipSegment(index: 2, startSec: 600, endSec: 900),
    ];
    const config = IntroOutroConfig(introSeconds: 15, outroSeconds: 20);

    test('skips intro on newly entering a chapter, but allows manual scrub-back', () {
      final engine = IntroOutroSkipEngine();

      // Newly enter chapter 0 at 2s -> skip to 15s
      final first = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 2.0,
        totalDuration: 900.0,
        now: t0,
      );
      expect(first, isNotNull);
      expect(first!.kind, SkipKind.intro);
      expect(first.targetSeconds, 15.0);

      // User manually scrubs back to 3s in the SAME chapter after cooldown -> no bounce
      final scrubBack = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 3.0,
        totalDuration: 900.0,
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(scrubBack, isNull);

      // Entering chapter 1 at 301s -> skip chapter 1 intro to 315s
      final ch1 = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 301.0,
        totalDuration: 900.0,
        now: t0.add(const Duration(seconds: 4)),
      );
      expect(ch1, isNotNull);
      expect(ch1!.kind, SkipKind.intro);
      expect(ch1.targetSeconds, 315.0);
    });

    test('skips outro directly to nextStart + intro when safe', () {
      final engine = IntroOutroSkipEngine();

      // Establish chapter 0 mid-play
      expect(
        engine.evaluate(
          config: config,
          segments: segments,
          positionSec: 100.0,
          totalDuration: 900.0,
          now: t0,
        ),
        isNull,
      );

      // Reach outro window of chapter 0 (300 - 20 = 280)
      final decision = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 280.5,
        totalDuration: 900.0,
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(decision, isNotNull);
      expect(decision!.kind, SkipKind.outroToNext);
      expect(decision.targetSeconds, 315.0);
      expect(decision.toSegmentIndex, 1);
    });

    test('safety guard prevents skipping when chapter duration <= intro + outro', () {
      final engine = IntroOutroSkipEngine();
      const shortSegments = [
        SkipSegment(index: 0, startSec: 0, endSec: 300),
        SkipSegment(index: 1, startSec: 300, endSec: 335), // duration == 35 == 15 + 20
        SkipSegment(index: 2, startSec: 335, endSec: 635),
      ];

      // Mid chapter 0 -> outro should jump to 300 (NOT 315) because ch 1 is too short
      engine.evaluate(
        config: config,
        segments: shortSegments,
        positionSec: 100.0,
        totalDuration: 635.0,
        now: t0,
      );
      final jumpToShort = engine.evaluate(
        config: config,
        segments: shortSegments,
        positionSec: 281.0,
        totalDuration: 635.0,
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(jumpToShort, isNotNull);
      expect(jumpToShort!.targetSeconds, 300.0);

      // Inside short chapter 1 at start or near end -> never skip
      expect(
        engine.evaluate(
          config: config,
          segments: shortSegments,
          positionSec: 302.0,
          totalDuration: 635.0,
          now: t0.add(const Duration(seconds: 4)),
        ),
        isNull,
      );
      expect(
        engine.evaluate(
          config: config,
          segments: shortSegments,
          positionSec: 330.0,
          totalDuration: 635.0,
          now: t0.add(const Duration(seconds: 6)),
        ),
        isNull,
      );
    });

    test('last chapter outro jumps to end once and does not loop', () {
      final engine = IntroOutroSkipEngine();

      // Mid last chapter
      engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 700.0,
        totalDuration: 900.0,
        now: t0,
      );

      // Enter outro of last chapter -> jump to totalDuration (900)
      final toEnd = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 880.0,
        totalDuration: 900.0,
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(toEnd, isNotNull);
      expect(toEnd!.kind, SkipKind.outroToEnd);
      expect(toEnd.targetSeconds, 900.0);

      // Subsequent tick after cooldown while still in outro does not re-trigger
      final repeat = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 885.0,
        totalDuration: 900.0,
        now: t0.add(const Duration(seconds: 4)),
      );
      expect(repeat, isNull);
    });

    test('enforces 800ms cooldown after an automatic skip', () {
      final engine = IntroOutroSkipEngine();

      final skip1 = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 1.0,
        totalDuration: 900.0,
        now: t0,
      );
      expect(skip1, isNotNull);

      // Within 800ms cooldown -> blocked even if position is in outro window
      final blocked = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 285.0,
        totalDuration: 900.0,
        now: t0.add(const Duration(milliseconds: 500)),
      );
      expect(blocked, isNull);

      // After 800ms cooldown -> allowed
      final allowed = engine.evaluate(
        config: config,
        segments: segments,
        positionSec: 285.0,
        totalDuration: 900.0,
        now: t0.add(const Duration(milliseconds: 850)),
      );
      expect(allowed, isNotNull);
      expect(allowed!.kind, SkipKind.outroToNext);
    });
  });
}
