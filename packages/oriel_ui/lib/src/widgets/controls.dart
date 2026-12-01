// Buttons, chips, tabs and messages.

import 'dart:async';

import 'package:flutter/widgets.dart' hide Icon, Route, Page, Hero, Text;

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
  Widget build(BuildContext context) => AnimatedScale(scale: on ? zoom : 1, duration: duration ?? fast, curve: ease, child: child);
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
      builder: (context, focused) => ValueListenableBuilder(
        valueListenable: accent,
        builder: (context, a, _) {
          final fg = focused ? C.accentText : C.ink;
          final showLabel = label != null && (!labelOnFocus || focused);
          final round = label == null || (labelOnFocus && !focused);
          return Lift(
            on: focused,
            child: Opacity(
              opacity: busy ? 0.7 : 1,
              child: Container(
                height: height,
                width: round ? height : null,
                constraints: minWidth != null ? BoxConstraints(minWidth: minWidth!) : null,
                padding: round ? null : (labelOnFocus ? const EdgeInsets.fromLTRB(24, 0, 30, 0) : EdgeInsets.symmetric(horizontal: small ? 24 : 30)),
                decoration: BoxDecoration(color: focused ? a : (on ? C.surface3 : (quiet ? const Color(0xB3232838) : C.surface2)), borderRadius: BorderRadius.circular(height / 2)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) Icon(icon!, size: small ? 24 : 28, color: fg),
                    if (icon != null && showLabel) const SizedBox(width: 14),
                    if (showLabel) Text(label!, style: inter(small ? T.caption : T.meta, weight: w650, color: fg)),
                    if (sub != null && showLabel) ...[
                      const SizedBox(width: 14),
                      Opacity(opacity: focused ? 0.75 : 1, child: Text(sub!, style: inter(small ? T.caption : T.meta, weight: FontWeight.w500, color: focused ? C.accentText : C.ink2))),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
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
        builder: (context, focused) => ValueListenableBuilder(
          valueListenable: accent,
          builder: (context, a, _) => Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: focused ? a : null,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(width: 2, color: focused || on ? a : const Color(0x2effffff)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon!, size: 24, color: focused ? C.accentText : C.ink2), const SizedBox(width: 12)],
              if (label != null) Text(label!, style: inter(T.caption, color: focused ? C.accentText : C.ink2)),
              if (label != null && value != null) const SizedBox(width: 12),
              if (value != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Text(value!, maxLines: 1, overflow: TextOverflow.ellipsis, style: inter(T.caption, weight: FontWeight.w600, color: focused ? C.accentText : C.ink)),
                ),
            ]),
          ),
        ),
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
        builder: (context, focused) => ValueListenableBuilder(
          valueListenable: accent,
          builder: (context, a, _) => Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 22),
            decoration: BoxDecoration(color: focused ? a : null, borderRadius: BorderRadius.circular(26)),
            child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Text(label, style: inter(T.meta, weight: FontWeight.w600, color: focused ? C.accentText : (active ? C.ink : C.ink2))),
                if (count != null) ...[
                  const SizedBox(width: 10),
                  Opacity(opacity: focused ? 0.7 : 1, child: Text(count!, style: inter(20, weight: FontWeight.w600, color: focused ? C.accentText : C.ink3))),
                ],
              ]),
              if (active && !focused) Positioned(left: 0, right: 0, bottom: 2, child: Container(height: 4, decoration: BoxDecoration(color: a, borderRadius: BorderRadius.circular(2)))),
            ]),
          ),
        ),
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
          if (showIcon) ...[Icon(icon, size: 64, color: C.ink3), const SizedBox(height: 32)],
          Text(title, style: inter(T.heading, weight: w650, height: 1.15)),
          if (body != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(body!, style: inter(T.meta, color: C.ink2, height: 1.5))),
          if (children.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 32), child: Row(children: [for (final (i, c) in children.indexed) Padding(padding: EdgeInsets.only(left: i > 0 ? 18 : 0), child: c)])),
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
  Widget build(BuildContext context) => ClipOval(
        child: Container(
          width: size,
          height: size,
          color: color,
          alignment: Alignment.center,
          child: Stack(fit: StackFit.expand, children: [
            Center(child: Text((name ?? '').isEmpty ? '' : name![0].toUpperCase(), style: inter(fontSize, weight: w750, color: C.ink))),
            if (photo != null) Image(image: netImage(photo!), fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
          ]),
        ),
      );
}
