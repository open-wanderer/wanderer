import 'dart:io';

import 'package:dio/dio.dart';
import 'package:intl/intl.dart';
import 'package:wanderer/models/trail.dart';

/// Builds the multipart body for `PUT /trail/form` (create) or
/// `POST /trail/form/{id}` (update).
extension TrailFormData on Trail {
  /// [newlyCompleted] is only read on update: the stored trail is not marked
  /// as completed yet, so the server holds no completion date for it.
  Future<FormData> toFormData({
    List<File> newPhotos = const [],
    List<String> removedPhotoFilenames = const [],
    bool isCreate = true,
    bool newlyCompleted = false,
  }) async {
    final completedOn = _completedOn(
      isCreate: isCreate,
      newlyCompleted: newlyCompleted,
    );
    final fields = <MapEntry<String, String>>[
      // uploadUpdate ignores the URL path id and reads it from the form body
      // instead — required on update.
      if (!isCreate) MapEntry('id', id),
      MapEntry('name', name),
      if (location != null) MapEntry('location', location!),
      if (date != null) MapEntry('date', date!.toIso8601String()),
      MapEntry('description', description),
      MapEntry('public', public.toString()),
      MapEntry('completed', completed.toString()),
      if (completedOn != null) MapEntry('completed_at', completedOn),
      MapEntry('difficulty', difficulty?.name ?? ''),
      MapEntry('distance', distance.toString()),
      MapEntry('elevation_gain', elevationGain.toString()),
      MapEntry('elevation_loss', elevationLoss.toString()),
      MapEntry('duration', duration.toString()),
      // moving_duration is only ever written by the capture paths (from a
      // live session's elapsed time), never recomputed from a GPX -- the
      // null guard is required because sending an empty string for an
      // absent value would write 0 into PocketBase and defeat the "no
      // value" state.
      if (movingDuration != null)
        MapEntry('moving_duration', movingDuration!.toString()),
      if (lat != null) MapEntry('lat', lat.toString()),
      if (lon != null) MapEntry('lon', lon.toString()),
      if (category != null) MapEntry('category', category!),
      if (subcategory != null) MapEntry('subcategory', subcategory!),
      MapEntry('author', author),
      for (final tagId in tags) MapEntry('tags', tagId),
      // Request-only: the server measures the heights in this direction.
      if (stagedElevationSource != null)
        MapEntry('elevation_source', stagedElevationSource!),
      for (final filename in removedPhotoFilenames)
        MapEntry('photos-', _basename(filename)),
    ];

    final files = <MapEntry<String, MultipartFile>>[
      for (final photo in newPhotos)
        MapEntry(
          isCreate ? 'photos' : 'photos+',
          await MultipartFile.fromFile(
            photo.path,
            filename: photo.uri.pathSegments.last,
          ),
        ),
    ];

    // Sent on update too, not just create — otherwise an edited route's
    // track would be silently dropped. The server keeps the stored file when
    // the bytes are unchanged, so a metadata-only update is not re-measured.
    final gpxData = expand?.gpxData;
    if (gpxData != null) {
      files.add(
        MapEntry(
          'gpx',
          MultipartFile.fromString(gpxData, filename: 'track.gpx'),
        ),
      );
    }

    return FormData()
      ..fields.addAll(fields)
      ..files.addAll(files);
  }

  /// The day to send as `completed_at`, or null to leave it to the server,
  /// which keeps a stored date and otherwise takes the time of the request.
  ///
  /// A trail uploaded days after the hike has to count on the day of the hike.
  /// On update only a recording is known to have been walked on its own date;
  /// a planned route marked as completed later was walked later.
  String? _completedOn({required bool isCreate, required bool newlyCompleted}) {
    final day = date;
    if (!completed || day == null) return null;
    final isRecording = (movingDuration ?? 0) > 0;
    if (!isCreate && !(newlyCompleted && isRecording)) return null;
    return DateFormat('yyyy-MM-dd', 'en_US').format(_calendarDay(day));
  }
}

/// The user's calendar day for [date]. ObjectBox returns every date in UTC, so
/// one with a time has to go back to local time first. Midnight UTC is a date
/// without a time, from a file or the server, and keeps its day.
DateTime _calendarDay(DateTime date) {
  final isDateOnly =
      date.isUtc && date == DateTime.utc(date.year, date.month, date.day);
  return isDateOnly ? date : date.toLocal();
}

String _basename(String path) => path.split(RegExp(r'[\\/]')).last;
