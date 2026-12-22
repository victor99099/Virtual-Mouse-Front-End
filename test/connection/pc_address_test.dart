import 'package:flutter_test/flutter_test.dart';
import 'package:virtualmousemobile/services/connection/pc_address.dart';
import 'package:virtualmousemobile/services/connection/pc_link.dart';

void main() {
  group('parsePcAddress', () {
    test('plain IP gets ws scheme and port 8080', () {
      expect(parsePcAddress('192.168.1.5').toString(), 'ws://192.168.1.5:8080/');
    });

    test('spaces, commas and doubled dots become single dots', () {
      expect(parsePcAddress(' 192,168,1,5 ').toString(), 'ws://192.168.1.5:8080/');
      expect(parsePcAddress('192 168 1 5').toString(), 'ws://192.168.1.5:8080/');
      expect(parsePcAddress('192..168.1.5').toString(), 'ws://192.168.1.5:8080/');
      expect(parsePcAddress('192.168.1.5.').toString(), 'ws://192.168.1.5:8080/');
    });

    test('explicit port and pasted URLs are kept', () {
      expect(parsePcAddress('10.0.0.7:9000').toString(), 'ws://10.0.0.7:9000/');
      expect(parsePcAddress('ws://192.168.18.10:8080/').toString(),
          'ws://192.168.18.10:8080/');
      expect(parsePcAddress('http://192.168.18.10:8080').toString(),
          'ws://192.168.18.10:8080/');
    });

    test('PC names are accepted', () {
      expect(parsePcAddress('DESKTOP-AB12').toString(), 'ws://desktop-ab12:8080/');
    });

    test('wrong addresses are refused', () {
      for (final bad in [
        '',
        '   ',
        '192.168.1',
        '192.168.1.256',
        '192.168.1.5.7',
        '0.0.0.0',
        '1234.1.1.1',
        '192.168.1.5:0',
        '192.168.1.5:99999',
        'ws://null:8080/',
        '-bad-',
      ]) {
        expect(parsePcAddress(bad), isNull, reason: bad);
      }
    });
  });

  group('parseQrCode', () {
    test('desktop app code is accepted', () {
      expect(parseQrCode('ws://192.168.18.10:8080/').toString(),
          'ws://192.168.18.10:8080/');
    });

    test('ws code without port uses 8080', () {
      expect(parseQrCode('ws://192.168.18.10').toString(),
          'ws://192.168.18.10:8080/');
    });

    test('a bare IP code is accepted', () {
      expect(parseQrCode('192.168.18.10').toString(), 'ws://192.168.18.10:8080/');
    });

    test('other codes are refused with their kind', () {
      expect(parseQrCode('https://virtual-mouse.deebugs.com'), isNull);
      expect(qrKind('https://virtual-mouse.deebugs.com'), 'web');
      expect(parseQrCode('WIFI:S:home;T:WPA;P:secret;;'), isNull);
      expect(qrKind('WIFI:S:home;T:WPA;P:secret;;'), 'text');
      expect(parseQrCode('ws://null:8080/'), isNull);
      expect(qrKind('ws://null:8080/'), 'ws');
      expect(qrKind(''), 'empty');
    });
  });

  test('private ranges and subnets', () {
    expect(isPrivateIpv4('192.168.18.10'), isTrue);
    expect(isPrivateIpv4('10.90.20.123'), isTrue);
    expect(isPrivateIpv4('172.20.1.1'), isTrue);
    expect(isPrivateIpv4('172.32.1.1'), isFalse);
    expect(isPrivateIpv4('8.8.8.8'), isFalse);
    expect(subnetOf('192.168.18.10'), '192.168.18');
    expect(subnetOf('pc'), isNull);
  });

  test('failure reasons from socket errors', () {
    expect(failureReason('SocketException: Connection refused'), 'refused');
    expect(failureReason('SocketException: Connection timed out'), 'timeout');
    expect(failureReason('OS Error: No route to host'), 'unreachable');
    expect(failureReason('OS Error: Network is unreachable'), 'unreachable');
    expect(failureReason('Failed host lookup: pc'), 'bad_host');
    expect(
        failureReason(
            "WebSocketException: Connection to 'http://192.168.1.1:8080/#' was not upgraded to websocket"),
        'not_pc_app');
    expect(failureReason('something odd'), 'error');
  });

  group('messages say what to do', () {
    test('every reason has a title and a body', () {
      for (final r in [
        'empty_ip',
        'bad_format',
        'bad_host',
        'refused',
        'timeout',
        'no_answer',
        'unreachable',
        'network',
        'not_pc_app',
        'error',
        'not_pc_code',
        'camera_denied',
        'scan_error',
        'other',
      ]) {
        final m = messageFor(r);
        expect(m.title, isNotEmpty, reason: r);
        expect(m.body.length, greaterThan(20), reason: r);
      }
    });

    test('refused tells to open the PC app', () {
      expect(messageFor('refused').body, contains('Open it on the PC'));
    });

    test('timeout points at Windows Firewall', () {
      expect(messageFor('timeout').body,
          startsWith('Make sure the Virtual Mouse app is open'));
      expect(messageFor('timeout').body, contains('Firewall'));
      expect(messageFor('timeout').body, contains('Node.js JavaScript Runtime'));
      expect(messageFor('timeout').showHelp, isTrue);
    });

    test('unreachable explains Wi-Fi and networks', () {
      expect(messageFor('unreachable', onWifi: false).title, contains('Wi-Fi'));
      for (final r in ['unreachable', 'timeout', 'no_answer']) {
        final other = messageFor(r,
            sameNetwork: false, phoneSubnet: '192.168.0', pcSubnet: '192.168.18');
        expect(other.title, contains('different Wi-Fi networks'), reason: r);
        expect(other.body, contains('192.168.0.x'));
        expect(other.body, contains('192.168.18.x'));
      }
      expect(messageFor('refused', sameNetwork: false).title,
          contains('isn\'t running'));
      expect(messageFor('timeout', sameNetwork: true).title,
          contains('didn\'t answer'));
      expect(messageFor('unreachable', sameNetwork: true).title,
          contains('Can\'t reach'));
    });
  });
}
