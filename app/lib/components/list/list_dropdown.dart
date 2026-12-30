import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/actions/guard_online.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_save_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';

enum ListAction { edit, share, delete }

/// Edit, share and delete, for those allowed to. Empty for everyone else.
class ListDropdown extends ConsumerStatefulWidget {
  final WandererList list;

  const ListDropdown({super.key, required this.list});

  @override
  ConsumerState<ListDropdown> createState() => _ListDropdownState();
}

class _ListDropdownState extends ConsumerState<ListDropdown> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final actorId = ref.watch(authProvider).value?.actorId;
    if (!widget.list.canEdit(actorId)) return const SizedBox.shrink();

    return PopupMenuButton<ListAction>(
      enabled: !_busy,
      offset: const Offset(0, 48),
      icon: FaIcon(
        FontAwesomeIcons.ellipsisVertical,
        color: Theme.of(context).colorScheme.onSurface,
        size: 18,
      ),
      style: IconButton.styleFrom(
        backgroundColor: Theme.of(context).colorScheme.surface,
      ),
      onSelected: (action) => switch (action) {
        ListAction.edit => _edit(l10n),
        ListAction.share => _share(l10n),
        ListAction.delete => _delete(l10n),
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: ListAction.edit,
          child: ListTile(
            leading: const FaIcon(FontAwesomeIcons.pen, size: 18),
            title: Text(l10n.edit),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        if (widget.list.isAuthor(actorId)) ...[
          PopupMenuItem(
            value: ListAction.share,
            child: ListTile(
              leading: const FaIcon(FontAwesomeIcons.shareNodes, size: 18),
              title: Text(l10n.share),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: ListAction.delete,
            child: ListTile(
              leading: const FaIcon(
                FontAwesomeIcons.trash,
                color: Colors.red,
                size: 18,
              ),
              title: Text(
                l10n.delete,
                style: const TextStyle(color: Colors.red),
              ),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ],
      ],
    );
  }

  /// Edits a fresh copy: saving sends the whole list, so one loaded long ago
  /// could undo what others changed since.
  Future<void> _edit(AppLocalizations l10n) async {
    if (!guardOnline(ref, l10n)) return;
    setState(() => _busy = true);
    try {
      final list = await fetchList(ref.read(apiProvider), widget.list.id);
      if (mounted) context.push('/list/${list.id}/edit', extra: list);
    } catch (e) {
      debugPrint('list_dropdown: loading "${widget.list.id}" failed: $e');
      if (mounted) _showError(l10n.error_loading_list);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _share(AppLocalizations l10n) {
    if (guardOnline(ref, l10n)) context.push('/list/${widget.list.id}/share');
  }

  Future<void> _delete(AppLocalizations l10n) async {
    if (!guardOnline(ref, l10n)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(l10n.delete_list_confirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.delete, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(listSaveProvider.notifier).delete(widget.list.id);
      if (mounted) context.canPop() ? context.pop() : context.go('/list');
    } catch (e) {
      debugPrint('list_dropdown: deleting "${widget.list.id}" failed: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(l10n.error_deleting_list);
    }
  }

  void _showError(String text) => ref
      .read(toastProvider.notifier)
      .add(
        ToastMessage(
          type: ToastType.error,
          icon: FontAwesomeIcons.circleExclamation,
          text: text,
        ),
      );
}
