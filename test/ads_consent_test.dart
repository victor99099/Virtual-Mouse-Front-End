import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:virtualmousemobile/Controllers/Ads.dart';

void main() {
  late int initCount;
  late int updateCount;
  late bool consent;
  late void Function() succeed;
  late void Function() fail;

  setUp(() {
    AdsConsent.resetForTest();
    initCount = 0;
    updateCount = 0;
    consent = false;
    AdsConsent.canRequestAds = () async => consent;
    AdsConsent.initializeSdk = () async {
      initCount++;
    };
    AdsConsent.showFormIfRequired = () async {};
    AdsConsent.requestUpdate = (ok, err) {
      updateCount++;
      succeed = ok;
      fail = err;
    };
  });

  test('consent already stored: ads start without waiting for the request',
      () async {
    consent = true;
    await AdsConsent.gatherAndInit(timeout: const Duration(milliseconds: 50));
    expect(AdsConsent.adsReady, isTrue);
    expect(initCount, 1);
    expect(updateCount, 0);
  });

  test('false at first check, true when the consent callback arrives',
      () async {
    final done = AdsConsent.gatherAndInit(timeout: const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(AdsConsent.adsReady, isFalse);
    consent = true;
    succeed();
    await done;
    expect(AdsConsent.adsReady, isTrue);
    expect(initCount, 1);
  });

  test('slow consent request: ads still start on resume after the timeout',
      () async {
    await AdsConsent.gatherAndInit(timeout: const Duration(milliseconds: 20));
    expect(AdsConsent.adsReady, isFalse);
    consent = true;
    await AdsConsent.onResume();
    expect(AdsConsent.adsReady, isTrue);
    expect(initCount, 1);
  });

  test('failed request: resume re-checks and retries the request', () async {
    final done = AdsConsent.gatherAndInit(timeout: const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    fail();
    await done;
    expect(AdsConsent.adsReady, isFalse);
    expect(updateCount, 1);
    final resume = AdsConsent.onResume();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(updateCount, 2);
    consent = true;
    succeed();
    await resume;
    expect(AdsConsent.adsReady, isTrue);
  });

  test('declined consent never initialises the SDK', () async {
    final done = AdsConsent.gatherAndInit(timeout: const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    succeed();
    await done;
    expect(AdsConsent.adsReady, isFalse);
    expect(initCount, 0);
  });

  test('concurrent triggers send one request and initialise once', () async {
    final a = AdsConsent.gatherAndInit(timeout: const Duration(seconds: 5));
    final b = AdsConsent.gatherAndInit(timeout: const Duration(seconds: 5));
    final c = AdsConsent.onResume();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(updateCount, 1);
    consent = true;
    succeed();
    await Future.wait([a, b, c]);
    expect(initCount, 1);
    expect(AdsConsent.adsReady, isTrue);
  });

  test('a throwing form does not block initialisation', () async {
    AdsConsent.showFormIfRequired = () async => throw StateError('form');
    final done = AdsConsent.gatherAndInit(timeout: const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    consent = true;
    succeed();
    await done;
    expect(AdsConsent.adsReady, isTrue);
  });

  test('a failing SDK init can be retried on resume', () async {
    consent = true;
    var attempts = 0;
    AdsConsent.initializeSdk = () async {
      attempts++;
      if (attempts <= 2) throw StateError('init');
    };
    await AdsConsent.gatherAndInit(timeout: const Duration(milliseconds: 20));
    expect(AdsConsent.adsReady, isFalse);
    await AdsConsent.onResume();
    expect(AdsConsent.adsReady, isTrue);
  });

  test('whenReady fires once when ads become ready and can be cancelled',
      () async {
    var fired = 0;
    var cancelledFired = 0;
    AdsConsent.whenReady(() => fired++);
    final cancel = AdsConsent.whenReady(() => cancelledFired++);
    cancel();
    consent = true;
    await AdsConsent.onResume();
    await AdsConsent.onResume();
    expect(fired, 1);
    expect(cancelledFired, 0);
    final late = Completer<void>();
    AdsConsent.whenReady(late.complete);
    await late.future;
  });
}
