import 'dart:async';
import 'dart:io';

class FileLock {
  final File file;
  final Duration stale;
  final Duration poll;

  FileLock(
    this.file, {
    this.stale = const Duration(seconds: 10),
    this.poll = const Duration(milliseconds: 25),
  });

  Future<bool> acquire({Duration wait = Duration.zero}) async {
    final deadline = DateTime.now().add(wait);
    while (true) {
      if (_tryCreate()) return true;
      _breakIfStale();
      if (_tryCreate()) return true;
      if (!DateTime.now().isBefore(deadline)) return false;
      await Future<void>.delayed(poll);
    }
  }

  void release() {
    try {
      file.deleteSync();
    } catch (_) {}
  }

  Future<T> synchronized<T>(
    Future<T> Function() task, {
    Duration wait = const Duration(seconds: 3),
  }) async {
    final held = await acquire(wait: wait);
    try {
      return await task();
    } finally {
      if (held) release();
    }
  }

  bool _tryCreate() {
    try {
      file.createSync(exclusive: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _breakIfStale() {
    try {
      final age = DateTime.now().difference(file.lastModifiedSync());
      if (age > stale) file.deleteSync();
    } catch (_) {}
  }
}
