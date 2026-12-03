import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_ui/src/data.dart';
import 'package:oriel_ui/src/fonts.dart';
import 'package:oriel_ui/src/widgets/text.dart' as app;

void main() {
  testWidgets('only text the UI builds triggers the missing font offer', (tester) async {
    watchFonts();
    loadFontsAsked({});
    final state = AppState.fromJson({
      'fonts': {'status': 'missing', 'scripts': ['Han']},
    });
    appSteady.value = appState.value = state;
    await decodeServerJson('{"title":"漢字"}');
    Future<void> show(String text) => tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: app.Text(text),
    ));
    await show('Arrival');
    expect(fontsOffered, isFalse);
    await show('It’s “good” — 5★… → ✓ Кириллица Ελληνικά');
    expect(fontsOffered, isFalse);
    expect(needTextFonts('It’s “good” — 5★… → ✓ Кириллица Ελληνικά'), isFalse);
    await show('漢字');
    expect(fontsOffered, isTrue);
    expect(needTextFonts('漢字'), isTrue);
    loadFontsAsked({'fontsAsked': true});
    expect(fontsOffered, isFalse);
  });
}
