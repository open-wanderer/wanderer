import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/actions/guard_online.dart';
import 'package:wanderer/components/moderation/block_confirm_dialog.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/services/block_service.dart';
import 'package:wanderer/util/format.dart';

String? _signedInAccount(ProviderContainer container) =>
    container.read(authProvider).value?.id;

/// Blocks [actorId] for [accountId]. Sends nothing when that is not the
/// signed-in account, and answers superseded when the account changed while
/// the request ran.
Future<BlockResult> requestBlock(
  ProviderContainer container,
  String actorId, {
  required String accountId,
}) async {
  const superseded = (outcome: BlockOutcome.superseded, block: null);
  if (_signedInAccount(container) != accountId) return superseded;
  final result = await BlockService(container.read(apiProvider)).block(actorId);
  if (_signedInAccount(container) != accountId) return superseded;
  return result;
}

/// Lifts the block [blockId] for [accountId] with the same guard as
/// [requestBlock]. A block that is already gone counts as lifted.
Future<BlockOutcome> requestUnblock(
  ProviderContainer container,
  String blockId, {
  required String accountId,
}) async {
  if (_signedInAccount(container) != accountId) return BlockOutcome.superseded;
  final outcome = await BlockService(
    container.read(apiProvider),
  ).unblock(blockId);
  if (_signedInAccount(container) != accountId) return BlockOutcome.superseded;
  return outcome;
}

/// Asks for confirmation and then blocks [actor] for the signed-in account.
///
/// Returns the block the server created when it went through, and null when
/// the dialog was cancelled or the block was refused, did not apply or failed.
/// Offline, nothing is sent and the offline toast shows. A failed block shows an error toast; a successful one
/// shows a toast only when [toastOnDone] is set, for screens that stay as they
/// are and so give no other sign of the change.
Future<ViewerBlock?> confirmAndBlockUser(
  BuildContext context,
  WidgetRef ref,
  Actor actor, {
  bool toastOnDone = false,
}) async {
  final l10n = AppLocalizations.of(context)!;
  if (!guardOnline(ref, l10n)) return null;
  final accountId = ref.read(authProvider).value?.id;
  if (accountId == null) return null;

  final toasts = ref.read(toastProvider.notifier);
  final container = ProviderScope.containerOf(context, listen: false);
  final refresh = ref.read(contentRefreshProvider.notifier);
  final acct = actorHandle(actor.preferredUsername, actor.domain);

  BlockResult? result;
  final done = await showBlockConfirmDialog(
    context,
    acct: acct,
    onConfirm: () async {
      result = await requestBlock(container, actor.id, accountId: accountId);
      return result!.outcome == BlockOutcome.done;
    },
  );

  if (result?.outcome == BlockOutcome.done) refresh.reload();

  switch (result?.outcome) {
    case BlockOutcome.done when toastOnDone:
      toasts.add(userBlockedToast(l10n, acct));
    case BlockOutcome.failed:
      toasts.add(_error(l10n.error_blocking_user));
    case BlockOutcome.limit:
      toasts.add(_error(l10n.error_blocking_user_limit(kMaxBlocks)));
    case BlockOutcome.done || BlockOutcome.superseded || null:
      break;
  }
  return done ? result?.block : null;
}

/// The toast for a block after which the screen stays as it is.
ToastMessage userBlockedToast(AppLocalizations l10n, String acct) =>
    ToastMessage(
      type: ToastType.success,
      icon: FontAwesomeIcons.check,
      text: l10n.user_blocked(acct),
    );

/// Lifts the block on [actorId] for the signed-in account and shows the
/// result as a toast. Returns true when the block is gone. [blockId] is the
/// block record the screen's record names.
Future<bool> unblockUser(
  BuildContext context,
  WidgetRef ref, {
  required String actorId,
  required String acct,
  String? blockId,
}) async {
  final l10n = AppLocalizations.of(context)!;
  if (!guardOnline(ref, l10n)) return false;
  final accountId = ref.read(authProvider).value?.id;
  if (accountId == null) return false;

  final toasts = ref.read(toastProvider.notifier);
  final refresh = ref.read(contentRefreshProvider.notifier);
  final container = ProviderScope.containerOf(context, listen: false);
  final outcome = blockId == null
      ? BlockOutcome.failed
      : await requestUnblock(container, blockId, accountId: accountId);

  switch (outcome) {
    case BlockOutcome.done:
      refresh.reload();
      toasts.add(
        ToastMessage(
          type: ToastType.success,
          icon: FontAwesomeIcons.check,
          text: l10n.user_unblocked(acct),
        ),
      );
      return true;
    case BlockOutcome.superseded:
      return false;
    case BlockOutcome.failed || BlockOutcome.limit:
      toasts.add(_error(l10n.error_unblocking_user));
      return false;
  }
}

ToastMessage _error(String text) => ToastMessage(
  type: ToastType.error,
  icon: FontAwesomeIcons.circleExclamation,
  text: text,
);
