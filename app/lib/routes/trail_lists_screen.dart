import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/actions/confirm_share_trails.dart';
import 'package:wanderer/components/base/wanderer_empty_state.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/base/wanderer_no_results.dart';
import 'package:wanderer/components/base/wanderer_photo.dart';
import 'package:wanderer/components/base/wanderer_searchbar.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/object_share.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_save_provider.dart';
import 'package:wanderer/provider/list/own_lists_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/util/share/trail_access.dart';

/// The user's lists, ticked where they contain the trail [trailId]. A tap
/// adds the trail to a list or takes it out, and is saved at once.
class TrailListsScreen extends ConsumerStatefulWidget {
  final String trailId;

  const TrailListsScreen({super.key, required this.trailId});

  @override
  ConsumerState<TrailListsScreen> createState() => _TrailListsScreenState();
}

class _TrailListsScreenState extends ConsumerState<TrailListsScreen> {
  String _query = '';

  /// Lists whose change is on its way to the server.
  final Set<String> _saving = {};

  /// Lists that contained the trail when the page opened. They come first,
  /// and keep their place when tapped.
  Set<String>? _first;

  bool _contains(WandererList list) => list.trails.contains(widget.trailId);

  Future<void> _toggle(WandererList list) async {
    if (!_saving.add(list.id)) return;
    setState(() {});
    final l10n = AppLocalizations.of(context)!;
    final toasts = ref.read(toastProvider.notifier);
    final adding = !_contains(list);
    try {
      await ref
          .read(ownListsProvider.notifier)
          .setTrail(list.id, widget.trailId, included: adding);
      if (adding) await _offerToShare(list);
    } catch (e) {
      debugPrint('trail_lists_screen: changing list ${list.id} failed: $e');
      toasts.add(
        ToastMessage(
          type: ToastType.error,
          icon: FontAwesomeIcons.xmark,
          text: l10n.error_saving_list,
        ),
      );
    } finally {
      _saving.remove(list.id);
      if (mounted) setState(() {});
    }
  }

  /// Asks whether those who can open [list] should see the trail too, if it is
  /// a private one of the user. The trail is in the list either way.
  Future<void> _offerToShare(WandererList list) async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final api = ref.read(apiProvider);
    final toasts = ref.read(toastProvider.notifier);
    final saving = ref.read(listSaveProvider.notifier);
    final List<MissingAccess> missing;
    try {
      final readers = localReaders(
        await fetchShares(api, ShareTarget.list, list.id),
      );
      if (readers.isEmpty) return;
      final trail = (await api.get('/trail/${widget.trailId}')).data;
      // The lists on this page are all the user's own.
      if (trail['public'] == true || trail['author'] != list.author) return;
      missing = await findMissingAccess(
        api,
        readers: readers,
        trailIds: [widget.trailId],
      );
    } catch (e) {
      debugPrint('trail_lists_screen: checking access failed: $e');
      return;
    }
    if (missing.isEmpty || !mounted) return;
    if (await confirmShareTrails(context, missing) != true) return;
    try {
      await saving.shareTrails(missing);
    } catch (e) {
      debugPrint('trail_lists_screen: sharing the trail failed: $e');
      toasts.add(
        ToastMessage(
          type: ToastType.error,
          icon: FontAwesomeIcons.xmark,
          text: l10n.error_sharing_trails,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: const BackButton(),
        title: Text(l10n.manage_lists),
        actions: [
          IconButton(
            icon: const FaIcon(FontAwesomeIcons.plus, size: 18),
            tooltip: l10n.create_list,
            onPressed: () => context.push('/list/create'),
          ),
        ],
      ),
      body: ref
          .watch(ownListsProvider)
          .when(
            skipLoadingOnReload: true,
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, stack) => WandererError(err: error, stack: stack),
            data: (lists) => _content(l10n, lists),
          ),
    );
  }

  Widget _content(AppLocalizations l10n, List<WandererList> lists) {
    if (lists.isEmpty) {
      return WandererEmptyState(
        icon: FontAwesomeIcons.bookmark,
        title: l10n.no_own_lists,
        body: l10n.create_list_description,
        actionLabel: l10n.create_list,
        onAction: () => context.push('/list/create'),
      );
    }

    final first = _first ??= {
      for (final list in lists)
        if (_contains(list)) list.id,
    };
    final query = _query.toLowerCase();
    final matches = lists.where(
      (list) => list.name.toLowerCase().contains(query),
    );
    final shown = [
      ...matches.where((list) => first.contains(list.id)),
      ...matches.where((list) => !first.contains(list.id)),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: WandererSearchBar(
            hintText: l10n.search_lists,
            onChanged: (query) {
              if (mounted) setState(() => _query = query.trim());
            },
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? WandererNoResults(query: _query)
              : ListView.builder(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (context, index) => _row(l10n, shown[index]),
                ),
        ),
      ],
    );
  }

  Widget _row(AppLocalizations l10n, WandererList list) {
    final contains = _contains(list);
    final saving = _saving.contains(list.id);
    final image = list.getFileUrl(
      ref.watch(authProvider).value?.serverUrl ?? '',
      list.avatar,
      thumb: '600x0',
    );

    return Semantics(
      key: ValueKey(list.id),
      checked: contains,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        onTap: saving ? null : () => _toggle(list),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox.square(
            dimension: 48,
            child: image == null
                ? _placeholder(context)
                : WandererPhoto.network(image, errorBuilder: _placeholder),
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                list.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!list.public) ...[
              const SizedBox(width: 6),
              const FaIcon(FontAwesomeIcons.lock, size: 12),
            ],
          ],
        ),
        subtitle: Text('${list.trailCount} ${l10n.trail(list.trailCount)}'),
        trailing: saving
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : FaIcon(
                contains
                    ? FontAwesomeIcons.solidCircleCheck
                    : FontAwesomeIcons.circlePlus,
                size: 20,
                color: contains ? Colors.green : null,
              ),
      ),
    );
  }

  Widget _placeholder(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Center(
      child: SvgPicture.asset(
        'assets/svgs/empty_state_trail_${Theme.of(context).brightness.name}.svg',
        height: 24,
      ),
    ),
  );
}
