import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../services/Review.dart';
import '../services/ops/ops_service.dart';
import '../services/ops/serial_runner.dart';

typedef ConsentUpdate = void Function(
    void Function() onSuccess, void Function() onError);

class AdsConsent {
  static bool adsReady = false;
  static bool _requesting = false;
  static Future<void>? _initializing;
  static final List<VoidCallback> _readyListeners = [];

  static ConsentUpdate requestUpdate = _platformRequestUpdate;
  static Future<void> Function() showFormIfRequired = _platformShowForm;
  static Future<bool> Function() canRequestAds =
      () => ConsentInformation.instance.canRequestAds();
  static Future<void> Function() initializeSdk =
      () => MobileAds.instance.initialize().then((_) {});

  static void _platformRequestUpdate(
      void Function() onSuccess, void Function() onError) {
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      onSuccess,
      (error) => onError(),
    );
  }

  static Future<void> _platformShowForm() {
    final done = Completer<void>();
    ConsentForm.loadAndShowConsentFormIfRequired((error) {
      if (!done.isCompleted) done.complete();
    });
    return done.future;
  }

  static VoidCallback whenReady(VoidCallback callback) {
    if (adsReady) {
      scheduleMicrotask(callback);
      return () {};
    }
    _readyListeners.add(callback);
    return () => _readyListeners.remove(callback);
  }

  static Future<void> gatherAndInit({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (adsReady) return;
    await _tryInit();
    if (adsReady || _requesting) return;
    _requesting = true;
    final answered = Completer<void>();
    void finish() {
      _requesting = false;
      if (!answered.isCompleted) answered.complete();
      _tryInit();
    }

    try {
      requestUpdate(() async {
        try {
          await showFormIfRequired();
        } catch (_) {}
        finish();
      }, finish);
    } catch (_) {
      finish();
    }
    await answered.future.timeout(timeout, onTimeout: () {});
    await _tryInit();
  }

  static Future<void> onResume() async {
    if (adsReady) return;
    await _tryInit();
    if (!adsReady) await gatherAndInit();
  }

  static Future<void> _tryInit() {
    if (adsReady) return Future.value();
    return _initializing ??= _init().whenComplete(() => _initializing = null);
  }

  static Future<void> _init() async {
    try {
      if (!await canRequestAds()) return;
      await initializeSdk();
      if (adsReady) return;
      adsReady = true;
      final listeners = List<VoidCallback>.of(_readyListeners);
      _readyListeners.clear();
      for (final l in listeners) {
        try {
          l();
        } catch (_) {}
      }
    } catch (_) {}
  }

  static void resetForTest() {
    adsReady = false;
    _requesting = false;
    _initializing = null;
    _readyListeners.clear();
    requestUpdate = _platformRequestUpdate;
    showFormIfRequired = _platformShowForm;
    canRequestAds = () => ConsentInformation.instance.canRequestAds();
    initializeSdk = () => MobileAds.instance.initialize().then((_) {});
  }
}

class InterstitialAdManager {
  static final InterstitialAdManager instance = InterstitialAdManager();

  InterstitialAd? _interstitialAd;
  bool _loading = false;
  VoidCallback? _cancelReadyWait;
  final List<VoidCallback> _readyWaiters = [];

  static const String _liveUnit = 'ca-app-pub-9161012727067749/1765867914';
  static const String _testUnit = 'ca-app-pub-3940256099942544/1033173712';

  bool get isReady => _interstitialAd != null;

  void preload() {
    if (isReady || _loading || _cancelReadyWait != null) return;
    if (!AdsConsent.adsReady) {
      _cancelReadyWait = AdsConsent.whenReady(() {
        _cancelReadyWait = null;
        preload();
      });
      return;
    }
    loadAd();
  }

  void loadAd() {
    if (!AdsConsent.adsReady) {
      Ops.track('ad_load_failed', {'format': 'interstitial', 'code': -2});
      return;
    }
    _loading = true;
    Ops.track('ad_load', {'format': 'interstitial'});
    InterstitialAd.load(
      adUnitId: kDebugMode ? _testUnit : _liveUnit,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (InterstitialAd ad) {
          _loading = false;
          _interstitialAd = ad;
          print("Interstitial Ad Loaded!");
          notifyReady();
        },
        onAdFailedToLoad: (LoadAdError error) {
          _loading = false;
          Ops.track('ad_load_failed',
              {'format': 'interstitial', 'code': error.code});
          print("Failed to load interstitial ad: $error");
        },
      ),
    );
  }

  void notifyReady() {
    final waiters = List<VoidCallback>.of(_readyWaiters);
    _readyWaiters.clear();
    for (final w in waiters) {
      w();
    }
  }

  void showWhenReady({
    required VoidCallback onDone,
    bool Function()? canShow,
    Duration wait = const Duration(seconds: 5),
  }) {
    var finished = false;
    Timer? timer;
    late VoidCallback waiter;

    void finish() {
      if (finished) return;
      finished = true;
      timer?.cancel();
      _readyWaiters.remove(waiter);
      onDone();
    }

    void present() {
      if (finished) return;
      finished = true;
      timer?.cancel();
      _readyWaiters.remove(waiter);
      if (canShow != null && !canShow()) {
        Ops.track('ad_skipped',
            {'format': 'interstitial', 'reason': 'left_screen'});
        onDone();
        return;
      }
      showAd(() {
        onDone();
        preload();
      });
    }

    waiter = present;

    if (isReady) {
      present();
      return;
    }
    _readyWaiters.add(waiter);
    preload();
    timer = Timer(wait, () {
      if (finished) return;
      Ops.track('ad_skipped', {
        'format': 'interstitial',
        'reason': AdsConsent.adsReady ? 'not_ready' : 'ads_not_initialized',
      });
      finish();
    });
  }

  void showAd(Function onAdClosed) {
    final ad = _interstitialAd;
    if (ad != null) {
      ad.onPaidEvent = (ad, valueMicros, precision, currency) {
        Ops.track('ad_paid', {
          'format': 'interstitial',
          'valueMicros': valueMicros,
          'currency': currency,
          'precision': precision.name,
        });
      };
      ad.fullScreenContentCallback = FullScreenContentCallback(
        onAdShowedFullScreenContent: (ad) {
          AdActivity.shown();
          Ops.track('ad_shown', {'format': 'interstitial'});
        },
        onAdDismissedFullScreenContent: (ad) {
          print("Interstitial Ad Closed");
          AdActivity.closed();
          ad.dispose();
          onAdClosed();
        },
        onAdFailedToShowFullScreenContent: (ad, error) {
          print("Failed to show ad: $error");
          AdActivity.onScreen = false;
          Ops.track('ad_show_failed',
              {'format': 'interstitial', 'code': error.code});
          ad.dispose();
          onAdClosed();
        },
      );
      _interstitialAd = null;
      try {
        ad.show();
      } catch (_) {
        AdActivity.onScreen = false;
        Ops.track('ad_show_failed', {'format': 'interstitial', 'code': -1});
        ad.dispose();
        onAdClosed();
      }
    } else {
      print("No ad available.");
      onAdClosed();
    }
  }
}

class NativeAdManager {
  static const String _liveUnit = 'ca-app-pub-9161012727067749/4419951417';
  static const String _testUnit = 'ca-app-pub-3940256099942544/2247696110';
  static const int _maxRetries = 5;

  NativeAd? _nativeAd;
  bool _isAdLoaded = false;
  bool _closed = false;
  int _retries = 0;
  Timer? _retryTimer;
  VoidCallback? _cancelReadyWait;
  VoidCallback? _onAdLoaded;
  final Backoff _backoff = Backoff(
      base: const Duration(seconds: 15), max: const Duration(minutes: 5));

  bool get isAdLoaded => _isAdLoaded;
  NativeAd? get nativeAd => _nativeAd;

  static const int _debugDelayMs = int.fromEnvironment('NATIVE1_DELAY_MS');

  Duration get _debugDelay => kDebugMode
      ? const Duration(milliseconds: _debugDelayMs)
      : Duration.zero;

  void loadNativeAd(VoidCallback onAdLoaded) {
    _closed = false;
    _onAdLoaded = onAdLoaded;
    if (_debugDelay > Duration.zero) {
      _retryTimer = Timer(_debugDelay, () {
        _retryTimer = null;
        _start();
      });
      return;
    }
    _start();
  }

  void _start() {
    if (_closed || _isAdLoaded) return;
    if (!AdsConsent.adsReady) {
      _cancelReadyWait ??= AdsConsent.whenReady(() {
        _cancelReadyWait = null;
        _start();
      });
      return;
    }
    Ops.track('ad_load', {'format': 'native'});
    final ad = NativeAd(
      adUnitId: kDebugMode ? _testUnit : _liveUnit,
      listener: NativeAdListener(
        onAdLoaded: (ad) {
          if (_closed || _isAdLoaded || !identical(_nativeAd, ad)) {
            ad.dispose();
            return;
          }
          _isAdLoaded = true;
          _retries = 0;
          _backoff.success();
          _onAdLoaded?.call();
        },
        onAdFailedToLoad: (ad, error) {
          print('Native Ad failed to load: $error');
          Ops.track(
              'ad_load_failed', {'format': 'native', 'code': error.code});
          _isAdLoaded = false;
          ad.dispose();
          if (identical(_nativeAd, ad)) _nativeAd = null;
          _scheduleRetry();
        },
        onAdImpression: (_) => Ops.track('ad_shown', {'format': 'native'}),
        onPaidEvent: (ad, valueMicros, precision, currency) =>
            Ops.track('ad_paid', {
          'format': 'native',
          'valueMicros': valueMicros,
          'currency': currency,
          'precision': precision.name,
        }),
      ),
      factoryId: 'nativeAdFactory',
      request: AdRequest(),
    );
    _nativeAd = ad;
    ad.load();
  }

  void _scheduleRetry() {
    if (_closed || _retries >= _maxRetries) return;
    _retries++;
    _retryTimer?.cancel();
    _retryTimer = Timer(_backoff.failure(DateTime.now()), () {
      _retryTimer = null;
      _start();
    });
  }

  void disposeAd() {
    _closed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _cancelReadyWait?.call();
    _cancelReadyWait = null;
    _nativeAd?.dispose();
    _nativeAd = null;
    _isAdLoaded = false;
  }
}

class NativeAdManager2 extends NativeAdManager {
  @override
  Duration get _debugDelay => Duration.zero;
}
