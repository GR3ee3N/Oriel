// The app's link to its Kodi add-on: a Unix socket carrying one JSON object
// per line each way (addon/link.py). The add-on sends its state, the
// playback position as it moves, remote keys and command replies; the app
// sends commands.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'log.dart';
import 'video.dart';

/// The add-on's socket, which the add-on passes in.
final String linkPath = Platform.environment['ORIEL_LINK'] ?? '/run/oriel-app/app.sock';

/// How long a command waits for the add-on to connect and to reply.
const _timeout = Duration(seconds: 10);

/// Failure codes: invalid request, unavailable app state, unexpected handler
/// failure, no reply in time with unknown outcome, or unreachable add-on.
enum FailureCode { invalid, unavailable, failed, timeout, unreachable }

class CommandFailure implements Exception {
  CommandFailure(this.message, this.code);
  final String message;
  final FailureCode code;

  @override
  String toString() => message;
}

enum FontsStatus { missing, downloading, installed, outdated, failed }

/// The extra fonts, as addon/fonts.py reports them.
class Fonts {
  Fonts.fromJson(Map<String, Object?> j)
      : status = FontsStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => FontsStatus.missing),
        size = (j['size'] as num?)?.toInt() ?? 0,
        received = (j['received'] as num?)?.toInt() ?? 0,
        version = j['version'] as String?,
        error = j['error'] as String?,
        scripts = (j['scripts'] as List?)?.cast<String>() ?? const [];

  final FontsStatus status;

  /// The package's size and the bytes downloaded so far.
  final int size, received;

  /// The installed package's version; null when none is installed.
  final String? version;

  /// The last download's error.
  final String? error;

  /// Unicode script names the package covers.
  final List<String> scripts;
}

/// The add-on's state, as its `state()` publishes it, read once per message.
class AppState {
  const AppState._({
    this.timeOnly = false,
    this.run = '',
    this.screensaver,
    this.mode = Mode.browse,
    this.player = Player.idle,
    this.fonts,
  });

  factory AppState.fromJson(Map<String, Object?> j) => AppState._(
        run: j['run'] as String? ?? '',
        screensaver: j['screensaver'] as num?,
        mode: Mode.values.firstWhere((m) => m.name == j['mode'], orElse: () => Mode.browse),
        player: Player.fromJson(j['player'] as Map<String, Object?>? ?? const {}),
        fonts: j['fonts'] is Map<String, Object?> ? Fonts.fromJson(j['fonts']! as Map<String, Object?>) : null,
      );

  /// Before the add-on's first message.
  static const initial = AppState._();

  /// True when only the playback position changed since the last state.
  final bool timeOnly;

  /// Id of the current add-on run; it survives restarts of the app. Empty until connected.
  final String run;

  /// Kodi's idle delay in minutes; null when Kodi's screensaver is off.
  final num? screensaver;
  final Mode mode;
  final Player player;

  /// Null when this build has no font package.
  final Fonts? fonts;

  AppState _at(double time) => AppState._(
        timeOnly: true,
        run: run,
        screensaver: screensaver,
        mode: mode,
        player: player.at(time),
        fonts: fonts,
      );
}

class Bridge {
  Bridge({String? path, Duration reconnectDelay = const Duration(seconds: 1)})
      : _path = path,
        _reconnectDelay = reconnectDelay;
  static final instance = Bridge();

  final String? _path;
  final Duration _reconnectDelay;
  AppState _state = AppState.initial;
  final _listeners = <void Function(AppState)>[];
  Completer<Socket> _socket = Completer();
  Socket? _current;
  bool _started = false;
  bool _closed = false;
  int _lastId = 0;
  final _pending = <int, ({String cmd, Completer<Object?> reply})>{};

  /// Receives each remote key's name, as the add-on's KEYS table names it.
  void Function(String key)? onKey;

  double? _keyTime;

  /// Monotonic timestamp (seconds) of the remote key currently being
  /// dispatched through [onKey], or null outside a key callback or when absent.
  double? get keyTime => _keyTime;

  /// Whether the socket to the add-on is currently open.
  bool get connected => _socket.isCompleted;

  /// The latest state. Each update replaces the object rather than changing it.
  AppState get state => _state;

  /// Call [listener] with each new state; the returned function removes it.
  void Function() onState(void Function(AppState) listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void _update(AppState next) {
    _state = next;
    for (final l in List.of(_listeners)) {
      try {
        l(next);
      } catch (e) {
        log('bridge: state listener failed: $e');
      }
    }
  }

  /// Send a command and return its result, failing with [CommandFailure].
  /// The add-on runs commands in the order they arrive.
  Future<T?> call<T>(String cmd, [Map<String, Object?> fields = const {}]) async {
    final Socket socket;
    try {
      socket = await _socket.future.timeout(_timeout);
    } on TimeoutException {
      throw CommandFailure('$cmd: the add-on is unreachable', FailureCode.unreachable);
    }
    final id = ++_lastId;
    final reply = Completer<Object?>();
    _pending[id] = (cmd: cmd, reply: reply);
    try {
      socket.add(utf8.encode('${jsonEncode({...fields, 'cmd': cmd, 'id': id})}\n'));
      return await reply.future.timeout(_timeout) as T?;
    } on TimeoutException {
      throw CommandFailure('$cmd: no reply in time', FailureCode.timeout);
    } finally {
      _pending.remove(id);
    }
  }

  /// Send a command and log any failure.
  void send(String cmd, [Map<String, Object?> fields = const {}]) {
    call(cmd, fields).catchError((Object e) {
      log('bridge: $e');
      return null;
    });
  }

  /// Connect once at app startup; the bridge reconnects whenever the link drops.
  void connect() {
    if (_started || _closed) return;
    _started = true;
    _listen();
  }

  /// Stop reconnecting and close the active socket.
  void close() {
    _closed = true;
    _current?.destroy();
    _current = null;
  }

  Future<void> _listen() async {
    while (!_closed) {
      Socket? socket;
      try {
        socket = await Socket.connect(InternetAddress(_path ?? linkPath, type: InternetAddressType.unix), 0);
        if (_closed) return;
        _current = socket;
        if (!_socket.isCompleted) _socket.complete(socket);
        await for (final line in utf8.decoder.bind(socket).transform(const LineSplitter())) {
          _receive(line);
        }
      } catch (e) {
        if (!_closed) log('bridge: $e');
      } finally {
        socket?.destroy();
        if (identical(_current, socket)) _current = null;
      }
      if (_socket.isCompleted) _socket = Completer();
      for (final p in _pending.values.toList()) {
        if (!p.reply.isCompleted) {
          p.reply.completeError(CommandFailure('${p.cmd}: the add-on went away', FailureCode.unreachable));
        }
      }
      _pending.clear();
      if (_closed) return;
      await Future<void>.delayed(_reconnectDelay);
    }
  }

  void _receive(String line) {
    final Map<String, Object?> m;
    try {
      m = jsonDecode(line) as Map<String, Object?>;
    } catch (e) {
      log('bridge: unreadable line: $e');
      return;
    }
    switch (m) {
      case {'state': final Map<String, Object?> state}:
        try {
          _update(AppState.fromJson(state));
        } catch (e) {
          log('bridge: unreadable state: $e');
        }
      case {'time': final num time}:
        _update(_state._at(time.toDouble()));
      case {'key': final String key}:
        final t = m['t'];
        _keyTime = t is num && t.isFinite ? t.toDouble() : null;
        try {
          onKey?.call(key);
        } catch (e) {
          log('bridge: key listener failed: $e');
        } finally {
          _keyTime = null;
        }
      case {'reply': final int id}:
        final p = _pending.remove(id);
        if (p == null || p.reply.isCompleted) return;
        final error = m['error'];
        if (error == null) {
          p.reply.complete(m['result']);
        } else {
          final code = FailureCode.values.firstWhere((c) => c.name == m['code'], orElse: () => FailureCode.failed);
          p.reply.completeError(CommandFailure('${p.cmd}: $error', code));
        }
    }
  }

  /// Tell the add-on the first screen is drawn.
  void ready() => send('ready');
}

/// The app's bridge to its add-on.
final bridge = Bridge.instance;

/// The add-on's id for this app run, once the first state has arrived.
Future<String> runId() {
  if (bridge.state.run.isNotEmpty) return Future.value(bridge.state.run);
  final done = Completer<String>();
  late void Function() stop;
  stop = bridge.onState((s) {
    if (s.run.isEmpty || done.isCompleted) return;
    stop();
    done.complete(s.run);
  });
  return done.future;
}
