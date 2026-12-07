// Find Silo servers on the box's network. Silo advertises itself over
// multicast DNS as a `_silo._tcp` service, with its server id in the TXT
// record, and answers only queries sent from port 5353, by multicast. The
// search shares that port with the box's own mDNS daemon and keeps every
// answer that names a Silo server's address and port.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

final _group = InternetAddress('224.0.0.251');
const _port = 5353;
const _service = '_silo._tcp.local';

/// Responders on the same network answer within a second.
const _listen = Duration(seconds: 2);
const _ptr = 12, _txt = 16, _srv = 33, _a = 1;

/// A multicast question for the service's instances (PTR).
Uint8List _query() {
  final b = BytesBuilder()..add([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final label in _service.split('.')) {
    b
      ..addByte(label.length)
      ..add(ascii.encode(label));
  }
  b.add([0, 0, _ptr, 0, 1]);
  return b.takeBytes();
}

/// A DNS name at [at], following compression; returns the name and the
/// offset after it.
(String, int) _name(ByteData data, int at, [int depth = 0]) {
  final labels = <String>[];
  while (true) {
    if (at >= data.lengthInBytes || depth > 20) throw const FormatException('truncated name');
    final n = data.getUint8(at);
    if (n == 0) return (labels.join('.'), at + 1);
    if (n & 0xc0 == 0xc0) {
      final (rest, _) = _name(data, data.getUint16(at) & 0x3fff, depth + 1);
      return ([...labels, if (rest.isNotEmpty) rest].join('.'), at + 2);
    }
    labels.add(utf8.decode(Uint8List.sublistView(data, at + 1, at + 1 + n), allowMalformed: true));
    at += 1 + n;
  }
}

/// TXT strings as key=value pairs.
Map<String, String> _txtOf(Uint8List data) {
  final out = <String, String>{};
  for (var at = 0; at < data.length;) {
    final n = data[at];
    final entry = utf8.decode(data.sublist(at + 1, (at + 1 + n).clamp(0, data.length)), allowMalformed: true);
    final eq = entry.indexOf('=');
    out.putIfAbsent((eq < 0 ? entry : entry.substring(0, eq)).toLowerCase(), () => eq < 0 ? '' : entry.substring(eq + 1));
    at += 1 + n;
  }
  return out;
}

/// What responses said, by name, until a server's records are complete.
class _Answers {
  // Instance names in the order they were heard, so the first stays first.
  final instances = <String>{};
  final srv = <String, (String, int)>{};
  final txt = <String, Map<String, String>>{};
  final a = <String, List<String>>{};

  void add(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 12) return;
    final flags = data.getUint16(2);
    if (flags & 0x8000 == 0) return;
    final qd = data.getUint16(4), records = data.getUint16(6) + data.getUint16(8) + data.getUint16(10);
    var at = 12;
    for (var i = 0; i < qd; i++) {
      at = _name(data, at).$2 + 4;
    }
    for (var i = 0; i < records; i++) {
      final (name, next) = _name(data, at);
      final key = name.toLowerCase();
      final kind = data.getUint16(next), length = data.getUint16(next + 8);
      final rdata = next + 10;
      if (kind == _ptr && key == _service) {
        instances.add(_name(data, rdata).$1);
      } else if (kind == _srv && length >= 7) {
        srv[key] = (_name(data, rdata + 6).$1.toLowerCase(), data.getUint16(rdata + 4));
      } else if (kind == _txt) {
        txt[key] = _txtOf(Uint8List.sublistView(bytes, rdata, rdata + length));
      } else if (kind == _a && length == 4) {
        final address = bytes.sublist(rdata, rdata + 4).join('.');
        final list = a.putIfAbsent(key, () => []);
        if (!list.contains(address)) list.add(address);
      }
      at = rdata + length;
    }
  }

  /// Servers with an id, a port and an address.
  List<FoundServer> servers() {
    final found = <String, FoundServer>{};
    for (final instance in instances) {
      final key = instance.toLowerCase();
      final id = txt[key]?['id'], target = srv[key];
      if (id == null || id.isEmpty || target == null) continue;
      final (host, port) = target;
      final addresses = [for (final a in a[host] ?? const <String>[]) 'http://$a:$port'];
      if (addresses.isEmpty) continue;
      final name = key.endsWith('.$_service') ? instance.substring(0, instance.length - _service.length - 1) : instance;
      final known = found[id];
      found[id] = FoundServer(id: id, name: known?.name ?? name, addresses: {...?known?.addresses, ...addresses}.toList());
    }
    return found.values.toList();
  }
}

Stream<FoundServer> find() async* {
  RawDatagramSocket? bound;
  try {
    bound = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _port, reuseAddress: true, reusePort: true);
    bound
      ..joinMulticast(_group)
      ..multicastHops = 255;
  } on SocketException catch (e) {
    bound?.close();
    log('server discovery failed: $e');
    return;
  }
  final socket = bound;
  final found = StreamController<FoundServer>();
  final answers = _Answers();
  final sent = <String, String>{};
  var stopped = false;
  Timer? timer;
  void stop() {
    if (stopped) return;
    stopped = true;
    timer?.cancel();
    socket.close();
    debug('discovery: mDNS finished (${sent.length} found)');
    if (!found.isClosed) found.close();
  }
  found.onCancel = stop;
  socket.listen((event) {
    if (event != RawSocketEvent.read || found.isClosed) return;
    final d = socket.receive();
    if (d == null) return;
    try {
      answers.add(d.data);
    } on FormatException {
      return;
    } on RangeError {
      return;
    }
    for (final s in answers.servers()) {
      final shown = '${s.name} ${s.addresses.join(' ')}';
      if (sent[s.id] == shown) continue;
      sent[s.id] = shown;
      debug('discovery: found ${s.name} at ${s.addresses.join(', ')}');
      if (!found.isClosed) found.add(s);
    }
  }, onError: (Object e) {
    log('server discovery failed: $e');
    stop();
  });
  try {
    debug('discovery: querying mDNS $_service');
    socket.send(_query(), _group, _port);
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
