import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:virtualmousemobile/services/connection/pc_link.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class FakeSink implements WebSocketSink {
  final List<dynamic> sent = [];
  bool closed = false;

  @override
  void add(dynamic data) => sent.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream stream) async {}

  @override
  Future close([int? closeCode, String? closeReason]) async {
    closed = true;
  }

  @override
  Future get done => Future.value();
}

class FakeChannel extends StreamChannelMixin implements WebSocketChannel {
  FakeChannel();

  final StreamController<dynamic> incoming = StreamController<dynamic>();
  final FakeSink fakeSink = FakeSink();

  @override
  Stream get stream => incoming.stream;

  @override
  WebSocketSink get sink => fakeSink;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => Future.value();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeChannel fake;
  late List<MapEntry<String, Map<String, dynamic>>> events;

  PcLink make({Duration timeout = const Duration(seconds: 5)}) => PcLink(
        uri: Uri.parse('ws://192.168.1.2:8080'),
        method: 'manual',
        factory: (_) => fake,
        events: (n, p) => events.add(MapEntry(n, p)),
        greetTimeout: timeout,
      );

  setUp(() {
    fake = FakeChannel();
    events = [];
    PcConnection.current.value = null;
    PcConnection.lost.value = false;
  });

  test('the first message from the PC counts as connected', () async {
    final link = make();
    fake.incoming.add('Hello from server!');
    expect(await link.greeted, isTrue);
    expect(link.state.value, LinkState.connected);
    expect(events.single.key, 'connect_success');
    expect(events.single.value['method'], 'manual');
  });

  test('no answer in time is a failure with reason no_answer', () {
    fakeAsync((async) {
      final link = make(timeout: const Duration(seconds: 2));
      bool? ok;
      link.greeted.then((v) => ok = v);
      async.elapse(const Duration(seconds: 3));
      expect(ok, isFalse);
      expect(events.single.key, 'connect_failure');
      expect(events.single.value['reason'], 'no_answer');
      expect(fake.fakeSink.closed, isTrue);
    });
  });

  test('a refused socket before the greeting reports refused', () async {
    final link = make();
    fake.incoming.addError('SocketException: Connection refused');
    expect(await link.greeted, isFalse);
    expect(events.single.value['reason'], 'refused');
  });

  test('the PC closing after connect shows the lost banner with the mode',
      () async {
    final link = make();
    PcConnection.adopt(link);
    fake.incoming.add('hi');
    await link.greeted;
    link.enterMode('touchpad');
    await fake.incoming.close();
    await Future<void>.delayed(Duration.zero);
    expect(link.state.value, LinkState.lost);
    expect(PcConnection.lost.value, isTrue);
    final lost = events.firstWhere((e) => e.key == 'connection_lost');
    expect(lost.value['mode'], 'touchpad');
    expect(
        events.map((e) => e.key),
        containsAllInOrder(
            ['connect_success', 'mode_open', 'connection_lost']));
  });

  test('leaving the mode list on purpose logs disconnect and no lost banner',
      () async {
    final link = make();
    PcConnection.adopt(link);
    fake.incoming.add('hi');
    await link.greeted;
    PcConnection.release(link.channel!, byUser: true);
    await fake.incoming.close();
    await Future<void>.delayed(Duration.zero);
    expect(PcConnection.lost.value, isFalse);
    expect(PcConnection.current.value, isNull);
    expect(events.map((e) => e.key), ['connect_success', 'disconnect']);
  });

  test('a failed QR connection after adopting also shows the banner', () async {
    final link = make();
    PcConnection.adopt(link);
    fake.incoming.addError('Connection timed out');
    await link.greeted;
    expect(PcConnection.lost.value, isTrue);
    expect(events.single.value['reason'], 'timeout');
  });

  test('failure reasons from socket errors', () {
    expect(failureReason('Connection refused'), 'refused');
    expect(failureReason('No route to host'), 'unreachable');
    expect(failureReason('Failed host lookup'), 'bad_host');
    expect(failureReason('odd'), 'error');
  });

  testWidgets('leaving the mode list after a lost connection hides the banner',
      (tester) async {
    final link = make();
    PcConnection.adopt(link);
    fake.incoming.add('hi');
    await tester.pump();
    await fake.incoming.close();
    await tester.pump();
    final show = ValueNotifier(true);
    await tester.pumpWidget(MaterialApp(
      home: Stack(children: [
        ValueListenableBuilder<bool>(
          valueListenable: show,
          builder: (_, on, __) =>
              on ? _Releaser(channel: link.channel!) : const SizedBox(),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: PcConnection.lost,
          builder: (_, lost, __) => Text(lost ? 'banner' : 'clear'),
        ),
      ]),
    ));
    expect(find.text('banner'), findsOneWidget);
    show.value = false;
    await tester.pump();
    await tester.pump();
    expect(find.text('clear'), findsOneWidget);
    expect(PcConnection.current.value, isNull);
  });
}

class _Releaser extends StatefulWidget {
  const _Releaser({required this.channel});

  final WebSocketChannel channel;

  @override
  State<_Releaser> createState() => _ReleaserState();
}

class _ReleaserState extends State<_Releaser> {
  @override
  void dispose() {
    PcConnection.release(widget.channel, byUser: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
