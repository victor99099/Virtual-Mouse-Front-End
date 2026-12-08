import 'dart:async';
import 'dart:math';

class CoalescingRunner {
  final Future<void> Function() _task;
  final Duration debounce;
  Timer? _timer;
  bool _running = false;
  bool _dirty = false;
  bool _disposed = false;

  CoalescingRunner(this._task, {this.debounce = const Duration(seconds: 1)});

  bool get isRunning => _running;

  void trigger() {
    if (_disposed) return;
    if (_running) {
      _dirty = true;
      return;
    }
    _timer?.cancel();
    _timer = Timer(debounce, _run);
  }

  Future<void> _run() async {
    if (_disposed || _running) return;
    _running = true;
    try {
      await _task();
    } catch (_) {
    } finally {
      _running = false;
      if (_dirty && !_disposed) {
        _dirty = false;
        trigger();
      }
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}

class Backoff {
  final Duration base;
  final Duration max;
  final Random _random;
  int _failures = 0;
  DateTime? _nextAttempt;

  Backoff({
    this.base = const Duration(seconds: 30),
    this.max = const Duration(minutes: 10),
    Random? random,
  }) : _random = random ?? Random();

  int get failures => _failures;

  bool allowed(DateTime now) =>
      _nextAttempt == null || !now.isBefore(_nextAttempt!);

  void success() {
    _failures = 0;
    _nextAttempt = null;
  }

  Duration failure(DateTime now) {
    _failures++;
    final exp = base.inMilliseconds * pow(2, min(_failures - 1, 10)).toInt();
    final capped = min(exp, max.inMilliseconds);
    final jittered = (capped * (0.5 + _random.nextDouble() * 0.5)).round();
    final delay = Duration(milliseconds: jittered);
    _nextAttempt = now.add(delay);
    return delay;
  }
}

class SerialQueue {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }
}
