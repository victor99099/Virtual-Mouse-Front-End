import 'dart:async';

import 'package:barcode_scan2/barcode_scan2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../Controllers/Ads.dart';
import '../../services/connection/pc_address.dart';
import '../../services/connection/pc_discovery.dart';
import '../../services/connection/pc_link.dart';
import '../../services/ops/ops_service.dart';
import '../MainScreen/MainScreen.dart';
import 'ConnectHelp.dart';

class ConnectDeps {
  ConnectDeps._();

  static PcDiscovery Function() discovery = () => PcDiscovery();
  static Reach reach = reachPc;
  static LanAddresses lan = phoneLanAddresses;
  static ChannelFactory? channel;
  static Future<ScanResult> Function() scan = () => BarcodeScanner.scan();
  static InterstitialAdManager Function() qrAd = () => InterstitialAdManager();
  static InterstitialAdManager Function() connectAd =
      () => InterstitialAdManager.instance;
  static void Function(WebSocketChannel channel) openModes =
      (channel) => Get.off(() => MainControlScreen(channel: channel));

  static void reset() {
    discovery = () => PcDiscovery();
    reach = reachPc;
    lan = phoneLanAddresses;
    channel = null;
    scan = () => BarcodeScanner.scan();
    qrAd = () => InterstitialAdManager();
    connectAd = () => InterstitialAdManager.instance;
    openModes = (channel) => Get.off(() => MainControlScreen(channel: channel));
  }
}

const String lastPcKey = 'last_pc_address';

enum SearchState { searching, found, none, noWifi }

class QRScannerScreen extends StatefulWidget {
  const QRScannerScreen({super.key, this.from = 'landing'});

  final String from;

  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> {
  final TextEditingController ipController = TextEditingController();
  WebSocketChannel? channel;
  bool isConnected = false;
  PcLink? _pending;
  PcDiscovery? _discovery;
  SearchState _search = SearchState.searching;
  List<String> _found = [];
  List<String> _phone = [];
  ConnectMessage? _error;
  String? _connectingTo;
  bool _showIp = false;

  @override
  void initState() {
    super.initState();
    InterstitialAdManager.instance.preload();
    Ops.track('connect_screen_open', {'from': widget.from});
    _loadLast();
    _discover();
  }

  @override
  void dispose() {
    ipController.dispose();
    _discovery?.cancel();
    _pending?.release(byUser: false);
    super.dispose();
  }

  Future<void> _loadLast() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getString(lastPcKey);
      if (last != null && ipController.text.isEmpty && mounted) {
        ipController.text = last;
      }
    } catch (_) {}
  }

  Future<void> _saveLast(Uri uri) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          lastPcKey, uri.port == pcPort ? uri.host : '${uri.host}:${uri.port}');
    } catch (_) {}
  }

  Future<void> _discover() async {
    _discovery?.cancel();
    final discovery = ConnectDeps.discovery();
    _discovery = discovery;
    setState(() {
      _search = SearchState.searching;
      _found = [];
      _error = null;
    });
    Ops.track('discovery_start', {'from': widget.from});
    final result = await discovery.run();
    if (!mounted || !identical(_discovery, discovery)) return;
    _phone = result.phoneAddresses;
    Ops.track('discovery_result', {
      'found': result.found.length,
      'wifi': result.onWifi,
      'other_open': result.otherOpen,
      'ms': result.elapsed.inMilliseconds,
    });
    setState(() {
      _found = result.found;
      _search = !result.onWifi
          ? SearchState.noWifi
          : result.found.isEmpty
              ? SearchState.none
              : SearchState.found;
    });
  }

  bool get _busy => _connectingTo != null;

  void _showError(ConnectMessage message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _connectingTo = null;
    });
  }

  Future<void> _connect(Uri uri, String method) async {
    if (_busy || isConnected) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final qrAd = method == 'qr' ? ConnectDeps.qrAd() : null;
    qrAd?.loadAd();
    setState(() {
      _error = null;
      _connectingTo = uri.host;
    });
    Ops.track('connect_tap', {'method': method});
    if (_phone.isEmpty) _phone = await ConnectDeps.lan();
    final phoneNet = _phone.isEmpty ? null : subnetOf(_phone.first);
    final bool? sameNetwork = isIpv4(uri.host) && _phone.isNotEmpty
        ? _phone.any((a) => subnetOf(a) == subnetOf(uri.host))
        : null;
    final extra = <String, dynamic>{
      'wifi': _phone.isNotEmpty,
      if (sameNetwork != null) 'same_network': sameNetwork,
    };
    ConnectMessage messageOf(String reason) => messageFor(reason,
        onWifi: _phone.isNotEmpty,
        sameNetwork: sameNetwork,
        phoneSubnet: phoneNet,
        pcSubnet: subnetOf(uri.host));

    final reached =
        await ConnectDeps.reach(uri.host, uri.port, const Duration(seconds: 3));
    if (!mounted) return;
    if (reached != null) {
      Ops.track('connect_failure',
          {'method': method, 'reason': reached, 'stage': 'tcp', ...extra});
      _showError(messageOf(reached));
      return;
    }

    _pending?.release(byUser: false);
    final link = PcLink(
      uri: uri,
      method: method,
      factory: ConnectDeps.channel,
      extra: {'stage': 'ws', ...extra},
    );
    _pending = link;
    final ok = await link.greeted;
    if (!identical(_pending, link)) return;
    if (!ok || !mounted || isConnected) {
      if (mounted && !ok) _showError(messageOf(link.failure ?? 'error'));
      return;
    }
    _pending = null;
    channel = link.channel;
    PcConnection.adopt(link);
    unawaited(_saveLast(uri));
    setState(() {
      isConnected = true;
      _connectingTo = null;
    });
    final connected = channel!;
    if (qrAd != null) {
      ConnectDeps.openModes(connected);
      Future.delayed(const Duration(seconds: 2), () {
        qrAd.showAd(() {});
      });
      return;
    }
    ConnectDeps.connectAd().showWhenReady(
      canShow: () => mounted,
      onDone: () {
        if (mounted) ConnectDeps.openModes(connected);
      },
    );
  }

  void _connectManually() {
    if (_busy) return;
    final text = ipController.text.trim();
    if (text.isEmpty) {
      Ops.track('connect_failure', {'method': 'manual', 'reason': 'empty_ip'});
      _showError(messageFor('empty_ip'));
      return;
    }
    final uri = parsePcAddress(text);
    if (uri == null) {
      Ops.track(
          'connect_failure', {'method': 'manual', 'reason': 'bad_format'});
      _showError(messageFor('bad_format'));
      return;
    }
    _connect(uri, 'manual');
  }

  Future<void> _scanQRCode() async {
    if (_busy) return;
    if (_error != null) setState(() => _error = null);
    ScanResult result;
    try {
      result = await ConnectDeps.scan();
    } on PlatformException catch (e) {
      final reason = e.code == BarcodeScanner.cameraAccessDenied
          ? 'camera_denied'
          : 'scan_error';
      Ops.track('connect_failure', {'method': 'qr', 'reason': reason});
      _showError(messageFor(reason));
      return;
    } catch (_) {
      Ops.track('connect_failure', {'method': 'qr', 'reason': 'scan_error'});
      _showError(messageFor('scan_error'));
      return;
    }
    if (!mounted) return;
    if (result.type == ResultType.Cancelled) {
      Ops.track('qr_scan', {'result': 'cancelled'});
      return;
    }
    if (result.type == ResultType.Error) {
      Ops.track('connect_failure', {'method': 'qr', 'reason': 'scan_error'});
      _showError(messageFor('scan_error'));
      return;
    }
    final uri = parseQrCode(result.rawContent);
    if (uri == null) {
      Ops.track('connect_failure', {
        'method': 'qr',
        'reason': 'not_pc_code',
        'kind': qrKind(result.rawContent),
      });
      _showError(messageFor('not_pc_code'));
      return;
    }
    await _connect(uri, 'qr');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final green = theme.primaryColor;
    return Scaffold(
      appBar: AppBar(
        iconTheme: IconThemeData(color: green),
        elevation: 0,
        backgroundColor: Colors.transparent,
        title: Text(
          'Connect to your PC',
          style: TextStyle(
              fontSize: 20, color: green, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                key: const Key('same_wifi_rule'),
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.wifi, color: green, size: 20),
                  const SizedBox(width: 8),
                  const Flexible(
                    child: Text(
                      'Phone and PC must be on the same Wi-Fi',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _mainCard(theme),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton.icon(
                    key: const Key('scan_qr'),
                    style: TextButton.styleFrom(foregroundColor: green),
                    onPressed: _busy ? null : _scanQRCode,
                    icon: const Icon(Icons.qr_code_scanner, size: 20),
                    label: const Text('Scan QR'),
                  ),
                  const SizedBox(width: 12),
                  TextButton.icon(
                    key: const Key('type_ip'),
                    style: TextButton.styleFrom(foregroundColor: green),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _showIp = !_showIp),
                    icon: const Icon(Icons.keyboard, size: 20),
                    label: const Text('Type IP'),
                  ),
                ],
              ),
              if (_showIp) _ipRow(theme),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const Key('connect_help'),
                  style: TextButton.styleFrom(foregroundColor: Colors.white70),
                  onPressed: () => showConnectHelp(context, 'connect'),
                  child: const Text('Need help?'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ipRow(ThemeData theme) {
    final green = theme.primaryColor;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const Key('ip_field'),
              controller: ipController,
              enabled: !_busy,
              autofocus: ipController.text.isEmpty,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _connectManually(),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9a-zA-Z.,:/\- ]')),
              ],
              decoration: InputDecoration(
                hintText: 'IP shown on your PC, e.g. 192.168.1.5',
                isDense: true,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: green, width: 2)),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const Key('ip_connect'),
              style: FilledButton.styleFrom(
                backgroundColor: green,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _busy ? null : _connectManually,
              child: const Text('Connect'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bigButton(ThemeData theme,
      {required Key key, required String label, VoidCallback? onPressed}) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton(
        key: key,
        style: FilledButton.styleFrom(
          backgroundColor: theme.primaryColor,
          foregroundColor: Colors.black,
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }

  Widget _spinner(ThemeData theme, Key key, String text) => Column(
        key: key,
        children: [
          const SizedBox(height: 8),
          SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(
                  strokeWidth: 3, color: theme.primaryColor)),
          const SizedBox(height: 16),
          Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16)),
          const SizedBox(height: 8),
        ],
      );

  Widget _headline(ThemeData theme, String title, String body,
          {IconData? icon, Color? iconColor}) =>
      Column(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 40, color: iconColor ?? theme.primaryColor),
            const SizedBox(height: 10),
          ],
          Text(title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                  color: Colors.white, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(body,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 14)),
          const SizedBox(height: 16),
        ],
      );

  Widget _mainCard(ThemeData theme) {
    final green = theme.primaryColor;
    Widget body;
    if (_busy) {
      body = _spinner(
          theme, const Key('connecting'), 'Connecting to $_connectingTo…');
    } else if (_error != null) {
      final e = _error!;
      body = Column(
        key: const Key('connect_error'),
        children: [
          _headline(theme, e.title, e.body,
              icon: Icons.error_outline, iconColor: const Color(0xFFFF8A80)),
          _bigButton(theme,
              key: const Key('error_retry'),
              label: e.showHelp ? 'Search again' : 'OK',
              onPressed:
                  e.showHelp ? _discover : () => setState(() => _error = null)),
          if (e.showHelp)
            TextButton(
              key: const Key('error_help'),
              style: TextButton.styleFrom(foregroundColor: green),
              onPressed: () => showConnectHelp(context, 'error'),
              child: const Text('How to fix'),
            ),
        ],
      );
    } else {
      body = switch (_search) {
        SearchState.searching => _spinner(
            theme, const Key('search_running'), 'Looking for your PC…'),
        SearchState.found => Column(
            key: const Key('search_found'),
            children: [
              Icon(Icons.computer, size: 40, color: green),
              const SizedBox(height: 8),
              Text(
                  _found.length == 1
                      ? 'Found your PC'
                      : 'Found ${_found.length} PCs',
                  style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white, fontWeight: FontWeight.bold)),
              if (_found.length > 1)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Pick the IP your PC app shows.',
                      style: TextStyle(color: Colors.white70)),
                ),
              const SizedBox(height: 12),
              for (final ip in _found)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _bigButton(theme,
                      key: Key('found_$ip'),
                      label: _found.length == 1 ? 'Connect' : 'Connect to $ip',
                      onPressed: () => _connect(
                          Uri(scheme: 'ws', host: ip, port: pcPort, path: '/'),
                          'found')),
                ),
              if (_found.length == 1)
                Text(_found.first,
                    style: const TextStyle(color: Colors.white54)),
            ],
          ),
        SearchState.none => Column(
            key: const Key('search_none'),
            children: [
              _headline(theme, noPcFoundMessage.title, noPcFoundMessage.body,
                  icon: Icons.search_off),
              _bigButton(theme,
                  key: const Key('search_again'),
                  label: 'Search again',
                  onPressed: _discover),
              TextButton(
                key: const Key('get_pc_app'),
                style: TextButton.styleFrom(foregroundColor: green),
                onPressed: () => PcAppLink.send('connect'),
                child: const Text('No PC app yet? Send me the link'),
              ),
            ],
          ),
        SearchState.noWifi => Column(
            key: const Key('search_no_wifi'),
            children: [
              _headline(theme, noWifiMessage.title, noWifiMessage.body,
                  icon: Icons.wifi_off),
              _bigButton(theme,
                  key: const Key('search_again'),
                  label: 'Search again',
                  onPressed: _discover),
            ],
          ),
      };
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: green.withValues(alpha: 0.5)),
      ),
      child: body,
    );
  }
}
