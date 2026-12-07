// Find Jellyfin servers on the box's network. Jellyfin answers a UDP
// broadcast of "who is JellyfinServer?" on port 7359 with its id, name and
// address. A server in a container can advertise an address only the
// container reaches, so each answer also offers the address it came from,
// on the advertised port.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

const _port = 7359;
final _question = utf8.encode('who is JellyfinServer?');

/// Servers on the same network answer within milliseconds.
const _listen = Duration(milliseconds: 1500);

final _trailingSlashes = RegExp(r'/+$');

/// The advertised address, then the same scheme and port at the sender.
List<String> _addresses(String advertised, String sender) {
  final out = [advertised.replaceFirst(_trailingSlashes, '')];
  final parts = Uri.tryParse(advertised);
  if (parts == null) return out;
  if (parts.host != sender) out.add('${parts.scheme.isEmpty ? 'http' : parts.scheme}://$sender${parts.hasPort ? ':${parts.port}' : ''}');
  return out;
}

Stream<FoundServer> find() async* {
  RawDatagramSocket? bound;
  try {
    bound = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    bound.broadcastEnabled = true;
  } on SocketException catch (e) {
    bound?.close();
    log('server discovery failed: $e');
    return;
  }
  final socket = bound;
  final found = StreamController<FoundServer>();
  final seen = <String>{};
  var stopped = false;
  Timer? timer;
  void stop() {
    if (stopped) return;
    stopped = true;
    timer?.cancel();
    socket.close();
    debug('discovery: broadcast finished (${seen.length} found)');
    if (!found.isClosed) found.close();
  }
  found.onCancel = stop;
  socket.listen((event) {
    if (event != RawSocketEvent.read || found.isClosed) return;
    final d = socket.receive();
    if (d == null) return;
    try {
      final reply = jsonDecode(utf8.decode(d.data)) as Map;
      final (id, name, address) = (reply['Id'], reply['Name'], reply['Address']);
      if (id is! String || name is! String || address is! String || id.isEmpty || name.isEmpty || address.isEmpty) return;
      final server = FoundServer(id: id, name: name, addresses: _addresses(address, d.address.address));
      if (seen.add('$id ${server.addresses.join(' ')}') && !found.isClosed) {
        debug('discovery: found ${server.name} at ${server.addresses.join(', ')}');
        found.add(server);
      }
    } on FormatException {
      // Not an answer.
    } on TypeError {
      // Not an answer.
    }
  }, onError: (Object e) {
    log('server discovery failed: $e');
    stop();
  });
  try {
    debug('discovery: broadcasting on UDP $_port');
    socket.send(_question, InternetAddress('255.255.255.255'), _port);
  } on SocketException catch (e) {
    log('server discovery failed: $e');
  }
  timer = Timer(_listen, stop);
  try {
    yield* found.stream;
  } finally {
    stop();
  }
}
