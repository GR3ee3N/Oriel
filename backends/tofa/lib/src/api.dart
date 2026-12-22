// Cached reads and artwork URL resolution for a Tofa server.

import 'dart:math';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import 'client.dart';

/// Files the server takes in one progress request.
const _progressBatch = 500;

/// Cache a read on [server] by [key]; drop on failure.
Future<T> cached<T>(Server server, String key, Future<T> Function() load) => server.cache.cached(key, load);

/// Cached GET to `/api/v1<path>` on [server].
Future<dynamic> get(Server server, String path, [Params params = const {}]) =>
    cached(server, '${server.id}/${server.profile ?? ''}/${withQueryParams(path, params)}', () => server.get(path, params));

/// The profile's progress in [files], by file id. A page still opens when this
/// fails: it shows no progress, and the next read asks again.
Future<Map<String, Json>> progress(Server server, List<String> files) async {
  if (files.isEmpty) return const {};
  final ids = files.toSet().toList()..sort();
  try {
    return await cached(server, '${server.id}/${server.profile ?? ''}/progress/${ids.join(',')}', () async {
      final out = <String, Json>{};
      for (var i = 0; i < ids.length; i += _progressBatch) {
        final batch = ids.sublist(i, min(i + _progressBatch, ids.length));
        final r = await server.send('POST', '/media/progress/batch', body: {'media_file_ids': batch}) as Map;
        for (final p in jsonList(r['items'])) {
          if (p['media_file_id'] case final String id) out[id] = p;
        }
      }
      return out;
    });
  } catch (e) {
    debug('tofa: progress: $e');
    return const {};
  }
}

/// Turn a Tofa artwork path or URL into an [ArtRef], or null when absent.
ArtRef? art(Object? path) => path is String && path.isNotEmpty ? ArtRef(path) : null;

/// Resolve [ref] into a [UrlImage] at [w]×[h]. Tofa stores cached artwork under
/// `/cache/<rel_path>` (and redirects `/api/v1/artwork/{id}/{kind}` there); both
/// support `?w=&h=` resizing. Tofa has no server-side blur parameter, so [blur]
/// is forwarded on [UrlImage] for client-side blurring.
ImageSource? imageSource(Server server, ArtRef ref, int w, int h, {bool blur = false}) {
  final raw = ref.path;
  if (raw.isEmpty) return null;
  final target = raw.startsWith('http://') || raw.startsWith('https://') || raw.startsWith('/') ? raw : '/cache/$raw';
  final resolved = Uri.parse('${server.address}/').resolve(target);
  final ownOrigin = server.sameOrigin(resolved);
  final resizable = resolved.path.startsWith('/cache/') || resolved.path.contains('/artwork/');
  final uri = ownOrigin && resizable
      ? withQueryParams(resolved.toString(), {if (w > 0) 'w': w, if (h > 0) 'h': h})
      : resolved;
  return UrlImage(
    uri.toString(),
    headers: ownOrigin ? server.mediaHeaders : null,
    blur: blur,
  );
}
