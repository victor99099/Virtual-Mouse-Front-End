import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import '../services/ops/ops_service.dart';
import 'local_notifier.dart';
import 'push_messaging.dart';
import 'push_service.dart';

PushService? _service;

Future<PushService?> startPush({
  required void Function(String link) onDeeplink,
}) async {
  try {
    if (_service != null) return _service;
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(drawBackgroundPush);
    final service = PushService(
      messaging: FirebasePushMessaging(),
      notifier: FlutterLocalNotifier(),
      postDevice: (body) async {
        final ops = OpsService.instance;
        if (ops == null) return false;
        return ops.postDevice(body);
      },
      deviceId: () => OpsService.instance?.deviceId ?? '',
      appVersion: () => OpsService.instance?.appVersion ?? '',
      track: (name, props) => Ops.track(name, props),
      access: PlatformNotificationAccess(),
      onDeeplink: onDeeplink,
    );
    await service.start();
    _service = service;
    return service;
  } catch (_) {
    return null;
  }
}

Future<bool> requestPermission() async {
  final service = _service;
  if (service == null) return false;
  try {
    return await service.requestPermission();
  } catch (_) {
    return false;
  }
}
