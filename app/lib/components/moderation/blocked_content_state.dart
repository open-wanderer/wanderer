import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/actions/block_user.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/auth_provider.dart';

/// The states a screen goes through when its content may belong to a blocked
/// user: the notice, loading the content on request, showing it, and the way
/// back.
///
/// Nothing here outlives the screen. A reveal is not written to a provider, a
/// route or the device, so opening the screen again starts with the notice.
mixin BlockedContentState<W extends ConsumerStatefulWidget>
    on ConsumerState<W> {
  /// Whether the viewer chose to see the content and it has loaded.
  bool isRevealed = false;

  /// Whether the content is being loaded.
  bool isRevealing = false;

  /// Whether an unblock request is running.
  bool isUnblocking = false;

  /// Whether the server no longer returns the content, so loading it again
  /// cannot help.
  bool isUnavailable = false;

  /// Whether loading the content failed in a way another try can fix.
  bool hasRevealError = false;

  /// The title of the notice.
  final FocusNode noticeFocus = FocusNode();

  /// The name of the list, trail or profile once its content is shown.
  final FocusNode headingFocus = FocusNode();

  /// "Show anyway" in the notice.
  final FocusNode showAnywayFocus = FocusNode();

  int _revealRun = 0;
  String? _revealActorId;

  /// The blocked user whose content is shown, or null while it is not.
  String? get revealedActorId => isRevealed ? _revealActorId : null;

  /// Called whenever a reveal ends or fails, so the screen can drop what it
  /// loaded for it.
  @protected
  void clearRevealed() {}

  /// The blocked user whose content is being loaded or shown, or null.
  @protected
  String? get revealTargetId => _revealActorId;

  @override
  void initState() {
    super.initState();
    ref.listenManual(authProvider.select((a) => a.value?.id), (previous, next) {
      if (previous != next && _revealActorId != null) endReveal();
    });
  }

  @override
  void dispose() {
    _revealRun++;
    _revealActorId = null;
    clearRevealed();
    noticeFocus.dispose();
    headingFocus.dispose();
    showAnywayFocus.dispose();
    super.dispose();
  }

  /// Runs [load] for the content of [actorId] and shows the content when it
  /// succeeds. [onLoaded] receives the result before the screen changes.
  ///
  /// An answer that arrives after the reveal ended, because the user hid the
  /// content, was unblocked or the account changed, or after the screen
  /// closed, is dropped.
  Future<void> reveal<T>(
    Future<T> Function() load, {
    required String actorId,
    void Function(T value)? onLoaded,
  }) async {
    if (isRevealing || isRevealed || isUnblocking) return;
    final run = ++_revealRun;
    _revealActorId = actorId;
    setState(() {
      isRevealing = true;
      isUnavailable = false;
      hasRevealError = false;
    });
    try {
      final value = await load();
      if (!mounted || run != _revealRun) return;
      onLoaded?.call(value);
      setState(() {
        isRevealing = false;
        isRevealed = true;
      });
    } on DioException catch (e) {
      if (!mounted || run != _revealRun) return;
      final status = e.response?.statusCode;
      _failed(unavailable: status == 403 || status == 404);
    } catch (_) {
      if (!mounted || run != _revealRun) return;
      _failed(unavailable: false);
    }
  }

  void _failed({required bool unavailable}) {
    _revealActorId = null;
    clearRevealed();
    setState(() {
      isRevealing = false;
      isUnavailable = unavailable;
      hasRevealError = !unavailable;
    });
    if (!unavailable) _focusLater(showAnywayFocus);
  }

  /// Drops the revealed content and shows the notice again.
  void hideAgain() {
    endReveal();
    focusNotice();
  }

  /// Ends the reveal without moving focus: loading or loaded content is
  /// dropped and later answers are ignored.
  void endReveal() {
    _revealRun++;
    _revealActorId = null;
    clearRevealed();
    if (!mounted) return;
    if (isRevealed || isRevealing || isUnavailable || hasRevealError) {
      setState(() {
        isRevealed = false;
        isRevealing = false;
        isUnavailable = false;
        hasRevealError = false;
      });
    }
  }

  /// Ends the reveal when the record the screen reloaded has no block, so the
  /// viewer was unblocked somewhere else. [current] is that record's block.
  void endRevealIfUnblocked(ViewerBlock? current) {
    if (current != null || _revealActorId == null) return;
    endReveal();
  }

  /// Lifts the block on [actorId]; [blockId] is the block the screen's record
  /// names. On success the reveal ends and focus goes to the heading. Returns
  /// whether the block is gone.
  Future<bool> unblock({
    required String actorId,
    required String acct,
    required String blockId,
  }) async {
    if (isUnblocking) return false;
    setState(() => isUnblocking = true);
    final done = await unblockUser(
      context,
      ref,
      actorId: actorId,
      acct: acct,
      blockId: blockId,
    );
    if (!mounted) return done;
    setState(() => isUnblocking = false);
    if (done) {
      endReveal();
      focusHeading();
    }
    return done;
  }

  void focusNotice() => _focusLater(noticeFocus);

  void focusHeading() => _focusLater(headingFocus);

  void _focusLater(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) node.requestFocus();
    });
  }
}
