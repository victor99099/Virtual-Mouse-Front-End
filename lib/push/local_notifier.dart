import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import 'push_messaging.dart';

const pushChannelId = 'deebugs_general';
const pushChannelName = 'General';
const pushSmallIcon = 'ic_stat_mouse';
const pushAccentColor = Color(0xFF38B13E);
const pushLargeIcon = 'ic_push_large';

@pragma('vm:entry-point')
Future<void> drawBackgroundPush(RemoteMessage remote) async {
  if (remote.notification != null) return;
  final message = FirebasePushMessaging.map(remote);
  if (message.title == null && message.body == null) return;
  await FlutterLocalNotifier().show(message);
}

Future<Uint8List?> loadPushPicture(String? url, {http.Client? client}) async {
  if (url == null) return null;
  final c = client ?? http.Client();
  try {
    final res = await c.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
    final type = res.headers['content-type'] ?? '';
    if (res.statusCode != 200 ||
        !type.startsWith('image/') ||
        res.bodyBytes.isEmpty) {
      return null;
    }
    return res.bodyBytes;
  } catch (_) {
    return null;
  } finally {
    if (client == null) c.close();
  }
}

NotificationDetails pushDetails(Uint8List? picture) {
  const appIcon = DrawableResourceAndroidBitmap(pushLargeIcon);
  return NotificationDetails(
    android: AndroidNotificationDetails(
      pushChannelId,
      pushChannelName,
      importance: Importance.high,
      priority: Priority.high,
      icon: pushSmallIcon,
      color: pushAccentColor,
      largeIcon: appIcon,
      styleInformation: picture == null
          ? null
          : BigPictureStyleInformation(
              ByteArrayAndroidBitmap(picture),
              largeIcon: appIcon,
              hideExpandedLargeIcon: true,
            ),
    ),
  );
}

abstract class LocalNotifier {
  Future<void> createChannel();
  Future<void> show(PushMessage message);
  Stream<Map<String, dynamic>> get taps;
  Future<Map<String, dynamic>?> launchTap();
}

class FlutterLocalNotifier implements LocalNotifier {
  FlutterLocalNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _taps = StreamController<Map<String, dynamic>>.broadcast();
  Future<void>? _ready;

  Future<void> _init() => _ready ??= _plugin
      .initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings(pushSmallIcon),
        ),
        onDidReceiveNotificationResponse: (response) {
          final data = _decode(response.payload);
          if (data != null) _taps.add(data);
        },
      )
      .then((_) {});

  static Map<String, dynamic>? _decode(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final decoded = jsonDecode(payload);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> createChannel() async {
    await _init();
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            pushChannelId,
            pushChannelName,
            importance: Importance.high,
          ),
        );
  }

  @override
  Future<void> show(PushMessage message) async {
    await _init();
    final id =
        (message.messageId ?? '${DateTime.now().microsecondsSinceEpoch}')
            .hashCode &
        0x7fffffff;
    final picture = await loadPushPicture(message.imageUrl);
    await _plugin.show(
      id: id,
      title: message.title,
      body: message.body,
      notificationDetails: pushDetails(picture),
      payload: jsonEncode(message.data),
    );
  }

  @override
  Stream<Map<String, dynamic>> get taps => _taps.stream;

  @override
  Future<Map<String, dynamic>?> launchTap() async {
    await _init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return _decode(details.notificationResponse?.payload);
  }
}
