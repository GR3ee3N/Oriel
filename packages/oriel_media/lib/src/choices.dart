// Track choices for servers that don't keep them: chosen on this box, used
// the next time a title plays until the app closes.

import 'model.dart';

enum TrackKind { audio, subtitle }

class TrackChoices {
  final _chosen = <String, ({int? audio, int? subtitle})>{};

  /// Forget all saved track choices, e.g. on profile switch or sign-out.
  void clear() => _chosen.clear();

  /// Remember [id] as the [kind] of [item]'s version.
  void save(Item item, int version, TrackKind kind, int id) {
    final versions = item.versions ?? const [];
    if (version >= versions.length) return;
    final key = '${item.id}/${versions[version].id}';
    final was = _chosen[key];
    _chosen[key] = kind == TrackKind.audio ? (audio: id, subtitle: was?.subtitle) : (audio: was?.audio, subtitle: id);
  }

  /// [item] with the tracks chosen on this box selected.
  Item apply(Item item) {
    final versions = item.versions;
    if (versions == null || !versions.any((v) => _chosen.containsKey('${item.id}/${v.id}'))) return item;
    return item.copyWith(versions: [
      for (final v in versions)
        switch (_chosen['${item.id}/${v.id}']) {
          null => v,
          final c => v.copyWith(
              audio: c.audio == null ? null : [for (final a in v.audio ?? const <AudioStream>[]) a.withSelected(a.id == c.audio)],
              subtitles: c.subtitle == null ? null : [for (final s in v.subtitles ?? const <SubtitleStream>[]) s.withSelected(s.id == c.subtitle)],
            ),
        },
    ]);
  }
}
