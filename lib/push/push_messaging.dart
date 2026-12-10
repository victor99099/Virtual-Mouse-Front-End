import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

String? pushImageUrl(String? url) {
  if (url == null || !url.startsWith('https://')) return null;
  return url;
}

class PushMessage {
  const PushMessage({
    this.messageId,
    this.title,
    this.body,
    this.data = const {},
    this.imageUrl,
  });

  final String? messageId;
  final String? imageUrl;
  final String? title;
  final String? body;
  final Map<String, dynamic> data;
}

abstract class PushMessaging {
  Future<bool> requestPermission();
  Future<String?> token();
  Stream<String> get onTokenRefresh;
  Stream<PushMessage> get onForeground;
  Stream<PushMessage> get onOpened;
  Future<PushMessage?> initialMessage();
}

class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging([FirebaseMessaging? messaging]) : _override = messaging;

  final FirebaseMessaging? _override;

  FirebaseMessaging get _messaging => _override ?? FirebaseMessaging.instance;

  static PushMessage map(RemoteMessage m) => PushMessage(
    messageId: m.messageId,
    title: m.notification?.title ?? _text(m.data['title']),
    body: m.notification?.body ?? _text(m.data['body']),
    data: Map<String, dynamic>.from(m.data),
    imageUrl: pushImageUrl(
      m.notification?.android?.imageUrl ??
          m.notification?.apple?.imageUrl ??
          _text(m.data['image']),
    ),
  );

  static String? _text(Object? v) {
    final s = v?.toString();
    return s == null || s.isEmpty ? null : s;
  }

  static Future<bool> ensureFirebase(FirebaseOptions options) async {
    if (Firebase.apps.isNotEmpty) return true;
    try {
      await Firebase.initializeApp(options: options);
      return true;
    } on FirebaseException catch (e) {
      return e.code == 'duplicate-app';
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> token() => _messaging.getToken();

  @override
  Stream<String> get onTokenRefresh => _messaging.onTokenRefresh;

  @override
  Stream<PushMessage> get onForeground => FirebaseMessaging.onMessage.map(map);

  @override
  Stream<PushMessage> get onOpened =>
      FirebaseMessaging.onMessageOpenedApp.map(map);

  @override
  Future<PushMessage?> initialMessage() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : map(message);
  }
}
