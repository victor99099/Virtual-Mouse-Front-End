import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtualmousemobile/services/ops/ops_background.dart';
import 'package:virtualmousemobile/services/ops/ops_service.dart';

class FakeScheduler implements OpsFlushScheduler {
  final calls = <String>[];

  @override
  Future<void> schedule() async => calls.add('schedule');

  @override
  Future<void> cancel() async => calls.add('cancel');
}

void main() {
  late SharedPreferences prefs;
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    dir = Directory.systemTemp.createTempSync('mouse_ops_bg');
  });

  OpsService make(http.Client client) => OpsService(
        prefs: prefs,
        dir: dir,
        appVersion: '1.1.4',
        buildNumber: 12,
        client: client,
        baseUrl: 'https://ops.test',
      );

  group('task result', () {
    test('true when the buffer is empty', () async {
      final s = make(MockClient((r) async => http.Response('', 202)));
      expect(await runOpsFlushTask(opsFlushTaskName, () async => s), isTrue);
    });

    test('true when everything was sent', () async {
      final s = make(MockClient((r) async => http.Response('', 202)));
      for (var i = 0; i < 120; i++) {
        await s.track('e$i');
      }
      expect(await runOpsFlushTask(opsFlushTaskName, () async => s), isTrue);
      expect(s.buffer.length, 0);
    });

    test('false on a server error so WorkManager retries', () async {
      final s = make(MockClient((r) async => http.Response('', 503)));
      await s.track('e');
      expect(await runOpsFlushTask(opsFlushTaskName, () async => s), isFalse);
      expect(s.buffer.length, 1);
    });

    test('false when there is no network', () async {
      final s = make(MockClient((r) async => throw const SocketException('x')));
      await s.track('e');
      expect(await runOpsFlushTask(opsFlushTaskName, () async => s), isFalse);
    });

    test('false when the service cannot be built', () async {
      expect(
        await runOpsFlushTask(
            opsFlushTaskName, () async => throw StateError('no prefs')),
        isFalse,
      );
    });

    test('unknown tasks succeed without touching the service', () async {
      var built = false;
      final ok = await runOpsFlushTask('other', () async {
        built = true;
        throw StateError('x');
      });
      expect(ok, isTrue);
      expect(built, isFalse);
    });

    test('the background copy reads the foreground buffer and device id',
        () async {
      final fg = make(MockClient((r) async => http.Response('', 503)));
      await fg.track('queued');
      final ids = <String>[];
      final bg = make(MockClient((r) async {
        ids.add(r.body);
        return http.Response('', 202);
      }));
      expect(await runOpsFlushTask(opsFlushTaskName, () async => bg), isTrue);
      expect(ids.single.contains(fg.deviceId), isTrue);
      expect(ids.single.contains('queued'), isTrue);
      await fg.buffer.reload();
      expect(fg.buffer.length, 0);
    });
  });

  group('lifecycle scheduling', () {
    test('paused and detached schedule, resumed cancels', () async {
      final fake = FakeScheduler();
      final bg = OpsBackground(scheduler: fake, enabled: true);
      await bg.onLifecycle(AppLifecycleState.paused);
      await bg.onLifecycle(AppLifecycleState.detached);
      await bg.onLifecycle(AppLifecycleState.resumed);
      await bg.onLifecycle(AppLifecycleState.inactive);
      expect(fake.calls, ['schedule', 'schedule', 'cancel']);
    });

    test('disabled off Android does nothing', () async {
      final fake = FakeScheduler();
      final bg = OpsBackground(scheduler: fake, enabled: false);
      await bg.onLifecycle(AppLifecycleState.paused);
      await bg.onLifecycle(AppLifecycleState.resumed);
      expect(fake.calls, isEmpty);
    });

    test('a failing scheduler never throws', () async {
      final bg = OpsBackground(scheduler: _Throwing(), enabled: true);
      await bg.onLifecycle(AppLifecycleState.paused);
    });
  });
}

class _Throwing implements OpsFlushScheduler {
  @override
  Future<void> schedule() async => throw StateError('x');

  @override
  Future<void> cancel() async => throw StateError('x');
}
