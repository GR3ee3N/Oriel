// Focused-item information above rows on Home and a library's Recommended
// view. Changes wait for focus to settle, the title logo and the backdrop,
// so the information and backdrop change together and stay out of row
// animation.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../format.dart';
import '../session.dart';
import '../spoilers.dart';
import 'backdrop.dart';
import 'image.dart';
import 'info.dart';

// Longest wait for slow artwork; the backdrop follows when it arrives.
const _backdropWait = 1000;

class HeroState {
  const HeroState({required this.item, this.logo, this.full, this.colors, this.late = false});
  final Item item;
  final ImageSource? logo;

  /// Full item with streams, for HDR and audio badges.
  final Item? full;

  /// Corner colours prepared for this hero's backdrop.
  final Corners? colors;

  /// Badges arrived after the rest and fade in.
  final bool late;
}

ArtRef? backdropOf(Item? item) => item?.kind == Kind.episode ? (item!.art.showBackdrop ?? item.art.backdrop) : item?.art.backdrop;

/// [onFirst] runs once the first item is shown, e.g. to release the splash.
class HeroModel extends ValueNotifier<HeroState?> {
  HeroModel([this.onFirst]) : super(null);
  final void Function(Item item)? onFirst;
  Item? _wanted;
  Timer? _timer;
  bool _disposed = false;

  // A season's own metadata rarely has a summary, so seasons use their show's.
  Future<Item?> _fullOf(Item item) =>
      session.provider.item(item.kind == Kind.season ? (item.show?.id ?? item.id) : item.id).then<Item?>((v) => v).catchError((Object _) => null);

  /// Show [item] after focus settles; [around] are neighbours to fetch ahead.
  void show(Item item, [List<Item> around = const []]) {
    if (_disposed) return;
    _wanted = item;
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: value != null ? 300 : 0), () async {
      if (_disposed) return;
      final first = value == null;
      final art = backdropOf(item);
      final summaryColors = item.art.colors;
      final pending = _fullOf(item);
      final ImageSource? logo;
      final Item? full;
      final Corners? colors;
      if (summaryColors != null) {
        final (l, f, _) = await (
          logoReady(item),
          within(pending, 350),
          within(prepareBackdrop(art, summaryColors), _backdropWait),
        ).wait;
        logo = l;
        full = f;
        colors = summaryColors;
      } else {
        final (l, f) = await (logoReady(item), within(pending, 350)).wait;
        if (_disposed || _wanted != item) return;
        logo = l;
        full = f;
        colors = full?.art.colors;
        await within(prepareBackdrop(art, colors), _backdropWait);
      }
      if (_disposed || _wanted != item) return;
      value = HeroState(item: item, logo: logo, full: full, colors: colors);
      if (full == null) {
        pending.then((f) {
          if (_disposed) return;
          final h = value;
          if (f != null && h?.item == item) {
            value = HeroState(item: item, logo: h!.logo, full: f, colors: h.colors, late: true);
          }
        });
      }
      // Cache neighbouring metadata for the next focus move; entries last one minute.
      for (final m in around) {
        _fullOf(m);
      }
      if (first) onFirst?.call(item);
    });
  }

  ArtRef? get art => backdropOf(value?.item);
  Corners? get colors => value?.colors;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// The hero's item information uses the show's title for episodes and seasons.
class HeroInfo extends StatelessWidget {
  const HeroInfo({super.key, required this.hero, this.compact = false});
  final HeroModel hero;
  final bool compact;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: hero,
        builder: (context, h, _) {
          if (h == null) return const SizedBox.shrink();
          final ratings = h.item.ratings.isNotEmpty ? h.item.ratings : (h.full?.id == h.item.id ? h.full!.ratings : const <Rating>[]);
          return Info(
            item: h.item,
            logo: h.logo,
            title: tileTitle(h.item),
            meta: metaFor(h.item, true, ratings),
            badges: h.full != null ? badges(h.full) : const [],
            badgesLate: h.late,
            summary: episodeText(h.item, (h.item.summary?.isNotEmpty ?? false) ? h.item.summary : h.full?.summary),
            hero: true,
            compact: compact,
          );
        },
      );
}

/// Neighbours of [item] in [items] worth fetching before focus reaches them.
List<Item> neighbours(List<Item> items, Item item) {
  final at = items.indexOf(item);
  return [...items.skip(at + 1).take(2), ...items.sublist(at - 2 < 0 ? 0 : at - 2, at < 0 ? 0 : at)];
}
