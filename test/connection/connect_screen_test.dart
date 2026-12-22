import 'dart:async';

import 'package:barcode_scan2/barcode_scan2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:virtualmousemobile/Controllers/Ads.dart';
import 'package:virtualmousemobile/Views/LandingScreen/ConnectHelp.dart';
import 'package:virtualmousemobile/Views/LandingScreen/LandingPage.dart';
import 'package:virtualmousemobile/Views/LandingScreen/QRScanner.dart';
import 'package:virtualmousemobile/services/connection/pc_discovery.dart';
import 'package:virtualmousemobile/services/connection/pc_link.dart';
import 'package:virtualmousemobile/services/ops/ops_service.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class FakeSink implements WebSocketSink {
  @override
  void add(dynamic data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream stream) async {}

  @override
  Future close([int? closeCode, String? closeReason]) async {}

  @override
  Future get done => Future.value();
}

class FakeChannel extends StreamChannelMixin implements WebSocketChannel {
  final StreamController<dynamic> incoming = StreamController<dynamic>();

  @override
  Stream get stream => incoming.stream;

  @override
  WebSocketSink get sink => FakeSink();

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => Future.value();
}

class FakeAd extends InterstitialAdManager {
  int loads = 0;
  int shown = 0;
  int waits = 0;
  VoidCallback? closeAd;

  @override
  void loadAd() => loads++;

  @override
  void preload() {}

  @override
  void showAd(Function onAdClosed) {
    shown++;
    closeAd = () => onAdClosed();
  }

  @override
  void showWhenReady({
    required VoidCallback onDone,
    bool Function()? canShow,
    Duration wait = const Duration(seconds: 5),
  }) {
    waits++;
    shown++;
    closeAd = onDone;
  }
}

void main() {
  late List<MapEntry<String, Map<String, dynamic>?>> events;
  late List<String> lan;
  late List<String> pcs;
  late String? reach;
  late FakeChannel channel;
  late List<Uri> dialed;
  late List<WebSocketChannel> opened;
  late FakeAd qrAd;
  late FakeAd connectAd;
  late Future<ScanResult> Function() scan;
  late List<String> shared;

  Iterable<String> names() => events.map((e) => e.key);
  Map<String, dynamic>? last(String name) =>
      events.lastWhere((e) => e.key == name).value;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    events = [];
    lan = ['192.168.18.20'];
    pcs = ['192.168.18.10'];
    reach = null;
    channel = FakeChannel();
    dialed = [];
    opened = [];
    qrAd = FakeAd();
    connectAd = FakeAd();
    shared = [];
    scan = () async => ScanResult(type: ResultType.Barcode, rawContent: 'ws://192.168.18.10:8080/');
    Ops.onTrack = (n, p) => events.add(MapEntry(n, p));
    ConnectDeps.lan = () async => lan;
    ConnectDeps.discovery = () => PcDiscovery(
          addresses: () async => lan,
          probe: (h, p, t) async => pcs.contains(h),
          check: (h, p) async => true,
        );
    ConnectDeps.reach = (h, p, t) async => reach;
    ConnectDeps.channel = (uri) {
      dialed.add(uri);
      return channel;
    };
    ConnectDeps.scan = () => scan();
    ConnectDeps.qrAd = () => qrAd;
    ConnectDeps.connectAd = () => connectAd;
    ConnectDeps.openModes = (c) => opened.add(c);
    PcAppLink.shareText = (t) async => shared.add(t);
    PcAppLink.openUrl = (u) async => true;
  });

  tearDown(() {
    Ops.onTrack = null;
    ConnectDeps.reset();
    final link = PcConnection.current.value;
    if (link?.channel != null) {
      PcConnection.release(link!.channel!, byUser: false);
    }
  });

  Future<void> open(WidgetTester tester, {String from = 'landing'}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData.dark(),
      home: QRScannerScreen(from: from),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> showIp(WidgetTester tester) async {
    if (find.byKey(const Key('ip_field')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('type_ip')));
      await tester.pump();
    }
  }

  Future<void> typeIp(WidgetTester tester, String ip) async {
    await showIp(tester);
    await tester.enterText(find.byKey(const Key('ip_field')), ip);
    await tester.tap(find.byKey(const Key('ip_connect')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> greet(WidgetTester tester) async {
    channel.incoming.add('Hello from server!');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('finds the PC on the Wi-Fi and connects with one tap',
      (tester) async {
    await open(tester);
    expect(find.byKey(const Key('search_found')), findsOneWidget);
    expect(find.text('Found your PC'), findsOneWidget);
    expect(names().take(3),
        ['connect_screen_open', 'discovery_start', 'discovery_result']);
    expect(last('connect_screen_open'), {'from': 'landing'});
    expect(last('discovery_result')!['found'], 1);
    expect(last('discovery_result')!['wifi'], isTrue);

    await tester.tap(find.byKey(const Key('found_192.168.18.10')));
    await tester.pump();
    expect(find.byKey(const Key('connecting')), findsOneWidget);
    await greet(tester);
    expect(dialed.single.toString(), 'ws://192.168.18.10:8080/');
    expect(last('connect_tap'), {'method': 'found'});
    expect(last('connect_success')!['method'], 'found');
    expect(last('connect_success')!['same_network'], isTrue);
    expect(connectAd.waits, 1);
    expect(opened, isEmpty);
    connectAd.closeAd!();
    expect(opened.single, same(channel));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(lastPcKey), '192.168.18.10');
  });

  testWidgets('no PC found shows what to do and can search again',
      (tester) async {
    pcs = [];
    await open(tester);
    expect(find.byKey(const Key('search_none')), findsOneWidget);
    expect(find.text('No PC found'), findsOneWidget);
    pcs = ['192.168.18.10'];
    await tester.tap(find.byKey(const Key('search_again')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_found')), findsOneWidget);
    expect(names().where((n) => n == 'discovery_start').length, 2);
  });

  testWidgets('two PCs found are both listed', (tester) async {
    pcs = ['192.168.18.10', '192.168.18.30'];
    await open(tester);
    expect(find.byKey(const Key('found_192.168.18.10')), findsOneWidget);
    expect(find.byKey(const Key('found_192.168.18.30')), findsOneWidget);
  });

  testWidgets('phone without Wi-Fi is told to turn it on', (tester) async {
    lan = [];
    await open(tester);
    expect(find.byKey(const Key('search_no_wifi')), findsOneWidget);
    expect(find.text('Turn on Wi-Fi'), findsOneWidget);
    expect(last('discovery_result')!['wifi'], isFalse);
  });

  testWidgets('empty and wrong IPs get a clear message', (tester) async {
    await open(tester);
    await typeIp(tester, '');
    expect(find.text('Type the IP address'), findsOneWidget);
    expect(last('connect_failure'), {'method': 'manual', 'reason': 'empty_ip'});
    await typeIp(tester, '192.168.1');
    expect(find.text('That IP doesn\'t look right'), findsOneWidget);
    expect(last('connect_failure'),
        {'method': 'manual', 'reason': 'bad_format'});
    expect(dialed, isEmpty);
  });

  testWidgets('PC app not running', (tester) async {
    reach = 'refused';
    await open(tester);
    await typeIp(tester, '192.168.18.10');
    expect(find.text('Virtual Mouse isn\'t open on that PC'), findsOneWidget);
    expect(last('connect_failure'), {
      'method': 'manual',
      'reason': 'refused',
      'stage': 'tcp',
      'wifi': true,
      'same_network': true,
    });
    expect(dialed, isEmpty);
  });

  testWidgets('no answer points to Windows Firewall and opens help',
      (tester) async {
    reach = 'timeout';
    await open(tester);
    await typeIp(tester, '192.168.18.10');
    expect(find.text('Your PC didn\'t answer'), findsOneWidget);
    await tester.tap(find.byKey(const Key('error_help')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('connect_help_sheet')), findsOneWidget);
    expect(find.textContaining('Node.js JavaScript Runtime'), findsOneWidget);
    expect(last('help_open'), {'from': 'error'});
  });

  testWidgets('PC on another network', (tester) async {
    reach = 'unreachable';
    await open(tester);
    await typeIp(tester, '10.0.0.7');
    expect(find.text('Not on the same Wi-Fi'), findsOneWidget);
    expect(find.textContaining('Phone is on 192.168.18.x, PC is on 10.0.0.x'),
        findsOneWidget);
    expect(last('connect_failure')!['same_network'], isFalse);
  });

  testWidgets('PC on another Wi-Fi that just times out', (tester) async {
    lan = ['192.168.0.162'];
    pcs = [];
    reach = 'timeout';
    await open(tester);
    await typeIp(tester, '192.168.18.10');
    expect(find.text('Not on the same Wi-Fi'), findsOneWidget);
    expect(last('connect_failure')!['same_network'], isFalse);
    expect(last('connect_failure')!['reason'], 'timeout');
  });

  testWidgets('something else answering on the port', (tester) async {
    await open(tester);
    await typeIp(tester, '192.168.18.1');
    channel.incoming.addError(Exception(
        "WebSocketException: Connection to 'http://192.168.18.1:8080/#' was not upgraded to websocket"));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('That isn\'t the Virtual Mouse PC app'), findsOneWidget);
    expect(last('connect_failure')!['reason'], 'not_pc_app');
    expect(last('connect_failure')!['stage'], 'ws');
    expect(opened, isEmpty);
  });

  testWidgets('silent PC times out with the firewall message', (tester) async {
    await open(tester);
    await typeIp(tester, '192.168.18.10');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Your PC didn\'t answer'), findsOneWidget);
    expect(last('connect_failure')!['reason'], 'no_answer');
  });

  testWidgets('manual connect still shows the connect ad before the modes',
      (tester) async {
    await open(tester);
    await typeIp(tester, ' 192,168,18,10 ');
    await greet(tester);
    expect(dialed.single.toString(), 'ws://192.168.18.10:8080/');
    expect(last('connect_tap'), {'method': 'manual'});
    expect(connectAd.waits, 1);
    expect(qrAd.loads, 0);
    connectAd.closeAd!();
    expect(opened, hasLength(1));
  });

  testWidgets('QR connect opens the modes, then the ad 2 seconds later',
      (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('scan_qr')));
    await tester.pump();
    expect(qrAd.loads, 1);
    await greet(tester);
    expect(opened, hasLength(1));
    expect(qrAd.shown, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(qrAd.shown, 1);
    expect(connectAd.waits, 0);
    expect(last('connect_success')!['method'], 'qr');
  });

  testWidgets('a QR code from elsewhere is explained', (tester) async {
    scan = () async => ScanResult(type: ResultType.Barcode, rawContent: 'https://virtual-mouse.deebugs.com');
    await open(tester);
    await tester.tap(find.byKey(const Key('scan_qr')));
    await tester.pumpAndSettle();
    expect(find.text('Wrong QR code'), findsOneWidget);
    expect(last('connect_failure'),
        {'method': 'qr', 'reason': 'not_pc_code', 'kind': 'web'});
    expect(dialed, isEmpty);
  });

  testWidgets('closing the scanner is not an error', (tester) async {
    scan = () async => ScanResult(type: ResultType.Cancelled);
    await open(tester);
    await tester.tap(find.byKey(const Key('scan_qr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('connect_error')), findsNothing);
    expect(last('qr_scan'), {'result': 'cancelled'});
    expect(names(), isNot(contains('connect_failure')));
  });

  testWidgets('camera permission denied', (tester) async {
    scan = () async =>
        throw PlatformException(code: BarcodeScanner.cameraAccessDenied);
    await open(tester);
    await tester.tap(find.byKey(const Key('scan_qr')));
    await tester.pumpAndSettle();
    expect(find.text('Camera access is off'), findsOneWidget);
    expect(last('connect_failure'), {'method': 'qr', 'reason': 'camera_denied'});
  });

  testWidgets('a new scan clears the last error', (tester) async {
    scan = () async =>
        throw PlatformException(code: BarcodeScanner.cameraAccessDenied);
    await open(tester);
    await tester.tap(find.byKey(const Key('scan_qr')));
    await tester.pumpAndSettle();
    expect(find.text('Camera access is off'), findsOneWidget);
    scan = () async => ScanResult(type: ResultType.Cancelled);
    await tester.tap(find.byKey(const Key('scan_qr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('connect_error')), findsNothing);
  });

  testWidgets('scanner error result', (tester) async {
    scan = () async => ScanResult(type: ResultType.Error, rawContent: 'camera failed');
    await open(tester);
    await tester.tap(find.byKey(const Key('scan_qr')));
    await tester.pumpAndSettle();
    expect(find.text('The scanner didn\'t open'), findsOneWidget);
    expect(dialed, isEmpty);
  });

  testWidgets('last PC address is filled in', (tester) async {
    SharedPreferences.setMockInitialValues({lastPcKey: '192.168.18.10'});
    await open(tester);
    await showIp(tester);
    final field = tester.widget<TextField>(find.byKey(const Key('ip_field')));
    expect(field.controller!.text, '192.168.18.10');
  });

  testWidgets('same Wi-Fi rule is shown and the IP box starts hidden',
      (tester) async {
    await open(tester);
    expect(find.text('Phone and PC must be on the same Wi-Fi'), findsOneWidget);
    expect(find.byKey(const Key('ip_field')), findsNothing);
    expect(find.byKey(const Key('scan_qr')), findsOneWidget);
    expect(find.text('Need help?'), findsOneWidget);
  });

  testWidgets('input mistakes close with OK', (tester) async {
    await open(tester);
    await typeIp(tester, '');
    expect(find.text('OK'), findsOneWidget);
    await tester.tap(find.byKey(const Key('error_retry')));
    await tester.pump();
    expect(find.byKey(const Key('connect_error')), findsNothing);
    expect(find.byKey(const Key('search_found')), findsOneWidget);
  });

  testWidgets('network errors offer Search again', (tester) async {
    reach = 'refused';
    await open(tester);
    await typeIp(tester, '192.168.18.10');
    expect(find.text('Search again'), findsOneWidget);
    await tester.tap(find.byKey(const Key('error_retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_found')), findsOneWidget);
    expect(names().where((n) => n == 'discovery_start').length, 2);
  });

  testWidgets('no PC found offers the PC app link', (tester) async {
    pcs = [];
    await open(tester);
    await tester.tap(find.byKey(const Key('get_pc_app')));
    await tester.pump();
    expect(shared.single, contains('virtual-mouse.deebugs.com'));
    expect(last('pc_app_link'), {'action': 'share', 'from': 'connect'});
  });

  testWidgets('screen source is tracked', (tester) async {
    await open(tester, from: 'push');
    expect(last('connect_screen_open'), {'from': 'push'});
  });

  testWidgets('help sheet and send link to PC', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('connect_help')));
    await tester.pumpAndSettle();
    expect(find.text('Allow it through Windows Firewall'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pc_app_share_help')));
    await tester.pumpAndSettle();
    expect(shared.single, contains('https://virtual-mouse.deebugs.com/#download'));
    expect(last('pc_app_link'), {'action': 'share', 'from': 'help'});
  });

  for (final size in [const Size(1080, 2400), const Size(720, 1280)]) {
    testWidgets('landing shows the PC app step first at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = size.width > 1000 ? 2.625 : 2.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(
        theme: ThemeData.dark(),
        home: const LandingPage(),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('setup_steps')), findsOneWidget);
      expect(find.textContaining('Install the free Virtual Mouse app'),
          findsOneWidget);
      expect(find.text('Connect to PC'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pc_app_share_landing')));
      await tester.pump();
      expect(shared, hasLength(1));
      expect(last('pc_app_link'), {'action': 'share', 'from': 'landing'});
      await tester.tap(find.byKey(const Key('pc_app_open_landing')));
      await tester.pump();
      expect(last('pc_app_link'), {'action': 'open', 'from': 'landing'});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
