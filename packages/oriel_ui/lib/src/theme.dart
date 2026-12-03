// Oriel's design tokens, on the fixed 1920×1080
// canvas Kodi scales to the output mode.

import 'package:flutter/widgets.dart';

abstract final class C {
  static const bg = Color(0xff0b0d12);
  static const bgRaise = Color(0xff161a24);
  static const bgRaise2 = Color(0xff222839);
  // Keep profile avatars distinct from focused cards using bgRaise2.
  static const bgRaise3 = Color(0xff3a4260);
  static const text = Color(0xfff2f3f7);
  static const text2 = Color(0xffb4b9c8);
  static const text3 = Color(0xff737a8c);
  static const accentText = Color(0xff0b0d12);
  static const danger = Color(0xfff08a7e);

  // Browse interface. The player controls keep the tokens above.
  static const surface = Color(0xff171a24);
  static const surface2 = Color(0xff232838);
  static const surface3 = Color(0xff2e3448);
  static const ink = Color(0xfff4f5f9);
  static const ink2 = Color(0xffc0c4d0);
  static const ink3 = Color(0xff8d93a4);
}

/// Theme values that Settings can change at runtime.
class AppThemeData {
  const AppThemeData({this.accent = const Color(0xff8c9eff), this.reduceMotion = false});

  /// The accent colour; Settings changes it.
  final Color accent;

  /// Reduce motion keeps rings and fills but drops zoom and slides.
  final bool reduceMotion;

  /// Focus movement: zoom and slides; none with reduced motion.
  Duration get move => reduceMotion ? Duration.zero : const Duration(milliseconds: 200);
  Duration get fadeTime => reduceMotion ? const Duration(milliseconds: 80) : const Duration(milliseconds: 400);
  double get zoom => reduceMotion ? 1 : 1.05;

  @override
  bool operator ==(Object other) => other is AppThemeData && accent == other.accent && reduceMotion == other.reduceMotion;

  @override
  int get hashCode => Object.hash(accent, reduceMotion);
}

class AppTheme extends InheritedWidget {
  const AppTheme({super.key, required this.data, required super.child});
  final AppThemeData data;

  static const fallback = AppThemeData();

  static AppThemeData of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppTheme>()?.data ?? fallback;

  @override
  bool updateShouldNotify(AppTheme old) => data != old.data;
}

abstract final class T {
  static const display = 72.0;
  static const title = 48.0;
  static const heading = 30.0;
  static const body = 26.0;
  static const meta = 24.0;
  static const caption = 22.0;
  static const label = 19.0;
  static const fsMeta = 22.0;
}

abstract final class D {
  static const ring = 5.0;
  static const ringGap = 4.0;
  static const edge = 120.0;
  static const radius = 10.0;
  static const rCard = 12.0;
  static const rPanel = 20.0;
  static const safeX = 96.0;
  static const rootX = 192.0;
  static const detailX = 120.0;
}

const ease = Cubic(0.2, 0.7, 0.2, 1);
const fast = Duration(milliseconds: 120);

/// Inter at the given size and weight.
TextStyle inter(double size, {FontWeight weight = w450, Color color = C.text, double? height, double? letterSpacing, List<FontFeature>? features}) => TextStyle(
    fontFamily: 'packages/oriel_ui/Inter',
    fontSize: size,
    fontWeight: weight,
    fontVariations: [FontVariation.weight(weight.value.toDouble())],
    color: color,
    height: height,
    // CSS splits a line's extra height evenly above and below the text.
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: letterSpacing,
    fontFeatures: features,
    decoration: TextDecoration.none);

const tabular = [FontFeature.tabularFigures()];

/// Oriel's text weight & the weights between Inter's named ones.
const w450 = FontWeight(450);
const w650 = FontWeight(650);
const w720 = FontWeight(720);
const w750 = FontWeight(750);
