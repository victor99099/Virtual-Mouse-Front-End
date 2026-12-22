import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../Views/LandingScreen/QRScanner.dart';
import '../Views/Support/SupportScreen.dart';
import '../services/connection/pc_link.dart';
import 'push_links.dart';

bool get _connected =>
    PcConnection.current.value?.state.value == LinkState.connected;

Future<void> _navigatorReady() async {
  for (var i = 0; i < 20 && Get.key.currentState == null; i++) {
    await SchedulerBinding.instance.endOfFrame;
  }
}

Future<void> openPushLink(String link) async {
  final target = parsePushLink(link);
  if (target.kind == PushLinkKind.web) {
    await launchUrl(target.uri!, mode: LaunchMode.externalApplication);
    return;
  }
  await _navigatorReady();
  if (Get.key.currentState == null) return;
  if (_connected) {
    if (target.kind == PushLinkKind.support) Get.to(() => const SupportScreen());
    return;
  }
  Get.until((route) => route.isFirst);
  if (target.kind == PushLinkKind.support) Get.to(() => const SupportScreen());
  if (target.kind == PushLinkKind.connect) Get.to(() => const QRScannerScreen(from: 'push'));
}
