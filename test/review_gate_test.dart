import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtualmousemobile/services/Review.dart';

void main() {
  late DateTime now;
  late bool adRecent;
  late SharedPreferences prefs;

  Future<ReviewGate> make() async {
    prefs = await SharedPreferences.getInstance();
    return ReviewGate(prefs, now: () => now, adRecent: (_) => adRecent);
  }

  Future<ReviewGate> eligible() async {
    final g = await make();
    await prefs.setInt(ReviewGate.sessionsKey, 3);
    await prefs.setInt(ReviewGate.usageMsKey, 130000);
    return g;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 12, 8, 10);
    adRecent = false;
    AdActivity.reset();
    Review.gate = null;
    Review.isAvailable = () async => true;
  });

  test('needs 3 sessions', () async {
    final g = await make();
    await prefs.setInt(ReviewGate.usageMsKey, 300000);
    await g.startSession();
    await g.startSession();
    expect(g.sessions, 2);
    expect(g.shouldAsk(), isFalse);
    await g.startSession();
    expect(g.shouldAsk(), isTrue);
  });

  test('needs 2 minutes of foreground use, counting the live stretch', () async {
    final g = await make();
    await prefs.setInt(ReviewGate.sessionsKey, 2);
    await g.startSession();
    now = now.add(const Duration(seconds: 119));
    expect(g.shouldAsk(), isFalse);
    now = now.add(const Duration(seconds: 2));
    expect(g.shouldAsk(), isTrue);
  });

  test('usage accumulates over pauses and ignores background time', () async {
    final g = await make();
    await g.startSession();
    now = now.add(const Duration(seconds: 70));
    await g.paused();
    now = now.add(const Duration(hours: 5));
    expect(g.usage, const Duration(seconds: 70));
    g.resumed();
    now = now.add(const Duration(seconds: 70));
    await g.paused();
    expect(g.usage, const Duration(seconds: 140));
  });

  test('never right after an ad', () async {
    final g = await eligible();
    adRecent = true;
    expect(g.shouldAsk(), isFalse);
    adRecent = false;
    expect(g.shouldAsk(), isTrue);
  });

  test('AdActivity blocks for 30 seconds after an ad closes', () async {
    AdActivity.shown();
    expect(AdActivity.recent(DateTime.now()), isTrue);
    AdActivity.closed();
    expect(AdActivity.recent(DateTime.now()), isTrue);
    expect(
        AdActivity.recent(DateTime.now().add(const Duration(seconds: 31))),
        isFalse);
  });

  test('at most once per 90 days', () async {
    final g = await eligible();
    await g.recordAsked();
    await g.startSession();
    now = now.add(const Duration(days: 89));
    expect(g.shouldAsk(), isFalse);
    now = now.add(const Duration(days: 2));
    expect(g.shouldAsk(), isTrue);
  });

  test('at most 3 per install', () async {
    final g = await eligible();
    for (var i = 0; i < 3; i++) {
      await g.recordAsked();
      await g.startSession();
      now = now.add(const Duration(days: 91));
    }
    expect(g.askedCount, 3);
    expect(g.shouldAsk(), isFalse);
  });

  test('once per session', () async {
    final g = await eligible();
    await g.recordAsked();
    expect(g.shouldAsk(), isFalse);
  });

  test('forceCounters only raises the counters', () async {
    final g = await make();
    await g.forceCounters();
    expect(g.sessions, 3);
    expect(g.usage >= const Duration(minutes: 2), isTrue);
    await prefs.setInt(ReviewGate.sessionsKey, 9);
    await g.forceCounters();
    expect(g.sessions, 9);
  });

  group('Review.onModeListReturned', () {
    test('asks once for two concurrent returns and records before showing',
        () async {
      final g = await eligible();
      Review.gate = g;
      var shown = 0;
      var countAtShow = -1;
      Review.requestReview = () async {
        shown++;
        countAtShow = g.askedCount;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      };
      final results = await Future.wait([
        Review.onModeListReturned(),
        Review.onModeListReturned(),
      ]);
      expect(results.where((r) => r).length, 1);
      expect(shown, 1);
      expect(countAtShow, 1);
      expect(await Review.onModeListReturned(), isFalse);
      expect(shown, 1);
    });

    test('does nothing when the screen is gone', () async {
      Review.gate = await eligible();
      var shown = 0;
      Review.requestReview = () async => shown++;
      expect(await Review.onModeListReturned(stillValid: () => false), isFalse);
      expect(shown, 0);
      expect(Review.gate!.askedCount, 0);
    });

    test('does not count a prompt the device cannot show', () async {
      Review.gate = await eligible();
      Review.isAvailable = () async => false;
      var shown = 0;
      Review.requestReview = () async => shown++;
      expect(await Review.onModeListReturned(), isFalse);
      expect(shown, 0);
      expect(Review.gate!.askedCount, 0);
    });

    test('a failing request does not leave the guard stuck', () async {
      Review.gate = await eligible();
      Review.requestReview = () async => throw StateError('x');
      expect(await Review.onModeListReturned(), isFalse);
      expect(Review.gate!.askedCount, 1);
      await Review.gate!.startSession();
      now = now.add(const Duration(days: 91));
      var shown = 0;
      Review.requestReview = () async => shown++;
      expect(await Review.onModeListReturned(), isTrue);
      expect(shown, 1);
    });
  });
}
