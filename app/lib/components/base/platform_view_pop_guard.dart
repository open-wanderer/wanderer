import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Tears down a Hybrid Composition platform view before its route pops.
///
/// With `androidMode: hc` a MapLibre map is a real Android `SurfaceView` in
/// the platform view hierarchy rather than a texture composited into the
/// Flutter scene. That is what makes it cheap to render — it avoids the
/// GPU→CPU→GPU copy that cost 76% of a core — but it also means its teardown
/// is not synchronized with Flutter's frame pipeline. On pop the native
/// surface stays composited over the *destination* screen for a few hundred
/// milliseconds while Flutter has already moved on, and the compositor
/// juggling a live map surface mid-transition shows up as raster jank.
///
/// Watching the route's own animation and dropping the platform view the
/// moment the pop starts removes the surface up front, so there is nothing
/// left to linger. A cancelled back-swipe restores it automatically, since
/// the status returns to [AnimationStatus.forward].
///
/// Note there is no way to leave a snapshot behind in its place: platform
/// views under Hybrid Composition do not render into `RepaintBoundary`
/// captures. The replacement has to be a flat fill, so use the same colour
/// as the map's `androidForegroundLoadColor` to keep the swap invisible.
///
/// The way in has a similar problem on Android: creating the native map blocks
/// the UI thread, so doing it while the route slides in drops frames.
/// [platformViewEntering] lets a full-screen map wait until that is over.
mixin PlatformViewPopGuard<T extends StatefulWidget> on State<T> {
  ModalRoute<dynamic>? _route;
  bool _popping = false;
  bool _entered = defaultTargetPlatform != TargetPlatform.android;

  /// Whether the enclosing route is still animating in for the first time.
  /// Always false on platforms other than Android.
  bool get platformViewEntering => !_entered;

  /// Whether the platform view should be replaced by a placeholder because
  /// the enclosing route is currently popping.
  bool get platformViewPopping => _popping;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (identical(route, _route)) {
      // Also the way in for a widget that is not hosted in a route.
      _updateEntered();
      return;
    }
    _route?.animation?.removeStatusListener(_onRouteStatus);
    _route = route;
    // Null when this widget is not hosted in a route (e.g. embedded in a
    // tab or a sheet) — nothing to guard against in that case.
    _route?.animation?.addStatusListener(_onRouteStatus);
    _updateEntered();
  }

  void _updateEntered() {
    if (_entered) return;
    final route = _route;
    // To measure heroes, a pushed route is laid out offstage for one frame, and
    // its animation claims to be completed meanwhile. Look again afterwards: a
    // route without an animation reports no status change that would tell.
    if (route != null && route.offstage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _updateEntered();
        if (_entered) setState(() {});
      });
      return;
    }
    _entered = route?.animation?.isCompleted ?? true;
  }

  void _onRouteStatus(AnimationStatus status) {
    if (!_entered && status == AnimationStatus.completed && mounted) {
      _updateEntered();
      if (_entered) setState(() {});
    }
    final popping = status == AnimationStatus.reverse;
    if (popping == _popping || !mounted) return;
    setState(() => _popping = popping);
  }

  @override
  void dispose() {
    _route?.animation?.removeStatusListener(_onRouteStatus);
    super.dispose();
  }
}
