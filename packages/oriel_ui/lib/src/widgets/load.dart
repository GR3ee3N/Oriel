// Server data a screen shows, loaded again whenever browse data changes.

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../data.dart';
import '../session.dart';
import 'info.dart';

/// [fetch]'s result, fetched now and after each change to browse data. The
/// last value stays while a reload runs, so the screen doesn't flash.
class Load<T> extends ChangeNotifier {
  Load(this.fetch, {bool reload = true}) {
    if (reload) dataVersion.addListener(this.reload);
    _watching = reload;
    this.reload();
  }

  final Future<T> Function() fetch;
  late final bool _watching;
  T? value;
  Object? error;
  bool loading = false;
  int _request = 0;
  bool _disposed = false;

  Future<void> reload() async {
    if (_disposed) return;
    final n = ++_request;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final v = await fetch();
      if (n != _request || _disposed) return;
      value = v;
    } catch (e) {
      log('load: $e');
      if (n != _request || _disposed) return;
      error = e;
    }
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_watching) dataVersion.removeListener(reload);
    super.dispose();
  }
}

/// The item with the given id and, with [logo], its title logo once that has
/// loaded. A missing item is an error, so the page offers Try again.
Load<({Item item, ImageSource? logo})> loadItem(String id, {bool logo = false}) => Load(() async {
      final item = await session.provider.item(id);
      if (item == null) throw StateError('no metadata for $id');
      return (item: item, logo: logo ? await logoReady(item) : null);
    });
