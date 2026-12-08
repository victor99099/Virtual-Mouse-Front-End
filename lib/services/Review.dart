import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ops/ops_service.dart';

class AdActivity {
  static const Duration cooldown = Duration(seconds: 30);

  static bool onScreen = false;
  static DateTime? lastShownAt;

  static void shown() {
    onScreen = true;
    lastShownAt = DateTime.now();
  }

  static void closed() {
    onScreen = false;
    lastShownAt = DateTime.now();
  }

  static bool recent(DateTime now) {
    if (onScreen) return true;
    final at = lastShownAt;
    return at != null && now.difference(at) < cooldown;
  }

  static void reset() {
    onScreen = false;
    lastShownAt = null;
  }
}

class ReviewGate {
  static const String sessionsKey = 'review_sessions';
  static const String usageMsKey = 'review_usage_ms';
  static const String askedCountKey = 'review_asked_count';
  static const String askedAtKey = 'review_asked_at';

  static const int minSessions = 3;
  static const Duration minUsage = Duration(minutes: 2);
  static const Duration gap = Duration(days: 90);
  static const int maxPerInstall = 3;

  final SharedPreferences _prefs;
  final DateTime Function() _now;
  final bool Function(DateTime now) _adRecent;

  DateTime? _foregroundSince;
  bool askedThisSession = false;

  ReviewGate(
    this._prefs, {
    DateTime Function()? now,
    bool Function(DateTime now)? adRecent,
  })  : _now = now ?? DateTime.now,
        _adRecent = adRecent ?? AdActivity.recent;

  int get sessions => _prefs.getInt(sessionsKey) ?? 0;
  int get askedCount => _prefs.getInt(askedCountKey) ?? 0;

  Duration get usage {
    final stored = Duration(milliseconds: _prefs.getInt(usageMsKey) ?? 0);
    final since = _foregroundSince;
    if (since == null) return stored;
    final live = _now().difference(since);
    return live.isNegative ? stored : stored + live;
  }

  Future<void> startSession() async {
    askedThisSession = false;
    _foregroundSince = _now();
    await _prefs.setInt(sessionsKey, sessions + 1);
  }

  void resumed() {
    _foregroundSince ??= _now();
  }

  Future<void> paused() async {
    final since = _foregroundSince;
    if (since == null) return;
    _foregroundSince = null;
    final elapsed = _now().difference(since);
    if (elapsed.isNegative) return;
    await _prefs.setInt(usageMsKey,
        (_prefs.getInt(usageMsKey) ?? 0) + elapsed.inMilliseconds);
  }

  Future<void> forceCounters({int sessions = 3, Duration? usage}) async {
    final target = usage ?? minUsage + const Duration(seconds: 30);
    if (this.sessions < sessions) {
      await _prefs.setInt(sessionsKey, sessions);
    }
    if ((_prefs.getInt(usageMsKey) ?? 0) < target.inMilliseconds) {
      await _prefs.setInt(usageMsKey, target.inMilliseconds);
    }
  }

  bool shouldAsk() {
    if (askedThisSession) return false;
    if (sessions < minSessions) return false;
    if (usage < minUsage) return false;
    if (askedCount >= maxPerInstall) return false;
    final now = _now();
    if (_adRecent(now)) return false;
    final ms = _prefs.getInt(askedAtKey);
    if (ms != null) {
      final last = DateTime.fromMillisecondsSinceEpoch(ms);
      if (now.difference(last) < gap) return false;
    }
    return true;
  }

  Future<void> recordAsked() async {
    askedThisSession = true;
    await _prefs.setInt(askedCountKey, askedCount + 1);
    await _prefs.setInt(askedAtKey, _now().millisecondsSinceEpoch);
  }
}

class Review {
  static const bool forceCounters = bool.fromEnvironment('FORCE_REVIEW');

  static ReviewGate? gate;
  static bool _busy = false;
  static Future<bool> Function() isAvailable =
      () => InAppReview.instance.isAvailable();
  static Future<void> Function() requestReview =
      () => InAppReview.instance.requestReview();

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final g = ReviewGate(prefs);
    gate = g;
    await g.startSession();
    if (kDebugMode && forceCounters) await g.forceCounters();
  }

  static void resumed() => gate?.resumed();

  static Future<void> paused() async => gate?.paused();

  static Future<bool> onModeListReturned({
    bool Function()? stillValid,
  }) async {
    final g = gate;
    if (g == null || _busy) return false;
    _busy = true;
    try {
      if (stillValid != null && !stillValid()) return false;
      if (!g.shouldAsk()) return false;
      if (!await isAvailable()) return false;
      if (stillValid != null && !stillValid()) return false;
      if (!g.shouldAsk()) return false;
      await g.recordAsked();
      unawaited(Ops.track('rating_prompt', {'count': g.askedCount}));
      await requestReview();
      return true;
    } catch (_) {
      return false;
    } finally {
      _busy = false;
    }
  }
}
