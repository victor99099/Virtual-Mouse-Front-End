import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../services/connection/pc_link.dart';
import '../../services/ops/ops_service.dart';
import '../LandingScreen/QRScanner.dart';
import '../MainScreen/MainScreen.dart';

enum ReconnectState { idle, trying, failed }

class LostConnectionOverlay extends StatelessWidget {
  const LostConnectionOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        ValueListenableBuilder<bool>(
          valueListenable: PcConnection.lost,
          builder: (context, lost, _) => lost
              ? const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: LostConnectionBanner(),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class LostConnectionBanner extends StatefulWidget {
  const LostConnectionBanner({super.key});

  @override
  State<LostConnectionBanner> createState() => _LostConnectionBannerState();
}

class _LostConnectionBannerState extends State<LostConnectionBanner> {
  ReconnectState _state = ReconnectState.idle;

  Future<void> _reconnect() async {
    final old = PcConnection.current.value;
    if (old == null || _state == ReconnectState.trying) return;
    setState(() => _state = ReconnectState.trying);
    Ops.track('reconnect_tap', {'mode': old.mode ?? ''});
    final link = PcLink(uri: old.uri, method: 'reconnect');
    final ok = await link.greeted;
    if (!ok) {
      if (mounted) setState(() => _state = ReconnectState.failed);
      return;
    }
    PcConnection.adopt(link);
    Get.until((route) => route.isFirst);
    Get.to(() => MainControlScreen(channel: link.channel!));
  }

  void _enterIp() {
    final old = PcConnection.current.value;
    if (old?.channel != null)
      PcConnection.release(old!.channel!, byUser: false);
    Get.until((route) => route.isFirst);
    Get.to(() => const QRScannerScreen(from: 'lost'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trying = _state == ReconnectState.trying;
    final failed = _state == ReconnectState.failed;
    final green = theme.primaryColor;
    return Material(
      key: const Key('lost_connection_banner'),
      color: const Color(0xFF3A1D1D),
      elevation: 6,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.link_off, color: Color(0xFFFF8A80)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Lost connection to your PC',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 34, top: 2),
                child: Text(
                  failed
                      ? 'Still can\'t reach it. Check the desktop app is open and the phone is on the same Wi-Fi, or enter the IP again.'
                      : 'Check the desktop app is open and the phone is on the same Wi-Fi.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: Colors.white70),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('lost_enter_ip'),
                    style: TextButton.styleFrom(foregroundColor: green),
                    onPressed: trying ? null : _enterIp,
                    child: const Text('Enter IP'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    key: const Key('lost_reconnect'),
                    style: FilledButton.styleFrom(
                      backgroundColor: green,
                      foregroundColor: Colors.black,
                      disabledBackgroundColor: green.withValues(alpha: 0.4),
                      disabledForegroundColor: Colors.black54,
                    ),
                    onPressed: trying ? null : _reconnect,
                    child: Text(trying ? 'Reconnecting…' : 'Reconnect'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
