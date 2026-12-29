// Shared logo or title, metadata, badges and summary for Home and detail
// screens. Titles and logos sit at the
// bottom of a fixed-height header, so metadata stays in place when the item
// changes.

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart';

import '../format.dart';
import '../i18n.dart';
import '../session.dart';
import '../spoilers.dart';
import '../theme.dart';
import 'image.dart';
import 'rating.dart';
import 'text.dart';

const _logoW = 720, _logoH = 240;

/// Sized title-logo image when the server supplied one; episodes use the show logo.
ImageSource? logoFor(Item? item) {
  final path = item?.art.logo;
  return path != null ? session.provider.image(path, _logoW, _logoH, logo: true) : null;
}

/// Wait for a logo decode attempt before changing item information.
/// Decode failure still returns the source; absence or timeout returns null.
Future<ImageSource?> logoReady(Item? item, [int wait = 500]) async {
  final source = logoFor(item);
  if (source == null) return null;
  return within(preload(source).then((_) => source), wait);
}

/// Nonempty metadata values separated by dots, with optional ratings and
/// accent value at the end.
class Meta {
  const Meta(this.parts, {this.shorten, this.ratings = const [], this.accent});

  /// Text segments; empty strings are left out.
  final List<String> parts;

  /// Index in [parts] of the segment to cut when the line is too long, such
  /// as an episode's title. Without one, the end of the line is cut.
  final int? shorten;
  final List<Rating> ratings;
  final String? accent;
}

/// Episode code, title and duration; season title, episode count and the
/// show's year; or year, duration or season count, with ratings when present.
Meta metaFor(Item item, [bool showRemaining = true, List<Rating>? ratings]) {
  final left = showRemaining ? remaining(item) : null;
  final r = ratings ?? item.ratings;
  if (item.kind == Kind.episode) return Meta([episodeCode(item), clean(episodeTitle(item)), duration(item.duration)], shorten: 1, ratings: r, accent: left);
  if (item.kind == Kind.season) {
    final total = item.episodes?.total ?? 0;
    return Meta([clean(item.title), if (total > 0) t('count.episodes', {'n': total}), if (item.showYear case final y? when y != 0) '$y'], ratings: r, accent: left);
  }
  final length = item.kind == Kind.show ? seasonCount(item) : duration(item.duration);
  return Meta([
    if (item.year case final y? when y != 0) '$y',
    length,
    ageRatingLabel(item.ageRating),
  ], ratings: r, accent: left);
}

class MetaLine extends StatelessWidget {
  const MetaLine(this.meta, {super.key});
  final Meta meta;

  @override
  Widget build(BuildContext context) {
    final style = inter(T.meta, color: C.ink2);
    final accent = meta.accent;
    final spans = <InlineSpan>[];
    void add(InlineSpan span) {
      if (spans.isNotEmpty) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: OrielText('·', style: inter(T.meta, color: C.ink3))),
        ));
      }
      spans.add(span);
    }

    var cut = 0;
    for (final (i, p) in meta.parts.indexed) {
      if (p.isEmpty) continue;
      add(TextSpan(text: p, style: TextFonts.resolve(context, p, style)));
      if (i == meta.shorten) cut = spans.length;
    }
    if (meta.ratings.any((r) => ratingText(r).isNotEmpty)) add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: RatingsRow(meta.ratings)));
    if (accent != null && accent.isNotEmpty) {
      add(TextSpan(text: accent, style: TextFonts.resolve(context, accent, inter(T.meta, weight: FontWeight.w600, color: AppTheme.of(context).accent))));
    }

    Widget line(List<InlineSpan> spans) => Text.rich(
          TextSpan(style: style, children: spans),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        );
    if (cut == 0 || cut == spans.length) return line(spans);
    // What follows the shortened segment keeps its full width.
    return LayoutBuilder(
      builder: (context, box) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(child: line(spans.sublist(0, cut))),
          ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth), child: line(spans.sublist(cut))),
        ],
      ),
    );
  }
}

class Badges extends StatelessWidget {
  const Badges(this.badges, {super.key, this.late = false});
  final List<String> badges;
  final bool late;

  Widget _row(double opacity) => Row(mainAxisSize: MainAxisSize.min, spacing: 10, children: [
        for (final b in badges)
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xffffffff).withValues(alpha: 0x6b / 255 * opacity), width: 2),
            ),
            alignment: Alignment.center,
            child: OrielText(b, style: inter(T.label, weight: FontWeight.w700, color: C.ink.withValues(alpha: opacity), letterSpacing: T.label * 0.02)),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    if (!late) return _row(1);
    // A changed badge set fades in as one.
    return TweenAnimationBuilder<double>(
      key: ValueKey(badges.join(' ')),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      builder: (_, o, _) => _row(o),
    );
  }
}

/// A title, reduced from [size] to fit within two lines when it's long.
class InfoTitle extends StatelessWidget {
  const InfoTitle(this.text, {super.key, required this.size});
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    final n = text.length;
    final s = size * (n > 40 ? 0.62 : (n > 24 ? 0.78 : 1));
    return Transform.translate(
      offset: Offset(0, s * 0.075),
      child: OrielText(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: inter(s, weight: w750, height: 1.2, letterSpacing: -0.015 * s)),
    );
  }
}

/// A title logo that falls back to the title text when it fails to load.
class Logo extends StatelessWidget {
  const Logo({super.key, required this.url, required this.title, required this.maxWidth, required this.maxHeight, required this.titleSize});
  final ImageSource? url;
  final String title;
  final double maxWidth, maxHeight, titleSize;

  @override
  Widget build(BuildContext context) {
    final text = InfoTitle(title, size: titleSize);
    if (url == null) return text;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
      child: Image(
        image: imageProvider(url!),
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => text,
      ),
    );
  }
}

class Info extends StatelessWidget {
  const Info({super.key, required this.item, this.logo, this.title, this.meta, this.badges = const [], this.badgesLate = false, this.summary, this.summaryLines, this.hero = false, this.compact = false, this.children = const []});
  final Item item;

  /// Falls back to title text when the logo is absent or fails to load.
  final ImageSource? logo;

  /// A title override, such as the show title for an episode.
  final String? title;
  final Meta? meta;
  final List<String> badges;

  /// Fade in badges that arrive after the other metadata.
  final bool badgesLate;
  final String? summary;

  /// Lines of summary before it's cut: 2 on Home and show pages, 3 elsewhere.
  final int? summaryLines;

  /// The larger size Home uses; detail pages use the smaller one.
  final bool hero;

  /// The hero's smaller size above a library's rows.
  final bool compact;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final head = compact ? 110.0 : (hero ? 170.0 : 150.0);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        height: head,
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Logo(url: logo, title: title ?? clean(item.title), maxWidth: compact ? 480 : (hero ? 620 : 560), maxHeight: head, titleSize: hero && !compact ? T.display : 64),
        ),
      ),
      if (meta != null || badges.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(top: compact ? 18 : 26),
          child: SizedBox(
            height: 34,
            child: Row(children: [
              if (meta != null) Flexible(child: MetaLine(meta!)),
              if (badges.isNotEmpty) Padding(padding: EdgeInsets.only(left: meta != null ? 18 : 0), child: Badges(badges, late: badgesLate)),
            ]),
          ),
        ),
      if (summary != null && summary!.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: OrielText(clean(summary), maxLines: summaryLines ?? (hero ? 2 : 3), overflow: TextOverflow.ellipsis, style: inter(T.meta, height: 1.5, color: C.ink2)),
          ),
        ),
      ...children,
    ]);
  }
}
