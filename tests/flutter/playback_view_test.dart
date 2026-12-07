import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart' as media;
import 'package:oriel_ui/src/player/view.dart';
import 'package:oriel_ui/src/data.dart';
import 'package:oriel_ui/src/keys.dart';
import 'package:oriel_ui/src/screens/search.dart';
import 'package:oriel_ui/src/session.dart';
import 'package:oriel_ui/src/nav.dart';
import 'package:oriel_ui/src/widgets/dialog.dart';

class _SearchServer extends Fake implements media.Provider {
  final queries = <String>[];

  @override
  media.Watchlist? get watchlist => null;

  @override
  Future<List<media.MediaRow>> search(String query) async {
    queries.add(query);
    return [];
  }
}

void main() {
  testWidgets('playback hides the page and its portal, then restores the open panel', (tester) async {
    final open = ValueNotifier(false);
    var browseBack = 0;
    Widget button(String name, VoidCallback onSelect) => Focusable(
      options: FocusOptions(label: name, onSelect: onSelect),
      builder: (_, _) => Text(name),
    );
    final browse = Scope(
      name: 'search',
      child: BackHandler(
        onBack: () => browseBack++,
        child: ValueListenableBuilder(
          valueListenable: open,
          builder: (_, opened, _) => Stack(children: [
            button('Search results', () => open.value = true),
            if (opened)
              FocusLayer(
                prefix: 'results',
                onBack: () => open.value = false,
                builder: (_, _) => button('More options', () {}),
              ),
          ]),
        ),
      ),
    );
    Future<void> show(Mode mode) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: PlaybackView(mode: mode, page: 'search', browse: browse, controls: button('Pause', () {})),
      ));
      await tester.pump();
    }

    await show(Mode.browse);
    final result = nav.current.value!;
    nav.select();
    await tester.pump();
    final panel = nav.current.value!;
    expect(panel.options.label, 'More options');
    await show(Mode.video);
    expect(find.text('More options'), findsNothing);
    expect(find.text('Search results'), findsNothing);
    expect(result.connected, isTrue);
    expect(nav.current.value, isNull);
    expect(nav.back(), isFalse);
    await show(Mode.osd);
    expect(nav.current.value?.options.label, 'Pause');
    expect(nav.back(), isFalse);
    expect(browseBack, 0);
    await show(Mode.video);
    await show(Mode.browse);
    expect(find.text('More options'), findsOneWidget);
    expect(nav.current.value, same(panel));
    expect(nav.back(), isTrue);
    await tester.pump();
    expect(nav.current.value, same(result));
    nav.setScope('main');
  });

  testWidgets('Search keeps its query and reloads progress after playback', (tester) async {
    final server = _SearchServer();
    session.setProvider(server);
    addTearDown(() => session.setProvider(null));
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> show(Mode mode) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: PlaybackView(
          mode: mode,
          page: 'search',
          browse: const Scope(name: 'search', child: Search()),
          controls: const SizedBox(),
        ),
      ));
      await tester.pump();
    }

    await show(Mode.browse);
    expect(hooked(RemoteKey.digit2), isTrue);
    expect(hooked(RemoteKey.digit4), isTrue);
    await tester.pump(const Duration(milliseconds: 410));
    expect(server.queries, ['24']);
    final key = nav.current.value;
    await show(Mode.osd);
    expect(hooked(RemoteKey.digit8), isFalse);
    await show(Mode.browse);
    dataVersion.value++;
    await tester.pump();
    expect(server.queries, ['24', '24']);
    expect(find.text('24'), findsOneWidget);
    expect(nav.current.value, same(key));
    await tester.pumpWidget(const SizedBox());
    nav.setScope('main');
  });

  testWidgets('Mode.video waits for oriel/drawn before confirming hidden', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final drawn = <Completer<ByteData?>>[];
    messenger.setMockMessageHandler('oriel/drawn', (_) {
      final c = Completer<ByteData?>();
      drawn.add(c);
      return c.future;
    });
    addTearDown(() => messenger.setMockMessageHandler('oriel/drawn', null));

    Future<void> show(Mode mode) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: PlaybackView(
          mode: mode,
          page: 'main',
          browse: const SizedBox(),
          controls: Focusable(options: const FocusOptions(label: 'Pause', autofocus: true), builder: (_, _) => const SizedBox()),
        ),
      ));
      await tester.pump();
    }

    await show(Mode.osd);
    expect(drawn, isEmpty);

    await show(Mode.video);
    expect(drawn, hasLength(1));

    // Reopening OSD before the previous draw finishes invalidates the pending wait.
    await show(Mode.osd);
    drawn.first.complete(null);
    await tester.pump();

    await show(Mode.video);
    expect(drawn, hasLength(2));
    drawn.last.complete(null);
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    nav.setScope('main');
  });
}
