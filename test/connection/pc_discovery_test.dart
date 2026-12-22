import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:virtualmousemobile/services/connection/pc_discovery.dart';

void main() {
  test('scans the /24 of every phone address except the phone itself', () {
    final hosts = PcDiscovery.hostsFor(['192.168.18.20']);
    expect(hosts.length, 253);
    expect(hosts.first, '192.168.18.1');
    expect(hosts.last, '192.168.18.254');
    expect(hosts, isNot(contains('192.168.18.20')));
    expect(PcDiscovery.hostsFor(['192.168.18.20', '10.0.0.5']).length, 506);
    expect(PcDiscovery.hostsFor([]), isEmpty);
  });

  test('finds only hosts that answer like the Virtual Mouse PC app', () async {
    final probed = <String>[];
    final d = PcDiscovery(
      addresses: () async => ['192.168.18.20'],
      probe: (h, p, t) async {
        probed.add(h);
        expect(p, 8080);
        return h == '192.168.18.10' || h == '192.168.18.1' || h == '192.168.18.9';
      },
      check: (h, p) async => h != '192.168.18.1',
    );
    final r = await d.run();
    expect(probed.length, 253);
    expect(r.found, ['192.168.18.9', '192.168.18.10']);
    expect(r.otherOpen, 1);
    expect(r.onWifi, isTrue);
  });

  test('no Wi-Fi address means nothing is scanned', () async {
    var probes = 0;
    final d = PcDiscovery(
      addresses: () async => [],
      probe: (h, p, t) async {
        probes++;
        return false;
      },
      check: (h, p) async => true,
    );
    final r = await d.run();
    expect(probes, 0);
    expect(r.onWifi, isFalse);
    expect(r.found, isEmpty);
  });

  test('cancel stops the scan early', () async {
    var probes = 0;
    late PcDiscovery d;
    d = PcDiscovery(
      addresses: () async => ['10.1.1.2'],
      concurrency: 4,
      probe: (h, p, t) async {
        probes++;
        if (probes == 8) d.cancel();
        await Future<void>.delayed(Duration.zero);
        return false;
      },
      check: (h, p) async => true,
    );
    await d.run();
    expect(probes, lessThan(20));
  });

  test('real probes find a local Virtual Mouse server and refuse others', () async {
    final vm = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    vm.listen((r) {
      r.response
        ..write('<html><head><title>Virtual Mouse</title></head></html>')
        ..close();
    });
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    other.listen((r) {
      r.response
        ..write('<html>Router login</html>')
        ..close();
    });
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = closed.port;
    await closed.close();

    expect(await tcpOpen('127.0.0.1', vm.port, const Duration(seconds: 1)), isTrue);
    expect(await tcpOpen('127.0.0.1', closedPort, const Duration(seconds: 1)),
        isFalse);
    expect(await reachPc('127.0.0.1', vm.port, const Duration(seconds: 1)), isNull);
    expect(await reachPc('127.0.0.1', closedPort, const Duration(seconds: 6)),
        'refused');
    expect(await isVirtualMousePc('127.0.0.1', vm.port), isTrue);
    expect(await isVirtualMousePc('127.0.0.1', other.port), isFalse);
    await vm.close(force: true);
    await other.close(force: true);
  });
}
