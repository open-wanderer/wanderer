import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:wanderer/util/map/contour_tile.dart';

typedef _Job = (int, TransferableTypedData, int, bool);
typedef _Result = (int, TransferableTypedData?);

/// Runs [contourTile] in one background isolate, so that tracing costs the main
/// isolate no frames. Nothing here throws to the caller.
class ContourWorker {
  /// A crash that repeats would otherwise start an isolate per tile.
  static const _maxDeaths = 3;

  final Map<int, Completer<Uint8List?>> _pending = {};
  Future<SendPort?>? _port;
  Isolate? _isolate;
  int _lastId = 0;
  int _deaths = 0;
  bool _closed = false;

  @visibleForTesting
  Isolate? get isolate => _isolate;

  bool get _off => _closed || _deaths >= _maxDeaths;

  /// The contour tile for [window], or `null` when it could not be made.
  Future<Uint8List?> trace(
    Uint8List window, {
    required int zoom,
    required bool imperial,
  }) async {
    if (_off) return null;
    final id = ++_lastId;
    final result = Completer<Uint8List?>();
    _pending[id] = result;
    try {
      final port = await (_port ??= _start());
      final _Job job = (
        id,
        TransferableTypedData.fromList([window]),
        zoom,
        imperial,
      );
      port?.send(job);
      if (port == null) _finish(id, null);
    } catch (e) {
      debugPrint('ContourWorker: job not sent (${e.runtimeType})');
      _finish(id, null);
    }
    return result.future;
  }

  void _finish(int id, Uint8List? tile) => _pending.remove(id)?.complete(tile);

  Future<SendPort?> _start() async {
    final messages = ReceivePort();
    final ready = Completer<SendPort?>();
    // The isolate's port first, then results, and `null` when it has exited.
    messages.listen((message) {
      switch (message) {
        case final SendPort port:
          ready.complete(port);
        case (final int id, final TransferableTypedData? tile):
          _finish(id, tile?.materialize().asUint8List());
        default:
          messages.close();
          _died();
          if (!ready.isCompleted) ready.complete(null);
      }
    });
    try {
      final isolate = await Isolate.spawn(
        _run,
        messages.sendPort,
        onExit: messages.sendPort,
        debugName: 'contours',
      );
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    } catch (e) {
      debugPrint('ContourWorker: could not start (${e.runtimeType})');
      messages.close();
      _died();
      ready.complete(null);
    }
    return ready.future;
  }

  void _died() {
    _isolate = null;
    _port = null;
    if (!_closed) _deaths++;
    _failPending();
  }

  void _failPending() {
    for (final id in _pending.keys.toList()) {
      _finish(id, null);
    }
  }

  void close() {
    _closed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _failPending();
  }

  static void _run(SendPort main) {
    final jobs = ReceivePort();
    main.send(jobs.sendPort);
    jobs.listen((message) {
      final (id, window, zoom, imperial) = message as _Job;
      TransferableTypedData? tile;
      try {
        tile = TransferableTypedData.fromList([
          contourTile(
            window.materialize().asUint8List(),
            zoom: zoom,
            imperial: imperial,
          ),
        ]);
      } catch (e) {
        debugPrint('ContourWorker: tracing failed (${e.runtimeType})');
      }
      final _Result result = (id, tile);
      main.send(result);
    });
  }
}
