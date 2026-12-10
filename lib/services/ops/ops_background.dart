import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'ops_service.dart';

const String opsFlushUniqueName = 'ops_event_flush';
const String opsFlushTaskName = 'ops_event_flush_task';

abstract class OpsFlushScheduler {
  Future<void> schedule();
  Future<void> cancel();
}

class WorkmanagerFlushScheduler implements OpsFlushScheduler {
  const WorkmanagerFlushScheduler();

  @override
  Future<void> schedule() => Workmanager().registerOneOffTask(
        opsFlushUniqueName,
        opsFlushTaskName,
        initialDelay: const Duration(seconds: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.replace,
        backoffPolicy: BackoffPolicy.exponential,
        backoffPolicyDelay: const Duration(seconds: 30),
      );

  @override
  Future<void> cancel() =>
      Workmanager().cancelByUniqueName(opsFlushUniqueName);
}

class OpsBackground {
  final OpsFlushScheduler scheduler;
  final bool enabled;

  OpsBackground({OpsFlushScheduler? scheduler, bool? enabled})
      : scheduler = scheduler ?? const WorkmanagerFlushScheduler(),
        enabled = enabled ?? Platform.isAndroid;

  static OpsBackground instance = OpsBackground();

  Future<void> onLifecycle(AppLifecycleState state) async {
    if (!enabled) return;
    try {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        await scheduler.schedule();
      } else if (state == AppLifecycleState.resumed) {
        await scheduler.cancel();
      }
    } catch (_) {}
  }

  static Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      await Workmanager().initialize(opsCallbackDispatcher);
    } catch (_) {}
  }
}

Future<bool> runOpsFlushTask(
  String task,
  Future<OpsService> Function() obtain, {
  bool disposeAfter = true,
}) async {
  if (task != opsFlushTaskName) return true;
  OpsService? service;
  try {
    service = await obtain();
    return await service.drain();
  } catch (_) {
    return false;
  } finally {
    if (disposeAfter) service?.dispose();
  }
}

@pragma('vm:entry-point')
void opsCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) {
    final running = OpsService.instance;
    if (running != null) {
      return runOpsFlushTask(task, () async => running, disposeAfter: false);
    }
    return runOpsFlushTask(task, () => OpsService.create(loadMeta: false));
  });
}
