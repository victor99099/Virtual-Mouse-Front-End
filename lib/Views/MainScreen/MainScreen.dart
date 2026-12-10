import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:virtualmousemobile/Views/Modes/PointerMode.dart';
import 'package:virtualmousemobile/Views/Modes/PresentationMode.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../Controllers/Ads.dart';
import '../../services/Review.dart';
import '../../services/connection/pc_link.dart';
import '../../push/push_setup.dart';
import '../Support/SupportScreen.dart';
import '../Modes/JoyStickMode.dart';
import '../Modes/TouchPasMode.dart';

class MainControlScreen extends StatefulWidget {
  final WebSocketChannel channel;

  const MainControlScreen({super.key, required this.channel});

  @override
  State<MainControlScreen> createState() => _MainControlScreenState();
}

class _MainControlScreenState extends State<MainControlScreen> {
  bool _isLoaded = false;
  final NativeAdManager _nativeAdManager = NativeAdManager();
  final NativeAdManager2 _nativeAdManager2 = NativeAdManager2();

  @override
  void initState() {
    super.initState();

    // Set orientation first
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]).then((_) {
      // Wait for 1 second before showing UI
      Future.delayed(Duration(seconds: 0), () {
        if (mounted) {
          setState(() {
            _isLoaded = true;
          });
        }
      });
    });
    requestPermission();
    _nativeAdManager.loadNativeAd(() {
      if (mounted) setState(() {});
    });
    _nativeAdManager2.loadNativeAd(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _isLoaded = false;
    _nativeAdManager.disposeAd();
    _nativeAdManager2.disposeAd();
    PcConnection.release(widget.channel, byUser: true);
    widget.channel.sink.close();
    super.dispose();
  }

  Future<void> _openMode(String mode, Widget Function() page) async {
    final link = PcConnection.of(widget.channel);
    link?.enterMode(mode);
    await Get.to(page);
    link?.leaveMode();
    if (!mounted) return;
    Review.onModeListReturned(stillValid: () => mounted);
  }

  @override
  Widget build(BuildContext context) {
    final currentTheme = Theme.of(context);
    if (!_isLoaded) {
      return Scaffold(
        backgroundColor: Colors.black, // Optional: Black screen while waiting
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      backgroundColor: currentTheme.canvasColor,
      appBar: AppBar(
          elevation: 0,
          backgroundColor: Colors.transparent,
          automaticallyImplyLeading: false,
          actions: [
            IconButton(
              key: const Key('support_button'),
              tooltip: 'Support',
              icon: Icon(Icons.support_agent, color: currentTheme.primaryColor),
              onPressed: () => Get.to(() => const SupportScreen()),
            ),
          ],
          title: Center(
            child: Text(
              'Select Mode',
              style: TextStyle(
                  fontSize: 24,
                  color: currentTheme.primaryColor,
                  fontWeight: FontWeight.bold),
            ),
          )),
      body: ListView(
        children: [
          ModeBox(
              key: const ValueKey('mode-touchpad'),
              isPadded: false,
              desc:
                  "Use your phone as a touchpad, just like a laptop touchpad.",
              img: "assets/TouchpadLogo.png",
              name: "Touchpad Mode",
              onTap: () {
                _openMode('touchpad', () => TouchpadModeScreen(channel: widget.channel));
              }),
          ModeBox(
              key: const ValueKey('mode-joystick'),
              isPadded: true,
              desc:
                  "Hold your phone like a gamepad with a joystick, mouse buttons, and a keyboard for control.",
              img: "assets/JoystickLogo.png",
              name: "Joystick Mode",
              onTap: () {
                _openMode('joystick', () => JoystickModeScreen(channel: widget.channel));
              }),
          if (_nativeAdManager.isAdLoaded &&
              _nativeAdManager.nativeAd != null)
            Padding(
              key: const ValueKey('native-ad-1'),
              padding: const EdgeInsets.all(8.0),
              child: Container(
                width: Get.width,
                height: Get.height * 0.15,
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(color: currentTheme.primaryColor, blurRadius: 10),
                  ],
                  color: currentTheme.cardColor,
                  border: Border.all(color: currentTheme.primaryColor),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: AdWidget(ad: _nativeAdManager.nativeAd!),
              ),
            ),
          ModeBox(
              key: const ValueKey('mode-pointer'),
              isPadded: true,
              desc:
                  "Move the cursor using your phone’s gyroscope by pointing it towards the screen.",
              img: "assets/PointerLogo.png",
              name: "Pointer Mode",
              onTap: () {
                _openMode('pointer', () => PointerModeScreen(channel: widget.channel));
              }),
          ModeBox(
              key: const ValueKey('mode-presentation'),
              isPadded: true,
              desc:
                  "Control presentations: start, end, navigate slides, and draw on the screen with undo/redo options.",
              img: "assets/PresentationLogo.png",
              name: "Presentation Mode",
              onTap: () {
                _openMode('presentation', () => PresentationModeScreen(channel: widget.channel));
              }),
          if (_nativeAdManager2.isAdLoaded &&
              _nativeAdManager2.nativeAd != null)
            Padding(
              key: const ValueKey('native-ad-2'),
              padding: const EdgeInsets.all(8.0),
              child: Container(
                width: Get.width,
                height: Get.height * 0.15,
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(color: currentTheme.primaryColor, blurRadius: 10),
                  ],
                  color: currentTheme.cardColor,
                  border: Border.all(color: currentTheme.primaryColor),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: AdWidget(ad: _nativeAdManager2.nativeAd!),
              ),
            ),
        ],
      ),
    );
  }
}

class ModeBox extends StatefulWidget {
  final String name;
  final String desc;
  final String img;
  final bool isPadded;
  final GestureTapCallback onTap;
  const ModeBox(
      {super.key,
      required this.isPadded,
      required this.desc,
      required this.img,
      required this.name,
      required this.onTap});

  @override
  State<ModeBox> createState() => _ModeBoxState();
}

class _ModeBoxState extends State<ModeBox> with SingleTickerProviderStateMixin {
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
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: InkWell(
        onTap: widget.onTap,
        child: Container(
          width: Get.width,
          height: Get.height * 0.15,
          decoration: BoxDecoration(
              boxShadow: [
                BoxShadow(color: currentTheme.primaryColor, blurRadius: 10),
              ],
              color: currentTheme.cardColor,
              border: Border.all(color: currentTheme.primaryColor),
              borderRadius: BorderRadius.circular(10),
              shape: BoxShape.rectangle),
          child: Row(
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
                          currentTheme.primaryColor,
                          currentTheme.primaryColor.withOpacity(0.6),
                          currentTheme.primaryColorLight,
                        ],
                        stops: [0.0, 0.8, 1.0],
                      ).createShader(bounds);
                    },
                    blendMode: BlendMode.srcATop,
                    child: Image.asset(
                      widget.img,
                      width: Get.width * 0.27,
                      height: widget.isPadded
                          ? Get.height * 0.11
                          : Get.height * 0.15,
                    ),
                  );
                },
              ),
              SizedBox(
                width: Get.width * 0.62,
                child: Column(
                  spacing: 5,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      widget.name,
                      style: TextStyle(
                          fontSize: 19,
                          color: currentTheme.primaryColor,
                          fontWeight: FontWeight.bold),
                    ),
                    Text(
                      widget.desc,
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 12,
                        color: currentTheme.primaryColorLight,
                      ),
                    ),
                  ],
                ),
              )
            ],
          ),
        ),
      ),
    );
  }
}
