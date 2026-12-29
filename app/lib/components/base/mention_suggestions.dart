import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/util/actor_search.dart';
import 'package:wanderer/util/mentions.dart';

/// The highlight behind mentions, the same colors as on the web.
Color mentionBackground(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFF334155)
    : const Color(0xFFDBEAFE);

/// People matching the handle being typed, in a row that takes the place of
/// the editor's toolbar. Shows [fallback] while there is nobody to offer, also
/// when the search fails because the device is offline.
class MentionSuggestions extends ConsumerStatefulWidget {
  /// What was typed after the `@`.
  final String query;
  final ValueChanged<ActorSearchResult> onSelected;
  final VoidCallback onClose;
  final Widget fallback;

  const MentionSuggestions({
    super.key,
    required this.query,
    required this.onSelected,
    required this.onClose,
    required this.fallback,
  });

  @override
  ConsumerState<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends ConsumerState<MentionSuggestions> {
  Timer? _debounce;
  List<ActorSearchResult> _actors = const [];

  @override
  void initState() {
    super.initState();
    _scheduleSearch();
  }

  @override
  void didUpdateWidget(MentionSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) _scheduleSearch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _search() async {
    final query = widget.query;
    List<ActorSearchResult> actors;
    try {
      actors = await searchActors(
        ref.read(apiProvider),
        query,
        includeSelf: false,
      );
    } catch (_) {
      actors = const [];
    }
    if (!mounted || query != widget.query) return;
    setState(() => _actors = actors);
  }

  @override
  Widget build(BuildContext context) {
    if (_actors.isEmpty) return widget.fallback;
    return Row(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            children: [
              for (final actor in _actors)
                _Suggestion(
                  key: ValueKey(actor.id),
                  actor: actor,
                  onTap: () => widget.onSelected(actor),
                ),
            ],
          ),
        ),
        IconButton(
          tooltip: AppLocalizations.of(context)!.close,
          onPressed: widget.onClose,
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          icon: const FaIcon(FontAwesomeIcons.xmark),
        ),
      ],
    );
  }
}

class _Suggestion extends StatelessWidget {
  final ActorSearchResult actor;
  final VoidCallback onTap;

  const _Suggestion({super.key, required this.actor, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = actor.username.isNotEmpty
        ? actor.username
        : actor.preferredUsername;
    // The row's height is fixed, so its text can only grow a little.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              ActorAvatar(
                actorId: actor.id,
                imageUrl: actor.icon,
                nameSeed: actor.preferredUsername,
                radius: 14,
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    Text(
                      actorHandle(actor),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
