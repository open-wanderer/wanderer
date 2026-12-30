import 'package:flutter/foundation.dart';

/// Decides when to alert the user that they have reached the end of the trail:
/// once per session, and not while paused.
class ArrivalAlert {
  ArrivalAlert({
    required bool alreadyArrived,
    required this.isEnabled,
    required this.onArrived,
  }) : _done = alreadyArrived;

  final bool Function() isEnabled;
  final VoidCallback onArrived;

  /// Also set when the arrival passed without an alert, so that none follows
  /// long after it.
  bool _done;

  void onPosition({required bool arrived, required bool paused}) {
    if (_done || !arrived) return;
    _done = true;
    if (!paused && isEnabled()) onArrived();
  }
}
