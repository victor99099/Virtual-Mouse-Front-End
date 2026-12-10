import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtualmousemobile/Views/Support/SupportScreen.dart';
import 'package:virtualmousemobile/services/ops/ops_service.dart';
import 'package:virtualmousemobile/services/ops/serial_runner.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 8, 10);
    dir = Directory.systemTemp.createTempSync('mouse_ops');
  });

  OpsService make(http.Client client) => OpsService(
        prefs: prefs,
        dir: dir,
        appVersion: '1.1.4',
        buildNumber: 12,
        client: client,
        baseUrl: 'https://ops.test',
        now: () => now,
      );

  Map<String, dynamic> report(OpsService s, String text) => s.buildFeedback(
      category: 'bug', message: text, trigger: 'support_screen');

  test('report follows the contract', () async {
    final s = make(MockClient((r) async => http.Response('{}', 201)));
    final r = s.buildFeedback(
        category: 'idea',
        message: '  hi  ',
        trigger: 'support_screen',
        email: ' a@b.c ');
    expect(r['app'], 'mouse');
    expect(r['appVersion'], '1.1.4');
    expect(r['buildNumber'], 12);
    expect(r['message'], 'hi');
    expect(r['email'], 'a@b.c');
    expect(r['deviceId'], isNotEmpty);
  });

  test('online send posts once to /v1/feedback', () async {
    final urls = <String>[];
    final s = make(MockClient((r) async {
      urls.add(r.url.path);
      return http.Response('{"id":"1"}', 201);
    }));
    expect(await s.submitFeedback(report(s, 'x')), FeedbackOutcome.sent);
    expect(urls, ['/v1/feedback']);
    expect(s.queuedFeedback(), isEmpty);
  });

  test('offline queues on disk, online later sends and empties the queue',
      () async {
    var online = false;
    final posts = <String>[];
    final client = MockClient((r) async {
      if (!online) throw const SocketException('down');
      posts.add(jsonDecode(r.body)['message'] as String);
      return http.Response('{}', 201);
    });
    final s = make(client);
    expect(await s.submitFeedback(report(s, 'one')), FeedbackOutcome.queued);
    expect(await s.submitFeedback(report(s, 'two')), FeedbackOutcome.queued);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(File('${dir.path}/ops_feedback.json').existsSync(), isTrue);
    expect(File('${dir.path}/ops_feedback.json.tmp').existsSync(), isFalse);

    final restarted = make(client);
    expect(restarted.queuedFeedback().length, 2);
    expect(await restarted.retryQueuedFeedback(force: true), 0);
    expect(restarted.queuedFeedback().length, 2);
    online = true;
    expect(await restarted.retryQueuedFeedback(force: true), 2);
    expect(posts, ['one', 'two']);
    expect(restarted.queuedFeedback(), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(make(client).queuedFeedback(), isEmpty);
  });

  test('concurrent flushes send each queued report exactly once', () async {
    var online = false;
    var posts = 0;
    final gate = Completer<void>();
    final client = MockClient((r) async {
      if (!online) throw const SocketException('down');
      posts++;
      await gate.future;
      return http.Response('{}', 201);
    });
    final s = make(client);
    await s.submitFeedback(report(s, 'a'));
    await s.submitFeedback(report(s, 'b'));
    online = true;
    final flushes = [
      s.retryQueuedFeedback(force: true),
      s.retryQueuedFeedback(force: true),
      s.retryQueuedFeedback(force: true),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gate.complete();
    final sent = await Future.wait(flushes);
    expect(posts, 2);
    expect(sent.reduce((a, b) => a + b), 2);
    expect(s.queuedFeedback(), isEmpty);
  });

  test('a send racing a flush keeps order and loses nothing', () async {
    var online = false;
    final posts = <String>[];
    final client = MockClient((r) async {
      if (!online) throw const SocketException('down');
      posts.add(jsonDecode(r.body)['message'] as String);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return http.Response('{}', 201);
    });
    final s = make(client);
    await s.submitFeedback(report(s, 'old'));
    online = true;
    final flush = s.retryQueuedFeedback(force: true);
    final send = s.submitFeedback(report(s, 'new'));
    await Future.wait([flush, send]);
    expect(posts, ['old', 'new']);
    expect(s.queuedFeedback(), isEmpty);
  });

  test('queue keeps at most 3, dropping the oldest', () async {
    final s = make(MockClient((r) async => http.Response('', 500)));
    for (var i = 0; i < 5; i++) {
      await s.submitFeedback(report(s, 'm$i'));
    }
    expect(s.queuedFeedback().map((e) => e['message']), ['m2', 'm3', 'm4']);
  });

  test('a 400 is rejected and not queued; a 400 in the queue is dropped',
      () async {
    final s = make(MockClient((r) async => http.Response('bad', 400)));
    expect(await s.submitFeedback(report(s, 'x')), FeedbackOutcome.rejected);
    expect(s.queuedFeedback(), isEmpty);

    var mode = 500;
    final t = make(MockClient((r) async => http.Response('', mode)));
    await t.submitFeedback(report(t, 'y'));
    mode = 400;
    expect(await t.retryQueuedFeedback(force: true), 0);
    expect(t.queuedFeedback(), isEmpty);
  });

  test('a 429 keeps the report queued for later', () async {
    var mode = 429;
    final s = make(MockClient((r) async => http.Response('', mode)));
    expect(await s.submitFeedback(report(s, 'x')), FeedbackOutcome.queued);
    expect(await s.retryQueuedFeedback(force: true), 0);
    expect(s.queuedFeedback().length, 1);
    mode = 201;
    expect(await s.retryQueuedFeedback(force: true), 1);
  });

  test('retry honours the capped backoff unless forced', () async {
    var calls = 0;
    final s = make(MockClient((r) async {
      calls++;
      throw const SocketException('down');
    }));
    await s.submitFeedback(report(s, 'x'));
    calls = 0;
    await s.retryQueuedFeedback();
    expect(calls, 1);
    await s.retryQueuedFeedback();
    expect(calls, 1);
    now = now.add(const Duration(minutes: 11));
    await s.retryQueuedFeedback();
    expect(calls, 2);
    await s.retryQueuedFeedback(force: true);
    expect(calls, 3);
  });

  test('backoff is capped and jittered', () {
    final b = Backoff(
        base: const Duration(seconds: 30), max: const Duration(minutes: 10));
    var last = Duration.zero;
    for (var i = 0; i < 30; i++) {
      last = b.failure(DateTime.utc(2026));
      expect(last <= const Duration(minutes: 10), isTrue);
    }
    expect(last >= const Duration(minutes: 5), isTrue);
  });

  test('events flush in batches of 50 and stay on a failed send', () async {
    var up = false;
    final sizes = <int>[];
    final s = make(MockClient((r) async {
      if (!up) return http.Response('', 503);
      sizes.add((jsonDecode(r.body)['events'] as List).length);
      return http.Response('', 202);
    }));
    for (var i = 0; i < 120; i++) {
      await s.track('e$i');
    }
    expect(await s.flush(force: true), 0);
    expect(s.buffer.length, 120);
    up = true;
    expect(await s.flush(force: true), 120);
    expect(sizes, [50, 50, 20]);
  });

  test('a 400 on a batch isolates the bad event and keeps the rest', () async {
    final seen = <List<String>>[];
    final s = make(MockClient((r) async {
      final names = (jsonDecode(r.body)['events'] as List)
          .map((e) => e['name'] as String)
          .toList();
      seen.add(names);
      return names.contains('bad')
          ? http.Response('bad', 400)
          : http.Response('', 202);
    }));
    for (var i = 0; i < 10; i++) {
      await s.track(i == 6 ? 'bad' : 'e$i');
    }
    expect(await s.flush(force: true), 9);
    expect(s.buffer.length, 0);
    final delivered = seen.where((n) => !n.contains('bad')).expand((n) => n);
    expect(delivered.toSet(), {for (var i = 0; i < 10; i++) if (i != 6) 'e$i'});
    expect(delivered.length, 9);
  });

  test('a lone event rejected with 413 is dropped', () async {
    final s = make(MockClient((r) async => http.Response('big', 413)));
    await s.track('only');
    expect(await s.flush(force: true), 0);
    expect(s.buffer.length, 0);
  });

  test('two services on one folder lose nothing and send nothing twice',
      () async {
    final sentNames = <String>[];
    final client = MockClient((r) async {
      for (final e in jsonDecode(r.body)['events'] as List) {
        sentNames.add(e['name'] as String);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return http.Response('', 202);
    });
    final a = make(client);
    final b = make(client);
    for (var i = 0; i < 20; i++) {
      await a.track('a$i');
    }
    final flushes = Future.wait([a.drain(), b.drain()]);
    for (var i = 0; i < 20; i++) {
      await a.track('late$i');
    }
    await flushes;
    await a.drain();
    await b.drain();
    expect(sentNames.toSet().length, sentNames.length);
    expect(sentNames.length, 40);
    expect(a.buffer.length, 0);
    expect(b.buffer.length, 0);
  });

  group('SupportScreen', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    Future<void> tall(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> pumpScreen(WidgetTester tester) async {
      await tall(tester);
      await tester.pumpWidget(GetMaterialApp(
        theme: ThemeData.dark(),
        home: const SupportScreen(),
      ));
    }

    testWidgets('double tap sends one report', (tester) async {
      final completer = Completer<http.Response>();
      var posts = 0;
      OpsService.instance = make(MockClient((r) {
        if (r.url.path == '/v1/feedback') posts++;
        return completer.future;
      }));
      await pumpScreen(tester);
      await tester.enterText(
          find.byKey(const Key('feedback_message')), 'it broke');
      final send = find.byKey(const Key('feedback_send'));
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pump();
      await tester.tap(send, warnIfMissed: false);
      await tester.pump();
      expect(posts, 1);
      completer.complete(http.Response('{}', 201));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 5));
      expect(posts, 1);
    });

    testWidgets('empty message is not sent', (tester) async {
      var posts = 0;
      OpsService.instance = make(MockClient((r) async {
        posts++;
        return http.Response('{}', 201);
      }));
      await pumpScreen(tester);
      final send = find.byKey(const Key('feedback_send'));
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pump(const Duration(seconds: 5));
      expect(posts, 0);
    });

    testWidgets('offline shows the saved message and queues', (tester) async {
      await tall(tester);
      final service = make(MockClient((r) async => throw const SocketException('x')));
      OpsService.instance = service;
      await tester.pumpWidget(GetMaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => Get.to(() => const SupportScreen()),
                child: const Text('open'))),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('feedback_message')), 'hi');
      final send = find.byKey(const Key('feedback_send'));
      await tester.ensureVisible(send);
      await tester.tap(send);
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining("we'll send it when you're online"),
          findsOneWidget);
      expect(service.queuedFeedback().length, 1);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('leaving while sending drops the result without errors',
        (tester) async {
      await tall(tester);
      final completer = Completer<http.Response>();
      OpsService.instance = make(MockClient((r) => completer.future));
      await tester.pumpWidget(GetMaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => Get.to(() => const SupportScreen()),
                child: const Text('open'))),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('feedback_message')), 'hi');
      final send = find.byKey(const Key('feedback_send'));
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pump();
      Get.back();
      await tester.pumpAndSettle();
      completer.complete(http.Response('{}', 201));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });
  });
}
