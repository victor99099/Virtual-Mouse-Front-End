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
        actions: [
          TextButton(
            key: const Key('connect_help'),
            style: TextButton.styleFrom(foregroundColor: green),
            onPressed: () => showConnectHelp(context, 'connect_bar'),
            child: const Text('Can\'t connect?'),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _searchCard(theme),
              if (_error != null) ...[
                const SizedBox(height: 12),
                _errorCard(theme, _error!),
              ],
              const SizedBox(height: 20),
              _outlined(
                theme,
                key: const Key('scan_qr'),
                icon: Icons.qr_code_scanner,
                label: 'Scan the QR code on your PC',
                onPressed: _busy ? null : _scanQRCode,
              ),
              const SizedBox(height: 20),
              Text('Or type the IP shown on your PC',
                  style: theme.textTheme.titleSmall?.copyWith(
                      color: Colors.white, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('ip_field'),
                      controller: ipController,
                      enabled: !_busy,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _connectManually(),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp(r'[0-9a-zA-Z.,:/\- ]')),
                      ],
                      decoration: InputDecoration(
                        hintText: 'e.g. 192.168.1.5',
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
              if (_busy) ...[
                const SizedBox(height: 16),
                Row(
                  key: const Key('connecting'),
                  children: [
                    SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: green)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('Connecting to $_connectingTo…',
                          style: const TextStyle(color: Colors.white70)),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: green.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: green.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.desktop_windows_outlined,
                            color: green, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'No PC app yet? Install the free Virtual Mouse app on your Windows PC, then open it.',
                            style: TextStyle(fontSize: 13, color: green),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const PcAppButtons(from: 'connect'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _outlined(ThemeData theme,
      {required Key key,
      required IconData icon,
      required String label,
      VoidCallback? onPressed}) {
    final green = theme.primaryColor;
    return OutlinedButton.icon(
      key: key,
      style: OutlinedButton.styleFrom(
        foregroundColor: green,
        backgroundColor: theme.cardColor,
        side: BorderSide(color: green, width: 2),
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label, style: const TextStyle(fontSize: 16)),
    );
  }

  Widget _searchCard(ThemeData theme) {
    final green = theme.primaryColor;
    final body = switch (_search) {
      SearchState.searching => Row(
          key: const Key('search_running'),
          children: [
            SizedBox(
                width: 20,
                height: 20,
                child:
                    CircularProgressIndicator(strokeWidth: 2, color: green)),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('Looking for your PC on this Wi-Fi…',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      SearchState.found => Column(
          key: const Key('search_found'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                _found.length == 1
                    ? 'Found your PC'
                    : 'Found ${_found.length} PCs. Pick the one whose IP matches the PC app.',
                style: theme.textTheme.titleSmall?.copyWith(
                    color: Colors.white, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            for (final ip in _found)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(Icons.computer, color: green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(ip,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 16)),
                    ),
                    FilledButton(
                      key: Key('found_$ip'),
                      style: FilledButton.styleFrom(
                        backgroundColor: green,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _busy
                          ? null
                          : () => _connect(
                              Uri(
                                  scheme: 'ws',
                                  host: ip,
                                  port: pcPort,
                                  path: '/'),
                              'found'),
                      child: const Text('Connect'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      SearchState.none || SearchState.noWifi => Column(
          key: Key(_search == SearchState.none ? 'search_none' : 'search_no_wifi'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                (_search == SearchState.none ? noPcFoundMessage : noWifiMessage)
                    .title,
                style: theme.textTheme.titleSmall?.copyWith(
                    color: Colors.white, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(
                (_search == SearchState.none ? noPcFoundMessage : noWifiMessage)
                    .body,
                style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  key: const Key('search_again'),
                  style: TextButton.styleFrom(foregroundColor: green),
                  onPressed: _discover,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Search again'),
                ),
                if (_search == SearchState.none)
                  TextButton(
                    key: const Key('search_help'),
                    style: TextButton.styleFrom(foregroundColor: green),
                    onPressed: () => showConnectHelp(context, 'search'),
                    child: const Text('How to fix'),
                  ),
              ],
            ),
          ],
        ),
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: green.withValues(alpha: 0.5)),
      ),
      child: body,
    );
  }

  Widget _errorCard(ThemeData theme, ConnectMessage message) {
    return Container(
      key: const Key('connect_error'),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
      decoration: BoxDecoration(
        color: const Color(0xFF3A1D1D),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.error_outline, color: Color(0xFFFF8A80)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(message.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 34, top: 4, right: 6),
            child: Text(message.body,
                style: const TextStyle(color: Colors.white70)),
          ),
          if (message.showHelp)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('error_help'),
                style:
                    TextButton.styleFrom(foregroundColor: theme.primaryColor),
                onPressed: () => showConnectHelp(context, 'error'),
                child: const Text('How to fix'),
              ),
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }
}
