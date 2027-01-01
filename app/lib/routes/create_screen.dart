import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:wanderer/actions/request_background_location.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre/maplibre.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/components/route_planner/travel_profile_sheet.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/settings.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/pending_trail_import_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/models/route_travel_bucket.dart';
import 'package:wanderer/services/tracelet_position_source.dart';
import 'package:wanderer/actions/import_trail_file.dart';

/// Behind the plus button: where a new trail comes from, or a new list.
class CreateScreen extends ConsumerStatefulWidget {
  const CreateScreen({super.key});

  @override
  ConsumerState<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends ConsumerState<CreateScreen> {
  bool _importLoading = false;
  bool _plannerLoading = false;
  bool _recorderLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _takePendingImport();
    });
  }

  /// Requests location permission (mirroring `launch_navigation.dart`'s
  /// `launchNavigation` gate — `NavigationScreen` does not self-request it),
  /// then waits for a real GPS fix before pushing the trail-less
  /// GPS-recording session — without this, `NavigationScreen` has no
  /// `response.shape` to derive a map center from and would briefly open at
  /// `Geographic(0, 0)`. `_recorderLoading` drives the card's spinner and
  /// disables all cards for the duration, matching
  /// `_openPlanner`/`_importGpx`'s existing loading-flag pattern.
  Future<void> _openRecorder(AppLocalizations l10n) async {
    if (_recorderLoading) return;

    // Same entry-point picker `_openPlanner` uses — a trail-less recording
    // has no trail category for `costingForCategory` to derive "Follow
    // roads"' costing from at save time, so the choice is captured here
    // instead and threaded through to `NavigationScreen.recordingCosting`.
    final bucket = await showTravelProfileSheet(context);
    if (!mounted || bucket == null) return;

    void showError(String text) => ref
        .read(toastProvider.notifier)
        .add(
          ToastMessage(
            type: ToastType.error,
            icon: FontAwesomeIcons.triangleExclamation,
            text: text,
          ),
        );

    if (!await Geolocator.isLocationServiceEnabled()) {
      showError(l10n.location_services_disabled);
      return;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.deniedForever) {
      showError(l10n.location_permission_permanently_denied);
      return;
    }
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        showError(l10n.location_permission_denied);
        return;
      }
    }
    // Background location is what keeps tracking alive when the app is
    // cleared from recents — tracelet stops on task removal without it. Shows
    // Play's required disclosure before the system prompt on Android; recording
    // proceeds either way if declined.
    if (mounted) {
      permission = await requestBackgroundLocation(context, ref, permission);
    }

    if (!mounted) return;
    setState(() => _recorderLoading = true);
    try {
      // Settles the app-wide online status before the session starts — fire
      // and forget. The recorder's map no longer depends on it: the one style
      // path resolves from the persisted `/map/style-sources` copy when the
      // network is unreachable.
      unawaited(ref.read(onlineStatusProvider.notifier).refresh());
      final pos = await ref
          .read(foregroundPositionStreamProvider.notifier)
          .currentFix(timeout: const Duration(seconds: 20));
      if (!mounted) return;
      if (pos == null) {
        showError(l10n.location_unavailable);
        return;
      }
      context.push(
        '/record',
        extra: {
          'lat': pos.latitude,
          'lon': pos.longitude,
          'position': seedPositionFrom(pos),
          'costing': bucket.costing,
        },
      );
    } finally {
      if (mounted) setState(() => _recorderLoading = false);
    }
  }

  Future<void> _openPlanner(AppLocalizations l10n) async {
    if (_plannerLoading) return;
    final bucket = await showTravelProfileSheet(context);
    if (!mounted || bucket == null) return;

    setState(() => _plannerLoading = true);
    try {
      final center = await _resolveInitialCenter();
      if (!mounted) return;
      context.push(
        '/route-planner',
        extra: {
          'travelProfile': bucket.costing,
          'costingOptions': bucket.costingOptions,
          'lat': center.lat,
          'lon': center.lon,
        },
      );
    } finally {
      if (mounted) setState(() => _plannerLoading = false);
    }
  }

  Future<Geographic> _resolveInitialCenter() async {
    final settings = ref.read(settingsProvider);
    final fallback = _fallbackCenter(settings);

    if (settings?.behavior?.allowAutoGeolocate != true) return fallback;

    final pos = await ref
        .read(foregroundPositionStreamProvider.notifier)
        .currentFix(timeout: const Duration(seconds: 4));
    if (pos == null) return fallback;
    return Geographic(lat: pos.latitude, lon: pos.longitude);
  }

  Geographic _fallbackCenter(Settings? settings) {
    final loc = settings?.location;
    if (loc != null) return Geographic(lat: loc.lat, lon: loc.lon);

    return const Geographic(lat: 0, lon: 0);
  }

  Future<void> _importGpx(AppLocalizations l10n) async {
    if (_importLoading) return;

    // Android filters by MIME type and knows none for GPX, so a filter would
    // grey those files out. [importTrailFile] checks the extension anyway.
    final filter = !Platform.isAndroid;
    final picked = await FilePicker.pickFile(
      type: filter ? FileType.custom : FileType.any,
      allowedExtensions: filter ? trailImportExtensions : null,
    );
    final path = picked?.path;
    if (picked == null || path == null) return;

    await _importFile(path, picked.name, l10n);
  }

  /// Imports a file the OS handed to the app ("Open with" or the share sheet),
  /// parked in [pendingTrailImportProvider] by main.dart. Runs on first build
  /// for a cold start and from the listener in [build] when the file arrives
  /// while this screen is already open.
  void _takePendingImport() {
    // Only the visible instance: another one may sit further down the stack.
    if (_importLoading || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }
    final path = ref.read(pendingTrailImportProvider.notifier).take();
    if (path == null) return;
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return;
    _importFile(path, p.basename(path), l10n);
  }

  Future<void> _importFile(
    String path,
    String name,
    AppLocalizations l10n,
  ) async {
    setState(() => _importLoading = true);
    try {
      if (!mounted) return;
      await importTrailFile(
        ref: ref,
        path: path,
        name: name,
        navContext: context,
        l10n: l10n,
      );
    } finally {
      if (mounted) setState(() => _importLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isOnline = ref.watch(onlineStatusProvider);

    // Deferred: [_takePendingImport] clears the provider, which must not
    // happen while it is still notifying its listeners.
    ref.listen<String?>(pendingTrailImportProvider, (_, next) {
      if (next == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _takePendingImport();
      });
    });

    // Any in-flight action disables all cards, so a second tap cannot
    // race the first.
    final busy = _importLoading || _plannerLoading || _recorderLoading;

    final networkBlocked = busy || !isOnline;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.create),
        automaticallyImplyLeading: false,
      ),
      body: ListView(
        // Clears the shell's bottom app bar and the docked FAB's overhang.
        padding: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          _SectionTitle(l10n.new_trail),
          _SourceActionCard(
            icon: FontAwesomeIcons.route,
            title: l10n.trail_source_planner,
            description: l10n.trail_source_planner_description,
            isLoading: _plannerLoading,
            onTap: networkBlocked ? null : () => _openPlanner(l10n),
          ),
          const SizedBox(height: 8),
          _SourceActionCard(
            icon: FontAwesomeIcons.solidCircleDot,
            title: l10n.trail_source_record,
            description: l10n.trail_source_record_description,
            isLoading: _recorderLoading,
            onTap: busy ? null : () => _openRecorder(l10n),
          ),
          const SizedBox(height: 8),
          _SourceActionCard(
            icon: FontAwesomeIcons.fileArrowUp,
            title: l10n.trail_source_import,
            description: l10n.trail_source_import_description,
            isLoading: _importLoading,
            onTap: busy ? null : () => _importGpx(l10n),
          ),
          const SizedBox(height: 16),
          _SectionTitle(l10n.new_list),
          _SourceActionCard(
            icon: FontAwesomeIcons.list,
            title: l10n.create_list,
            description: l10n.create_list_description,
            onTap: networkBlocked ? null : () => context.push('/list/create'),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;

  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _SourceActionCard extends StatelessWidget {
  final FaIconData icon;
  final String title;
  final String description;
  final VoidCallback? onTap;
  final bool isLoading;

  const _SourceActionCard({
    required this.icon,
    required this.title,
    required this.description,
    this.onTap,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final disabled = onTap == null && !isLoading;

    final resolvedBgColor = disabled
        ? theme.colorScheme.onSurface.withValues(alpha: 0.05)
        : theme.colorScheme.secondaryContainer.withValues(alpha: 0.4);
    final resolvedIconColor = disabled
        ? theme.colorScheme.onSurface.withValues(alpha: 0.38)
        : theme.colorScheme.onSurface.withValues(alpha: 1);
    final resolvedTitleColor = disabled
        ? theme.colorScheme.onSurface.withValues(alpha: 0.38)
        : null;
    final resolvedDescriptionColor = disabled
        ? theme.colorScheme.onSurface.withValues(alpha: 0.38)
        : theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final resolvedBorderColor = disabled
        ? theme.colorScheme.outline.withValues(alpha: 0.3)
        : theme.colorScheme.outline;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: resolvedBorderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: resolvedBgColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: FaIcon(icon, color: resolvedIconColor),
              ),
              const SizedBox(width: 16),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: resolvedTitleColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: resolvedDescriptionColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),

              if (isLoading)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                FaIcon(
                  FontAwesomeIcons.chevronRight,
                  size: 16,
                  color: disabled
                      ? theme.colorScheme.onSurface.withValues(alpha: 0.38)
                      : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
