import 'dart:async';
import 'dart:io';

class JsonFileStore {
  final File file;
  String? _latest;
  bool _writing = false;
  Completer<void>? _idle;

  JsonFileStore(this.file);

  String? readSync() {
    try {
      if (file.existsSync()) return file.readAsStringSync();
    } catch (_) {}
    return null;
  }

  Future<void> write(String content) {
    _latest = content;
    if (_writing) return _idle!.future;
    _writing = true;
    _idle = Completer<void>();
    final done = _idle!;
    _drain().whenComplete(() {
      _writing = false;
      done.complete();
    });
    return done.future;
  }

  Future<void> _drain() async {
    while (_latest != null) {
      final content = _latest!;
      _latest = null;
      try {
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(content, flush: true);
        await tmp.rename(file.path);
      } catch (_) {}
    }
  }
}
