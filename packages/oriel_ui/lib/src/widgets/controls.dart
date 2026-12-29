// Buttons, chips, tabs and messages.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:oriel_media/oriel_media.dart' show UrlImage;

import '../nav.dart';
import '../theme.dart';
import 'icon.dart';
import 'image.dart';
import 'text.dart';

/// Scale on focus, eased.
class Lift extends StatelessWidget {
  const Lift({super.key, required this.on, required this.child, this.duration});
  final bool on;
  final Widget child;
  final Duration? duration;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    if (theme.reduceMotion) return child;
    return AnimatedScale(scale: on ? theme.zoom : 1, duration: duration ?? fast, curve: ease, child: child);
  }
}

/// Pill button: icon, label and optional secondary text. Icon-only buttons are round.
class Button extends StatelessWidget {
  const Button({
    super.key,
    this.icon,
    this.label,
    this.sub,
    this.group,
    this.autofocus = false,
    this.initial = true,
    this.entry,
    this.on = false,
    this.busy = false,
    this.small = false,
    required this.onSelect,
    this.onFocus,
    this.onArrow,
    this.onEntry,
    this.minWidth,
    this.quiet = false,
    this.labelOnFocus = false,
  });

  final String? icon;
  final String? label;
  final String? sub;
  final String? group;
  final bool autofocus, initial, on, busy, small;
  final bool Function()? entry;
  final FutureOr<void> Function() onSelect;
  final void Function()? onFocus;
  final bool Function(Direction d)? onArrow;
  final void Function(FocusEntry e)? onEntry;
  final double? minWidth;

  /// A translucent fill while unfocused, over artwork.
  final bool quiet;

  /// Show only the icon until focused, then the label as well.
  final bool labelOnFocus;

  @override
  Widget build(BuildContext context) {
    final height = small ? 56.0 : 68.0;
    return Focusable(
      onEntry: onEntry,
      options: FocusOptions(
        group: group,
        autofocus: autofocus,
        initial: initial,
        entry: entry,
        onFocus: onFocus,
        onArrow: onArrow,
        label: label ?? icon ?? '',
        onSelect: () => busy ? null : onSelect(),
      ),
      builder: (context, focused) {
        final a = AppTheme.of(context).accent;
        final dim = busy ? 0.7 : 1.0;
        Color fade(Color c) => dim < 1 ? c.withValues(alpha: c.a * dim) : c;
        final fg = fade(focused ? C.accentText : C.ink);
        final bg = fade(focused ? a : (on ? C.surface3 : (quiet ? const Color(0xB3232838) : C.surface2)));
        final showLabel = label != null && (!labelOnFocus || focused);
        final round = label == null || (labelOnFocus && !focused);
        return Lift(
          on: focused,
          child: Container(
            height: height,
            width: round ? height : null,
            constraints: minWidth != null ? BoxConstraints(minWidth: minWidth!) : null,
            padding: round ? null : (labelOnFocus ? const EdgeInsets.fromLTRB(24, 0, 30, 0) : EdgeInsets.symmetric(horizontal: small ? 24 : 30)),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(height / 2)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) OrielIcon(icon!, size: small ? 24 : 28, color: fg),
                if (icon != null && showLabel) const SizedBox(width: 14),
                if (showLabel) OrielText(label!, style: inter(small ? T.caption : T.meta, weight: w650, color: fg)),
                if (sub != null && showLabel) ...[
                  const SizedBox(width: 14),
                  OrielText(sub!, style: inter(small ? T.caption : T.meta, weight: FontWeight.w500, color: fade(focused ? C.accentText.withValues(alpha: 0.75) : C.ink2))),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Outlined chip that states a setting and its value, e.g. "Sort Title".
class Chip extends StatelessWidget {
  const Chip({super.key, this.icon, this.label, this.value, this.on = false, this.group, this.autofocus = false, this.entry, required this.onSelect, this.onArrow, this.onFocus});
  final String? icon, label, value;
  final bool on, autofocus;
  final String? group;
  final bool Function()? entry;
  final FutureOr<void> Function() onSelect;
  final bool Function(Direction d)? onArrow;
  final void Function()? onFocus;

  @override
  Widget build(BuildContext context) => Focusable(
        options: FocusOptions(group: group, autofocus: autofocus, entry: entry, onSelect: onSelect, onArrow: onArrow, onFocus: onFocus, label: [label, value].whereType<String>().join(' ')),
        builder: (context, focused) {
          final a = AppTheme.of(context).accent;
          return Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: focused ? a : null,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(width: 2, color: focused || on ? a : const Color(0x2effffff)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[OrielIcon(icon!, size: 24, color: focused ? C.accentText : C.ink2), const SizedBox(width: 12)],
              if (label != null) OrielText(label!, style: inter(T.caption, color: focused ? C.accentText : C.ink2)),
              if (label != null && value != null) const SizedBox(width: 12),
              if (value != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: OrielText(value!, maxLines: 1, overflow: TextOverflow.ellipsis, style: inter(T.caption, weight: FontWeight.w600, color: focused ? C.accentText : C.ink)),
                ),
            ]),
          );
        },
      );
}

/// Text tab with an underline for the active one.
class TabButton extends StatelessWidget {
  const TabButton({super.key, required this.label, required this.active, this.count, this.group, this.autofocus = false, this.initial = true, this.entry, required this.onSelect, this.onFocus, this.onArrow, this.onEntry});
  final String label;
  final bool active, autofocus, initial;
  final void Function(FocusEntry e)? onEntry;
  final String? count, group;
  final bool Function()? entry;
  final FutureOr<void> Function() onSelect;
  final void Function()? onFocus;
  final bool Function(Direction d)? onArrow;

  @override
  Widget build(BuildContext context) => Focusable(
        onEntry: onEntry,
        options: FocusOptions(group: group, autofocus: autofocus, initial: initial, entry: entry, onSelect: onSelect, onFocus: onFocus, onArrow: onArrow, label: label),
        builder: (context, focused) {
          final a = AppTheme.of(context).accent;
          return Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 22),
            decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(26)),
            child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                OrielText(label, style: inter(T.meta, weight: FontWeight.w600, color: focused ? C.accentText : (active ? C.ink : C.ink2))),
                if (count != null) ...[
                  const SizedBox(width: 10),
                  OrielText(count!, style: inter(20, weight: FontWeight.w600, color: focused ? C.accentText.withValues(alpha: 0.7) : C.ink3)),
                ],
              ]),
              if (active && !focused) Positioned(left: 0, right: 0, bottom: 2, child: Container(height: 4, decoration: BoxDecoration(color: a, borderRadius: BorderRadius.circular(2)))),
            ]),
          );
        },
      );
}

/// Message with an icon and the actions that resolve it.
class Message extends StatelessWidget {
  const Message({super.key, required this.icon, required this.title, this.body, this.children = const [], this.showIcon = true});
  final String icon, title;
  final String? body;
  final List<Widget> children;
  final bool showIcon;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 900,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          // The page sets the icon on a line of body text, whose descent adds 8px under it.
          if (showIcon) ...[OrielIcon(icon, size: 64, color: C.ink3), const SizedBox(height: 32)],
          OrielText(title, style: inter(T.heading, weight: w650, height: 1.15)),
          if (body != null) Padding(padding: const EdgeInsets.only(top: 10), child: OrielText(body!, style: inter(T.meta, color: C.ink2, height: 1.5))),
          if (children.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 32), child: Row(spacing: 18, children: children)),
        ]),
      );
}

/// Profile picture over its initial, so a slow or failed image still shows a letter.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.photo, this.size = 44, this.fontSize = 22, this.color = C.surface3});
  final String? name, photo;
  final double size, fontSize;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: Stack(fit: StackFit.expand, children: [
            Center(child: OrielText((name ?? '').characters.firstOrNull?.toUpperCase() ?? '', style: inter(fontSize, weight: w750, color: C.ink))),
            if (photo != null) RoundedNetImage(UrlImage(photo!), radius: size / 2),
          ]),
        ),
      );
}

/// A countdown fill bar driven by an [AnimationController], paused with playback.
class CountdownFill extends StatefulWidget {
  const CountdownFill({super.key, required this.duration, required this.playing, required this.color, this.reverse = false, this.initial});
  final Duration duration;
  final bool playing;
  final Color color;
  final bool reverse;
  final double? initial;

  @override
  State<CountdownFill> createState() => _CountdownFillState();
}

class _CountdownFillState extends State<CountdownFill> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: (widget.initial ?? (widget.reverse ? 1.0 : 0.0)).clamp(0.0, 1.0),
  );

  void _drive() {
    if (!widget.playing) {
      _c.stop();
    } else if (widget.reverse) {
      _c.reverse();
    } else {
      _c.forward();
    }
  }

  @override
  void initState() {
    super.initState();
    _drive();
  }

  @override
  void didUpdateWidget(CountdownFill old) {
    super.didUpdateWidget(old);
    if (old.duration != widget.duration) _c.duration = widget.duration;
    if (old.playing != widget.playing || old.reverse != widget.reverse || old.duration != widget.duration) _drive();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) => FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: _c.value, child: ColoredBox(color: widget.color)),
      );
}
