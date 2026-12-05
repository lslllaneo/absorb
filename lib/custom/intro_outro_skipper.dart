import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/audio_player_service.dart';

/// Per-book/album intro & outro skip configuration (in whole seconds).
class IntroOutroConfig {
  final int introSeconds;
  final int outroSeconds;

  const IntroOutroConfig({
    this.introSeconds = 0,
    this.outroSeconds = 0,
  });

  bool get isActive => introSeconds > 0 || outroSeconds > 0;

  Map<String, dynamic> toJson() => {
        'intro': introSeconds,
        'outro': outroSeconds,
      };

  static IntroOutroConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final intro = (raw['intro'] as num?)?.toInt() ?? 0;
    final outro = (raw['outro'] as num?)?.toInt() ?? 0;
    final cleanIntro = intro < 0 ? 0 : intro;
    final cleanOutro = outro < 0 ? 0 : outro;
    if (cleanIntro == 0 && cleanOutro == 0) return null;
    return IntroOutroConfig(
      introSeconds: cleanIntro,
      outroSeconds: cleanOutro,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is IntroOutroConfig &&
      other.introSeconds == introSeconds &&
      other.outroSeconds == outroSeconds;

  @override
  int get hashCode => Object.hash(introSeconds, outroSeconds);

  @override
  String toString() =>
      'IntroOutroConfig(intro: ${introSeconds}s, outro: ${outroSeconds}s)';
}

/// Normalized chapter or track boundary in absolute book seconds.
class SkipSegment {
  final int index;
  final double startSec;
  final double endSec;

  const SkipSegment({
    required this.index,
    required this.startSec,
    required this.endSec,
  });

  double get durationSec => endSec - startSec;
}

enum SkipKind { intro, outroToNext, outroToEnd }

class SkipDecision {
  final SkipKind kind;
  final double targetSeconds;
  final int fromSegmentIndex;
  final int toSegmentIndex;

  const SkipDecision({
    required this.kind,
    required this.targetSeconds,
    required this.fromSegmentIndex,
    required this.toSegmentIndex,
  });

  String get logDetail => switch (kind) {
        SkipKind.intro => 'Auto-skip intro → ${targetSeconds.toStringAsFixed(1)}s',
        SkipKind.outroToNext =>
          'Auto-skip outro → ch ${toSegmentIndex + 1} (${targetSeconds.toStringAsFixed(1)}s)',
        SkipKind.outroToEnd => 'Auto-skip outro → end',
      };
}

/// Pure, testable decision engine for chapter/track intro & outro skipping.
class IntroOutroSkipEngine {
  static const Duration defaultCooldown = Duration(milliseconds: 800);
  static const double _endReachedToleranceSec = 0.5;
  static const double _lastSegmentResetMarginSec = 1.0;

  final Duration cooldown;

  int? _lastSegmentIndex;
  int? _introHandledSegmentIndex;
  int? _outroTriggeredLastSegmentIndex;
  DateTime? _cooldownUntil;

  IntroOutroSkipEngine({this.cooldown = defaultCooldown});

  void reset() {
    _lastSegmentIndex = null;
    _introHandledSegmentIndex = null;
    _outroTriggeredLastSegmentIndex = null;
    _cooldownUntil = null;
  }

  /// Build normalized segments from chapters, falling back to multi-file track
  /// offsets, or finally the whole item duration.
  static List<SkipSegment> resolveSegments({
    required List<dynamic> chapters,
    required List<double> trackStartOffsets,
    required double totalDuration,
  }) {
    if (chapters.isNotEmpty) {
      final result = <SkipSegment>[];
      for (int i = 0; i < chapters.length; i++) {
        final raw = chapters[i];
        if (raw is! Map) continue;
        final start = (raw['start'] as num?)?.toDouble() ?? 0.0;
        double end = (raw['end'] as num?)?.toDouble() ?? 0.0;
        if (end <= start) {
          if (i + 1 < chapters.length && chapters[i + 1] is Map) {
            end = ((chapters[i + 1] as Map)['start'] as num?)?.toDouble() ?? 0.0;
          } else if (totalDuration > start) {
            end = totalDuration;
          }
        }
        if (end > start) {
          result.add(SkipSegment(
            index: result.length,
            startSec: start,
            endSec: end,
          ));
        }
      }
      if (result.isNotEmpty) return result;
    }

    if (trackStartOffsets.length >= 2) {
      final result = <SkipSegment>[];
      for (int i = 0; i < trackStartOffsets.length - 1; i++) {
        final start = trackStartOffsets[i];
        final end = trackStartOffsets[i + 1];
        if (end > start) {
          result.add(SkipSegment(
            index: result.length,
            startSec: start,
            endSec: end,
          ));
        }
      }
      if (result.isNotEmpty) return result;
    }

    if (totalDuration > 0) {
      return [SkipSegment(index: 0, startSec: 0.0, endSec: totalDuration)];
    }

    return const [];
  }

  SkipSegment? _findSegment(List<SkipSegment> segments, double positionSec) {
    if (segments.isEmpty) return null;
    for (final seg in segments) {
      if (positionSec >= seg.startSec && positionSec < seg.endSec) {
        return seg;
      }
    }
    if (positionSec < segments.first.startSec) {
      return segments.first;
    }
    return null;
  }

  /// Evaluate current playback position and return a seek target if an intro or
  /// outro skip should trigger. Returns null when no skip is needed.
  SkipDecision? evaluate({
    required IntroOutroConfig? config,
    required List<SkipSegment> segments,
    required double positionSec,
    required double totalDuration,
    required DateTime now,
  }) {
    if (config == null || !config.isActive || segments.isEmpty) return null;
    if (_cooldownUntil != null && now.isBefore(_cooldownUntil!)) return null;

    final current = _findSegment(segments, positionSec);
    if (current == null) return null;

    final intro = config.introSeconds.toDouble();
    final outro = config.outroSeconds.toDouble();

    // Safety guard: never skip chapters/tracks whose duration <= intro + outro.
    if (current.durationSec <= intro + outro) {
      _lastSegmentIndex = current.index;
      _introHandledSegmentIndex = current.index;
      return null;
    }

    final newlyEntered = _lastSegmentIndex != current.index;
    _lastSegmentIndex = current.index;

    // Allow outro skip on the last segment again if the user rewound before it.
    if (_outroTriggeredLastSegmentIndex == current.index &&
        outro > 0 &&
        positionSec < current.endSec - outro - _lastSegmentResetMarginSec) {
      _outroTriggeredLastSegmentIndex = null;
    }

    // 1. Skip Intro: only when newly entering this chapter/track.
    if (intro > 0 &&
        newlyEntered &&
        _introHandledSegmentIndex != current.index &&
        positionSec < current.startSec + intro) {
      _introHandledSegmentIndex = current.index;
      _cooldownUntil = now.add(cooldown);
      return SkipDecision(
        kind: SkipKind.intro,
        targetSeconds: current.startSec + intro,
        fromSegmentIndex: current.index,
        toSegmentIndex: current.index,
      );
    }

    // Mark this segment's intro as handled so manually scrubbing back into the
    // intro window of the same chapter won't bounce the listener forward.
    _introHandledSegmentIndex = current.index;

    // 2. Skip Outro: jump to next chapter (plus its intro if safe) or book end.
    if (outro > 0 && positionSec >= current.endSec - outro) {
      final nextIndex = current.index + 1;
      if (nextIndex < segments.length) {
        final next = segments[nextIndex];
        final skipNextIntro = intro > 0 && next.durationSec > intro + outro;
        final target = skipNextIntro ? next.startSec + intro : next.startSec;
        _lastSegmentIndex = next.index;
        _introHandledSegmentIndex = next.index;
        _cooldownUntil = now.add(cooldown);
        return SkipDecision(
          kind: SkipKind.outroToNext,
          targetSeconds: target,
          fromSegmentIndex: current.index,
          toSegmentIndex: next.index,
        );
      }

      // Last segment: jump to the end so the player naturally completes.
      final endTarget = totalDuration > 0 ? totalDuration : current.endSec;
      if (_outroTriggeredLastSegmentIndex == current.index ||
          positionSec >= endTarget - _endReachedToleranceSec) {
        return null;
      }
      _outroTriggeredLastSegmentIndex = current.index;
      _cooldownUntil = now.add(cooldown);
      return SkipDecision(
        kind: SkipKind.outroToEnd,
        targetSeconds: endTarget,
        fromSegmentIndex: current.index,
        toSegmentIndex: current.index,
      );
    }

    return null;
  }
}

/// Independent background controller mounted on [AudioPlayerService].
///
/// Persists per-item configs in SharedPreferences under [storageKey] and
/// listens to the background player's position stream so intro/outro skipping
/// continues working while Android is backgrounded or screen-locked.
class IntroOutroSkipper {
  IntroOutroSkipper._();
  static final IntroOutroSkipper instance = IntroOutroSkipper._();

  static const String storageKey = 'custom_skip_intro_outro_v1';

  final IntroOutroSkipEngine _engine = IntroOutroSkipEngine();
  AudioPlayerService? _service;
  StreamSubscription<Duration>? _positionSub;
  String? _activeItemId;
  IntroOutroConfig? _activeConfig;
  bool _seekInFlight = false;
  int _attachGeneration = 0;

  // ─── Storage API ─────────────────────────────────────────────

  static Future<Map<String, IntroOutroConfig>> loadAllConfigs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, IntroOutroConfig>{};
      for (final entry in decoded.entries) {
        final key = entry.key?.toString() ?? '';
        if (key.isEmpty) continue;
        final cfg = IntroOutroConfig.fromJson(entry.value);
        if (cfg != null) result[key] = cfg;
      }
      return result;
    } catch (e) {
      debugPrint('[CustomSkip] Failed to parse stored configs: $e');
      return {};
    }
  }

  static Future<IntroOutroConfig?> getConfig(String itemId) async {
    if (itemId.isEmpty) return null;
    final all = await loadAllConfigs();
    return all[itemId];
  }

  static Future<void> saveConfig(
    String itemId,
    IntroOutroConfig config,
  ) async {
    if (itemId.isEmpty) return;
    if (!config.isActive) {
      await clearConfig(itemId);
      return;
    }
    final all = await loadAllConfigs();
    all[itemId] = config;
    await _persistAll(all);
    instance._onConfigChanged(itemId, config);
  }

  static Future<void> clearConfig(String itemId) async {
    if (itemId.isEmpty) return;
    final all = await loadAllConfigs();
    all.remove(itemId);
    await _persistAll(all);
    instance._onConfigChanged(itemId, null);
  }

  static Future<void> _persistAll(Map<String, IntroOutroConfig> all) async {
    final prefs = await SharedPreferences.getInstance();
    if (all.isEmpty) {
      await prefs.remove(storageKey);
      return;
    }
    final payload = <String, dynamic>{
      for (final entry in all.entries) entry.key: entry.value.toJson(),
    };
    await prefs.setString(storageKey, jsonEncode(payload));
  }

  // ─── Player Attachment ───────────────────────────────────────

  /// Mount onto the active background [AudioPlayerService].
  void attach(AudioPlayerService service) {
    final gen = ++_attachGeneration;
    _unsubscribePosition();
    _detachServiceListener();
    _engine.reset();
    _seekInFlight = false;
    _service = service;
    _activeItemId = service.currentItemId;
    _activeConfig = null;

    service.addListener(_onServiceChanged);
    final itemId = _activeItemId;
    if (itemId == null || itemId.isEmpty) return;

    unawaited(_loadAndActivate(itemId, gen));
  }

  /// Unmount when playback stops, switches, or disposes.
  void detach() {
    _attachGeneration++;
    _unsubscribePosition();
    _detachServiceListener();
    _engine.reset();
    _seekInFlight = false;
    _service = null;
    _activeItemId = null;
    _activeConfig = null;
  }

  void _detachServiceListener() {
    _service?.removeListener(_onServiceChanged);
  }

  void _unsubscribePosition() {
    _positionSub?.cancel();
    _positionSub = null;
  }

  void _onServiceChanged() {
    final service = _service;
    if (service == null) return;
    final currentId = service.currentItemId;
    if (currentId != _activeItemId) {
      final gen = ++_attachGeneration;
      _unsubscribePosition();
      _engine.reset();
      _seekInFlight = false;
      _activeItemId = currentId;
      _activeConfig = null;
      if (currentId != null && currentId.isNotEmpty) {
        unawaited(_loadAndActivate(currentId, gen));
      }
    }
  }

  Future<void> _loadAndActivate(String itemId, int generation) async {
    final config = await getConfig(itemId);
    if (generation != _attachGeneration || _service == null) return;
    if (_service!.currentItemId != itemId) return;
    _activeConfig = config;
    if (config != null && config.isActive) {
      _ensureListening();
      _evaluateCurrent();
    } else {
      _unsubscribePosition();
    }
  }

  void _onConfigChanged(String itemId, IntroOutroConfig? config) {
    final service = _service;
    if (service == null || service.currentItemId != itemId) return;
    _activeItemId = itemId;
    _activeConfig = config;
    _engine.reset();
    _seekInFlight = false;
    if (config != null && config.isActive) {
      _ensureListening();
      _evaluateCurrent();
    } else {
      _unsubscribePosition();
    }
  }

  void _ensureListening() {
    if (_positionSub != null) return;
    final service = _service;
    if (service == null) return;
    _positionSub = service.positionStream.listen(
      (_) => _evaluateCurrent(),
      onError: (Object e) {
        debugPrint('[CustomSkip] position stream error: $e');
      },
    );
  }

  void _evaluateCurrent() {
    final service = _service;
    final config = _activeConfig;
    if (service == null || config == null || !config.isActive) return;
    if (_seekInFlight) return;
    if (service.isLoadingNewItem || !service.isPlaying) return;

    final itemId = service.currentItemId;
    if (itemId == null || itemId != _activeItemId) return;

    final segments = IntroOutroSkipEngine.resolveSegments(
      chapters: service.chapters,
      trackStartOffsets: service.trackStartOffsets,
      totalDuration: service.totalDuration,
    );
    if (segments.isEmpty) return;

    final posSec = service.position.inMilliseconds / 1000.0;
    final decision = _engine.evaluate(
      config: config,
      segments: segments,
      positionSec: posSec,
      totalDuration: service.totalDuration,
      now: DateTime.now(),
    );
    if (decision == null) return;

    _seekInFlight = true;
    final targetDuration = Duration(
      milliseconds: (decision.targetSeconds * 1000).round(),
    );
    debugPrint('[CustomSkip] ${decision.logDetail}');
    unawaited(
      service
          .seekTo(targetDuration, logDetail: decision.logDetail)
          .catchError((Object e) {
            debugPrint('[CustomSkip] seek failed: $e');
          })
          .whenComplete(() {
            _seekInFlight = false;
          }),
    );
  }
}
