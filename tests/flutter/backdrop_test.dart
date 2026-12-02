import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart' show Corners;
import 'package:oriel_ui/src/widgets/backdrop.dart';

const _a = Corners('203040', '304050', '102030', '101820');
const _b = Corners('402030', '503040', '301020', '201018');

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

  // The opacity of each of the two scene slots as last painted.
  List<double> opacities(WidgetTester tester) {
    final images = tester.renderObjectList<RenderImage>(find.byType(RawImage)).toList();
    return [for (var i = 0; i < 2; i++) i < images.length ? (images[i].opacity?.value ?? 1) : 0];
  }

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
    expect(opacities(tester), [1, 0]);
  }

  testWidgets('a scene chosen under another screen shows at once when the screen returns', (tester) async {
    await start(tester);
    live.value = false;
    await tester.pump();
    await tester.runAsync(() => prepareBackdrop(null, _b));
    colors.value = _b;
    await tester.pump();
    await land(tester);
    live.value = true;
    await tester.pump();
    expect(opacities(tester), [0, 1]);
  });

  testWidgets('a fade interrupted by another screen is finished when the screen returns', (tester) async {
    await start(tester);
    await tester.runAsync(() => prepareBackdrop(null, _b));
    colors.value = _b;
    await tester.pump();
    await land(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacities(tester)[1], inExclusiveRange(0, 1));
    live.value = false;
    await tester.pump();
    live.value = true;
    await tester.pump();
    expect(opacities(tester), [0, 1]);
  });
}
