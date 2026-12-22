const int pcPort = 8080;

const String pcAppUrl = 'https://virtual-mouse.deebugs.com/#download';

final RegExp _hostName = RegExp(r'^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)*$');

bool isIpv4(String host) {
  final parts = host.split('.');
  if (parts.length != 4) return false;
  for (final p in parts) {
    if (p.isEmpty || p.length > 3 || int.tryParse(p) == null) return false;
    final n = int.parse(p);
    if (n < 0 || n > 255) return false;
  }
  return true;
}

bool isPrivateIpv4(String host) {
  if (!isIpv4(host)) return false;
  final o = host.split('.').map(int.parse).toList();
  if (o[0] == 10) return true;
  if (o[0] == 172 && o[1] >= 16 && o[1] <= 31) return true;
  if (o[0] == 192 && o[1] == 168) return true;
  return false;
}

String? subnetOf(String ipv4) {
  if (!isIpv4(ipv4)) return null;
  final parts = ipv4.split('.');
  return '${parts[0]}.${parts[1]}.${parts[2]}';
}

bool _validHost(String host) {
  if (host.isEmpty || host == 'null') return false;
  if (RegExp(r'^[0-9.]+$').hasMatch(host)) {
    if (!isIpv4(host)) return false;
    final first = int.parse(host.split('.').first);
    return first != 0 && first < 224;
  }
  return _hostName.hasMatch(host) && RegExp(r'[a-zA-Z]').hasMatch(host);
}

Uri _ws(String host, int? port) =>
    Uri(scheme: 'ws', host: host, port: port ?? pcPort, path: '/');

Uri? parsePcAddress(String input) {
  var text = input.trim().replaceAll(RegExp(r'[,\s]+'), '.');
  text = text.replaceAll(RegExp(r'\.{2,}'), '.');
  if (text.isEmpty) return null;
  final lower = text.toLowerCase();
  if (lower.startsWith('ws://') ||
      lower.startsWith('wss://') ||
      lower.startsWith('http://') ||
      lower.startsWith('https://')) {
    final uri = Uri.tryParse(text);
    if (uri == null || !_validHost(uri.host)) return null;
    return _ws(uri.host, uri.hasPort ? uri.port : null);
  }
  text = text.replaceAll(RegExp(r'^\.+|[./]+$'), '');
  final colon = text.lastIndexOf(':');
  var host = text;
  int? port;
  if (colon > 0) {
    host = text.substring(0, colon);
    port = int.tryParse(text.substring(colon + 1));
    if (port == null || port < 1 || port > 65535) return null;
  }
  if (!_validHost(host)) return null;
  return _ws(host, port);
}

Uri? parseQrCode(String raw) {
  final text = raw.trim();
  final lower = text.toLowerCase();
  if (lower.startsWith('ws://') || lower.startsWith('wss://')) {
    final uri = Uri.tryParse(text);
    if (uri == null || !_validHost(uri.host)) return null;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : pcPort,
      path: uri.path.isEmpty ? '/' : uri.path,
    );
  }
  if (RegExp(r'^[0-9.:]+$').hasMatch(text)) return parsePcAddress(text);
  return null;
}

String qrKind(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower.startsWith('ws://') || lower.startsWith('wss://')) return 'ws';
  if (lower.startsWith('http://') || lower.startsWith('https://')) return 'web';
  if (lower.isEmpty) return 'empty';
  return 'text';
}

class ConnectMessage {
  const ConnectMessage(this.title, this.body, {this.showHelp = false});

  final String title;
  final String body;
  final bool showHelp;
}

const String firewallTip =
    'If Windows asks about "Node.js JavaScript Runtime", tick Private and Public networks and press Allow access.';

ConnectMessage messageFor(
  String reason, {
  bool onWifi = true,
  bool? sameNetwork,
  String? phoneSubnet,
  String? pcSubnet,
}) {
  const networkReasons = ['timeout', 'no_answer', 'unreachable', 'network'];
  if (networkReasons.contains(reason) && onWifi && sameNetwork == false) {
    return ConnectMessage(
      'Not on the same Wi-Fi',
      'Phone is on ${phoneSubnet ?? '?'}.x, PC is on ${pcSubnet ?? '?'}.x. Join the same Wi-Fi on both.',
      showHelp: true,
    );
  }
  switch (reason) {
    case 'empty_ip':
      return const ConnectMessage(
          'Type the IP address', 'Use the IP your PC app shows, like 192.168.1.5.');
    case 'bad_format':
    case 'bad_host':
      return const ConnectMessage(
          'That IP doesn\'t look right', 'Type it like 192.168.1.5.');
    case 'refused':
      return const ConnectMessage('Virtual Mouse isn\'t open on that PC',
          'Open it on the PC, then try again.',
          showHelp: true);
    case 'timeout':
    case 'no_answer':
      return const ConnectMessage('Your PC didn\'t answer',
          'Open Virtual Mouse on the PC. If it\'s open, Windows Firewall may be blocking it.',
          showHelp: true);
    case 'unreachable':
    case 'network':
      if (!onWifi) return noWifiMessage;
      return const ConnectMessage('Can\'t reach that address',
          'Check the IP and that both are on the same Wi-Fi.',
          showHelp: true);
    case 'not_pc_app':
    case 'error':
      return const ConnectMessage('That isn\'t the Virtual Mouse PC app',
          'Use the IP shown in the Virtual Mouse app on your PC.',
          showHelp: true);
    case 'not_pc_code':
      return const ConnectMessage('Wrong QR code',
          'Scan the code shown in the Virtual Mouse app on your PC.',
          showHelp: true);
    case 'camera_denied':
      return const ConnectMessage('Camera access is off',
          'Allow the camera in Settings, or type the IP.');
    case 'scan_error':
      return const ConnectMessage(
          'The scanner didn\'t open', 'Try again, or type the IP.');
    default:
      return const ConnectMessage('Couldn\'t connect',
          'Open Virtual Mouse on your PC and use the same Wi-Fi.',
          showHelp: true);
  }
}

const ConnectMessage noWifiMessage = ConnectMessage(
  'Turn on Wi-Fi',
  'Join the same Wi-Fi as your PC. Mobile data can\'t reach it.',
);

const ConnectMessage noPcFoundMessage = ConnectMessage(
  'No PC found',
  'Open Virtual Mouse on your PC, then search again.',
  showHelp: true,
);
