// Cached browse data, cleared after playback so screens reload watch state
// and progress; and short notices at the bottom of the screen.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

import 'session.dart';

/// Read by screens to reload when browse data changes.
final dataVersion = ValueNotifier(0);

/// The season each show's season screen showed last, for Back to focus its poster.
final lastSeason = <String, String>{};

void refresh() {
  session.invalidate();
  dataVersion.value++;
}

/// A message at the bottom of the screen for six seconds.
final noticeMessage = ValueNotifier<String?>(null);
Timer? _noticeTimer;

void notice(String text) {
  log('notice: $text');
  noticeMessage.value = text;
  _noticeTimer?.cancel();
  _noticeTimer = Timer(const Duration(seconds: 6), () => noticeMessage.value = null);
}

/// Back exits the app after confirmation.
final exitAsked = ValueNotifier(false);

void askExit() => exitAsked.value = true;

void answerExit(bool leave) {
  exitAsked.value = false;
  if (leave) bridge.send('exit');
}

/// The splash stays until Home's rows and the first item's artwork are ready.
final homeReady = ValueNotifier(false);
void markHomeReady() => homeReady.value = true;
void resetHomeReady() => homeReady.value = false;

/// The add-on's state, for widgets to rebuild on.
final appState = ValueNotifier<AppState>(bridge.state);

/// [appState], minus the updates that only move the playback position, for
/// widgets that don't show it.
final appSteady = ValueNotifier<AppState>(bridge.state);

void Function()? _stopState;
void Function() watchState() {
  _stopState?.call();
  final stop = bridge.onState((s) {
    appState.value = s;
    if (!s.timeOnly) appSteady.value = s;
  });
  _stopState = stop;
  return () {
    if (_stopState == stop) {
      _stopState = null;
      stop();
    }
  };
}
