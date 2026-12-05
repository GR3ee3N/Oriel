// Chapters of the playing version. A server lists one set of chapters per
// item, and may say which version their times belong to.

import 'package:oriel_media/oriel_media.dart';

class ChapterMark {
  const ChapterMark({required this.n, this.title, required this.start, this.thumb});

  /// 1-based, in time order.
  final int n;

  /// The chapter's own title; null for none or a generic "Chapter 3".
  final String? title;

  /// Seconds.
  final double start;
  final ArtRef? thumb;
}

// Titles that only number the chapter, in the languages servers use.
final _generic = RegExp(r'^\s*(chapter|kapitel|chapitre|capitolo|cap[ií]tulo|hoofdstuk|scene|szene)\s*\d+\s*$', caseSensitive: false);

/// Chapters for version [index] of [item], sorted and checked; none when
/// they belong to another version or can't be told apart from one.
List<ChapterMark> chaptersFor(Item item, int index) {
  final list = item.chapters ?? const <Chapter>[];
  final versions = item.versions ?? const <Version>[];
  if (list.isEmpty || index < 0 || index >= versions.length) return const [];
  final version = versions[index];
  final owners = {for (final c in list) if (c.version != null && c.version!.isNotEmpty) c.version!};
  if (owners.isNotEmpty ? !owners.contains(version.id) : versions.length > 1) return const [];
  final length = (version.duration ?? item.duration)?.toDouble();
  final seen = <double>{};
  final marks = [
    for (final c in list)
      if (owners.isEmpty || c.version == version.id)
        (
          title: switch (c.title?.trim()) {
            final t? when t.isNotEmpty && !_generic.hasMatch(t) => t,
            _ => null,
          },
          start: c.start / 1000,
          thumb: c.image,
        ),
  ].where((c) => c.start >= 0 && (length == null || c.start < length / 1000)).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final out = <ChapterMark>[];
  for (final c in marks) {
    if (!seen.add(c.start)) continue;
    out.add(ChapterMark(n: out.length + 1, title: c.title, start: c.start, thumb: c.thumb));
  }
  return out;
}

/// Index of the chapter playing at [seconds], or -1 before the first. The
/// player reports whole seconds, so a chapter counts from the second it starts in.
int currentChapter(List<ChapterMark> list, double seconds) {
  var at = -1;
  for (var i = 0; i < list.length && list[i].start.floor() <= seconds; i++) {
    at = i;
  }
  return at;
}
