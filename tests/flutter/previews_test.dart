import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_plex/src/client.dart';
import 'package:oriel_plex/src/playback.dart' show loadBif;

void main() {
  test('Plex previews use the indexed JPEG and handle incomplete files', () async {
    final data = Uint8List(94);
    final header = ByteData.sublistView(data)
      ..setUint32(0, 0x89424946)
      ..setUint32(12, 2, Endian.little)
      ..setUint32(16, 500, Endian.little)
      ..setUint32(68, 88, Endian.little)
      ..setUint32(72, 8, Endian.little)
      ..setUint32(76, 90, Endian.little)
      ..setUint32(80, 0xffffffff, Endian.little)
      ..setUint32(84, 94, Endian.little);
    data.setAll(88, [1, 2, 3, 4, 5, 6]);
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((r) {
      r.response.add(data);
      r.response.close();
    });
    final server = Server('Test', 'test', 'http://127.0.0.1:${http.port}', '', true);
    final bif = (await loadBif(server, '1'))!;
    final first = bif.frameAt(3.99) as BytesFrame;
    expect(first.bytes, [1, 2]);
    // Consecutive lookups in the same BIF interval reuse the identical frame.
    expect(identical(bif.frameAt(1.5), first), isTrue);
    final second = bif.frameAt(4) as BytesFrame;
    expect(second.bytes, [3, 4, 5, 6]);
    expect(identical(bif.frameAt(5), second), isTrue);
    final jpeg = second.bytes;
    expect(jpeg.buffer.lengthInBytes, jpeg.length);
    header.setUint32(84, 95, Endian.little);
    expect((await loadBif(server, '1'))?.frameAt(4), isNull);
    header.setUint32(12, 100, Endian.little);
    expect(await loadBif(server, '1'), isNull);
  });
}
