import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart' show AppState, EndReason, PlayerState;
import 'package:oriel_media/oriel_media.dart' show Item, Kind, Marker, MarkerKind, Queue, QueueEntry;
import 'package:oriel_plex/oriel_plex.dart';
import 'package:oriel_silo/oriel_silo.dart';
import 'package:oriel_ui/src/config.dart';
import 'package:oriel_ui/src/i18n.dart';
import 'package:oriel_ui/src/player/playback.dart';
import 'package:oriel_ui/src/prefs.dart';
import 'package:oriel_ui/src/theme.dart';

AppState _state(PlayerState state, {String? session, double time = 0, double? duration, EndReason? ended}) => AppState.fromJson({
      'mode': 'osd',
      'player': {
        'state': state.name,
        'session': session,
        'time': time,
        'duration': duration,
        'ended': ended?.name,
      },
    });

void main() {
  test('t() resolves product and serverKind dynamically on every call', () {
    final prevConfig = appConfig;
    addTearDown(() => configureApp(prevConfig));

    configureApp(const AppConfig(product: 'Oriel', serverKind: plexServer));
    expect(t('exit.title'), 'Exit Oriel?');
    expect(t('playlists.emptyHint'), 'Create a video playlist in Plex.');
    expect(t('start.httpError', {'status': 500}), startsWith('Plex answered'));
    expect(t('start.noServer', {'user': 'Test'}), 'No Plex server is shared with Test.');

    configureApp(const AppConfig(product: 'Cupola', serverKind: siloServer));
    expect(t('exit.title'), 'Exit Cupola?');
    expect(t('playlists.emptyHint'), 'Create a video playlist in Silo.');
    expect(t('address.hint'), contains(':8090'));
    expect(t('start.noServer', {'user': 'Test'}), 'No server is shared with Test.');
    expect(t('start.offline'), contains("Cupola can't reach the server"));
  });

  testWidgets('AppTheme notifies dependents when accent or reduceMotion changes', (tester) async {
    AppThemeData? seen;
    final theme = ValueNotifier(const AppThemeData());
    await tester.pumpWidget(ValueListenableBuilder<AppThemeData>(
      valueListenable: theme,
      builder: (_, data, child) => AppTheme(data: data, child: child!),
      child: Builder(builder: (context) {
        seen = AppTheme.of(context);
        return const SizedBox.shrink();
      }),
    ));
    expect(seen?.reduceMotion, isFalse);
    expect(seen?.zoom, 1.05);
    expect(seen?.move, const Duration(milliseconds: 200));

    theme.value = AppThemeData(accent: accentOf('teal').color, reduceMotion: true);
    await tester.pump();
    expect(seen?.accent, accentOf('teal').color);
    expect(seen?.reduceMotion, isTrue);
    expect(seen?.zoom, 1);
    expect(seen?.move, Duration.zero);
  });

  test('PlayerController manages intro and credits prompts without re-entry', () {
    prefs.load({'upNextWhen': 'finalCredits'});
    addTearDown(() => prefs.load({}));
    final controller = PlayerController();
    addTearDown(controller.dispose);
    final ep1 = Item(id: 'ep1', kind: Kind.episode, title: 'Pilot', duration: 600000);
    final ep2 = Item(id: 'ep2', kind: Kind.episode, title: 'Second', duration: 600000);
    final q = Queue(
      id: 'q1',
      total: 2,
      start: 0,
      shuffled: false,
      entries: [QueueEntry('e1', ep1), QueueEntry('e2', ep2)],
    );
    const intro = Marker(MarkerKind.intro, 10000, 40000);
    const credits = Marker(MarkerKind.credits, 540000, 600000, isFinal: true);
    controller.setForTest(
      queue: q,
      current: Playback(
        id: 'sess-1',
        item: ep1,
        heading: 'Show',
        subheading: 'S1 · E1 · Pilot',
        audio: const [],
        subtitles: const [],
        audioId: 0,
        subtitleId: 0,
        intro: intro,
        credits: credits,
        allCredits: const [credits],
        entry: 'e1',
        chapters: const [],
        hasThumbs: false,
        quality: 0,
        version: 0,
      ),
    );

    // Enters intro -> shows Prompt.intro.
    controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 15, duration: 600));
    expect(controller.prompt.value, Prompt.intro);

    // Dismiss hides it while still inside intro.
    controller.dismissPrompt();
    expect(controller.prompt.value, isNull);
    controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 20, duration: 600));
    expect(controller.prompt.value, isNull);

    // Leaving intro and seeking back shows it again.
    controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 50, duration: 600));
    controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 12, duration: 600));
    expect(controller.prompt.value, Prompt.intro);

    // Enters final credits (Show Up Next: During final credits) -> opens Post-Play PiP.
    controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 545, duration: 600));
    expect(controller.prompt.value, isNull);
    expect(controller.postPlay.value, isNotNull);
    expect(controller.postPlay.value!.live, isTrue);
    expect(controller.postPlay.value!.next?.item.id, 'ep2');
    expect(controller.postPlayIn.value, prefs.autoPlayCountdown);

    // Exiting Post-Play back to video clears Post-Play and suppresses immediate re-entry.
    controller.exitPostPlayToVideo();
    expect(controller.postPlay.value, isNull);
    expect(controller.postPlayIn.value, isNull);
    controller.handleState(_state(PlayerState.playing, session: 'sess-1', time: 550, duration: 600));
    expect(controller.postPlay.value, isNull);

    // Stop clears current, queue, and notifies once.
    var notifications = 0;
    controller.addListener(() => notifications++);
    controller.handleState(_state(PlayerState.idle, session: 'sess-1', time: 550, duration: 600, ended: EndReason.stopped));
    expect(controller.current, isNull);
    expect(controller.queue, isNull);
    expect(controller.prompt.value, isNull);
    expect(notifications, 1);
  });
}
