import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:permission_handler/permission_handler.dart';

import '../services/ops/ops_config.dart';
import 'local_notifier.dart';
import 'push_messaging.dart';

typedef DeviceSink = Future<bool> Function(Map<String, dynamic> body);
typedef EventTracker = void Function(String name, Map<String, dynamic> props);

class DeviceDetails {
  const DeviceDetails({required this.locale, required this.timezone});

  final String locale;
  final String timezone;
}

typedef DeviceDetailsReader = Future<DeviceDetails> Function();

abstract class NotificationAccess {
  Future<bool> enabled();
}

class PlatformNotificationAccess implements NotificationAccess {
  @override
  Future<bool> enabled() => Permission.notification.isGranted;
}

Future<DeviceDetails> platformDeviceDetails() async {
  final locale = PlatformDispatcher.instance.locale;
  final tag = locale.countryCode == null || locale.countryCode!.isEmpty
      ? locale.languageCode
      : '${locale.languageCode}_${locale.countryCode}';
  return DeviceDetails(locale: tag, timezone: DateTime.now().timeZoneName);
}

Map<String, dynamic> buildDevicePayload({
  required String appId,
  required String deviceId,
  required String? token,
  required String appVersion,
  required DeviceDetails details,
  required bool notificationsEnabled,
}) {
  return {
    'app': appId,
    'deviceId': deviceId,
    if (token != null && token.isNotEmpty) 'fcmToken': token,
    'appVersion': appVersion,
    'locale': details.locale,
    'timezone': details.timezone,
    'notificationsEnabled': notificationsEnabled,
  };
}

class PushService {
  PushService({
    required PushMessaging messaging,
    required LocalNotifier notifier,
    required DeviceSink postDevice,
    required String Function() deviceId,
    required String Function() appVersion,
    required EventTracker track,
    required NotificationAccess access,
    DeviceDetailsReader? details,
    DateTime Function()? now,
    Random? random,
    this.onDeeplink,
    this.debounce = const Duration(milliseconds: 1500),
    this.resumeAfter = const Duration(minutes: 30),
    this.baseBackoff = const Duration(seconds: 2),
    this.maxBackoff = const Duration(minutes: 5),
    this.maxFailures = 6,
    this.tokenTimeout = const Duration(seconds: 15),
  }) : _messaging = messaging,
       _notifier = notifier,
       _postDevice = postDevice,
       _deviceId = deviceId,
       _appVersion = appVersion,
       _track = track,
       _access = access,
       _details = details ?? platformDeviceDetails,
       _now = now ?? DateTime.now,
       _random = random ?? Random();

  final PushMessaging _messaging;
  final LocalNotifier _notifier;
  final DeviceSink _postDevice;
  final String Function() _deviceId;
  final String Function() _appVersion;
  final EventTracker _track;
  final NotificationAccess _access;
  final DeviceDetailsReader _details;
  final DateTime Function() _now;
  final Random _random;
  final void Function(String deeplink)? onDeeplink;
  final Duration debounce;
  final Duration resumeAfter;
  final Duration baseBackoff;
  final Duration maxBackoff;
  final int maxFailures;
  final Duration tokenTimeout;

  final List<StreamSubscription<dynamic>> _subs = [];
  final Set<String> _handled = {};
  Timer? _timer;
  bool _running = false;
  bool _dirty = false;
  bool _started = false;
  bool _disposed = false;
  int _failures = 0;
  bool? _lastEnabled;
  DateTime? _backgroundAt;
  Completer<void> _round = Completer<void>();

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    try {
      await _notifier.createChannel();
    } catch (_) {}
    _subs.add(_messaging.onForeground.listen(_onForeground, onError: (_) {}));
    _subs.add(_messaging.onOpened.listen(_open, onError: (_) {}));
    _subs.add(_notifier.taps.listen(_openData, onError: (_) {}));
    _subs.add(_messaging.onTokenRefresh.listen((_) => sync(), onError: (_) {}));
    try {
      final initial = await _messaging.initialMessage();
      if (initial != null) _open(initial);
    } catch (_) {}
    try {
      final launch = await _notifier.launchTap();
      if (launch != null) _openData(launch);
    } catch (_) {}
    unawaited(sync());
  }

  Future<bool> requestPermission() async {
    var granted = false;
    try {
      granted = await _messaging.requestPermission();
    } catch (_) {}
    _track('notification_permission', {'granted': granted});
    unawaited(sync());
    return granted;
  }

  void noteBackground() {
    _backgroundAt ??= _now();
  }

  Future<void> noteResumed() async {
    final since = _backgroundAt;
    _backgroundAt = null;
    if (_disposed || !_started) return;
    final away = since == null ? Duration.zero : _now().difference(since);
    if (away > resumeAfter) {
      unawaited(sync());
      return;
    }
    bool enabled;
    try {
      enabled = await _access.enabled();
    } catch (_) {
      return;
    }
    if (_lastEnabled != null && _lastEnabled != enabled) unawaited(sync());
  }

  Future<void> sync() {
    if (_disposed) return Future<void>.value();
    _dirty = true;
    final round = _round;
    if (!_running && _timer == null) {
      _failures = 0;
      _timer = Timer(debounce, _fire);
    }
    return round.future;
  }

  void _fire() {
    _timer = null;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running || _disposed) return;
    _running = true;
    final round = _round;
    var failed = false;
    try {
      while (_dirty && !_disposed) {
        _dirty = false;
        final ok = await _send();
        if (ok) {
          _failures = 0;
        } else {
          failed = true;
          _dirty = true;
          break;
        }
      }
    } finally {
      _running = false;
    }
    if (_disposed) return;
    if (failed) {
      _failures++;
      if (_failures >= maxFailures) {
        _dirty = false;
      } else {
        _timer = Timer(_backoff(), _fire);
        _complete(round);
        return;
      }
    }
    if (_dirty) {
      _timer = Timer(debounce, _fire);
    }
    _complete(round);
  }

  void _complete(Completer<void> round) {
    if (_round == round) _round = Completer<void>();
    if (!round.isCompleted) round.complete();
  }

  Duration _backoff() {
    final exp = baseBackoff * (1 << min(_failures - 1, 16));
    final capped = exp > maxBackoff ? maxBackoff : exp;
    final jitter = 0.5 + _random.nextDouble() * 0.5;
    return Duration(milliseconds: (capped.inMilliseconds * jitter).round());
  }

  Future<bool> _send() async {
    String? token;
    try {
      token = await _messaging.token().timeout(tokenTimeout);
    } catch (_) {
      token = null;
    }
    bool enabled;
    try {
      enabled = await _access.enabled();
    } catch (_) {
      enabled = false;
    }
    try {
      final info = await _details();
      final body = buildDevicePayload(
        appId: OpsConfig.appId,
        deviceId: _deviceId(),
        token: token,
        appVersion: _appVersion(),
        details: info,
        notificationsEnabled: enabled,
      );
      if (!await _postDevice(body)) return false;
    } catch (_) {
      return false;
    }
    _lastEnabled = enabled;
    return true;
  }

  void _onForeground(PushMessage message) {
    if (message.title == null && message.body == null) return;
    unawaited(_notifier.show(message).catchError((_) {}));
  }

  void _open(PushMessage message) {
    final data = {...message.data};
    final id = message.messageId;
    if (id != null) data.putIfAbsent('_mid', () => id);
    _openData(data);
  }

  void _openData(Map<String, dynamic> data) {
    final key = (data['id'] ?? data['_mid'] ?? '').toString();
    if (key.isNotEmpty && !_handled.add(key)) return;
    _track('push_open', {
      'id': (data['id'] ?? '').toString(),
      'type': (data['type'] ?? '').toString(),
    });
    final link = (data['deeplink'] ?? '').toString().trim();
    if (link.isNotEmpty) onDeeplink?.call(link);
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    if (!_round.isCompleted) _round.complete();
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
  }
}
