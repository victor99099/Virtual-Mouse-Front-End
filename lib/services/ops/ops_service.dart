import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'event_buffer.dart';
import 'file_lock.dart';
import 'json_file_store.dart';
import 'ops_config.dart';
import 'serial_runner.dart';

class DeviceMeta {
  final String osVersion;
  final String deviceModel;
  final String locale;

  const DeviceMeta({
    this.osVersion = '',
    this.deviceModel = '',
    this.locale = '',
  });

  static Future<DeviceMeta> load() async {
    var os = '';
    var model = '';
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      os = info.version.release;
      model = info.model;
    } catch (_) {}
    return DeviceMeta(
      osVersion: os,
      deviceModel: model,
      locale: PlatformDispatcher.instance.locale.toString(),
    );
  }
}

enum FeedbackOutcome { sent, queued, rejected }

enum _BatchOutcome { accepted, invalid, failed }

class OpsService {
  static const String deviceIdKey = 'ops_device_id';
  static const int maxQueuedFeedback = 3;
  static const Duration flushInterval = Duration(seconds: 30);

  static OpsService? instance;

  final SharedPreferences prefs;
  final http.Client _client;
  final String baseUrl;
  final String appVersion;
  final int buildNumber;
  final DeviceMeta meta;
  final DateTime Function() _now;
  final EventBuffer buffer;
  final JsonFileStore _queueStore;
  final FileLock _flushLock;
  final SerialQueue _feedbackSerial = SerialQueue();
  final Backoff _flushBackoff;
  final Backoff _retryBackoff;
  late List<Map<String, dynamic>> _queue;

  Timer? _timer;
  bool _flushing = false;
  bool _flushAgain = false;
  bool _disposed = false;
  late final String deviceId;

  OpsService({
    required this.prefs,
    required Directory dir,
    required this.appVersion,
    required this.buildNumber,
    http.Client? client,
    String? baseUrl,
    this.meta = const DeviceMeta(),
    DateTime Function()? now,
    Backoff? flushBackoff,
    Backoff? retryBackoff,
  })  : _client = client ?? http.Client(),
        baseUrl = baseUrl ?? OpsConfig.baseUrl,
        _now = now ?? DateTime.now,
        _flushBackoff = flushBackoff ?? Backoff(),
        _retryBackoff = retryBackoff ?? Backoff(),
        buffer = EventBuffer(
          JsonFileStore(File('${dir.path}/ops_events.json')),
          JsonFileStore(File('${dir.path}/ops_recent.json')),
          now: now,
          lock: FileLock(File('${dir.path}/ops_events.lock')),
        ),
        _flushLock = FileLock(
          File('${dir.path}/ops_flush.lock'),
          stale: const Duration(minutes: 3),
        ),
        _queueStore = JsonFileStore(File('${dir.path}/ops_feedback.json')) {
    deviceId = _loadOrCreateDeviceId();
    _queue = _loadQueue();
  }

  static Future<OpsService> init() async {
    final service = await create();
    instance = service;
    return service;
  }

  static Future<OpsService> create({bool loadMeta = true}) async {
    final prefs = await SharedPreferences.getInstance();
    String version = '';
    int build = 0;
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.version;
      build = int.tryParse(info.buildNumber) ?? 0;
    } catch (_) {}
    final meta = loadMeta ? await DeviceMeta.load() : const DeviceMeta();
    final dir = await getApplicationSupportDirectory();
    return OpsService(
      prefs: prefs,
      dir: dir,
      appVersion: version,
      buildNumber: build,
      meta: meta,
    );
  }

  String _loadOrCreateDeviceId() {
    final existing = prefs.getString(deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final id = generateUuidV4();
    prefs.setString(deviceIdKey, id);
    return id;
  }

  static String generateUuidV4([Random? random]) {
    final r = random ?? Random.secure();
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int from, int to) => bytes
        .sublist(from, to)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  Future<void> track(String name, [Map<String, dynamic>? props]) async {
    try {
      await buffer.add(name, props);
    } catch (_) {}
  }

  void startForeground() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer.periodic(flushInterval, (_) {
      flush();
      retryQueuedFeedback();
    });
    flush();
    retryQueuedFeedback();
  }

  Future<void> stopForeground() async {
    _timer?.cancel();
    _timer = null;
    await flush(force: true);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _client.close();
  }

  Map<String, dynamic> _envelope() => {
        'app': OpsConfig.appId,
        'deviceId': deviceId,
        'appVersion': appVersion,
      };

  Future<http.Response?> _post(String path, Map<String, dynamic> body) async {
    try {
      return await _client
          .post(
            Uri.parse('$baseUrl$path'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
  }

  Future<bool> postDevice(Map<String, dynamic> body) async {
    final res = await _post('/v1/devices', body);
    return res != null && res.statusCode >= 200 && res.statusCode < 300;
  }

  Future<_BatchOutcome> _sendBatch(List<OpsEvent> batch) async {
    final res = await _post('/v1/events', {
      ..._envelope(),
      'events': batch.map((e) => e.toJson()).toList(),
    });
    if (res == null) return _BatchOutcome.failed;
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return _BatchOutcome.accepted;
    }
    if (res.statusCode == 400 || res.statusCode == 413) {
      return _BatchOutcome.invalid;
    }
    return _BatchOutcome.failed;
  }

  Future<({int sent, bool completed})> _deliver(List<OpsEvent> batch) async {
    final outcome = await _sendBatch(batch);
    if (outcome == _BatchOutcome.accepted) {
      await buffer.removeSent(batch);
      return (sent: batch.length, completed: true);
    }
    if (outcome == _BatchOutcome.invalid) {
      if (batch.length == 1) {
        await buffer.removeSent(batch);
        return (sent: 0, completed: true);
      }
      final mid = batch.length ~/ 2;
      final first = await _deliver(batch.sublist(0, mid));
      if (!first.completed) return first;
      final second = await _deliver(batch.sublist(mid));
      return (sent: first.sent + second.sent, completed: second.completed);
    }
    return (sent: 0, completed: false);
  }

  Future<int> flush({bool force = false}) async {
    if (_flushing) {
      _flushAgain = true;
      return 0;
    }
    if (!force && !_flushBackoff.allowed(_now())) return 0;
    _flushing = true;
    var sent = 0;
    var held = false;
    try {
      held = await _flushLock.acquire();
      if (!held) return 0;
      await buffer.reload();
      do {
        _flushAgain = false;
        while (buffer.length > 0) {
          final result = await _deliver(buffer.peekBatch());
          sent += result.sent;
          if (!result.completed) {
            _flushBackoff.failure(_now());
            break;
          }
          _flushBackoff.success();
        }
      } while (
          _flushAgain && buffer.length > 0 && _flushBackoff.allowed(_now()));
    } finally {
      if (held) _flushLock.release();
      _flushing = false;
    }
    return sent;
  }

  Future<bool> drain() async {
    await flush(force: true);
    await buffer.reload();
    return buffer.length == 0;
  }

  List<Map<String, dynamic>> _loadQueue() {
    final raw = _queueStore.readSync();
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<Map<String, dynamic>> queuedFeedback() => List.unmodifiable(_queue);

  Future<void> _saveQueue() => _queueStore.write(jsonEncode(_queue));

  Map<String, dynamic> buildFeedback({
    required String category,
    required String message,
    required String trigger,
    String? email,
    String? screen,
    String? lastError,
  }) {
    final cleanedEmail = email?.trim();
    return {
      'app': OpsConfig.appId,
      'appVersion': appVersion,
      'buildNumber': buildNumber,
      'platform': 'android',
      'osVersion': meta.osVersion,
      'deviceModel': meta.deviceModel,
      'locale': meta.locale,
      'deviceId': deviceId,
      if (cleanedEmail != null && cleanedEmail.isNotEmpty) 'email': cleanedEmail,
      'category': category,
      'message': message.trim(),
      'trigger': trigger,
      'context': {
        if (screen != null) 'screen': screen,
        if (lastError != null)
          'lastError':
              lastError.length > 500 ? lastError.substring(0, 500) : lastError,
      },
      'recentEvents': buffer.recent.map((e) => e.toJson()).toList(),
    };
  }

  Future<FeedbackOutcome> submitFeedback(Map<String, dynamic> report) =>
      _feedbackSerial.run(() async {
        final res = await _post('/v1/feedback', report);
        if (res != null && res.statusCode >= 200 && res.statusCode < 300) {
          return FeedbackOutcome.sent;
        }
        if (res != null && res.statusCode == 400) {
          return FeedbackOutcome.rejected;
        }
        _queue.add(report);
        while (_queue.length > maxQueuedFeedback) {
          _queue.removeAt(0);
        }
        await _saveQueue();
        return FeedbackOutcome.queued;
      });

  Future<int> retryQueuedFeedback({bool force = false}) =>
      _feedbackSerial.run(() async {
        if (_queue.isEmpty) return 0;
        if (!force && !_retryBackoff.allowed(_now())) return 0;
        var sent = 0;
        var i = 0;
        var failed = false;
        for (; i < _queue.length; i++) {
          final res = await _post('/v1/feedback', _queue[i]);
          if (res != null && res.statusCode >= 200 && res.statusCode < 300) {
            sent++;
          } else if (res == null || res.statusCode != 400) {
            failed = true;
            break;
          }
        }
        if (failed) {
          _retryBackoff.failure(_now());
        } else {
          _retryBackoff.success();
        }
        if (i > 0) {
          _queue = _queue.sublist(i);
          await _saveQueue();
        }
        return sent;
      });
}

class Ops {
  static void Function(String name, Map<String, dynamic>? props)? onTrack;

  static Future<void> track(String name, [Map<String, dynamic>? props]) async {
    onTrack?.call(name, props);
    final s = OpsService.instance;
    if (s == null) return;
    await s.track(name, props);
  }
}
