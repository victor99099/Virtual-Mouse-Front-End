import 'package:flutter_test/flutter_test.dart';
import 'package:virtualmousemobile/Controllers/Ads.dart';
import 'package:virtualmousemobile/services/ops/ops_service.dart';

class FakeInterstitial extends InterstitialAdManager {
  bool ready = false;
  int shown = 0;
  int preloads = 0;
  void Function()? close;

  @override
  bool get isReady => ready;

  @override
  void preload() {
    preloads++;
  }

  @override
  void showAd(Function onAdClosed) {
    shown++;
    ready = false;
    close = () => onAdClosed();
  }

  void arrive() {
    ready = true;
    notifyReady();
  }
}

void main() {
  late FakeInterstitial ads;
  late List<String> log;

  setUp(() {
    ads = FakeInterstitial();
    log = [];
    expect(OpsService.instance, isNull);
  });

  testWidgets('preloaded ad is shown on connect and navigation waits for close', (tester) async {
      ads.ready = true;
      ads.showWhenReady(onDone: () => log.add('nav'));
      expect(ads.shown, 1);
      expect(log, isEmpty);
      ads.close!();
      expect(log, ['nav']);
      expect(ads.preloads, 1);
  });

  testWidgets('ad arriving 2 seconds after connect is shown, then navigates', (tester) async {
      ads.showWhenReady(onDone: () => log.add('nav'));
      expect(ads.preloads, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(ads.shown, 0);
      expect(log, isEmpty);
      ads.arrive();
      expect(ads.shown, 1);
      expect(log, isEmpty);
      ads.close!();
      expect(log, ['nav']);
      await tester.pump(const Duration(seconds: 10));
      expect(log, ['nav']);
  });

  testWidgets('no ad after 5 seconds navigates without it', (tester) async {
      ads.showWhenReady(onDone: () => log.add('nav'));
      await tester.pump(const Duration(milliseconds: 4900));
      expect(log, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      expect(log, ['nav']);
      expect(ads.shown, 0);
  });

  testWidgets('ad arriving after navigation is never shown', (tester) async {
      ads.showWhenReady(onDone: () => log.add('nav'));
      await tester.pump(const Duration(seconds: 6));
      expect(log, ['nav']);
      ads.arrive();
      await tester.pump(const Duration(seconds: 1));
      expect(ads.shown, 0);
      expect(log, ['nav']);
  });

  testWidgets('screen left while waiting skips the ad and keeps it for later', (tester) async {
      var mounted = true;
      ads.showWhenReady(
          canShow: () => mounted, onDone: () => log.add('nav'));
      mounted = false;
      ads.arrive();
      expect(ads.shown, 0);
      expect(log, ['nav']);
      expect(ads.ready, isTrue);
  });
}
