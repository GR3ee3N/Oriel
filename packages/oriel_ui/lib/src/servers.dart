// The server the session is connected to.

import 'package:oriel_media/oriel_media.dart';

Provider? _current;

/// Valid only while the session is ready.
Provider provider() => _current ?? (throw StateError('no server'));

bool get hasProvider => _current != null;

void setProvider(Provider? p) => _current = p;

/// Drop cached replies from the server, if one is connected.
void invalidate() => _current?.invalidate();
