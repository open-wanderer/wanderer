import 'package:wanderer/actions/confirm_discard_trail.dart';
import 'package:wanderer/components/map/map_ui_controls.dart';

import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart' show DioException;
import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:form_builder_validators/form_builder_validators.dart';
import 'package:go_router/go_router.dart';
import 'package:gpx/gpx.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:textfield_tags/textfield_tags.dart';
import 'package:wanderer/components/base/trail_map.dart';
import 'package:wanderer/components/base/wanderer_autocomplete.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/components/base/wanderer_date_picker.dart';
import 'package:wanderer/components/base/wanderer_photo_picker.dart';
import 'package:wanderer/components/base/wanderer_rich_text_editor.dart';
import 'package:wanderer/components/base/wanderer_text_field.dart';
import 'package:wanderer/components/trail/category_picker.dart';
import 'package:wanderer/components/trail/elevation_profile.dart';
import 'package:wanderer/components/trail/trail_difficulty_picker.dart';
import 'package:wanderer/components/trail/track_option_card.dart';
import 'package:wanderer/components/trail/waypoint_card.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/tag.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/valhalla_profile.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/category_preference_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/profile_trails_provider.dart';
import 'package:wanderer/provider/route_anchor_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/tag_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_save_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/util/category/preference_sort.dart';
import 'package:wanderer/util/exif.dart';
import 'package:wanderer/util/gpx/gpx.dart';
import 'package:wanderer/util/local/id.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/local_trail_store.dart';
import 'package:wanderer/util/geo/reverse_geocode.dart';
import 'package:wanderer/util/route/planner_handoff.dart';
import 'package:wanderer/util/route/track_transforms.dart';
import 'package:wanderer/util/route/valhalla.dart';
import 'package:wanderer/util/trail/capture_edit.dart';

class TrailCreateScreen extends ConsumerStatefulWidget {
  final Trail trail;
  const TrailCreateScreen({super.key, required this.trail});

  @override
  ConsumerState<TrailCreateScreen> createState() => _TrailCreateScreenState();
}

class _TrailCreateScreenState extends ConsumerState<TrailCreateScreen> {
  late Trail trail = widget.trail;

  // Pristine snapshot kept separate from `trail`, which is mutated in place —
  // diffing against `trail` itself would never detect changed waypoints.
  late Trail _originalTrail = widget.trail;
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  // Owned here (not by TrailForm) so _onSave can read the edited values back out.
  final _formKey = GlobalKey<FormBuilderState>();

  ml.MapController? _mapController;
  ml.Geographic? _elevationMarkerPosition;

  double sheetMinSize = 0.1;
  final sheetMediumSize = 0.4;
  final sheetMaxSize = 1.0;

  late final ValueNotifier<double> _sheetSize;

  bool _saving = false;
  bool _addingWaypointsFromPhotos = false;
  bool get _saveBlocked =>
      _saving || _transformingTrack || _addingWaypointsFromPhotos;
  List<String> _removedServerPhotos = [];
  final List<String> _removedPendingPhotos = [];
  static const _photoHydrationTimeout = Duration(seconds: 5);
  Future<bool>? _photoHydration;
  int _photoRevision = 0;
  String? _pendingCoverPath;

  // A track transform's network round trip is in flight; the switches stay
  // disabled until it lands.
  bool _transformingTrack = false;

  // Seeded from widget.trail.localId so re-opening an unsynced trail resumes
  // against the same local row instead of minting a new one.
  String? _localId;
  late final TrailSync _sync;
  late final EditorSaveScope? _openingScope;
  CaptureRowKey? _captureRow;
  Set<String> _confirmedEditorChildIds = {};
  Set<String> _confirmedEditorPhotoIds = {};
  bool _captureWaypointOutcomeUnconfirmed = false;

  bool _scopeIsCurrent() =>
      _openingScope != null && _sync.editorSaveScope() == _openingScope;

  // Ensures the default-category assignment below fires only once.
  bool _categoryDefaulted = false;

  // Ensures the default-privacy assignment below fires only once.
  bool _privacyDefaulted = false;

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(_onSheetSizeChanged);
    _sheetSize = ValueNotifier<double>(sheetMinSize);
    _localId = widget.trail.localId;
    _sync = ref.read(trailSyncProvider.notifier);
    _openingScope = _sync.editorSaveScope();
    final scope = _openingScope;
    if (_localId case final id? when scope != null) {
      final row = readOwnedCaptureRow(
        scope.store,
        localId: id,
        accountId: scope.account,
      );
      _captureRow = row == null
          ? _sync.captureHandoff(id)?.row
          : (
              store: scope.store,
              obxId: row.obxId,
              owner: scope.account,
              localId: id,
            );
    }
    _maybeResolveMissingLocation();
    unawaited(_ensurePhotoHydration());
  }

  Future<bool> _ensurePhotoHydration() => _photoHydration ??=
      _rehydratePendingPhotos().catchError((Object _) => false).then((ready) {
        if (!ready) _photoHydration = null;
        return ready;
      });

  Future<bool> _rehydratePendingPhotos() async {
    final user = ref.read(authProvider).value;
    final trailId = trail.id;
    if (user == null || !trailHasServerId(trailId)) return true;
    final api = ref.read(apiProvider);
    final base = api.options.baseUrl;
    final journal = ref.read(photoMutationServiceProvider);
    final paths = await journal.pendingPaths(
      PhotoTarget.trail(trailId),
      user.actorId,
      serverBaseUrl: base,
      excludeSources: trail.localPhotos,
    );
    final pendingWaypoints = <String, List<String>>{};
    for (final waypoint
        in trail.expand?.waypointsViaTrail ?? const <Waypoint>[]) {
      if (waypoint.id.isNotEmpty) {
        pendingWaypoints[waypoint.id] = await journal.pendingPaths(
          PhotoTarget.waypoint(waypoint.id),
          user.actorId,
          serverBaseUrl: base,
          excludeSources: waypoint.localPhotos,
        );
      }
    }
    if (!mounted ||
        !_scopeIsCurrent() ||
        trail.id != trailId ||
        api.options.baseUrl != base ||
        ref.read(authProvider).value?.actorId != user.actorId)
      return false;
    if (paths.isEmpty &&
        pendingWaypoints.values.every((paths) => paths.isEmpty))
      return true;
    List<Waypoint> hydrated(Trail model) => [
      for (final waypoint
          in model.expand?.waypointsViaTrail ?? const <Waypoint>[])
        waypoint.copyWith(
          localPhotos:
              {...waypoint.localPhotos, ...?pendingWaypoints[waypoint.id]}
                  .where(
                    (path) => !waypoint.removedPendingPhotos.contains(path),
                  )
                  .toList(),
        ),
    ];
    final picks =
        (_formKey.currentState?.fields['photos']?.value as List<String>?) ??
        trail.localPhotos;
    final merged = {
      ...picks,
      ...paths,
    }.where((path) => !_removedPendingPhotos.contains(path)).toList();
    setState(() {
      trail = trail.copyWith(
        localPhotos: merged,
        expand: trail.expand?.copyWith(waypointsViaTrail: hydrated(trail)),
      );
      _originalTrail = _originalTrail.copyWith(
        localPhotos: {..._originalTrail.localPhotos, ...paths}.toList(),
        expand: _originalTrail.expand?.copyWith(
          waypointsViaTrail: hydrated(_originalTrail),
        ),
      );
    });
    final form = _formKey.currentState;
    form?.fields['photos']?.setValue(merged, populateForm: false);
    form?.setInternalFieldValue('photos', merged);
    return true;
  }

  /// A draft trail handed in from the Route Planner or a recorded navigation
  /// track (see `buildDraftTrail`) carries `lat`/`lon` from its first track
  /// point, but no place-name `location` — unlike a plain GPX-file import,
  /// which gets `location` pre-computed server-side. Best-effort, fire-once:
  /// reverse-geocodes the first track point so the location field isn't
  /// blank in the create form.
  void _maybeResolveMissingLocation() {
    if (trail.location?.isNotEmpty ?? false) return;
    final firstPoint = trail.expand?.gpx?.allPoints.firstOrNull;
    if (firstPoint == null) return;
    unawaited(_resolveMissingLocation(firstPoint));
  }

  Future<void> _resolveMissingLocation(ml.Geographic firstPoint) async {
    try {
      final result = await searchLocationReverseStructured(
        ref.read(apiProvider),
        firstPoint.lat,
        firstPoint.lon,
        includeRoad: false,
      );
      if (!mounted || result == null) return;
      setState(() => trail = trail.copyWith(location: result.fullLabel));
      // WandererTextField's initialValue is only read on first build (see
      // flutter_form_builder's FormBuilderField.didUpdateWidget) — the
      // setState above alone would leave the visible field blank, so also
      // push the fetched value into the already-mounted form field directly.
      _formKey.currentState?.fields['location']?.didChange(result.fullLabel);
    } catch (_) {
      // Best-effort — leave location blank on failure, same silent-failure
      // precedent as _resolveAnchorLocation in route_anchor_provider.dart.
    }
  }

  @override
  void dispose() {
    _sheetController.removeListener(_onSheetSizeChanged);
    _sheetController.dispose();
    _sheetSize.dispose();
    super.dispose();
  }

  void _onSheetSizeChanged() {
    _sheetSize.value = _sheetController.size;
  }

  void _onWaypointMoved(Waypoint waypoint, ml.Geographic point) {
    if (_saving) return;
    _replaceWaypoint(waypoint.copyWith(lat: point.lat, lon: point.lon));
  }

  Future<void> _onEditWaypoint(BuildContext context, Waypoint waypoint) async {
    if (_saving) return;
    final updated = await context.push<Waypoint>(
      '/waypoint/create',
      extra: waypoint,
    );
    if (updated == null || !mounted || _saving) return;
    _replaceWaypoint(updated);
  }

  Future<void> _onCreateWaypoint(
    BuildContext context, {
    ml.Geographic? at,
  }) async {
    if (_saving) return;
    // Falls back to the map's current center when not called from a tap.
    final point = at ?? _mapController?.camera?.center;
    final stub = Waypoint(
      // Empty id + a minted local key, not a synthetic id: an id derived
      // from a timestamp would look already-uploaded to the drain's
      // `id.isEmpty` resume check and silently never reach the server.
      id: '',
      localKey: mintLocalId(),
      lat: point?.lat ?? trail.lat ?? 0,
      lon: point?.lon ?? trail.lon ?? 0,
      created: DateTime.now(),
      updated: DateTime.now(),
    );

    final waypoint = await context.push<Waypoint>(
      '/waypoint/create',
      extra: stub,
    );
    if (waypoint == null || !mounted || _saving) return;
    _appendWaypoint(waypoint);
  }

  /// Creates one waypoint per picked photo that has GPS EXIF data; photos
  /// without GPS are skipped and reported.
  Future<void> _onCreateWaypointsFromPhotos() async {
    if (_saving || _addingWaypointsFromPhotos) return;
    setState(() => _addingWaypointsFromPhotos = true);
    try {
      final picked = await ImagePicker().pickMultiImage();
      if (picked.isEmpty || !mounted) return;

      final now = DateTime.now();
      final created = <Waypoint>[];
      var skipped = 0;

      for (final photo in picked) {
        final coords = await readGpsFromImage(photo.path);
        if (!mounted) return;
        if (coords == null || coords.lat.isNaN || coords.lon.isNaN) {
          skipped++;
          continue;
        }
        created.add(
          _withDistanceFromStart(
            Waypoint(
              // Empty id + a minted local key -- see the identical comment in
              // `_onCreateWaypoint`.
              id: '',
              localKey: mintLocalId(),
              lat: coords.lat,
              lon: coords.lon,
              created: now,
              updated: now,
              localPhotos: [photo.path],
            ),
          ),
        );
      }

      if (!mounted || _saving) return;
      if (created.isNotEmpty) {
        setState(() {
          trail = trail.copyWith(
            expand: (trail.expand ?? const TrailExpand()).copyWith(
              waypointsViaTrail: [
                ...?trail.expand?.waypointsViaTrail,
                ...created,
              ],
            ),
          );
        });
      }

      if (skipped > 0) {
        _saveNotice(
          AppLocalizations.of(context)!.photos_skipped_no_gps(skipped),
          created.isEmpty ? ToastType.error : ToastType.warning,
        );
      }
    } finally {
      if (mounted) setState(() => _addingWaypointsFromPhotos = false);
    }
  }

  void _onDeleteWaypoint(Waypoint waypoint) {
    if (_saving) return;
    setState(() {
      trail = trail.copyWith(
        expand: (trail.expand ?? const TrailExpand()).copyWith(
          waypointsViaTrail: [...?trail.expand?.waypointsViaTrail]
            ..removeWhere((wp) => wp.listKey == waypoint.listKey),
        ),
      );
    });
  }

  /// Estimates [waypoint]'s `distanceFromStart` from the GPX track so it
  /// shows on the elevation profile immediately, ahead of the server value.
  Waypoint _withDistanceFromStart(Waypoint waypoint) {
    final gpx = trail.expand?.gpx;
    if (gpx == null) return waypoint;
    final distance = gpx.distanceFromStartTo(
      ml.Geographic(lat: waypoint.lat, lon: waypoint.lon),
    );
    if (distance == null) return waypoint;
    return waypoint.copyWith(distanceFromStart: distance);
  }

  void _appendWaypoint(Waypoint waypoint) {
    setState(() {
      trail = trail.copyWith(
        expand: (trail.expand ?? const TrailExpand()).copyWith(
          waypointsViaTrail: [
            ...?trail.expand?.waypointsViaTrail,
            _withDistanceFromStart(waypoint),
          ],
        ),
      );
    });
  }

  void _replaceWaypoint(Waypoint updated) {
    setState(() {
      trail = trail.copyWith(
        expand: (trail.expand ?? const TrailExpand()).copyWith(
          waypointsViaTrail: [
            for (final wp in trail.expand?.waypointsViaTrail ?? const [])
              if (wp.listKey != updated.listKey)
                wp
              else if (wp.lat == updated.lat && wp.lon == updated.lon)
                updated.copyWith(distanceFromStart: wp.distanceFromStart)
              else
                _withDistanceFromStart(updated),
          ],
        ),
      );
    });
  }

  /// Opens the Route Planner seeded from this trail's existing track and
  /// awaits the edited route back. `null` means the user backed out without
  /// saving. A non-null result is merged onto `trail` via
  /// [mergeRouteIntoTrail], preserving every other field.
  ///
  /// `travelProfile` is resolved from the LIVE form category/subcategory
  /// selection (not `trail.expand?.category`, a relation that is never
  /// populated on an unsaved draft) so re-opening the planner after manually
  /// fixing the category uses the corrected profile rather than reverting to
  /// pedestrian.
  ///
  /// The resolved costing passes through verbatim — an `auto`-mapped ("Car")
  /// trail correctly seeds the planner with `auto` rather than being clamped
  /// to pedestrian/bicycle.
  Future<void> _onEditRoute(
    BuildContext context,
    List<ml.Geographic> points,
  ) async {
    if (_saving) return;
    final profile = _liveValhallaProfile();

    final newGpx = await context.push<Gpx>(
      '/route-planner',
      extra: {
        'mode': 'edit',
        'seedAnchors': points,
        'seedSegmentPolylines': segmentPolylinesFromTrack(
          trail.expand!.gpx!,
          points,
        ),
        'travelProfile': profile?.costing ?? 'pedestrian',
        // Carry the resolved bike variant so an MTB/Gravel/Road trail
        // re-opens on its own bicycle_type instead of Valhalla's Hybrid
        // default.
        if (profile?.bicycleType != null)
          'costingOptions': <String, dynamic>{
            'bicycle_type': profile!.bicycleType,
          },
        'lat': trail.lat,
        'lon': trail.lon,
      },
    );
    if (newGpx == null || !mounted || _saving) return;
    // routeAnchorsProvider is keepAlive, so the just-finished planner
    // session's state is still readable here before it gets overwritten.
    final estimatedDurationSeconds = ref
        .read(routeAnchorsProvider)
        .estimatedDurationSeconds;
    setState(
      () => trail =
          mergeRouteIntoTrail(
            trail,
            newGpx,
            estimatedDurationSeconds: estimatedDurationSeconds,
          ).copyWith(
            // The planned route replaces the captured geometry, so the kept
            // original no longer describes this track and the transform
            // switches have nothing left to undo.
            originalGpxData: null,
            trackFollowsRoads: false,
            trackHeightsRecalculated: false,
          ),
    );
  }

  /// The Valhalla profile for the category currently picked in the form.
  ValhallaProfile? _liveValhallaProfile() {
    // Read the live field value directly — deliberately no saveAndValidate(),
    // which would surface unrelated validation errors mid-fill.
    final categoryValue =
        _formKey.currentState?.fields['category']?.value as String?;
    final subcategories = ref.read(subcategoryProvider);
    final selection = CategoryPicker.resolve(categoryValue, subcategories);
    // Fall back to the trail's own saved values only when the form field is
    // empty/unset (e.g. before the picker mounts a value).
    final categoryId = selection?.category ?? trail.category;
    final subcategoryId = selection?.subcategory ?? trail.subcategory;
    final category = (ref.read(categoryProvider).value ?? const [])
        .firstWhereOrNull((c) => c.id == categoryId);

    return resolveValhallaProfile(
      category: category,
      subcategoryId: subcategoryId,
      subcategories: subcategories,
    );
  }

  /// Re-derives the track from the kept original (`Trail.originalGpxData`)
  /// with the requested transforms, so either one can be switched off again
  /// until the trail is saved. Snapping matches against the category picked
  /// in the form right now.
  ///
  /// A transform that was asked for but did not take (the request failed) is
  /// reported, and the switch shows what the track actually is.
  Future<void> _onTrackTransformsChanged({
    required bool followRoads,
    required bool recalcHeights,
  }) async {
    final originalXml = trail.originalGpxData;
    if (originalXml == null || _transformingTrack || _saving) return;
    setState(() => _transformingTrack = true);

    try {
      final track = await applyTrackTransforms(
        ref,
        originalXml: originalXml,
        followRoads: followRoads,
        recalcHeights: recalcHeights,
        costing: _liveValhallaProfile()?.costing ?? 'pedestrian',
      );
      final measured = await measureTrack(track);
      if (!mounted) return;

      setState(() {
        trail = withTransformedTrack(trail, track, measured: measured);
        // Waypoint distances follow the new geometry.
        trail = trail.copyWith(
          expand: trail.expand!.copyWith(
            waypointsViaTrail: [
              for (final wp in trail.expand?.waypointsViaTrail ?? const [])
                _withDistanceFromStart(wp),
            ],
          ),
        );
      });

      if (track.followsRoads != followRoads ||
          track.heightsRecalculated != recalcHeights) {
        ref
            .read(toastProvider.notifier)
            .add(
              ToastMessage(
                type: ToastType.error,
                icon: FontAwesomeIcons.circleExclamation,
                text: AppLocalizations.of(context)!.track_transform_failed,
              ),
            );
      }
    } finally {
      if (mounted) setState(() => _transformingTrack = false);
    }
  }

  void _onServerPhotosChanged(List<String> remainingFilenames) {
    setState(() {
      _removedServerPhotos = _editorWebPhotos(
        trail,
        _confirmedEditorPhotoIds,
      ).where((p) => !remainingFilenames.contains(p)).toList();
    });
  }

  Future<void> _saveWithPhotoControlsLocked(BuildContext context) async {
    if (_saveBlocked) return;
    final l10n = AppLocalizations.of(context)!;
    if (!_scopeIsCurrent()) {
      _saveError(l10n.trail_save_scope_changed);
      return;
    }
    if (_captureWaypointOutcomeUnconfirmed) {
      _saveError(l10n.trail_save_waypoint_outcome_needs_review);
      return;
    }
    if (_captureRow case final row? when _sync.isCaptureDraining(row)) {
      final live = _currentCapture(row);
      if (live == null || !isLocalId(live.id)) {
        _saveError(l10n.trail_save_upload_in_progress);
        return;
      }
    }
    setState(() => _saving = true);
    try {
      // The opening read can be queued behind an upload. Only bound this
      // click's wait, not the read or the upload. A late read still merges
      // into the live draft, but cannot resume a timed-out save.
      final photosReady = await _ensurePhotoHydration().timeout(
        _photoHydrationTimeout,
        onTimeout: () => false,
      );
      if (!context.mounted) return;
      if (!_scopeIsCurrent()) {
        _saveError(l10n.trail_save_scope_changed);
        return;
      }
      if (!photosReady) {
        final row = _captureRow;
        _saveError(
          row != null && _sync.isCaptureDraining(row)
              ? l10n.trail_save_upload_in_progress
              : l10n.error_saving_trail,
        );
        return;
      }
      await _onSave(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _onSave(BuildContext context) async {
    final formState = _formKey.currentState;
    if (formState == null || !formState.saveAndValidate()) return;

    final scope = _openingScope!;

    final l10n = AppLocalizations.of(context)!;
    final values = formState.value;
    final setCover = formState.fields['photo_cover']?.isDirty == true;
    final subcategories = ref.read(subcategoryProvider);
    final categorySelection = CategoryPicker.resolve(
      values['category'] as String?,
      subcategories,
    );

    var localPhotoPaths = (values['photos'] as List<String>?) ?? const [];
    final selectedCover = values['photo_cover'] as String?;
    if (selectedCover != null && localPhotoPaths.contains(selectedCover)) {
      localPhotoPaths = [
        selectedCover,
        ...localPhotoPaths.where((path) => path != selectedCover),
      ];
    }

    final updatedTrail = trail.copyWith(
      name: values['name'] as String,
      location: values['location'] as String?,
      date: values['date'] as DateTime?,
      description: values['description'] as String? ?? '',
      public: values['public'] as bool? ?? false,
      completed: values['completed'] as bool? ?? false,
      difficulty: values[TrailDifficultyPicker.fieldName] as TrailDifficulty?,
      category: categorySelection?.category ?? trail.category,
      subcategory: categorySelection?.subcategory ?? trail.subcategory,
      expand: (trail.expand ?? const TrailExpand()).copyWith(
        tags: values['tags'] as List<Tag>? ?? const [],
      ),
    );

    await _submitTrail(
      scope,
      l10n,
      updatedTrail,
      localPhotoPaths,
      values,
      setCover,
    );
  }

  Future<void> _submitTrail(
    EditorSaveScope scope,
    AppLocalizations l10n,
    Trail draft,
    List<String> pickedPaths,
    Map<String, dynamic> values,
    bool setCover,
  ) async {
    final key = _captureRow;
    if (_localId != null && key == null) {
      _saveError(l10n.trail_save_unproven_capture);
      return;
    }
    try {
      final current = key == null ? null : _currentCapture(key);
      final saveMode = resolveLocalSaveModeForRow(
        screenTrail: draft,
        persistedLocalId: _localId,
        persisted: current?.toModel(includeGpx: false),
      );
      if (saveMode == LocalSaveMode.networkUpdate) {
        await _prepareNetworkSave(
          l10n,
          scope,
          key,
          draft,
          pickedPaths,
          values,
          setCover,
        );
      } else {
        await _saveLocally(l10n, scope, key, draft, pickedPaths, values);
      }
    } on CaptureEditRefusal catch (refusal) {
      _saveError(switch (refusal) {
        CaptureEditRefusal.identity => l10n.trail_save_unproven_capture,
        CaptureEditRefusal.queuedPhoto => l10n.trail_save_queued_photo,
        CaptureEditRefusal.pendingWaypoint => l10n.trail_save_pending_waypoint,
        CaptureEditRefusal.missingPhoto => l10n.trail_save_missing_photo,
      });
    } catch (e) {
      debugPrint('trail_create_screen: Save could not be prepared: $e');
      _saveError(l10n.error_saving_trail);
    }
  }

  TrailEntity? _currentCapture(CaptureRowKey key) {
    final row = key.store.box<TrailEntity>().get(key.obxId);
    return row != null && key.matches(row) ? row : null;
  }

  Future<void> _saveLocally(
    AppLocalizations l10n,
    EditorSaveScope scope,
    CaptureRowKey? key,
    Trail draft,
    List<String> pickedPaths,
    Map<String, dynamic> values,
  ) async {
    final localId = key?.localId ?? mintLocalId();
    final staged = <String>{};
    final documents = (await getApplicationDocumentsDirectory()).path;
    var committed = false;
    try {
      if (!mounted) return;
      if (!_scopeIsCurrent()) {
        _saveError(l10n.trail_save_scope_changed);
        return;
      }
      final photoCopy = await _copyPhotosForLocalSave(
        documents,
        scope.account,
        localId,
        draft,
        pickedPaths,
        staged,
      );
      if (!mounted) return;
      if (!_scopeIsCurrent()) {
        _saveError(l10n.trail_save_scope_changed);
        return;
      }
      if (photoCopy.failedCount > 0) {
        _saveError(l10n.trail_save_missing_photo);
        return;
      }

      Trail? previous;
      if (key == null) {
        saveNewLocalTrail(
          scope.store,
          trail: draft,
          ownerAccountId: scope.account,
          authorActorId: scope.actor,
          localId: localId,
          trailLocalPhotos: photoCopy.trailPhotos,
          waypointLocalPhotosByKey: photoCopy.waypointPhotosByKey,
        );
        committed = true;
        // Publish only once the write succeeded.
        _localId = localId;
        final row = readOwnedCaptureRow(
          scope.store,
          localId: localId,
          accountId: scope.account,
        )!;
        _captureRow = (
          store: scope.store,
          obxId: row.obxId,
          owner: scope.account,
          localId: localId,
        );
      } else {
        final outcome = updateLocalTrail(
          scope.store,
          trail: draft,
          localId: localId,
          trailLocalPhotos: photoCopy.trailPhotos,
          waypointLocalPhotosByKey: photoCopy.waypointPhotosByKey,
          expectedRow: key,
          admit: (row) {
            if (!_scopeIsCurrent()) return LocalEditAdmission.refuse;
            final fresh = row.toModel();
            previous = fresh;
            if (!_sync.isCaptureDraining(key))
              return LocalEditAdmission.ordinary;
            return canSavePhotosDuringCapture(
                  current: fresh,
                  draft: draft,
                  trailPhotos: photoCopy.trailPhotos,
                  waypointPhotos: photoCopy.waypointPhotosByKey,
                  staged: staged,
                  hasServerPhotoEdits:
                      _removedServerPhotos.isNotEmpty ||
                      _removedPendingPhotos.any(
                        (path) => !fresh.localPhotos.contains(path),
                      ),
                )
                ? LocalEditAdmission.photosOnly
                : LocalEditAdmission.refuse;
          },
        );
        if (outcome != LocalUpdateOutcome.updated) {
          _saveError(
            !_scopeIsCurrent()
                ? l10n.trail_save_scope_changed
                : _sync.isCaptureDraining(key)
                ? l10n.trail_save_upload_in_progress
                : l10n.trail_save_capture_changed,
          );
          return;
        }
        committed = true;
      }
      final saved = _currentCapture(_captureRow!)!.toModel();
      // With the documents root known this cleanup runs synchronously until
      // return, so a new drain cannot interleave before bytes are pruned.
      if (previous case final prior?
          when !_sync.isCaptureDraining(_captureRow!)) {
        await deleteUnsyncedPhotoFiles(
          scope.account,
          localId,
          capturePicks(prior),
          documentsPath: documents,
          keep: capturePicks(saved),
        );
      }
      if (mounted && _scopeIsCurrent())
        await _finishLocalSave(saved, l10n, values);
    } finally {
      if (!committed && staged.isNotEmpty) {
        await deleteUnsyncedPhotoFiles(
          scope.account,
          localId,
          staged,
          documentsPath: documents,
        );
      }
    }
  }

  Future<void> _prepareNetworkSave(
    AppLocalizations l10n,
    EditorSaveScope scope,
    CaptureRowKey? key,
    Trail draft,
    List<String> pickedPaths,
    Map<String, dynamic> values,
    bool setCover,
  ) async {
    if (key == null) {
      await _saveViaNetwork(
        l10n,
        scope,
        _originalTrail,
        draft,
        newPhotoFiles: pickedPaths
            .map(File.new)
            .where((file) => file.existsSync())
            .toList(),
        submittedValues: values,
        setCover: setCover,
      );
      return;
    }

    final documents = (await getApplicationDocumentsDirectory()).path;
    if (!mounted) return;
    if (!_scopeIsCurrent()) {
      _saveError(l10n.trail_save_scope_changed);
      return;
    }
    if (_sync.isCaptureDraining(key)) {
      _saveError(l10n.trail_save_upload_in_progress);
      return;
    }
    final live = _currentCapture(key);
    final handoff = live == null ? _sync.captureHandoff(key.localId) : null;
    final serverId =
        live?.id ?? (handoff?.row == key ? handoff?.serverId : null);
    if (serverId == null ||
        serverId.isEmpty ||
        isLocalId(serverId) ||
        (draft.id.isNotEmpty && draft.id != serverId)) {
      throw CaptureEditRefusal.identity;
    }
    recordIdDirSegment(serverId);
    final stored = live?.toModel(includeGpx: false);
    final deliveredCopies = _originalTrail.localPhotos.isEmpty
        ? const <String>{}
        : ref
              .read(photoMutationServiceProvider)
              .confirmedEditorUploads(
                PhotoTarget.trail(serverId),
                actorId: scope.actor,
                serverBaseUrl: scope.base,
                documents: documents,
              )
              .keys
              .toSet();
    final edit = prepareCaptureNetworkEdit(
      baseline: _originalTrail.copyWith(author: scope.actor),
      draft: draft,
      capturedPoints: stored == null
          ? handoff!.waypoints
          : captureWaypoints(stored),
      confirmedEditorChildIds: _confirmedEditorChildIds,
      serverId: serverId,
      documents: documents,
      owner: scope.account,
      localId: key.localId,
      pickedPaths: pickedPaths,
      liveRoutePicks: stored?.localPhotos ?? const [],
      removedPendingPaths: _removedPendingPhotos,
      cover: values['photo_cover'] as String?,
      setCover: setCover,
      hasLiveCapture: live != null,
      deliveredRouteCopies: deliveredCopies,
    );
    final release = live == null
        ? null
        : _sync.tryLeaseCaptureEdit(key, serverId);
    if (live != null && release == null) {
      _saveError(l10n.trail_save_capture_changed);
      return;
    }
    try {
      await _saveViaNetwork(
        l10n,
        scope,
        edit.before,
        edit.after,
        newPhotoFiles: edit.newPhotoPaths.map(File.new).toList(),
        submittedValues: values,
        setCover: setCover,
        captureEdit: edit,
        reconcileRow: live == null ? null : key,
      );
    } finally {
      release?.call();
    }
  }

  Future<void> _saveViaNetwork(
    AppLocalizations l10n,
    EditorSaveScope scope,
    Trail baseline,
    Trail draft, {
    required List<File> newPhotoFiles,
    required Map<String, dynamic> submittedValues,
    required bool setCover,
    CaptureNetworkEdit? captureEdit,
    CaptureRowKey? reconcileRow,
  }) async {
    if (!trailHasServerId(draft.id) || isLocalId(draft.id)) {
      _saveError(l10n.trail_save_unproven_capture);
      return;
    }
    bool current() =>
        _scopeIsCurrent() &&
        (reconcileRow == null ||
            (_sync.isCaptureEditLeased(reconcileRow) &&
                _currentCapture(reconcileRow)?.id == draft.id));
    final session = PhotoWriteSession(
      scope.client,
      currentEpoch: () => current() ? scope.epoch : -1,
    );
    if (!current()) {
      _saveError(l10n.trail_save_scope_changed);
      return;
    }
    var accepted = false;
    var captureCheckpoint = false;
    var followupsFinished = false;
    try {
      final result = await ref
          .read(trailSaveProvider.notifier)
          .updateTrail(
            baseline,
            draft,
            authorId: scope.actor,
            newPhotos: newPhotoFiles,
            removedPhotoFilenames: List.of(_removedServerPhotos),
            removedPendingPaths: List.of(_removedPendingPhotos),
            coverPhoto: submittedValues['photo_cover'] as String?,
            setCover: setCover,
            oldPendingCoverPath: _pendingCoverPath,
            writeSession: session,
            captureEdit: captureEdit != null,
            onCaptureMetadataAccepted: captureEdit == null
                ? null
                : (acceptedTrail, trackFields) {
                    accepted = true;
                    if (reconcileRow != null &&
                        !applyNetworkEditToLocalRow(
                          reconcileRow,
                          trail: acceptedTrail,
                          expectedServerId: draft.id,
                          isCurrent: current,
                          trackFields: trackFields,
                        )) {
                      throw StateError(
                        'The leased capture changed during save',
                      );
                    }
                    captureCheckpoint = true;
                  },
          );
      accepted = true;
      followupsFinished = true;
      if (!current()) {
        _saveError(l10n.trail_save_outcome_unknown);
        return;
      }
      if (reconcileRow == null) {
        try {
          applyServerTrailToLibraryRow(
            scope.store,
            accountId: scope.account,
            trail: result.trail,
            waypointsAreAuthoritative:
                !result.hadWaypointFailures &&
                (captureEdit?.pending.isEmpty ?? true),
          );
        } catch (e) {
          debugPrint(
            'trail_create_screen: Library refresh after Save failed: $e',
          );
        }
      }
      if (!mounted) return;
      setState(() {
        // A failed child create/update/delete isn't authoritative. Don't
        // replace the mounted draft with a result that omitted that child,
        // and don't let another Save guess which operations to replay.
        if (captureEdit != null && result.hadWaypointFailures) {
          _captureWaypointOutcomeUnconfirmed = true;
        }
        final editorWaypoints = trail.expand?.waypointsViaTrail;
        final originalWaypoints = _originalTrail.expand?.waypointsViaTrail;
        trail =
            captureEdit?.restoreEditorSelection(result.trail) ?? result.trail;
        if (_captureWaypointOutcomeUnconfirmed) {
          trail = trail.copyWith(
            expand: trail.expand?.copyWith(waypointsViaTrail: editorWaypoints),
          );
        }
        if (reconcileRow != null) {
          _confirmedEditorChildIds = captureEdit!.confirmedEditorChildIds(
            result.trail,
          );
          _confirmedEditorPhotoIds = {
            for (final id in trail.photos.map(photoAssetId).nonNulls)
              if (_confirmedEditorPhotoIds.contains(id) ||
                  result.confirmedEditorPhotoIds.contains(id))
                id,
          };
          trail = trail.copyWith(
            localId: reconcileRow.localId,
            syncState: draft.syncState,
          );
        } else {
          _confirmedEditorChildIds = {};
          _confirmedEditorPhotoIds = {};
          _captureRow = null;
          _localId = null;
        }
        _adoptSavedPhotoSelection(pendingCoverPath: result.pendingCoverPath);
        if (_captureWaypointOutcomeUnconfirmed) {
          _originalTrail = _originalTrail.copyWith(
            expand: _originalTrail.expand?.copyWith(
              waypointsViaTrail: originalWaypoints,
            ),
          );
        }
      });
      _invalidateOwnTrailsList();
      await _resetSavedFields(submittedValues);
      if (!mounted || !current()) return;
      final warning =
          result.hadWaypointFailures ||
          result.hasPendingPhotos ||
          result.photoCleanupFailed ||
          result.rejectedPhotoCount > 0;
      ref
          .read(toastProvider.notifier)
          .add(
            ToastMessage(
              type: warning ? ToastType.warning : ToastType.success,
              icon: warning
                  ? FontAwesomeIcons.circleExclamation
                  : FontAwesomeIcons.circleCheck,
              text: captureEdit != null && result.hadWaypointFailures
                  ? l10n.trail_save_waypoint_outcome_partial
                  : result.rejectedPhotoCount > 0
                  ? l10n.photo_copy_failed_toast(result.rejectedPhotoCount)
                  : result.hadWaypointFailures
                  ? l10n.some_waypoints_failed_to_save
                  : result.photoCleanupFailed
                  ? l10n.trail_save_photo_cleanup_failed
                  : result.hasPendingPhotos
                  ? l10n.photos_pending_upload
                  : l10n.trail_saved_successfully,
            ),
          );
    } catch (e) {
      debugPrint('trail_create_screen: Network Save failed: $e');
      if (current() && captureCheckpoint && !followupsFinished) {
        if (mounted) _invalidateOwnTrailsList();
        _saveNotice(
          l10n.trail_save_followup_outcome_partial,
          ToastType.warning,
        );
        return;
      }
      _saveError(
        !current() ||
                accepted ||
                (captureEdit != null &&
                    (e is FormatException ||
                        (e is DioException && e.response == null)))
            ? l10n.trail_save_outcome_unknown
            : l10n.error_saving_trail,
      );
    }
  }

  void _saveError(String text) => _saveNotice(text, ToastType.error);

  void _saveNotice(String text, ToastType type) {
    if (!mounted) return;
    ref
        .read(toastProvider.notifier)
        .add(
          ToastMessage(
            type: type,
            icon: FontAwesomeIcons.circleExclamation,
            text: text,
          ),
        );
  }

  void _adoptSavedPhotoSelection({String? pendingCoverPath}) {
    _originalTrail = trail;
    _removedServerPhotos = [];
    _removedPendingPhotos.clear();
    _photoRevision++;
    _pendingCoverPath = pendingCoverPath;

    final form = _formKey.currentState;
    final cover =
        pendingCoverPath ?? _savedPhotoCover(trail, _confirmedEditorPhotoIds);
    // The picker and form must start this frame on the same selection. In
    // particular, never seed the new picker from the pre-save cover field.
    form?.fields['photo_cover']?.setValue(cover, populateForm: false);
    form?.setInternalFieldValue('photo_cover', cover);
    form?.fields['photos']?.setValue(trail.localPhotos, populateForm: false);
    form?.setInternalFieldValue('photos', trail.localPhotos);
  }

  Future<void> _resetSavedFields(Map<String, dynamic> submittedValues) async {
    final form = _formKey.currentState;
    // Reset only once the fields have the new initial values, and don't reset
    // a newer edit to a non-photo field while the submitted draft was saving.
    // The save wrapper keeps photo controls locked through this handoff, then
    // rebuilds the screen so its discard check sees the new dirty flags.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || form == null || !form.mounted) return;
    final current = form.instantValue;
    for (final MapEntry(key: name, value: field) in form.fields.entries) {
      if (name == 'photos' ||
          name == 'photo_cover' ||
          const DeepCollectionEquality().equals(
            current[name],
            submittedValues[name],
          )) {
        field.reset();
      }
    }
  }

  bool _canEditPhotos() => !_saving;

  /// Copies picked photos for a local-first save into app-owned storage
  /// under [accountId]'s [localId] -- the trail's own photos plus each
  /// waypoint that carries `localPhotos`, keyed on its `localKey` -- and
  /// returns the kept paths plus a total failure count.
  Future<
    ({
      List<String> trailPhotos,
      Map<String, List<String>> waypointPhotosByKey,
      int failedCount,
    })
  >
  _copyPhotosForLocalSave(
    String documents,
    String accountId,
    String localId,
    Trail forTrail,
    List<String> trailPhotoPaths,
    Set<String> staged,
  ) async {
    var failedCount = 0;

    final trailResult = await reconcileLocalPhotos(
      dir: unsyncedTrailPhotoDir(documents, accountId, localId),
      desiredPaths: trailPhotoPaths,
      documentsPath: documents,
      removeStale: false,
    );
    staged.addAll(trailResult.createdPaths);
    failedCount += trailResult.failedCount;

    final waypointPhotosByKey = <String, List<String>>{};
    for (final wp in captureWaypoints(forTrail)) {
      final key = wp.localKey;
      if (wp.localPhotos.isEmpty) continue;

      // A keyless waypoint has nowhere durable to keep a picked photo.
      if (key == null) {
        failedCount += wp.localPhotos.length;
        continue;
      }

      final waypointResult = await reconcileLocalPhotos(
        dir: unsyncedWaypointPhotoDir(documents, accountId, localId, key),
        desiredPaths: wp.localPhotos,
        documentsPath: documents,
        removeStale: false,
      );
      staged.addAll(waypointResult.createdPaths);
      failedCount += waypointResult.failedCount;
      waypointPhotosByKey[key] = waypointResult.paths;
    }

    return (
      trailPhotos: trailResult.paths,
      waypointPhotosByKey: waypointPhotosByKey,
      failedCount: failedCount,
    );
  }

  /// Notifies every other consumer of the row this screen just wrote.
  ///
  /// The local-first save path commits to ObjectBox, and this app has
  /// no ObjectBox `Query.watch()` streams anywhere, so an explicit
  /// invalidate is the ONLY propagation mechanism that exists. Without
  /// it the own-trails list -- which stays mounted beneath this pushed
  /// edit route (`maintainState: true`), keeping its auto-dispose
  /// provider alive -- holds its pre-edit snapshot until the hiker
  /// pull-to-refreshes, which reads as the edit having been lost.
  ///
  /// This is the same PAIR `trail_sync_provider` invalidates after a
  /// successful drain upload (`:303`, `:377`), spelled identically on
  /// purpose: a local save and an upload must produce the same
  /// refresh, and the family key must match the one
  /// `profile_trail_screen` watches or the invalidation is a silent
  /// no-op. The username is read FRESH here, never from a cached
  /// field.
  ///
  /// `ref.read(authProvider).value` is nullable -- it reads null during a
  /// token refresh in flight and in a mid-logout race (per project
  /// convention, `.value` not `.valueOrNull`). Interpolating that straight
  /// into the family key used to produce the literal string `'@null'`,
  /// which matches no mounted `profile_trail_screen` instance -- exactly
  /// the silent no-op the paragraph above warns against. The
  /// family key is now only ever built from a non-null handle;
  /// `trail_sync_provider.dart`'s counterpart (`:420`) is correct because it
  /// reads the non-nullable `userEntity.preferredUsername`, and the two
  /// must stay behaviourally identical.
  ///
  /// `asReload` defaults to false, i.e. a seamless refresh --
  /// `AsyncValue.when`'s `skipLoadingOnRefresh` defaults to true, so
  /// the list updates without flashing a spinner.
  void _invalidateOwnTrailsList() {
    ref.invalidate(trailLibraryProvider);
    final username = ref.read(authProvider).value?.preferredUsername;
    if (username != null) {
      ref.invalidate(profileTrailsProvider('@$username'));
    } else {
      debugPrint(
        'trail_create_screen: _invalidateOwnTrailsList skipped the '
        'own-trails invalidation -- no signed-in handle was resolvable',
      );
    }
  }

  /// Adopt the exact committed snapshot before letting the drain track it.
  Future<void> _finishLocalSave(
    Trail saved,
    AppLocalizations l10n,
    Map<String, dynamic> submittedValues,
  ) async {
    setState(() {
      trail = saved;
      _adoptSavedPhotoSelection();
    });
    _invalidateOwnTrailsList();
    unawaited(_sync.drainIfOnline());
    await _resetSavedFields(submittedValues);
    if (!mounted || !_scopeIsCurrent()) return;

    ref
        .read(toastProvider.notifier)
        .add(
          ToastMessage(
            type: ToastType.success,
            icon: FontAwesomeIcons.circleCheck,
            text: l10n.trail_saved_successfully,
          ),
        );
  }

  bool get _hasUnsavedChanges =>
      trail != _originalTrail ||
      _removedServerPhotos.isNotEmpty ||
      _formKey.currentState?.isDirty == true;

  double _getDynamicPadding(double currentSize) {
    const double minPadding = 0.0;
    const double maxPadding = 96.0;

    double startThreshold = sheetMediumSize;
    double endThreshold = sheetMaxSize;

    if (currentSize <= startThreshold) return minPadding;

    if (currentSize >= endThreshold) return maxPadding;

    double percentage =
        (currentSize - startThreshold) / (endThreshold - startThreshold);

    return minPadding + (percentage * (maxPadding - minPadding));
  }

  @override
  Widget build(BuildContext context) {
    // Default a categoryless trail (e.g. freshly imported from GPX) to the
    // user's top-preferred category, once the providers resolve.
    final categoriesAsync = ref.watch(categoryProvider);
    final categoryPrefsAsync = ref.watch(categoryPreferenceProvider);
    if (!_categoryDefaulted &&
        (trail.category?.isEmpty ?? true) &&
        categoriesAsync.hasValue &&
        categoryPrefsAsync.hasValue) {
      _categoryDefaulted = true;
      final defaultCategory = visibleSortedCategories(
        categoriesAsync.value!,
        categoryPrefsAsync.value!,
        Localizations.localeOf(context),
      ).firstOrNull?.id;
      if (defaultCategory != null) {
        trail = trail.copyWith(category: defaultCategory, subcategory: '');
      }
    }

    // Default a brand-new trail's visibility to the user's privacy setting;
    // never overrides an existing trail's saved visibility.
    final settings = ref.watch(settingsProvider);
    if (!_privacyDefaulted &&
        trail.id.isEmpty &&
        (_localId == null || trail.syncState == TrailSyncState.draft) &&
        settings != null &&
        _formKey.currentState?.fields['public']?.isDirty != true) {
      _privacyDefaulted = true;
      trail = trail.copyWith(public: settings.privacy?.trails == 'public');
      final field = _formKey.currentState?.fields['public'];
      if (field != null) {
        // Settings may arrive after FormBuilder has already mounted.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && field.mounted && !field.isDirty) field.reset();
        });
      }
    }

    final isOffline = !ref.watch(onlineStatusProvider);

    Future<void> confirmLeaving() => confirmDiscardTrail(
      context,
      unsavedChangesOnly:
          _localId != null ||
          (trailHasServerId(_originalTrail.id) &&
              !isLocalId(_originalTrail.id)),
    );

    return PopScope(
      canPop: !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) confirmLeaving();
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          leading: IconButton(
            icon: const BackButtonIcon(),
            onPressed: () => _hasUnsavedChanges
                ? confirmLeaving()
                : (context.canPop()
                      ? context.pop()
                      : context.pushReplacement('/map')),
            style: IconButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.surface,
            ),
          ),
          actions: [
            if (!isOffline)
              Builder(
                builder: (context) {
                  // Only enabled when the track yields >=2 seedable anchors, so a
                  // trk with no coordinates doesn't silently open "new route" mode.
                  final seedAnchors = trail.expand?.gpx != null
                      ? anchorsFromTrack(trail.expand!.gpx!)
                      : const <ml.Geographic>[];
                  return IconButton(
                    icon: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const FaIcon(FontAwesomeIcons.route, size: 18),
                        Positioned(
                          top: -2,
                          child: const FaIcon(FontAwesomeIcons.pen, size: 9),
                        ),
                      ],
                    ),
                    tooltip: AppLocalizations.of(context)!.edit_route,
                    onPressed: seedAnchors.length >= 2
                        ? () => _onEditRoute(context, seedAnchors)
                        : null,
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.surface,
                      disabledBackgroundColor: Theme.of(context)
                          .colorScheme
                          .surface,
                    ),
                  );
                },
              ),
            IconButton(
              tooltip: AppLocalizations.of(context)!.save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const FaIcon(FontAwesomeIcons.floppyDisk, size: 18),
              onPressed: _saveBlocked
                  ? null
                  : () => _saveWithPhotoControlsLocked(context),
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.surface,
                disabledBackgroundColor: Theme.of(context).colorScheme.surface,
              ),
            ),
          ],
          backgroundColor: Colors.transparent,

          shadowColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),

        body: SafeArea(
          top: false,
          child: Stack(
            children: [
              Positioned.fill(
                child: TrailMap(
                  trail: trail,
                  elevationMarkerPosition: _elevationMarkerPosition,
                  showLocation: true,
                  initialCameraFitPadding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).size.height * 0.4 + 40,
                    left: 40,
                    right: 40,
                    top: 40,
                  ),
                  controls: [
                    WandererMapCompass(
                      hideIfRotatedNorth: true,

                      padding: EdgeInsets.only(
                        top:
                            MediaQuery.paddingOf(context).top +
                            kToolbarHeight +
                            8,
                        right: 4,
                      ),
                    ),
                  ],
                  onMapCreated: (controller) => _mapController = controller,
                  onTap: (point) => _onCreateWaypoint(context, at: point),
                  onWaypointTap: (wp) => _onEditWaypoint(context, wp),
                  onWaypointDragEnd: _onWaypointMoved,
                ),
              ),
              DraggableScrollableSheet(
                minChildSize: sheetMinSize,
                maxChildSize: sheetMaxSize,
                initialChildSize: sheetMediumSize,
                snap: true,
                snapSizes: [sheetMinSize, sheetMediumSize, sheetMaxSize],
                shouldCloseOnMinExtent: false,
                controller: _sheetController,

                builder: (context, scrollController) {
                  return Container(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: Theme.of(context).canvasColor,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(16),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.15),
                          blurRadius: 10,
                          offset: const Offset(0, -2),
                        ),
                      ],
                    ),
                    // The form goes in as `child` so a drag, which changes
                    // `_sheetSize` every frame, only re-pads it. Built inside
                    // the builder it was rebuilt in full on every drag frame.
                    child: ValueListenableBuilder<double>(
                      valueListenable: _sheetSize,
                      builder: (context, size, child) {
                        return Padding(
                          padding: EdgeInsets.only(
                            top: size >= sheetMediumSize
                                ? _getDynamicPadding(size)
                                : 8.0,
                          ),
                          child: child,
                        );
                      },
                      child: TrailForm(
                        scrollController: scrollController,
                        formKey: _formKey,
                        trail: trail,
                        onCreateWaypoint: (context) =>
                            _onCreateWaypoint(context),
                        onCreateWaypointsFromPhotos:
                            _onCreateWaypointsFromPhotos,
                        onEditWaypoint: _onEditWaypoint,
                        onDeleteWaypoint: _onDeleteWaypoint,
                        onPhotosChanged: _onServerPhotosChanged,
                        onLocalPhotoRemoved: _removedPendingPhotos.add,
                        photoRevision: _photoRevision,
                        pendingCoverPath: _pendingCoverPath,
                        confirmedEditorPhotoIds: _confirmedEditorPhotoIds,
                        canEditPhotos: _canEditPhotos,
                        onElevationLineTouch: (p) => setState(
                          () => _elevationMarkerPosition = p?.lonlat,
                        ),
                        transformingTrack: _transformingTrack,
                        onTrackTransformsChanged: _onTrackTransformsChanged,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

List<String> _editorWebPhotos(
  Trail trail,
  Set<String> confirmedEditorPhotoIds,
) => isUnsyncedState(trail.syncState)
    ? trail.photos
          .where(
            (photo) => confirmedEditorPhotoIds.contains(photoAssetId(photo)),
          )
          .toList()
    : trail.photos;

String? _savedPhotoCover(Trail trail, Set<String> confirmedEditorPhotoIds) {
  final cover = trail.photos.elementAtOrNull(trail.thumbnail);
  if (trailHasServerId(trail.id) &&
      (!isUnsyncedState(trail.syncState) ||
          (cover != null &&
              confirmedEditorPhotoIds.contains(photoAssetId(cover))))) {
    return cover;
  }
  return trail.localPhotos.firstOrNull;
}

class TrailForm extends ConsumerWidget {
  final ScrollController scrollController;
  final GlobalKey<FormBuilderState> formKey;
  final Trail trail;
  final Future<void> Function(BuildContext context) onCreateWaypoint;
  final Future<void> Function() onCreateWaypointsFromPhotos;
  final Future<void> Function(BuildContext context, Waypoint waypoint)
  onEditWaypoint;
  final void Function(Waypoint waypoint) onDeleteWaypoint;
  final void Function(List<String> remainingFilenames) onPhotosChanged;
  final ValueChanged<String>? onLocalPhotoRemoved;
  final int photoRevision;
  final String? pendingCoverPath;
  final Set<String> confirmedEditorPhotoIds;
  final ValueGetter<bool>? canEditPhotos;
  final void Function(TrackPoint? point) onElevationLineTouch;
  final bool transformingTrack;
  final Future<void> Function({
    required bool followRoads,
    required bool recalcHeights,
  })
  onTrackTransformsChanged;
  const TrailForm({
    super.key,
    required this.scrollController,
    required this.formKey,
    required this.trail,
    required this.onCreateWaypoint,
    required this.onCreateWaypointsFromPhotos,
    required this.onEditWaypoint,
    required this.onDeleteWaypoint,
    required this.onPhotosChanged,
    this.onLocalPhotoRemoved,
    this.photoRevision = 0,
    this.pendingCoverPath,
    this.confirmedEditorPhotoIds = const {},
    this.canEditPhotos,
    required this.onElevationLineTouch,
    required this.transformingTrack,
    required this.onTrackTransformsChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final committedCover = _savedPhotoCover(trail, confirmedEditorPhotoIds);
    return FormBuilder(
      key: formKey,
      autovalidateMode: AutovalidateMode.onUnfocus,
      child: SingleChildScrollView(
        controller: scrollController,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(l10n.basic_info, style: theme.textTheme.titleMedium),
            Divider(),
            SizedBox(height: 12),
            if (trail.expand?.gpx != null)
              // The chart draws every track point as a curve; isolated so the
              // sheet resizing during a drag doesn't redraw it each frame.
              RepaintBoundary(
                child: ElevationProfile(
                  trail: trail,
                  gpx: trail.expand!.gpx!,
                  onLineTouch: onElevationLineTouch,
                ),
              ),
            SizedBox(height: 12),
            if (trail.originalGpxData != null) ...[
              _TrackTransformSwitches(
                trail: trail,
                busy: transformingTrack,
                onChanged: onTrackTransformsChanged,
              ),
              SizedBox(height: 12),
            ],
            WandererTextField(
              name: 'name',
              initialValue: trail.name,
              label: l10n.name,
              validator: FormBuilderValidators.required(),
            ),
            SizedBox(height: 12),
            WandererTextField(
              name: 'location',
              initialValue: trail.location,
              label: l10n.location,
            ),
            SizedBox(height: 12),
            WandererDatePicker(
              name: 'date',
              initialValue: trail.date,
              label: l10n.date,
            ),
            SizedBox(height: 12),
            FormBuilderField<String>(
              name: 'description',
              initialValue: trail.description,
              builder: (field) => WandererRichTextEditor(
                label: l10n.description,
                initialValue: trail.description,
                onChanged: field.didChange,
              ),
            ),

            SizedBox(height: 12),
            FormBuilderField<List<Tag>>(
              name: 'tags',
              initialValue: trail.expand?.tags ?? const [],
              builder: (field) {
                return WandererAutocomplete<Tag>(
                  label: l10n.tags,
                  initialTags: trail.expand?.tags
                      ?.map((t) => DynamicTagData(t.name, t))
                      .toList(),
                  optionsBuilder: (textEditingValue) async {
                    final tags = await ref
                        .read(tagProvider.notifier)
                        .searchByName(textEditingValue.text);
                    final tagData = tags
                        .map((t) => DynamicTagData(t.name, t))
                        .toList();

                    return tagData;
                  },
                  onSubmitted: (value) {
                    final newTag = Tag(name: value);
                    field.didChange([...?field.value, newTag]);
                    return DynamicTagData(value, newTag);
                  },
                  onSelected: (value) =>
                      field.didChange([...?field.value, value.data]),
                  onDeleted: (value) => field.didChange(
                    [...?field.value]
                      ..removeWhere((t) => t.name == value.data.name),
                  ),
                );
              },
            ),
            SizedBox(height: 12),
            CategoryPicker(
              name: 'category',
              label: l10n.category,
              category: trail.category,
              subcategory: trail.subcategory,
            ),
            SizedBox(height: 12),
            TrailDifficultyPicker(difficulty: trail.difficulty),
            SizedBox(height: 12),

            FormBuilderField<bool>(
              name: 'public',
              initialValue: trail.public,
              builder: (field) {
                final isPublic = field.value ?? false;
                return Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    secondary: FaIcon(
                      isPublic ? FontAwesomeIcons.globe : FontAwesomeIcons.lock,
                      size: 16,
                    ),
                    title: Text(isPublic ? l10n.public : l10n.private),
                    value: isPublic,
                    activeThumbColor: theme.brightness == Brightness.dark
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.primary,
                    onChanged: (value) => field.didChange(value),
                  ),
                );
              },
            ),
            SizedBox(height: 12),
            FormBuilderField<bool>(
              name: 'completed',
              initialValue: trail.completed,
              builder: (field) {
                final isCompleted = field.value ?? false;
                return Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    secondary: FaIcon(
                      isCompleted
                          ? FontAwesomeIcons.flagCheckered
                          : FontAwesomeIcons.compassDrafting,
                      size: 16,
                    ),
                    title: Text(
                      isCompleted ? l10n.completed : l10n.not_completed,
                    ),
                    value: isCompleted,
                    activeThumbColor: theme.brightness == Brightness.dark
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.primary,
                    onChanged: (value) => field.didChange(value),
                  ),
                );
              },
            ),
            SizedBox(height: 16),
            Text(l10n.photos, style: theme.textTheme.titleMedium),
            Divider(),
            SizedBox(height: 12),
            FormBuilderField<String>(
              name: 'photo_cover',
              initialValue: pendingCoverPath ?? committedCover,
              builder: (coverField) => FormBuilderField<List<String>>(
                name: 'photos',
                initialValue: trail.localPhotos,
                builder: (field) {
                  final serverUrl = ref.watch(authProvider).value?.serverUrl;
                  final previewIds = {
                    for (final link in trail.expand?.photoAssets ?? const [])
                      if (link.photoAsset?.isGeneratedRoutePreview == true)
                        link.asset,
                  };
                  return WandererPhotoPicker(
                    key: ValueKey(photoRevision),
                    onLocalPhotoRemoved: onLocalPhotoRemoved,
                    initialLocalPhotos: trail.localPhotos,
                    readLocalPhotos: () => field.value ?? const [],
                    canEdit: canEditPhotos,
                    // Existing capture photos can be represented by both a
                    // server Asset and a queue-owned local copy. Show only
                    // the exact editor upload receipts until capture retires.
                    initialWebPhotos: _editorWebPhotos(
                      trail,
                      confirmedEditorPhotoIds,
                    ),
                    resolveWebPhotoUrl: (filename) =>
                        trail.getFileUrl(
                          serverUrl ?? '',
                          filename,
                          thumb: '400x0',
                        ) ??
                        '',
                    initialThumbnailPhoto: coverField.value,
                    onThumbnailChanged: coverField.didChange,
                    coverFallbackOnLocalRemoval:
                        pendingCoverPath == null || committedCover == null
                        ? null
                        : (path) =>
                              path == pendingCoverPath ? committedCover : null,
                    generatedPreviews: {
                      for (final photo in trail.photos)
                        if (previewIds.contains(photoAssetId(photo))) photo,
                    },
                    onChanged: field.didChange,
                    onWebPhotosChanged: onPhotosChanged,
                  );
                },
              ),
            ),
            SizedBox(height: 16),
            Text(l10n.waypoints(2), style: theme.textTheme.titleMedium),
            Divider(),
            SizedBox(height: 12),
            for (final wp in trail.expand?.waypointsViaTrail ?? const [])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: WaypointCard(
                  waypoint: wp,
                  onEdit: () => onEditWaypoint(context, wp),
                  onDelete: () => onDeleteWaypoint(wp),
                ),
              ),
            WandererButton(
              secondary: true,
              onPressed: () => onCreateWaypoint(context),
              child: Row(
                children: [
                  FaIcon(FontAwesomeIcons.plus, size: 16),
                  const SizedBox(width: 6),
                  Text(l10n.create_waypoint),
                ],
              ),
            ),
            SizedBox(height: 16),
            WandererButton(
              secondary: true,
              onPressed: onCreateWaypointsFromPhotos,
              child: Row(
                children: [
                  FaIcon(FontAwesomeIcons.image, size: 16),
                  const SizedBox(width: 6),
                  Text(l10n.from_photos),
                ],
              ),
            ),
            SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

/// "Follow roads" / "Recalculate heights" for a capture that still keeps its
/// original track. Each switch re-derives the track from that original, so
/// either can be turned off again until the trail is saved.
///
/// Offline, only a change that needs no request is allowed: the one that
/// leaves both transforms off, which just restores the original.
class _TrackTransformSwitches extends ConsumerWidget {
  final Trail trail;
  final bool busy;
  final Future<void> Function({
    required bool followRoads,
    required bool recalcHeights,
  })
  onChanged;

  const _TrackTransformSwitches({
    required this.trail,
    required this.busy,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isOnline = ref.watch(onlineStatusProvider);
    final followRoads = trail.trackFollowsRoads;
    final recalcHeights = trail.trackHeightsRecalculated;

    bool allowed(bool roads, bool heights) =>
        !busy && (isOnline || (!roads && !heights));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrackOptionCard(
          title: l10n.recalculate_heights,
          subtitle: l10n.recalculate_heights_description,
          value: recalcHeights,
          onChanged: allowed(followRoads, !recalcHeights)
              ? (v) => onChanged(followRoads: followRoads, recalcHeights: v)
              : null,
        ),
        const SizedBox(height: 8),
        TrackOptionCard(
          title: l10n.follow_roads,
          subtitle: l10n.follow_roads_description,
          value: followRoads,
          onChanged: allowed(!followRoads, recalcHeights)
              ? (v) => onChanged(followRoads: v, recalcHeights: recalcHeights)
              : null,
        ),
        if (busy) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(minHeight: 2),
        ],
      ],
    );
  }
}
