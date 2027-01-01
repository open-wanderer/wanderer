import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:maplibre/maplibre.dart' as ml;

/// Passes [event] to [handler], clicks from a fresh event-loop turn.
///
/// On Android the click listener is a blocking JNI callback: it runs Dart code
/// directly from native, and the microtasks it queues wait until something else
/// wakes the isolate. A `context.push` in the handler would then only take
/// effect on the next touch. A timer wakes the isolate itself; a microtask
/// would be stuck as well.
void deliverMapEvent(
  State state,
  ml.MapEvent event,
  void Function(ml.MapEvent event) handler,
) {
  if (event is! ml.MapEventClick) return handler(event);
  Timer.run(() {
    if (state.mounted) handler(event);
  });
}
