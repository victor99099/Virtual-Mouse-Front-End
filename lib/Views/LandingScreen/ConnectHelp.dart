import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/connection/pc_address.dart';
import '../../services/ops/ops_service.dart';

class PcAppLink {
  PcAppLink._();

  static Future<void> Function(String text) shareText = _share;
  static Future<bool> Function(Uri uri) openUrl = _open;

  static Future<void> _share(String text) async {
    await SharePlus.instance.share(
      ShareParams(text: text, subject: 'Virtual Mouse for Windows'),
    );
  }

  static Future<bool> _open(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  static Future<void> send(String from) async {
    Ops.track('pc_app_link', {'action': 'share', 'from': from});
    try {
      await shareText(
          'Install Virtual Mouse on this PC to use your phone as its mouse: $pcAppUrl');
    } catch (_) {}
  }

  static Future<void> open(String from) async {
    Ops.track('pc_app_link', {'action': 'open', 'from': from});
    try {
      await openUrl(Uri.parse(pcAppUrl));
    } catch (_) {}
  }
}

class PcAppButtons extends StatelessWidget {
  const PcAppButtons({super.key, required this.from});

  final String from;

  @override
  Widget build(BuildContext context) {
    final green = Theme.of(context).primaryColor;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        FilledButton.icon(
          key: Key('pc_app_share_$from'),
          style: FilledButton.styleFrom(
            backgroundColor: green,
            foregroundColor: Colors.black,
          ),
          onPressed: () => PcAppLink.send(from),
          icon: const Icon(Icons.send_to_mobile, size: 18),
          label: const Text('Send link to my PC'),
        ),
        TextButton(
          key: Key('pc_app_open_$from'),
          style: TextButton.styleFrom(foregroundColor: green),
          onPressed: () => PcAppLink.open(from),
          child: const Text('Open download page'),
        ),
      ],
    );
  }
}

Future<void> showConnectHelp(BuildContext context, String from) {
  Ops.track('help_open', {'from': from});
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => const ConnectHelpSheet(),
  );
}

class ConnectHelpSheet extends StatelessWidget {
  const ConnectHelpSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final green = theme.primaryColor;
    Widget step(int n, String title, String body, [Widget? extra]) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: green,
              child: Text('$n',
                  style: const TextStyle(
                      color: Colors.black, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(body,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: Colors.white70)),
                  if (extra != null) ...[const SizedBox(height: 6), extra],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      key: const Key('connect_help_sheet'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Can\'t connect?',
              style: theme.textTheme.headlineSmall
                  ?.copyWith(color: green, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          step(
            1,
            'Install Virtual Mouse on your PC',
            'Your phone needs the free Virtual Mouse app on a Windows 10 or 11 PC. Install it from virtual-mouse.deebugs.com.',
            const PcAppButtons(from: 'help'),
          ),
          step(
            2,
            'Open it on the PC',
            'It shows a QR code and "Your IP". Keep it open while you use your phone.',
          ),
          step(
            3,
            'Use the same Wi-Fi',
            'Connect your phone and PC to the same Wi-Fi. Mobile data and guest Wi-Fi can\'t reach your PC. A PC on a network cable works if it uses the same router.',
          ),
          step(
            4,
            'Allow it through Windows Firewall',
            '$firewallTip Missed it? On the PC, search "Allow an app through Windows Firewall", press Change settings, find Node.js JavaScript Runtime and tick Private and Public.',
          ),
          step(
            5,
            'Turn off VPN',
            'A VPN on the phone or PC can block the connection. Turn it off, then try again.',
          ),
        ],
      ),
    );
  }
}
