import 'dart:io';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:gpx/gpx.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/gpx/gpx.dart';
import 'package:wanderer/util/gpx/server_measure.dart';
import 'package:wanderer/util/geo/reverse_geocode.dart';

/// Supported trail file extensions for both the in-app picker and inbound
/// share intents. `allowedExtensions` on the file picker is only a hint, so
/// this is also used to re-validate before uploading.
const trailImportExtensions = ['gpx', 'kml', 'kmz', 'tcx', 'fit'];

/// Fallback for the last imported [Trail]: go_router can silently null out
/// a non-JSON-serializable `extra` on a same-process router refresh, so
/// `/trail/create/edit`'s route builder falls back to this instead.
Trail? pendingImportedTrail;

/// Uploads a local trail file for conversion, parses the returned GPX, and
/// navigates to the trail create/edit screen with the resulting [Trail].
/// Shared by the Import picker and the OS share-sheet handler.
///
/// A `.gpx` file is read on-device. Every other supported extension
/// is transcoded server-side via [transcodeToGpx]. The GPX is then measured
/// on the device ([buildLocalTrail]) and, when online, the numbers are taken
/// from the server's `POST /gpx/measure` preview instead. For a file without
/// elevation the preview has no DEM step, so gain and loss show 0 until the
/// save. Offline, against a server without the route, and whenever the preview
/// fails for any reason other than a validation refusal, the device's numbers
/// are kept; the upload drain adopts the stored values after the save.
///
/// The parsed track is also kept as the trail's original
/// track; "Follow roads" and "Recalculate heights" are offered in the editor
/// (see `track_transforms.dart`).
///
/// Shows an error toast (and does not navigate) on an unsupported extension,
/// a genuine conversion or parse failure, or a GPX the server refuses with a
/// `validation_gpx_*` code, which gets the translated message for that code.
Future<void> importTrailFile({
  required WidgetRef ref,
  required String path,
  required String name,
  required BuildContext navContext,
  required AppLocalizations l10n,
}) async {
  void showError(String text) {
    ref
        .read(toastProvider.notifier)
        .add(
          ToastMessage(
            type: ToastType.error,
            icon: FontAwesomeIcons.circleExclamation,
            text: text,
          ),
        );
  }

  final isOffline = await ref
      .read(onlineStatusProvider.notifier)
      .refresh()
      .then((online) => !online);

  // `allowedExtensions` is only a hint, so re-validate before uploading.
  final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
  if (ext.isEmpty || !trailImportExtensions.contains(ext)) {
    showError(l10n.trail_source_import_error);
    return;
  }
  if (ext != 'gpx' && isOffline) {
    showError(l10n.trail_source_offline_import_error);
    return;
  }

  // The `try` deliberately ENDS after `buildLocalTrail`. It used to
  // span the navigation push too, so a throw from `navContext.push` — or from
  // anything after `pendingImportedTrail` was assigned — showed the user
  // "import failed" for an import that had in fact succeeded, while leaving a
  // stale non-null `pendingImportedTrail` global behind.
  final Trail trail;
  try {
    final gpxXml = ext == 'gpx'
        ? await File(path).readAsString()
        : await transcodeToGpx(ref, path, name);

    // Off the UI thread: a file import is user-initiated with a spinner up,
    // and a big GPX parse used to jank the whole frame right at the tap.
    // compute (not a raw Isolate.run closure): a closure captures its
    // enclosing scope frame — here that includes a BuildContext and the
    // widget binding, which are unsendable; compute sends only the string.
    final gpx = await compute(parseGpxSafely, gpxXml);

    final hasUsablePoint =
        gpx.allWaypoints.isNotEmpty ||
        gpx.rtes.any(
          (r) => r.rtepts.any((p) => p.lat != null && p.lon != null),
        );
    if (!hasUsablePoint) {
      debugPrint(
        'importTrailFile: "$name" contains no track point with both lat '
        'and lon; refusing to import an empty trail',
      );
      showError(l10n.trail_source_import_error);
      return;
    }

    var built = await buildLocalTrail(
      ref,
      gpx,
      fallbackName: name,
      gpxData: gpxXml,
    );
    if (!isOffline) {
      final measurement = await measureGpxOnServerBestEffort(
        ref.read(apiProvider),
        gpxXml,
        filename: name,
      );
      // Null: the server has no such route or the preview failed, so keep the
      // device's numbers.
      if (measurement != null) {
        built = applyServerMeasurement(built, measurement);
      }
    }
    // The file text doubles as the original track, so the editor can apply
    // "Follow roads" / "Recalculate heights" and undo them until the trail is
    // saved.
    trail = built.copyWith(originalGpxData: gpxXml);
  } catch (e, st) {
    // Every distinct failure mode in the block above — an unreadable file,
    // transcodeToGpx's StateError, a FormatException from an unsanitised
    // tag, a StateError from a <trkpt> missing lat/lon — collapses into one
    // untyped toast. Logging the exception is what makes the import path
    // diagnosable in the field at all; it was previously bound and
    // dropped on the floor.
    debugPrint('importTrailFile failed for "$name": $e\n$st');
    showError(gpxErrorMessage(l10n, e) ?? l10n.trail_source_import_error);
    return;
  }

  pendingImportedTrail = trail;
  if (!navContext.mounted) return;
  navContext.push('/trail/create/edit', extra: trail);
}

/// The sole remaining caller of the convert endpoint's `POST` route in the
/// app. Reached only for a non-GPX extension (kml/kmz/tcx/fit)
/// that the app cannot parse itself — the server transcodes it to GPX,
/// which the app then measures on its own via [buildLocalTrail]: the server
/// transcodes, the app computes.
///
/// Tolerates BOTH response shapes the endpoint may return: a raw
/// `application/gpx+xml` body (a [String] `res.data`) and the legacy JSON
/// body with `expand.gpx_data` (a [Map] `res.data` — what older servers
/// still return). This is deliberate CLIENT tolerance for server/app version
/// skew in self-hosted setups (the rationale: "self-hosters control their
/// own server/app pairing"), not a server-versioning scheme, and it keeps no
/// trail-computing behaviour alive on the server.
Future<String> transcodeToGpx(WidgetRef ref, String path, String name) async {
  final formData = FormData.fromMap({
    'file': await MultipartFile.fromFile(path, filename: name),
  });
  final res = await ref
      .read(apiProvider)
      .post('/trail/convert', data: formData);

  final data = res.data;
  if (data is String && data.isNotEmpty) {
    return data;
  }
  if (data is Map) {
    final expand = data['expand'] as Map<String, dynamic>?;
    final gpxData = expand?['gpx_data'] as String?;
    if (gpxData != null && gpxData.isNotEmpty) {
      return gpxData;
    }
  }
  throw StateError(
    'transcodeToGpx: convert endpoint response contained no usable GPX data',
  );
}

/// Builds a complete, unsaved [Trail] from a parsed [gpx] entirely on-device
/// via [trailFromGpx], then performs the optional,
/// best-effort reverse-geocode fill for `location`.
///
/// The geocode step runs only when [ref]'s [onlineStatusProvider] is true
/// AND the trail has a start coordinate; any failure (offline flip mid-call,
/// no address for the point, network error) is swallowed and the trail is
/// still returned with `location` left null — offline, the field is simply
/// empty for the user to type. `includeRoad: false` and `fullLabel`
/// reproduce the old server behaviour this replaces (the convert endpoint
/// called `searchLocationReverse` with an empty
/// options object — i.e. `includeRoad` falsy — and used `fullLabel`,
/// warning-and-continuing on failure).
Future<Trail> buildLocalTrail(
  WidgetRef ref,
  Gpx gpx, {
  String? fallbackName,
  Duration? movingDuration,
  String? gpxData,
}) async {
  // compute(): trailFromGpx runs the full ported metrics computation over
  // every trackpoint (distance/elevation accumulation) — pure CPU that
  // otherwise lands on the UI thread at exactly the moments that must stay
  // responsive (recording Stop tap, planner finish, file import). The
  // computation itself is byte-identical — only the thread changes. compute
  // with an explicit args record, never a capturing closure: the enclosing
  // scope holds a WidgetRef, which is unsendable.
  final trail = await compute(trailFromGpxIsolate, (
    gpx: gpx,
    fallbackName: fallbackName,
    movingDuration: movingDuration,
    gpxData: gpxData,
  ));

  final lat = trail.lat;
  final lon = trail.lon;
  if (ref.read(onlineStatusProvider) && lat != null && lon != null) {
    try {
      final result = await searchLocationReverseStructured(
        ref.read(apiProvider),
        lat,
        lon,
        includeRoad: false,
      );
      if (result != null && result.fullLabel.isNotEmpty) {
        return trail.copyWith(location: result.fullLabel);
      }
    } catch (_) {
      // Best-effort only — never blocks the save.
    }
  }

  return trail;
}
