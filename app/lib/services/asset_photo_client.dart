import 'dart:io';

import 'package:dio/dio.dart';

/// The relation whose photo links a mutation changes.
class PhotoTarget {
  final String kind;
  final String id;

  const PhotoTarget.trail(this.id) : kind = 'trail';
  const PhotoTarget.waypoint(this.id) : kind = 'waypoint';
  const PhotoTarget.summitLog(this.id) : kind = 'summit_log';
  const PhotoTarget(this.kind, this.id);

  Map<String, String> get fields => {kind: id};
}

String? photoAssetId(String photo) {
  final path = Uri.tryParse(photo)?.path ?? photo;
  return RegExp(r'/api/v1/assets/([a-z0-9]{15})/file(?:/|$)')
          .firstMatch(path)
          ?.group(1) ??
      RegExp(r'/api/v1/files/[^/]+/([a-z0-9]{15})/').firstMatch(path)?.group(1);
}

String assetPhotoUrl(Map<String, dynamic> asset) {
  final id = asset['id'] as String;
  final file = asset['file'];
  if (file is String && file.isNotEmpty) {
    return '/api/v1/files/${asset['collectionId']}/$id/$file';
  }
  return '/api/v1/assets/$id/file';
}

/// Uploads in input order; progress is delivered before a partial error escapes.
class AssetPhotoClient {
  static const batchBytes = 256 * 1024 * 1024;
  static const maxFileBytes = 50 * 1024 * 1024;
  static final _uploadKeyPattern = RegExp(r'^[0-9a-f]{32}$');

  final Dio api;
  final String baseUrl;
  final bool Function()? canSend;

  AssetPhotoClient(this.api, {String? baseUrl, this.canSend})
    : baseUrl = baseUrl ?? api.options.baseUrl;

  /// [uploadKeys] optionally supplies one key per path, in input order.
  /// Callers that retry a logical upload must supply the same keys again.
  /// [reuseExactPhoto] can disable opt-in without affecting keyed receipts.
  Future<List<String>> upload(
    List<String> paths,
    PhotoTarget target, {
    Future<void> Function(int completedFiles, List<String> photos)? onProgress,
    List<String>? filenames,
    List<String>? uploadKeys,
    bool reuseExactPhoto = true,
  }) async {
    final keys = uploadKeys == null ? null : List<String>.of(uploadKeys);
    if (keys != null &&
        (keys.length != paths.length ||
            keys.toSet().length != keys.length ||
            keys.any(
              (key) => key.length != 32 || !_uploadKeyPattern.hasMatch(key),
            ))) {
      throw ArgumentError(
        'Expected one unique 32-digit lowercase hex upload key per photo',
      );
    }
    final sizes = <int>[];
    for (final path in paths) {
      final size = await File(path).length();
      if (size > maxFileBytes) {
        throw ArgumentError('Photo exceeds the asset request limit');
      }
      sizes.add(size);
    }
    var start = 0;
    final photos = <String>[];
    while (start < paths.length) {
      var end = start;
      var bytes = 0;
      while (end < paths.length &&
          (end == start || bytes + sizes[end] <= batchBytes)) {
        bytes += sizes[end++];
      }
      if (canSend?.call() == false) throw StateError('Photo session changed');
      final form = FormData()..fields.addAll(target.fields.entries);
      for (var i = start; i < end; i++) {
        if (keys != null) form.fields.add(MapEntry('uploadKeys', keys[i]));
        form.files.add(
          MapEntry(
            'files',
            await MultipartFile.fromFile(paths[i], filename: filenames?[i]),
          ),
        );
      }
      // Keep keyed prefix handling when an empty part would make the opt-in
      // preflight reject the entire batch.
      if (reuseExactPhoto &&
          keys != null &&
          form.files.every((file) => file.value.length > 0)) {
        form.fields.add(const MapEntry('reuseExactPhoto', 'true'));
      }
      try {
        if (canSend?.call() == false) throw StateError('Photo session changed');
        final response = await api.put('$baseUrl/assets', data: form);
        final assets = response.data;
        if (assets is! List ||
            assets.length != end - start ||
            assets.any((asset) => asset is! Map || asset['id'] is! String)) {
          throw const FormatException('Invalid asset upload response');
        }
        final uploaded = assets
            .map(
              (asset) => assetPhotoUrl(Map<String, dynamic>.from(asset as Map)),
            )
            .toList();
        photos.addAll(uploaded);
        await onProgress?.call(end, List.of(photos));
      } on DioException catch (error) {
        final body = error.response?.data;
        final detail = body is Map ? body['detail'] : null;
        if (detail is Map) {
          final count = detail['completedFileCount'];
          final assets = detail['uploadedAssets'];
          if (count is int &&
              count > 0 &&
              count <= end - start &&
              assets is List &&
              assets.length == count &&
              assets.every((asset) => asset is Map && asset['id'] is String)) {
            final uploaded = assets
                .map(
                  (asset) =>
                      assetPhotoUrl(Map<String, dynamic>.from(asset as Map)),
                )
                .toList();
            photos.addAll(uploaded);
            await onProgress?.call(start + count, List.of(photos));
          }
        }
        rethrow;
      }
      start = end;
    }
    return photos;
  }

  Future<void> remove(String photo, PhotoTarget target) async {
    final id = photoAssetId(photo);
    if (id == null) throw ArgumentError('Photo has no asset ID');
    if (canSend?.call() == false) throw StateError('Photo session changed');
    await api.delete('$baseUrl/assets/$id', queryParameters: target.fields);
  }

  Future<void> cover(String trailId, String? photo) async {
    if (photo != null && photoAssetId(photo) == null)
      throw ArgumentError('Photo has no asset ID');
    if (canSend?.call() == false) throw StateError('Photo session changed');
    await api.patch(
      '$baseUrl/trail/$trailId/thumbnail',
      data: {'asset': photo == null ? null : photoAssetId(photo)},
    );
  }
}
