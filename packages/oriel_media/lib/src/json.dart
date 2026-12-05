import 'dart:convert';
import 'dart:isolate';

import 'errors.dart';

/// Large library listings decode on a worker so scrolling can continue.
Future<dynamic> decodeServerJson(String text, {String context = ''}) async {
  if (text.isEmpty) return null;
  try {
    if (text.length < 64 * 1024) return jsonDecode(text);
    return await Isolate.run(() => jsonDecode(text));
  } on FormatException catch (e) {
    throw Offline(context.isEmpty ? 'invalid JSON: ${e.message}' : '$context: invalid JSON: ${e.message}');
  }
}
