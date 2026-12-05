import 'package:flutter/widgets.dart';

/// Run [f] once the current frame finishes painting.
void afterFrame(VoidCallback f) => WidgetsBinding.instance.addPostFrameCallback((_) => f());
