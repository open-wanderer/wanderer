import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/base/wanderer_no_results.dart';
import 'package:wanderer/components/base/wanderer_searchbar.dart';
import 'package:wanderer/components/list/list_trail_tile.dart';
import 'package:wanderer/components/trail/trail_quick_filter_bar.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail_summary.dart';
import 'package:wanderer/provider/list/list_trail_search_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';

/// Lets the user search trails and tick those that belong in a list.
///
/// Pushed by the list editor rather than through a location: [onToggle] runs
/// for each tap, and the page means nothing without the editor below it.
class ListTrailPickerScreen extends ConsumerStatefulWidget {
  /// Ids of the trails that start out ticked.
  final Set<String> selected;
  final void Function(TrailSummary trail, bool selected) onToggle;

  const ListTrailPickerScreen({
    super.key,
    required this.selected,
    required this.onToggle,
  });

  @override
  ConsumerState<ListTrailPickerScreen> createState() =>
      _ListTrailPickerScreenState();
}

class _ListTrailPickerScreenState extends ConsumerState<ListTrailPickerScreen> {
  late final _selected = {...widget.selected};
  String _query = '';

  void _toggle(TrailSummary trail) {
    final selected = !_selected.contains(trail.id);
    setState(
      () => selected ? _selected.add(trail.id) : _selected.remove(trail.id),
    );
    widget.onToggle(trail, selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final trails = ref.watch(listTrailSearchProvider(_query));

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: const BackButton(),
        title: Text(l10n.list_add_trails),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: WandererSearchBar(
              hintText: l10n.search_trails,
              onChanged: (query) {
                if (mounted) setState(() => _query = query.trim());
              },
            ),
          ),
          const TrailQuickFilterBar(filterId: kListTrailFilterId),
          // A filter change reloads behind the trails it keeps on screen.
          if (trails.isLoading && trails.hasValue)
            const LinearProgressIndicator(minHeight: 2),
          if (_query.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(l10n.your_trails, style: theme.textTheme.titleSmall),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: trails.when(
              skipLoadingOnReload: true,
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stack) => WandererError(err: error, stack: stack),
              data: _results,
            ),
          ),
        ],
      ),
    );
  }

  Widget _results(ListTrailSearchState state) {
    if (state.trails.isEmpty) {
      return _query.isEmpty
          ? Center(child: Text(AppLocalizations.of(context)!.no_trails_found))
          : WandererNoResults(query: _query);
    }
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < kPagedPrefetchExtent) {
          ref.read(listTrailSearchProvider(_query).notifier).loadNextPage();
        }
        return false;
      },
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: state.trails.length + (state.hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == state.trails.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final trail = state.trails[index];
          final selected = _selected.contains(trail.id);
          return Semantics(
            selected: selected,
            child: ListTrailTile(
              key: ValueKey(trail.id),
              trail: trail,
              onTap: () => _toggle(trail),
              trailing: FaIcon(
                selected
                    ? FontAwesomeIcons.solidCircleCheck
                    : FontAwesomeIcons.circlePlus,
                size: 20,
                color: selected ? Colors.green : null,
              ),
            ),
          );
        },
      ),
    );
  }
}
