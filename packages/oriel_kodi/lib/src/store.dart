// The embedder makes files in the add-on's data folder readable only by their
// owner. The settings file holds account tokens.

import 'dart:convert';
import 'dart:io';

import 'log.dart';

/// The add-on's data folder, which the add-on passes in.
final String dataDir = Platform.environment['ORIEL_DATA'] ?? Directory.current.path;

class Store {
  Store(this._file);
  static final instance = Store(File('$dataDir/store.json'));
  static const _schemaVersion = 1;

  final File _file;
  Map<String, Object?>? _data;
  Future<void> _last = Future.value();

  Future<Map<String, Object?>> _read() async {
    if (_data != null) return _data!;
    try {
      final saved = jsonDecode(utf8.decode(await _file.readAsBytes()));
      if (saved case {'schemaVersion': int version, 'settings': Map<String, dynamic> settings} when version == _schemaVersion) {
        return _data = settings;
      }
      log('store: unsupported settings format, resetting');
    } on PathNotFoundException {
      // First launch.
    } on FormatException {
      // An unreadable JSON document gets fresh settings too.
      log('store: unreadable settings file, resetting');
    }
    return _write({});
  }

  Future<Map<String, Object?>> _write(Map<String, Object?> settings) async {
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({'schemaVersion': _schemaVersion, 'settings': settings}), flush: true);
    await tmp.rename(_file.path);
    return _data = settings;
  }

  // The first read can replace the file. Queue it with writes.
  Future<T> _inOrder<T>(Future<T> Function() operation) {
    final done = _last.then((_) => operation());
    _last = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  Future<Map<String, Object?>> load() => _inOrder(() async => Map.of(await _read()));

  /// Merge settings. A null value deletes the key.
  Future<void> save(Map<String, Object?> changes) => _inOrder(() async {
        final data = {...await _read(), ...changes}..removeWhere((_, v) => v == null);
        await _write(data);
      });
}

/// The app's saved settings.
Store store = Store.instance;
