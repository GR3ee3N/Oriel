// Artwork tiles with captions, progress, watched and unwatched-count marks.

import 'package:flutter/widgets.dart' hide Icon, Route, Page, Hero, Text;
import 'package:oriel_media/oriel_media.dart' hide Row;

import '../actions.dart';
import '../format.dart';
import '../nav.dart';
import '../servers.dart';
import '../spoilers.dart';
import '../theme.dart';
import 'image.dart';
import 'icon.dart';
import 'text.dart';

enum TileShape { poster, wide }

const tileSizes = {TileShape.poster: Size(220, 330), TileShape.wide: Size(400, 225)};

/// Posters for portrait tiles, including the show's poster for episodes.
/// Wide tiles use episode stills or item artwork.
ArtRef? _tileImage(Item item, TileShape shape) {
  final art = item.art;
  if (shape == TileShape.wide) return item.kind == Kind.episode ? (art.image ?? art.backdrop) : (art.backdrop ?? art.image);
  if (item.kind == Kind.episode) return art.showImage ?? art.seasonImage ?? art.image;
  if (item.kind == Kind.season) return art.image ?? art.showImage;
  return art.image;
}

ImageSource? tileImageUrl(Item item, TileShape shape) {
  final path = _tileImage(item, shape);
  final size = tileSizes[shape]!;
  return path == null
      ? null
      : provider().image(path, size.width.round(), size.height.round(), blur: hidden(item) && (shape == TileShape.wide || (item.art.showImage == null && item.art.seasonImage == null)));
}

/// A focus ring outside a rounded box: [ring] wide, [gap] away from it.
class Ring extends StatelessWidget {
  const Ring({super.key, required this.on, required this.radius, required this.child, this.ring = D.ring, this.gap = D.ringGap, this.color});
  final bool on;

  /// The accent colour unless given.
  final Color? color;
  final double radius, ring, gap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        child,
        if (on)
          Positioned(
            left: -(ring + gap),
            top: -(ring + gap),
            right: -(ring + gap),
            bottom: -(ring + gap),
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: accent,
                builder: (context, a, _) => DecoratedBox(
                  decoration: BoxDecoration(border: Border.all(color: color ?? a, width: ring), borderRadius: BorderRadius.circular(radius + ring + gap)),
                ),
              ),
            ),
          ),
      ]);
}

/// A server image that shows [fallback] until it loads and when it fails.
class NetImage extends StatelessWidget {
  const NetImage(this.source, {super.key, this.fit = BoxFit.cover, this.fallback = const SizedBox.shrink(), this.opacity = 1});
  final ImageSource? source;
  final BoxFit fit;
  final Widget fallback;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    if (source == null) return fallback;
    return Image(
      image: imageProvider(source!),
      key: ValueKey(source!.cacheKey),
      opacity: opacity == 1 ? null : AlwaysStoppedAnimation(opacity),
      fit: fit,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class Tile extends StatelessWidget {
  const Tile({
    super.key,
    this.item,
    this.shape = TileShape.poster,
    this.group,
    this.entry,
    this.autofocus = false,
    this.lines,
    this.dim = false,
    this.onFocus,
    required this.onSelect,
    this.onArrow,
    this.onEntry,
  });

  /// Null items render focusable placeholders while loading.
  final Item? item;
  final TileShape shape;
  final String? group;

  /// Enter the group here, as at a scrolling row's first visible tile.
  final bool Function()? entry;
  final bool autofocus;

  /// Override the default title/year or show/episode caption pair.
  final (String, String)? Function(Item item)? lines;

  /// Dim the artwork, e.g. for a Watchlist title the server doesn't have.
  final bool dim;
  final void Function()? onFocus;
  final void Function() onSelect;
  final bool Function(Direction d)? onArrow;
  final void Function(FocusEntry e)? onEntry;

  (String, String) _lines(Item item) =>
      lines?.call(item) ?? (tileTitle(item), tileSubtitle(item, wide: shape == TileShape.wide, title: hidden(item) ? episodeTitle(item) : null));

  @override
  Widget build(BuildContext context) {
    final size = tileSizes[shape]!;
    final item = this.item;
    final lines = item == null ? null : _lines(item);
    final card = DecoratedBox(
      decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(D.rCard)),
      child: SizedBox(width: size.width, height: size.height, child: item == null ? null : _art(item, size)),
    );
    return Focusable(
      onEntry: onEntry,
      options: FocusOptions(
        group: group,
        entry: entry,
        autofocus: autofocus,
        label: lines == null ? 'placeholder' : lines.$1,
        onFocus: () {
          onFocus?.call();
          if (item != null) prefetch(item);
        },
        onArrow: onArrow,
        onSelect: () {
          if (item != null) onSelect();
        },
        onPlay: () {
          if (item != null) return play(item);
        },
      ),
      builder: (context, focused) => SizedBox(
        width: size.width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          AnimatedScale(
            scale: focused ? zoom : 1,
            duration: move,
            curve: ease,
            child: Ring(on: focused, radius: D.rCard, child: card),
          ),
          const SizedBox(height: 16),
          if (lines == null) _placeholder() else _caption(lines, focused),
        ]),
      ),
    );
  }

  Widget _art(Item item, Size size) {
    final p = progress(item);
    final n = unwatched(item);
    return Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
      RoundedNetImage(
        tileImageUrl(item, shape),
        radius: D.rCard,
        opacity: dim ? 0.42 : 1,
        fallback: Padding(
          padding: const EdgeInsets.all(20),
          child: Center(child: Text(tileTitle(item), textAlign: TextAlign.center, style: inter(T.meta, weight: FontWeight.w600, color: C.ink2))),
        ),
      ),
      if (p > 0)
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: DecoratedBox(
            decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(3)),
            child: SizedBox(
              height: 6,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: p,
                  child: ValueListenableBuilder(
                    valueListenable: accent,
                    builder: (_, a, _) => DecoratedBox(
                      decoration: BoxDecoration(color: a, borderRadius: BorderRadius.circular(3)),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      if (isWatched(item))
        Positioned(
          top: 10,
          right: 10,
          child: Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(color: Color(0xb8000000), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: ValueListenableBuilder(valueListenable: accent, builder: (_, a, _) => Icon('check', size: 22, color: a, strokeWidth: 3)),
          ),
        ),
      if (n > 0)
        Positioned(
          top: 0,
          right: 0,
          child: ValueListenableBuilder(
            valueListenable: accent,
            builder: (_, a, _) => Container(
              constraints: const BoxConstraints(minWidth: 40),
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: a,
                borderRadius: const BorderRadius.only(topRight: Radius.circular(D.rCard), bottomLeft: Radius.circular(D.rCard)),
              ),
              alignment: Alignment.center,
              child: Text('$n', style: inter(T.label, weight: w750, color: C.accentText)),
            ),
          ),
        ),
    ]);
  }

  Widget _caption((String, String) lines, bool focused) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(lines.$1,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: inter(shape == TileShape.poster ? T.caption : T.meta, weight: FontWeight.w600, height: 1.3, color: focused ? C.ink : C.ink2)),
        const SizedBox(height: 2),
        Text(lines.$2, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: inter(T.caption, height: 1.35, color: focused ? C.ink2 : C.ink3)),
      ]);

  Widget _placeholder() {
    final big = shape == TileShape.poster ? T.caption : T.meta;
    Widget bar(double font, double width, double lineHeight) => SizedBox(
          height: font * lineHeight,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: width,
              child: Container(height: font * 0.8, decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(6))),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(big, 0.7, 1.3), const SizedBox(height: 2), bar(T.caption, 0.45, 1.35)]);
  }
}
