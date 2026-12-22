import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../Support/SupportScreen.dart';
import '../Widgets/ExitDialog.dart';
import 'ConnectHelp.dart';
import 'QRScanner.dart';

class LandingPage extends StatefulWidget {
  const LandingPage({super.key});

  @override
  State<LandingPage> createState() => _LandingPageState();
}

class _LandingPageState extends State<LandingPage>
    with SingleTickerProviderStateMixin {
  RxBool isChecked = true.obs;
  late AnimationController _controller;
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentTheme = Theme.of(context);
    final green = currentTheme.primaryColor;
    return ExitGuard(
      child: Scaffold(
        backgroundColor: currentTheme.canvasColor,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: IntrinsicHeight(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                    child: Column(
                      children: [
                        AnimatedBuilder(
                          animation: _controller,
                          builder: (context, child) {
                            return ShaderMask(
                              shaderCallback: (bounds) {
                                return RadialGradient(
                                  center: Alignment.center,
                                  radius: 0 + (_controller.value * 1),
                                  colors: [
                                    green,
                                    green.withValues(alpha: 0.5),
                                    green.withValues(alpha: 0.1),
                                  ],
                                  stops: const [0.0, 0.5, 1.0],
                                ).createShader(bounds);
                              },
                              blendMode: BlendMode.srcATop,
                              child: Image.asset(
                                "assets/mouseLogo.png",
                                width: Get.width * 0.5,
                                height: Get.height * 0.22,
                              ),
                            );
                          },
                        ),
                        Text(
                          "Welcome To Virtual Mouse",
                          style: TextStyle(
                              fontSize: 24,
                              color: green,
                              fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 16),
                        const SetupSteps(),
                        const SizedBox(height: 20),
                        Obx(
                          () => SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                                key: const Key('landing_connect'),
                                style: ButtonStyle(
                                    backgroundColor: WidgetStatePropertyAll(
                                        currentTheme.cardColor),
                                    elevation: WidgetStatePropertyAll(
                                        isChecked.value ? 4 : 0),
                                    shadowColor: WidgetStatePropertyAll(
                                        isChecked.value ? green : Colors.grey),
                                    shape: WidgetStatePropertyAll(
                                        RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            side: BorderSide(
                                                color: isChecked.value
                                                    ? green
                                                    : Colors.grey,
                                                width: 2)))),
                                onPressed: () async {
                                  if (isChecked.value) {
                                    Get.to(() => const QRScannerScreen());
                                  } else {
                                    Get.snackbar("Info",
                                        "Please check that you have read Privacy & Policy and Terms of use");
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(16.0),
                                  child: Text(
                                    "Connect to PC",
                                    style: TextStyle(
                                        fontSize: 18,
                                        color: isChecked.value
                                            ? green
                                            : Colors.grey,
                                        fontWeight: FontWeight.bold),
                                  ),
                                )),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: TermsAndPrivacyRow(
                            isChecked: isChecked,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          key: const Key('landing_support'),
                          onPressed: () => Get.to(() => const SupportScreen()),
                          icon: Icon(Icons.support_agent, color: green, size: 20),
                          label: Text(
                            "Support",
                            style: TextStyle(
                                fontSize: 14,
                                color: green,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                        Text(
                          "Powered By Wahab",
                          style: TextStyle(
                              fontSize: 14,
                              color: green,
                              fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SetupSteps extends StatelessWidget {
  const SetupSteps({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final green = theme.primaryColor;
    Widget step(int n, String text, [Widget? extra]) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 11,
                backgroundColor: green,
                child: Text('$n',
                    style: const TextStyle(
                        color: Colors.black,
                        fontSize: 12,
                        fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 14, height: 1.3)),
                    if (extra != null) extra,
                  ],
                ),
              ),
            ],
          ),
        );
    return Container(
      key: const Key('setup_steps'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: green.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Before you connect',
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: green, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          step(
            1,
            'Install the free Virtual Mouse app on your Windows PC and open it.',
            const PcAppButtons(from: 'landing'),
          ),
          step(2, 'Put your phone and PC on the same Wi-Fi.'),
          step(3, 'Tap Connect to PC. We find your PC for you.'),
        ],
      ),
    );
  }
}

class TermsAndPrivacyRow extends StatefulWidget {
  final RxBool isChecked;
  TermsAndPrivacyRow({super.key, required this.isChecked});
  @override
  _TermsAndPrivacyRowState createState() => _TermsAndPrivacyRowState();
}

class _TermsAndPrivacyRowState extends State<TermsAndPrivacyRow> {
  void _launchUrl(String url) async {
    if (await canLaunch(url)) {
      await launch(url);
    } else {
      throw 'Could not launch $url';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: Get.width * 0.02,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: Get.width * 0.08,
          height: Get.width * 0.08,
          child: Checkbox(
            value: widget.isChecked.value,
            checkColor: Theme.of(context).cardColor,
            side: BorderSide(color: Theme.of(context).cardColor),
            fillColor: WidgetStatePropertyAll(Theme.of(context).primaryColor),
            onChanged: (value) {
              setState(() {
                widget.isChecked.value = value ?? false;
              });
            },
          ),
        ),
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.start,
            crossAxisAlignment: WrapCrossAlignment.start,
            children: [
              Text(
                'I agree to the ',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
              GestureDetector(
                onTap: () => _launchUrl(
                    'https://virtual-mouse-deebugs.web.app/privacy-policy'),
                child: Text(
                  'Privacy Policy',
                  style: TextStyle(
                    color: Theme.of(context).primaryColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                ' and the ',
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
              GestureDetector(
                onTap: () => _launchUrl(
                    'https://virtual-mouse-deebugs.web.app/terms-of-use'),
                child: Text(
                  'Terms of Use',
                  style: TextStyle(
                    color: Theme.of(context).primaryColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                '.',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
