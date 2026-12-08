import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/ops/ops_config.dart';
import '../../services/ops/ops_service.dart';

class SupportScreen extends StatefulWidget {
  final String trigger;

  const SupportScreen({super.key, this.trigger = 'support_screen'});

  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  static const categories = {
    'bug': 'Bug',
    'idea': 'Idea',
    'other': 'Other',
  };

  String _category = 'bug';
  final _message = TextEditingController();
  final _email = TextEditingController();
  bool _sending = false;
  int _requestId = 0;

  @override
  void dispose() {
    _requestId++;
    _message.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _open(Uri uri) async {
    bool ok;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      Get.snackbar('Error', 'Could not open this link',
          backgroundColor: Colors.red, colorText: Colors.white);
    }
  }

  Future<void> _openEmail() async {
    final version = OpsService.instance?.appVersion ?? '';
    final subject =
        Uri.encodeComponent('${OpsConfig.appName} $version feedback');
    await _open(Uri.parse('mailto:${OpsConfig.supportEmail}?subject=$subject'));
  }

  Future<void> _send() async {
    if (_sending) return;
    final text = _message.text.trim();
    if (text.isEmpty) {
      Get.snackbar('Message needed', 'Please tell us what happened',
          backgroundColor: Colors.orange, colorText: Colors.white);
      return;
    }
    final ops = OpsService.instance;
    if (ops == null) return;
    final id = ++_requestId;
    setState(() => _sending = true);
    final report = ops.buildFeedback(
      category: _category,
      message: text,
      trigger: widget.trigger,
      email: _email.text,
      screen: 'support',
    );
    final outcome = await ops.submitFeedback(report);
    Ops.track('feedback_sent', {
      'trigger': widget.trigger,
      'category': _category,
      'outcome': outcome.name,
    });
    if (!mounted || id != _requestId) return;
    setState(() => _sending = false);
    final primary = Theme.of(context).primaryColor;
    switch (outcome) {
      case FeedbackOutcome.sent:
        Get.back();
        Get.snackbar('Thank you', 'Your feedback was sent.',
            backgroundColor: primary, colorText: Colors.black);
        break;
      case FeedbackOutcome.queued:
        Get.back();
        Get.snackbar('Saved', "Saved, we'll send it when you're online.",
            backgroundColor: primary, colorText: Colors.black);
        break;
      case FeedbackOutcome.rejected:
        Get.snackbar('Could not send', 'Please check your message and email.',
            backgroundColor: Colors.red, colorText: Colors.white);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.primaryColor;
    return Scaffold(
      backgroundColor: theme.canvasColor,
      appBar: AppBar(
        title: Text('Support',
            style: TextStyle(color: primary, fontWeight: FontWeight.bold)),
        backgroundColor: theme.canvasColor,
        iconTheme: IconThemeData(color: primary),
        elevation: 0,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _ContactTile(
              key: const Key('support_whatsapp'),
              icon: Icons.chat_outlined,
              title: 'Chat on WhatsApp',
              subtitle: 'Fastest way to reach us',
              onTap: () => _open(Uri.parse(OpsConfig.whatsappUrl)),
            ),
            const SizedBox(height: 8),
            _ContactTile(
              key: const Key('support_email'),
              icon: Icons.mail_outline,
              title: 'Email us',
              subtitle: OpsConfig.supportEmail,
              onTap: _openEmail,
            ),
            const SizedBox(height: 20),
            Text('Send feedback',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: categories.entries
                  .map((e) => ChoiceChip(
                        key: Key('category_${e.key}'),
                        label: Text(e.value),
                        selected: _category == e.key,
                        selectedColor: primary.withValues(alpha: 0.3),
                        onSelected: (_) => setState(() => _category = e.key),
                      ))
                  .toList(),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('feedback_message'),
              controller: _message,
              maxLines: 5,
              maxLength: 4000,
              decoration: const InputDecoration(
                hintText: 'What happened, or what should we improve?',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('feedback_email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                hintText: 'Your email (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 50,
              child: ElevatedButton(
                key: const Key('feedback_send'),
                onPressed: _sending ? null : _send,
                style: ElevatedButton.styleFrom(
                  backgroundColor: primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: _sending
                    ? const SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.black))
                    : const Text('Send',
                        style: TextStyle(
                            color: Colors.black, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContactTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ContactTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.cardColor,
      borderRadius: BorderRadius.circular(12),
      child: ListTile(
        leading: Icon(icon, color: theme.primaryColor),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
