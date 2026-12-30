import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/api_provider.dart';

part 'remote_record_provider.g.dart';

/// The id under which this server stores the record [id] of the author
/// [handle] on another instance. [collection] is `trail` or `list`.
///
/// The server fetches the record from the other instance when it holds no copy
/// yet, so the returned id can be used like that of any local record.
@riverpod
Future<String> remoteRecordId(
  Ref ref,
  String collection,
  String id,
  String handle,
) async {
  final response = await ref
      .watch(apiProvider)
      .get('/$collection/$id', queryParameters: {'handle': handle});
  return response.data['id'] as String;
}
