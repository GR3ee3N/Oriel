// The app frame: routes keys, picks the focus scope
// for the sign-in, profile and library phases, and shows the splash,
// notices, the exit question, the player controls and the screensaver.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import 'config.dart';
import 'data.dart';
import 'fonts.dart';
import 'frame.dart';
import 'i18n.dart';
import 'keys.dart';
import 'nav.dart';
import 'player/playback.dart';
import 'player/view.dart';
import 'prefs.dart';
import 'router.dart';
import 'screens/address.dart';
import 'screens/osd.dart';
import 'screens/postplay.dart';
import 'screens/screens.dart';
import 'screens/screensaver.dart';
import 'screens/signin.dart';
import 'screens/splash.dart';
import 'screens/users.dart';
import 'session.dart';
import 'theme.dart';
import 'widgets/dialog.dart';
import 'widgets/rail.dart';
import 'widgets/text.dart';

/// Image loads use the same certificates as the server's API.
class _OrielHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context ?? securityContext())
    ..maxConnectionsPerHost = 6
    ..userAgent = httpUserAgent;
}

/// Configure and start one of the apps.
void runOrielApp(AppConfig config) {
  configureApp(config);
  httpUserAgent = config.product;
  HttpOverrides.global = _OrielHttpOverrides();
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    final trace = details.stack != null ? '\n${details.stack}' : '';
    log('flutter error: ${details.exceptionAsString()}$trace');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log('uncaught error: $error\n$stack');
    return true;
  };
  // Posters and stills at their shown size; backdrops are painted by the page itself.
  PaintingBinding.instance.imageCache
    ..maximumSize = 500
    ..maximumSizeBytes = 128 << 20;
  runApp(const OrielApp());
}

class OrielApp extends StatefulWidget {
  const OrielApp({super.key});

  @override
  State<OrielApp> createState() => _OrielAppState();
}

class _OrielAppState extends State<OrielApp> {
  final _view = GlobalKey<PlaybackViewState>();
  late final Listenable _watched = Listenable.merge([appSteady, session, player.postPlay]);
  late final Listenable _fontsOffer = Listenable.merge([fontsOfferChanged, homeReady, exitAsked]);
  late final void Function() _stopState;
  late final void Function() _stopFonts;
  late final void Function() _stopKeys;

  @override
  void initState() {
    super.initState();
    _stopState = watchState();
    _watched.addListener(_adopt);
    _watched.addListener(_saverFollows);
    _stopFonts = watchFonts();
    _stopKeys = listenKeys(_onKey);
    bridge.connect();
    player.attach();
    session.start();
    // Tell the add-on once the first frame is drawn.
    afterFrame(() => bridge.ready());
  }

  @override
  void dispose() {
    _watched.removeListener(_adopt);
    _watched.removeListener(_saverFollows);
    _stopKeys();
    _stopFonts();
    _stopState();
    _idle?.cancel();
    _saver.dispose();
    super.dispose();
  }

  // Pick up the playing item after the app restarts during playback.
  String? _adopted;
  void _adopt() {
    final k = appState.value.player;
    final meta = k.meta, id = k.session;
    if (session.phase != Phase.ready || k.state == PlayerState.idle || meta == null || id == null || player.current != null) return;
    final key = '${session.phase}/$id';
    if (key == _adopted) return;
    _adopted = key;
    player.adopt(meta, id).catchError((Object e) => log('adopt: $e'));
  }

  // The browsing screensaver starts after Kodi's idle delay.
  final _saver = ValueNotifier(false);
  Timer? _idle;
  Object? _saverKey;

  ViewMode get _currentView => viewModeOf(appState.value.mode, player.postPlay.value != null);

  void _arm() {
    _idle?.cancel();
    final minutes = appState.value.screensaver;
    if (minutes != null && minutes > 0 && _currentView == ViewMode.browse && session.phase == Phase.ready) {
      _idle = Timer(Duration(milliseconds: (minutes * 60000).round()), () => _saver.value = true);
    }
  }

  void _saverFollows() {
    final s = appState.value;
    final view = _currentView;
    final key = (view, s.screensaver, session.phase);
    if (key == _saverKey) return;
    _saverKey = key;
    if (view != ViewMode.browse) _saver.value = false;
    _arm();
  }

  void _onKey(RemoteKey key) {
    debugInput('key: ${key.wire}');
    final view = _currentView;
    if (view == ViewMode.video || _view.currentState?.inputView != view) return;
    _arm();
    // The key that wakes the screensaver does nothing else.
    if (_saver.value) {
      _saver.value = false;
      return;
    }
    if (hooked(key)) return;
    final ready = session.phase == Phase.ready;
    switch (key) {
      case RemoteKey.left:
        // Rows and grids can extend below the rail's items; Left at a page's
        // left edge still reaches the rail.
        if (!nav.move(Direction.left) && view == ViewMode.browse && ready) openRail();
      case RemoteKey.right:
        nav.move(Direction.right);
      case RemoteKey.up:
        nav.move(Direction.up);
      case RemoteKey.down:
        nav.move(Direction.down);
      case RemoteKey.select:
        nav.select();
      case RemoteKey.back:
        if (nav.back()) break;
        if (view == ViewMode.osd) {
          osdBack();
        } else if (view == ViewMode.postplay) {
          if (player.postPlay.value?.live == true) {
            player.exitPostPlayToVideo();
          } else {
            player.closePostPlay();
          }
        } else if (ready && pop()) {
          break;
        } else if (ready && openRail()) {
          // Back on a root page moves to the rail; Back in the rail is handled there.
          break;
        } else {
          askExit();
        }
      // Kodi handles Play/Pause and Stop during playback; forwarded Play keys
      // activate the focused item while browsing.
      case RemoteKey.playpause:
        nav.playFocused();
      default:
        break;
    }
  }

  Widget _body() => ListenableBuilder(
        listenable: _watched,
        builder: (context, _) {
          final mode = appState.value.mode;
          final inPostPlay = player.postPlay.value != null;
          final browse = viewModeOf(mode, inPostPlay) == ViewMode.browse;
          final browseView = Splash(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: session.phase == Phase.ready ? null : const RadialGradient(center: Alignment(-0.4, -0.6), radius: 1.2, colors: [Color(0xff2b3350), Color(0xff11141d), C.bg], stops: [0, 0.55, 1]),
              ),
              child: Scope(
                name: 'main',
                child: switch (session.phase) {
                  Phase.address => const Address(),
                  Phase.signin => const SignIn(),
                  Phase.users => const Users(),
                  Phase.ready => const Screens(),
                  _ => const SizedBox.expand(),
                },
              ),
            ),
          );
          return Stack(children: [
            Positioned.fill(
              child: ValueListenableBuilder<List<Entry>>(
                valueListenable: stack,
                child: browseView,
                builder: (_, _, child) => PlaybackView(
                  key: _view,
                  mode: mode,
                  postPlay: inPostPlay,
                  page: session.phase == Phase.ready ? top().scope : 'main',
                  controls: const Osd(),
                  postPlayView: const PostPlay(),
                  browse: child!,
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 80,
              child: ValueListenableBuilder(
                valueListenable: noticeMessage,
                builder: (_, m, _) => m == null
                    ? const SizedBox.shrink()
                    : Center(
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 1400),
                          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 32),
                          decoration: BoxDecoration(color: C.bgRaise2, borderRadius: BorderRadius.circular(D.radius)),
                          child: OrielText(m, style: inter(T.fsMeta, color: C.text, height: 1.35)),
                        ),
                      ),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: exitAsked,
              builder: (_, asked, _) => asked && browse
                  ? OrielDialog(
                      title: t('exit.title'),
                      choices: [DialogChoice(t('action.stay'), () => answerExit(false)), DialogChoice(t('action.exit'), () => answerExit(true))],
                      onCancel: () => answerExit(false),
                    )
                  : const SizedBox.shrink(),
            ),
            // Offered once Home has appeared: the dialog takes focus, and Home's
            // backdrop and the end of the splash wait for a focused tile.
            ListenableBuilder(
              listenable: _fontsOffer,
              builder: (_, _) => fontsOffered && session.phase == Phase.ready && homeReady.value && browse && !exitAsked.value
                  ? OrielDialog(
                      title: t('fonts.offerTitle'),
                      body: t('fonts.offerBody', {'size': fontsSize()}),
                      choices: [DialogChoice(t('action.notNow'), () => answerFonts(false)), DialogChoice(t('action.download'), () => answerFonts(true))],
                      onCancel: () => answerFonts(false),
                    )
                  : const SizedBox.shrink(),
            ),
          ]);
        },
      );

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.ltr,
        child: DefaultTextStyle(
          style: inter(T.body, color: C.text, height: 1.35),
          // The page is laid out at 1920×1080 and scaled to the output. GL
          // renders bottom-up into the buffers the display add-on reads
          // top-down, and Impeller can't flip its output, so the app does.
          child: Transform.flip(
            flipY: true,
            child: FittedBox(
              child: SizedBox(
                key: pageKey,
                width: 1920,
                height: 1080,
                child: ListenableBuilder(
                  listenable: prefs,
                  builder: (_, child) => AppTheme(data: prefs.theme, child: child!),
                  child: TextFonts(
                    child: Stack(children: [
                      Positioned.fill(child: Overlay.wrap(child: _body())),
                      Positioned.fill(
                        child: ValueListenableBuilder(
                          valueListenable: _saver,
                          builder: (_, on, _) => on ? const Screensaver() : const SizedBox.shrink(),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
