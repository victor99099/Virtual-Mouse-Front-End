import 'dart:convert';

import 'json_file_store.dart';

class OpsEvent {
  final String name;
  final DateTime at;
  final Map<String, dynamic> props;

  OpsEvent(this.name, this.at, [Map<String, dynamic>? props])
      : props = props ?? const {};

  Map<String, dynamic> toJson() => {
        'name': name,
        'at': at.toUtc().toIso8601String(),
        'props': props,
      };

  factory OpsEvent.fromJson(Map<String, dynamic> json) => OpsEvent(
        json['name'] as String,
        DateTime.parse(json['at'] as String),
        Map<String, dynamic>.from((json['props'] as Map?) ?? const {}),
      );
}

class EventBuffer {
  static const int maxEvents = 500;
  static const int maxBatch = 50;
  static const int maxPropsBytes = 2048;
  static const int maxRecent = 20;

  final JsonFileStore _bufferStore;
  final JsonFileStore _recentStore;
  final DateTime Function() _now;
  late List<OpsEvent> _events;
  late List<OpsEvent> _recent;

  EventBuffer(this._bufferStore, this._recentStore, {DateTime Function()? now})
      : _now = now ?? DateTime.now {
    _events = _load(_bufferStore);
    _recent = _load(_recentStore);
  }

  List<OpsEvent> _load(JsonFileStore store) {
    final raw = store.readSync();
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => OpsEvent.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _save() async {
    await Future.wait([
      _bufferStore.write(jsonEncode(_events.map((e) => e.toJson()).toList())),
      _recentStore.write(jsonEncode(_recent.map((e) => e.toJson()).toList())),
    ]);
  }

  int get length => _events.length;

  List<OpsEvent> get recent => List.unmodifiable(_recent);

  Future<void> add(String name, [Map<String, dynamic>? props]) async {
    var safe = props ?? const <String, dynamic>{};
    try {
      if (utf8.encode(jsonEncode(safe)).length > maxPropsBytes) safe = const {};
    } catch (_) {
      safe = const {};
    }
    final event = OpsEvent(name, _now().toUtc(), Map<String, dynamic>.from(safe));
    _events.add(event);
    while (_events.length > maxEvents) {
      _events.removeAt(0);
    }
    _recent.add(event);
    while (_recent.length > maxRecent) {
      _recent.removeAt(0);
    }
    await _save();
  }

  List<OpsEvent> peekBatch() => _events.take(maxBatch).toList();

  Future<void> removeFirst(int count) async {
    _events = _events.skip(count).toList();
    await _save();
  }
}
