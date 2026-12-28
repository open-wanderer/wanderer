import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Runs [action] once [router] has left the `/` splash for a real route and the
/// navigator shows it. Returns a callback that cancels the wait.
///
/// Anything opened while the splash is still up does not survive: the redirect
/// leaves `/` as soon as auth settles and the reveal hold releases, and that
/// rebuild discards whatever sits on the splash page.
///
/// The router delegate reports the new location before the navigator has
/// rebuilt with its pages, so the location alone is too early. A dialog opened
/// in between still belongs to the splash page: it is removed with it and
/// returns null, as if it had been dismissed. [action] therefore waits for the
/// frame that swaps the pages.
///
/// Landing on an auth route drops [action] without running it.
VoidCallback runAfterSplash(GoRouter router, VoidCallback action) {
  const authRoutes = {'/login', '/register', '/welcome', '/select-server'};
  final delegate = router.routerDelegate;
  var done = false;
  var cancelled = false;

  void attempt() {
    if (done) return;
    final location = delegate.currentConfiguration.uri.path;
    if (location == '/') return; // Still on the splash: keep waiting.

    done = true;
    delegate.removeListener(attempt);
    if (authRoutes.contains(location)) return;

    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!cancelled) action();
      })
      ..scheduleFrame();
  }

  delegate.addListener(attempt);
  attempt();

  return () {
    cancelled = true;
    delegate.removeListener(attempt);
  };
}
