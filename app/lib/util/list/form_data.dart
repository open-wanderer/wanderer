import 'dart:io';

import 'package:dio/dio.dart';

/// Builds the multipart body for `PUT /list/form` (create) or
/// `POST /list/form/{id}` (update).
///
/// The server keeps every field that is left out, so an update that did not
/// touch the trails passes null for [trails] and can't undo a change made to
/// them elsewhere in the meantime.
Future<FormData> listFormData({
  /// Of the list to update. Older servers read it from the body, not the path.
  String? id,
  required String name,
  required String description,
  required bool public,

  /// Only for a new list. The author of an existing one can't change.
  String? author,
  List<String>? trails,
  File? newImage,
  bool removeImage = false,
}) async {
  final data = FormData()
    ..fields.addAll([
      if (id != null) MapEntry('id', id),
      MapEntry('name', name),
      MapEntry('description', description),
      MapEntry('public', public.toString()),
      if (author != null) MapEntry('author', author),
      // An empty value clears the relation; no field at all would keep it.
      if (trails != null && trails.isEmpty) const MapEntry('trails', ''),
      for (final id in trails ?? const <String>[]) MapEntry('trails', id),
      if (removeImage && newImage == null) const MapEntry('avatar', ''),
    ]);
  if (newImage != null) {
    data.files.add(
      MapEntry(
        'avatar',
        await MultipartFile.fromFile(
          newImage.path,
          filename: newImage.uri.pathSegments.last,
        ),
      ),
    );
  }
  return data;
}
