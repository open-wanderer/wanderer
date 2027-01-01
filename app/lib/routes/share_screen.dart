import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wanderer/actions/guard_online.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/wanderer_actor_search.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/object_share.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/share/shares_provider.dart';
import 'package:wanderer/provider/share/trail_link_share_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';

typedef _Subject = ({String name, bool public, List<String> privateTrails});

/// Who can open a trail or list of the user. Every change is saved at once.
class ShareScreen extends ConsumerStatefulWidget {
  final ShareTarget target;
  final String id;

  const ShareScreen({super.key, required this.target, required this.id});

  @override
  ConsumerState<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends ConsumerState<ShareScreen> {
  bool _saving = false;

  bool get _isList => widget.target == ShareTarget.list;

  Future<void> _save(Future<void> Function() change) async {
    final l10n = AppLocalizations.of(context)!;
    if (_saving || !guardOnline(ref, l10n)) return;
    final toasts = ref.read(toastProvider.notifier);
    setState(() => _saving = true);
    try {
      await change();
    } catch (e) {
      debugPrint('share_screen: ${widget.target.name} ${widget.id}: $e');
      toasts.add(
        ToastMessage(
          type: ToastType.error,
          icon: FontAwesomeIcons.circleExclamation,
          text: e is ListTrailsNotShared
              ? l10n.error_sharing_list_trails
              : l10n.error_sharing,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _add(_Subject subject, ActorSearchResult person) {
    if (!person.isLocal && !subject.public) {
      final l10n = AppLocalizations.of(context)!;
      ref
          .read(toastProvider.notifier)
          .add(
            ToastMessage(
              type: ToastType.warning,
              icon: FontAwesomeIcons.lock,
              text: _isList
                  ? l10n.share_list_must_be_public
                  : l10n.share_trail_must_be_public,
            ),
          );
      return;
    }
    _save(
      () => ref
          .read(sharesProvider(widget.target, widget.id).notifier)
          .add(person, privateTrails: subject.privateTrails),
    );
  }

  Future<void> _remove(_Subject subject, ObjectShare share) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.stop_sharing_confirm(_name(share))),
        content: subject.privateTrails.isEmpty
            ? null
            : Text(l10n.stop_sharing_list_note),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.remove, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _save(
      () => ref
          .read(sharesProvider(widget.target, widget.id).notifier)
          .remove(share),
    );
  }

  static String _name(ObjectShare share) {
    final actor = share.actor;
    if (actor == null) return '?';
    return actor.username.isNotEmpty ? actor.username : actor.preferredUsername;
  }

  AsyncValue<_Subject> _watchSubject(String? actorId) =>
      switch (widget.target) {
        ShareTarget.trail =>
          ref
              .watch(trailProvider(widget.id))
              .whenData(
                (trail) => (
                  name: trail.name,
                  public: trail.public,
                  privateTrails: const <String>[],
                ),
              ),
        ShareTarget.list =>
          ref
              .watch(listProvider(widget.id))
              .whenData(
                (list) => (
                  name: list.name,
                  public: list.public,
                  privateTrails: [
                    for (final trail in list.expand?.trails ?? const <Trail>[])
                      if (!trail.public && trail.author == actorId) trail.id,
                  ],
                ),
              ),
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final actorId = ref.watch(authProvider).value?.actorId;

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: const BackButton(),
        title: Text(_isList ? l10n.share_list : l10n.share_trail),
        bottom: _saving
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: _watchSubject(actorId).when(
        // Changes here refresh the trail or list; keep the page meanwhile.
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => WandererError(err: error, stack: stack),
        data: (subject) => _content(l10n, subject, actorId),
      ),
    );
  }

  Widget _content(AppLocalizations l10n, _Subject subject, String? actorId) {
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
    );
    final heading = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.bold,
    );
    final shares = ref.watch(sharesProvider(widget.target, widget.id));
    final people = shares.value;

    return AbsorbPointer(
      absorbing: _saving,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          Text(subject.name, style: heading),
          const SizedBox(height: 12),
          if (people != null) ...[
            WandererActorSearch(
              hintText: l10n.share_search_hint,
              emptyText: l10n.share_nobody_found,
              includeSelf: false,
              exclude: {?actorId, for (final share in people) share.actorId},
              onSelected: (person) => _add(subject, person),
              onCleared: () {},
            ),
            if (_isList) ...[
              const SizedBox(height: 8),
              Text(l10n.share_list_info, style: hint),
            ],
            const SizedBox(height: 24),
          ],
          Text(l10n.shared_with, style: heading),
          const SizedBox(height: 4),
          if (people != null) ...[
            if (people.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(l10n.not_shared, style: hint),
              ),
            for (final share in people) _person(l10n, subject, share),
            if (people.any((share) => !(share.actor?.isLocal ?? true)))
              Text(l10n.share_remote_view_only, style: hint),
          ] else if (shares.hasError)
            Text(l10n.error_loading_shares, style: hint)
          else
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          const SizedBox(height: 24),
          ..._link(l10n, subject, heading, hint),
        ],
      ),
    );
  }

  Widget _person(AppLocalizations l10n, _Subject subject, ObjectShare share) {
    final actor = share.actor;
    final isLocal = actor?.isLocal ?? true;
    return ListTile(
      key: ValueKey(share.id),
      contentPadding: EdgeInsets.zero,
      leading: ActorAvatar.fromActor(actor: actor, radius: 20),
      title: Text(_name(share), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: actor == null
          ? null
          : Text(
              isLocal
                  ? '@${actor.preferredUsername}'
                  : '@${actor.preferredUsername}@${actor.domain}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButton<bool>(
            value: share.canEdit,
            underline: const SizedBox.shrink(),
            // The server of someone else's instance can't take their edits.
            onChanged: isLocal
                ? (canEdit) {
                    if (canEdit == null || canEdit == share.canEdit) return;
                    _save(
                      () => ref
                          .read(
                            sharesProvider(widget.target, widget.id).notifier,
                          )
                          .setPermission(share, canEdit: canEdit),
                    );
                  }
                : null,
            items: [
              DropdownMenuItem(value: false, child: Text(l10n.can_view)),
              DropdownMenuItem(value: true, child: Text(l10n.can_edit)),
            ],
          ),
          IconButton(
            icon: const FaIcon(FontAwesomeIcons.xmark, size: 18),
            tooltip: l10n.remove,
            onPressed: () => _remove(subject, share),
          ),
        ],
      ),
    );
  }

  List<Widget> _link(
    AppLocalizations l10n,
    _Subject subject,
    TextStyle? heading,
    TextStyle? hint,
  ) {
    final user = ref.watch(authProvider).value;
    final token = _isList
        ? const AsyncData<String?>(null)
        : ref.watch(trailLinkShareProvider(widget.id));

    // A list has no access by link, and a public trail doesn't need it. A link
    // made while the trail was private stays valid, so it can be turned off.
    final showAccess =
        !_isList && (!subject.public || token.hasError || token.value != null);

    return [
      Text(l10n.public_access, style: heading),
      const SizedBox(height: 4),
      if (subject.public)
        Text(l10n.share_public_hint, style: hint)
      else if (_isList)
        Text(l10n.share_list_private_hint, style: hint),
      if (token.hasError)
        Text(l10n.error_loading_shares, style: hint)
      else if (showAccess && token.hasValue)
        RadioGroup<bool>(
          groupValue: token.value != null,
          onChanged: (enabled) {
            if (enabled == null || enabled == (token.value != null)) return;
            _save(
              () => ref
                  .read(trailLinkShareProvider(widget.id).notifier)
                  .setEnabled(enabled),
            );
          },
          child: Column(
            children: [
              RadioListTile<bool>(
                value: false,
                contentPadding: EdgeInsets.zero,
                // The theme's primary color is too dim in dark mode.
                activeColor: Theme.of(context).colorScheme.onSurface,
                title: Text(l10n.link_access_limited),
                subtitle: subject.public
                    ? null
                    : Text(l10n.link_access_limited_description),
              ),
              RadioListTile<bool>(
                value: true,
                contentPadding: EdgeInsets.zero,
                // The theme's primary color is too dim in dark mode.
                activeColor: Theme.of(context).colorScheme.onSurface,
                title: Text(l10n.link_access_everyone),
                subtitle: Text(l10n.link_access_everyone_description),
              ),
            ],
          ),
        ),
      const SizedBox(height: 16),
      if (user != null && token.hasValue)
        _LinkButtons(
          url: _url(user.serverUrl, user.preferredUsername, token.value),
        ),
    ];
  }

  /// The page on the web. Only the author gets here, so the handle is theirs.
  String _url(String serverUrl, String username, String? token) {
    final server = serverUrl.replaceFirst(RegExp(r'/+$'), '');
    final path = _isList ? 'lists' : 'trail/view';
    final query = token == null ? '' : '?share=$token';
    return '$server/$path/@$username/${widget.id}$query';
  }
}

class _LinkButtons extends ConsumerWidget {
  final String url;

  const _LinkButtons({required this.url});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () async {
              final toasts = ref.read(toastProvider.notifier);
              await Clipboard.setData(ClipboardData(text: url));
              toasts.add(
                ToastMessage(
                  type: ToastType.success,
                  icon: FontAwesomeIcons.copy,
                  text: l10n.link_copied,
                ),
              );
            },
            icon: FaIcon(FontAwesomeIcons.copy, size: 14, color: onSurface),
            label: Text(l10n.copy_link, style: TextStyle(color: onSurface)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ElevatedButton.icon(
            onPressed: () {
              // iPads anchor the share sheet to these buttons.
              final box = context.findRenderObject() as RenderBox?;
              SharePlus.instance.share(
                ShareParams(
                  text: url,
                  sharePositionOrigin: box == null
                      ? null
                      : box.localToGlobal(Offset.zero) & box.size,
                ),
              );
            },
            icon: const FaIcon(FontAwesomeIcons.shareNodes, size: 14),
            label: Text(l10n.share),
          ),
        ),
      ],
    );
  }
}
