import 'package:flutter_riverpod/flutter_riverpod.dart';

extension KeepValueOnError<T> on AsyncValue<T> {
  /// The value alone once a load that was to replace it has failed, so it stays
  /// on screen, also while the load is retried. `when(skipError: true)` is not
  /// enough for that: a load being retried counts as loading.
  AsyncValue<T> get keepingValueOnError =>
      hasError && hasValue ? AsyncData(requireValue) : this;
}
