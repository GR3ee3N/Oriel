import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Run [f] once the current frame finishes painting.
void afterFrame(VoidCallback f) => WidgetsBinding.instance.addPostFrameCallback((_) => f());

/// Complete once the display add-on has drawn every frame presented so far.
Future<void> waitForDrawn() async {
  await ServicesBinding.instance.defaultBinaryMessenger.send('oriel/drawn', null);
}
