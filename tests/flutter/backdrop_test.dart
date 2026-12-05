import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart' show Corners;
import 'package:oriel_ui/src/widgets/backdrop.dart';

const _a = Corners(0x203040, 0x304050, 0x102030, 0x101820);
const _b = Corners(0x402030, 0x503040, 0x301020, 0x201018);

void main() {
  final live = ValueNotifier(true);
  final colors = ValueNotifier(_a);

  Widget app() => Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: Listenable.merge([live, colors]),
          builder: (_, _) => TickerMode(enabled: live.value, child: Backdrop(colors: colors.value)),
        ),
      );

  // The opacity of each mounted scene layer, bottom to top.
  List<double> opacities(WidgetTester tester) =>
      [for (final img in tester.renderObjectList<RenderImage>(find.byType(RawImage))) img.opacity?.value ?? 1];

  // Scenes are prepared outside the fake clock, and a Backdrop picks one up
  // there too; let that land, then draw a frame.
  Future<void> land(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }

  Future<void> start(WidgetTester tester) async {
    live.value = true;
    colors.value = _a;
    await tester.runAsync(() => prepareBackdrop(null, _a));
    await tester.pumpWidget(app());
    await land(tester);
    await tester.pumpAndSettle();
    expect(opacities(tester), [1]);
  }

  testWidgets('a scene chosen under another screen shows at once when the screen returns', (tester) async {
    await start(tester);
    final before = tester.renderObject<RenderImage>(find.byType(RawImage)).image;
    live.value = false;
    await tester.pump();
    await tester.runAsync(() => prepareBackdrop(null, _b));
    colors.value = _b;
    await tester.pump();
    await land(tester);
    live.value = true;
    await tester.pump();
    expect(opacities(tester), [1]);
    expect(tester.renderObject<RenderImage>(find.byType(RawImage)).image, isNot(same(before)));
  });

  testWidgets('a fade interrupted by another screen is finished when the screen returns', (tester) async {
    await start(tester);
    final before = tester.renderObject<RenderImage>(find.byType(RawImage)).image;
    await tester.runAsync(() => prepareBackdrop(null, _b));
    colors.value = _b;
    await tester.pump();
    await land(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacities(tester), [1, inExclusiveRange(0, 1)]);
    live.value = false;
    await tester.pump();
    live.value = true;
    await tester.pump();
    expect(opacities(tester), [1]);
    expect(tester.renderObject<RenderImage>(find.byType(RawImage)).image, isNot(same(before)));
  });
}
