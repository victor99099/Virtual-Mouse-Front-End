import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'pc_address.dart';
import 'pc_link.dart';

typedef LanAddresses = Future<List<String>> Function();
typedef PortProbe = Future<bool> Function(String host, int port, Duration timeout);
typedef PcCheck = Future<bool> Function(String host, int port);
typedef Reach = Future<String?> Function(String host, int port, Duration timeout);

const List<String> _skipInterfaces = [
  'rmnet',
  'ccmni',
  'pdp',
  'v4-',
  'tun',
  'ppp',
  'ipsec',
  'dummy',
  'lo',
  'clat',
];

Future<List<String>> phoneLanAddresses() async {
  try {
    final list = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final out = <String>[];
    for (final iface in list) {
      final name = iface.name.toLowerCase();
      if (_skipInterfaces.any(name.startsWith)) continue;
      for (final a in iface.addresses) {
        if (isPrivateIpv4(a.address) && !out.contains(a.address)) {
          out.add(a.address);
        }
      }
    }
    return out;
  } catch (_) {
    return [];
  }
}

Future<bool> tcpOpen(String host, int port, Duration timeout) async {
  try {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

Future<String?> reachPc(String host, int port, Duration timeout) async {
  try {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.destroy();
    return null;
  } catch (e) {
    return failureReason(e);
  }
}

Future<bool> isVirtualMousePc(String host, int port) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final req = await client
        .getUrl(Uri(scheme: 'http', host: host, port: port, path: '/'))
        .timeout(const Duration(seconds: 2));
    final res = await req.close().timeout(const Duration(seconds: 2));
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 2));
    return body.contains('Virtual Mouse');
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

class DiscoveryResult {
  const DiscoveryResult({
    required this.found,
    required this.phoneAddresses,
    required this.otherOpen,
    required this.elapsed,
  });

  final List<String> found;
  final List<String> phoneAddresses;
  final int otherOpen;
  final Duration elapsed;

  bool get onWifi => phoneAddresses.isNotEmpty;
}

class PcDiscovery {
  PcDiscovery({
    LanAddresses? addresses,
    PortProbe? probe,
    PcCheck? check,
    this.port = pcPort,
    this.concurrency = 64,
    this.timeout = const Duration(milliseconds: 500),
  })  : _addresses = addresses ?? phoneLanAddresses,
        _probe = probe ?? tcpOpen,
        _check = check ?? isVirtualMousePc;

  final LanAddresses _addresses;
  final PortProbe _probe;
  final PcCheck _check;
  final int port;
  final int concurrency;
  final Duration timeout;
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  static List<String> hostsFor(List<String> phoneAddresses) {
    final hosts = <String>[];
    for (final a in phoneAddresses) {
      final net = subnetOf(a);
      if (net == null) continue;
      for (var i = 1; i < 255; i++) {
        final h = '$net.$i';
        if (!phoneAddresses.contains(h) && !hosts.contains(h)) hosts.add(h);
      }
    }
    return hosts;
  }

  Future<DiscoveryResult> run() async {
    final started = DateTime.now();
    final phone = await _addresses();
    final hosts = hostsFor(phone);
    final open = <String>[];
    var next = 0;
    Future<void> worker() async {
      while (!_cancelled && next < hosts.length) {
        final h = hosts[next++];
        if (await _probe(h, port, timeout)) open.add(h);
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));
    final found = <String>[];
    final checks = await Future.wait(open.map((h) => _check(h, port)));
    for (var i = 0; i < open.length; i++) {
      if (checks[i]) found.add(open[i]);
    }
    found.sort(_compareIp);
    return DiscoveryResult(
      found: found,
      phoneAddresses: phone,
      otherOpen: open.length - found.length,
      elapsed: DateTime.now().difference(started),
    );
  }

  static int _compareIp(String a, String b) {
    final x = a.split('.').map(int.parse).toList();
    final y = b.split('.').map(int.parse).toList();
    for (var i = 0; i < 4; i++) {
      final c = x[i].compareTo(y[i]);
      if (c != 0) return c;
    }
    return 0;
  }
}
