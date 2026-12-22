import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../ops/ops_service.dart';

typedef ChannelFactory = WebSocketChannel Function(Uri uri);
typedef EventSink = void Function(String name, Map<String, dynamic> props);

enum LinkState { connecting, connected, failed, lost, closed }

WebSocketChannel ioChannel(Uri uri) =>
    IOWebSocketChannel.connect(uri, pingInterval: const Duration(seconds: 5));

void opsEvent(String name, Map<String, dynamic> props) {
  Ops.track(name, props);
}

String failureReason(Object? error) {
  final text = (error ?? '').toString().toLowerCase();
  if (text.contains('refused')) return 'refused';
  if (text.contains('timed out') || text.contains('timeout')) return 'timeout';
  if (text.contains('unreachable') || text.contains('no route'))
    return 'unreachable';
  if (text.contains('host lookup') || text.contains('failed host'))
    return 'bad_host';
  if (text.contains('network is down') || text.contains('network'))
    return 'network';
  if (text.contains('not upgraded')) return 'not_pc_app';
  return 'error';
}

class PcLink {
  PcLink({
    required this.uri,
    required this.method,
    ChannelFactory? factory,
    EventSink? events,
    DateTime Function()? now,
    this.greetTimeout = const Duration(seconds: 5),
    this.extra = const {},
  })  : _events = events ?? opsEvent,
        _now = now ?? DateTime.now {
    _startedAt = _now();
    try {
      channel = (factory ?? ioChannel)(uri);
    } catch (e) {
      _fail(failureReason(e));
      return;
    }
    _sub = channel!.stream.listen(
      _onMessage,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
    _timer = Timer(greetTimeout, () {
      if (state.value == LinkState.connecting) _fail('no_answer');
    });
  }

  final Uri uri;
  final String method;
  final Duration greetTimeout;
  final Map<String, dynamic> extra;
  final EventSink _events;
  final DateTime Function() _now;

  WebSocketChannel? channel;
  final ValueNotifier<LinkState> state = ValueNotifier(LinkState.connecting);
  final Completer<bool> _greeted = Completer<bool>();
  StreamSubscription<dynamic>? _sub;
  Timer? _timer;
  late final DateTime _startedAt;
  DateTime? _connectedAt;
  String? mode;
  String? failure;
  bool _released = false;

  Future<bool> get greeted => _greeted.future;

  int _seconds(DateTime from) => _now().difference(from).inSeconds;

  void _onMessage(dynamic _) {
    if (state.value != LinkState.connecting) return;
    _timer?.cancel();
    _connectedAt = _now();
    state.value = LinkState.connected;
    _events('connect_success', {
      'method': method,
      'ms': _now().difference(_startedAt).inMilliseconds,
      ...extra,
    });
    if (!_greeted.isCompleted) _greeted.complete(true);
  }

  void _onError(Object error) {
    if (state.value == LinkState.connecting) {
      _fail(failureReason(error));
    } else if (state.value == LinkState.connected) {
      _lose(failureReason(error));
    }
  }

  void _onDone() {
    if (state.value == LinkState.connecting) {
      _fail(failureReason(channel?.closeReason ?? 'closed'));
    } else if (state.value == LinkState.connected) {
      _lose('closed');
    }
  }

  void _fail(String reason) {
    if (state.value != LinkState.connecting) return;
    _timer?.cancel();
    failure = reason;
    state.value = LinkState.failed;
    _events('connect_failure', {'method': method, 'reason': reason, ...extra});
    if (!_greeted.isCompleted) _greeted.complete(false);
    _closeQuietly();
  }

  void _lose(String reason) {
    if (_released) return;
    state.value = LinkState.lost;
    _events('connection_lost', {
      'reason': reason,
      'after_s': _seconds(_connectedAt ?? _startedAt),
      if (mode != null) 'mode': mode,
    });
  }

  void enterMode(String name) {
    mode = name;
    _events('mode_open', {'mode': name});
  }

  void leaveMode() {
    mode = null;
  }

  void release({required bool byUser}) {
    if (_released) return;
    _released = true;
    _timer?.cancel();
    if (byUser && state.value == LinkState.connected) {
      _events('disconnect', {'after_s': _seconds(_connectedAt ?? _startedAt)});
    }
    if (state.value != LinkState.lost && state.value != LinkState.failed) {
      state.value = LinkState.closed;
    }
    _closeQuietly();
  }

  void _closeQuietly() {
    try {
      unawaited(_sub?.cancel() ?? Future<void>.value());
    } catch (_) {}
    try {
      unawaited(channel?.sink.close() ?? Future<void>.value());
    } catch (_) {}
  }
}

class PcConnection {
  PcConnection._();

  static final ValueNotifier<PcLink?> current = ValueNotifier(null);
  static final ValueNotifier<bool> lost = ValueNotifier(false);
  static VoidCallback? _detach;

  static void adopt(PcLink link) {
    final old = current.value;
    if (old != null && !identical(old, link)) old.release(byUser: false);
    _detach?.call();
    void listener() => lost.value = _broken(link.state.value);
    link.state.addListener(listener);
    _detach = () => link.state.removeListener(listener);
    current.value = link;
    lost.value = _broken(link.state.value);
  }

  static bool _broken(LinkState s) =>
      s == LinkState.lost || s == LinkState.failed;

  static PcLink? of(WebSocketChannel channel) {
    final link = current.value;
    return link != null && identical(link.channel, channel) ? link : null;
  }

  static void release(WebSocketChannel channel, {required bool byUser}) {
    final link = of(channel);
    if (link == null) return;
    link.release(byUser: byUser);
    _detach?.call();
    _detach = null;
    void clear() {
      if (!identical(current.value, link)) return;
      current.value = null;
      lost.value = false;
    }

    final binding = SchedulerBinding.instance;
    final phase = binding.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      clear();
    } else {
      binding.addPostFrameCallback((_) => clear());
      binding.scheduleFrame();
    }
  }
}
