import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_ui/src/keys.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/screens/signin.dart';
import 'package:oriel_ui/src/screens/users.dart';
import 'package:oriel_ui/src/session.dart';

void main() {
  testWidgets('a lone profile that needs unlocking opens on its PIN pad', (tester) async {
    session.users = [const Profile(id: 'only', name: 'Viewer', protected: true)];
    addTearDown(() => session.users = []);
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Users()));
    expect(find.byType(PinPad), findsOneWidget);
    expect(tester.widget<PinPad>(find.byType(PinPad)).user.id, 'only');
  });

  testWidgets('password and PIN entry keep input out of the debug log', (tester) async {
    debugLogging = true;
    devLogging = false;
    final logs = <String>[];
    void press(RemoteKey key) {
      runZoned(() {
        debugInput('key: ${key.wire}');
        if (key == RemoteKey.right) nav.move(Direction.right);
        hooked(key);
      }, zoneSpecification: ZoneSpecification(print: (_, _, _, line) => logs.add(line)));
    }

    session.canUsePassword = true;
    addTearDown(() {
      debugLogging = false;
      devLogging = false;
      session.canUsePassword = false;
    });
    // Settings Debug logging alone never logs key presses or focus labels.
    press(RemoteKey.back);
    expect(logs, isEmpty);

    devLogging = true;
    final mark = File('apps/oriel/addon/resources/mark.png').readAsBytesSync();
    tester.binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (message) async {
      final asset = String.fromCharCodes(message!.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes));
      return asset == 'addon/resources/mark.png' ? ByteData.sublistView(mark) : null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', null));
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: SignIn()));
    await tester.pump();
    await tester.pump();
    nav.select();
    await tester.pump();
    await tester.pump();
    expect(nav.current.value?.options.label, 'a');
    press(RemoteKey.right);
    expect(nav.current.value?.options.label, 'b');
    expect(logs, isEmpty);

    String? entered;
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: PinPad(
      user: const Profile(id: '1', name: 'Viewer'), busy: false, error: '',
      onCancel: () {}, onDone: (value) => entered = value,
    )));
    await tester.pump();
    for (final digit in [RemoteKey.digit4, RemoteKey.digit8, RemoteKey.digit2, RemoteKey.digit9]) {
      press(digit);
    }
    expect(entered, '4829');
    expect(logs, isEmpty);
    await tester.pumpWidget(const SizedBox());
    press(RemoteKey.back);
    expect(logs, ['key: back']);
  });
}
