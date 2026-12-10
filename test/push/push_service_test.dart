import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:virtualmousemobile/push/local_notifier.dart';
import 'package:virtualmousemobile/push/push_messaging.dart';
import 'package:virtualmousemobile/push/push_service.dart';

class FakeMessaging implements PushMessaging {
  final foreground = StreamController<PushMessage>.broadcast();
  final opened = StreamController<PushMessage>.broadcast();
  final refresh = StreamController<String>.broadcast();
  PushMessage? initial;

  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<String?> token() async => 'tok';
  @override
  Stream<String> get onTokenRefresh => refresh.stream;
  @override
  Stream<PushMessage> get onForeground => foreground.stream;
  @override
  Stream<PushMessage> get onOpened => opened.stream;
  @override
  Future<PushMessage?> initialMessage() async => initial;
}

class FakeNotifier implements LocalNotifier {
  final tapController = StreamController<Map<String, dynamic>>.broadcast();
  final shown = <PushMessage>[];

  @override
  Future<void> createChannel() async {}
  @override
  Future<void> show(PushMessage message) async => shown.add(message);
  @override
  Stream<Map<String, dynamic>> get taps => tapController.stream;
  @override
  Future<Map<String, dynamic>?> launchTap() async => null;
}

class FakeAccess implements NotificationAccess {
  @override
  Future<bool> enabled() async => true;
}

void main() {
  const details = DeviceDetails(locale: 'en_US', timezone: 'UTC');

  test('device payload carries the mouse app fields', () {
    final body = buildDevicePayload(
      appId: 'mouse',
      deviceId: 'dev-1',
      token: 'tok',
      appVersion: '1.1.4',
      details: details,
      notificationsEnabled: true,
    );
    expect(body, {
      'app': 'mouse',
      'deviceId': 'dev-1',
      'fcmToken': 'tok',
      'appVersion': '1.1.4',
      'locale': 'en_US',
      'timezone': 'UTC',
      'notificationsEnabled': true,
    });
    final noToken = buildDevicePayload(
      appId: 'mouse',
      deviceId: 'dev-1',
      token: null,
      appVersion: '1.1.4',
      details: details,
      notificationsEnabled: false,
    );
    expect(noToken.containsKey('fcmToken'), isFalse);
  });

  group('service', () {
    late FakeMessaging messaging;
    late FakeNotifier notifier;
    late List<String> links;
    late List<List<dynamic>> events;
    late List<Map<String, dynamic>> posts;
    late PushService service;

    PushService build({bool Function()? fail}) => PushService(
      messaging: messaging,
      notifier: notifier,
      postDevice: (body) async {
        if (fail != null && fail()) return false;
        posts.add(body);
        return true;
      },
      deviceId: () => 'dev-1',
      appVersion: () => '1.1.4',
      track: (n, p) => events.add([n, p]),
      access: FakeAccess(),
      details: () async => details,
      onDeeplink: links.add,
      debounce: const Duration(milliseconds: 10),
      baseBackoff: const Duration(milliseconds: 10),
    );

    setUp(() {
      messaging = FakeMessaging();
      notifier = FakeNotifier();
      links = [];
      events = [];
      posts = [];
    });

    tearDown(() async => service.dispose());

    test('start syncs the device once', () async {
      service = build();
      await service.start();
      await service.sync();
      expect(posts, hasLength(1));
      expect(posts.single['deviceId'], 'dev-1');
    });

    test('token refresh syncs again', () async {
      service = build();
      await service.start();
      await service.sync();
      messaging.refresh.add('new');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(posts.length, 2);
    });

    test('failed sync retries with backoff', () async {
      var failures = 2;
      service = build(fail: () => failures-- > 0);
      await service.start();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(posts, hasLength(1));
    });

    test('opens are deduped by id and routed once', () async {
      service = build();
      await service.start();
      final msg = PushMessage(
        messageId: 'm1',
        data: {'id': 'p1', 'type': 'promo', 'deeplink': '/support'},
      );
      messaging.opened.add(msg);
      await Future<void>.delayed(Duration.zero);
      messaging.opened.add(msg);
      notifier.tapController.add(msg.data);
      await Future<void>.delayed(Duration.zero);
      expect(links, ['/support']);
      final opens = events.where((e) => e[0] == 'push_open').toList();
      expect(opens, hasLength(1));
      expect(opens.single[1], {'id': 'p1', 'type': 'promo'});
    });

    test('initial message opens the app link', () async {
      messaging.initial = PushMessage(
        messageId: 'm2',
        data: {'deeplink': '/connect'},
      );
      service = build();
      await service.start();
      expect(links, ['/connect']);
    });

    test('foreground messages are shown locally', () async {
      service = build();
      await service.start();
      messaging.foreground.add(PushMessage(title: 'Hi', body: 'There'));
      await Future<void>.delayed(Duration.zero);
      expect(notifier.shown, hasLength(1));
    });
  });
}
