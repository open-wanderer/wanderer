import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/actions/guard_online.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/list_share.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_share.dart';
import 'package:wanderer/provider/auth_provider.dart';

/// Shows that a trail or list is shared. A tap takes its author to the share
/// page, and tells everyone else who shared it and what they may do.
///
/// Takes no room while nothing is shared.
class ShareIndicator extends ConsumerWidget {
  final String _location;
  final String _authorId;
  final String? _authorName;
  final List<({String actorId, bool canEdit})> _shares;

  ShareIndicator.trail(Trail trail, {super.key})
    : _location = '/trail/${trail.id}/share',
      _authorId = trail.author,
      _authorName = trail.expand?.author?.username,
      _shares = [
        for (final share
            in trail.expand?.trailShareViaTrail ?? const <TrailShare>[])
          (
            actorId: share.actor,
            canEdit: share.permission == TrailPermission.edit,
          ),
      ];

  ShareIndicator.list(WandererList list, {super.key})
    : _location = '/list/${list.id}/share',
      _authorId = list.author,
      _authorName = list.expand?.author?.username,
      _shares = [
        for (final share
            in list.expand?.listShareViaList ?? const <ListShare>[])
          (
            actorId: share.actor,
            canEdit: share.permission == ListPermission.edit,
          ),
      ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actorId = ref.watch(authProvider).value?.actorId;
    if (_shares.isEmpty || actorId == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    const icon = FaIcon(FontAwesomeIcons.shareNodes, size: 18);
    if (_authorId == actorId) {
      return IconButton(
        icon: icon,
        tooltip: l10n.shared_with,
        onPressed: () {
          if (guardOnline(ref, l10n)) context.push(_location);
        },
      );
    }

    final own = _shares.firstWhereOrNull((share) => share.actorId == actorId);
    if (own == null) return const SizedBox.shrink();
    final author = _authorName ?? '?';
    return Tooltip(
      message: own.canEdit
          ? l10n.shared_by_edit(author)
          : l10n.shared_by_view(author),
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 3),
      child: const SizedBox.square(dimension: 48, child: Center(child: icon)),
    );
  }
}
