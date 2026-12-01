import 'dart:convert';
import 'dart:isolate';

/// Large library listings decode on a worker so scrolling can continue.
Future<dynamic> decodeServerJson(String text) async {
  if (text.isEmpty) return null;
  if (text.length < 64 * 1024) return jsonDecode(text);
  return Isolate.run(() => jsonDecode(text));
}
