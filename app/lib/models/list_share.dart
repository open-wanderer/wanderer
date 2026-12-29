import 'package:freezed_annotation/freezed_annotation.dart';

part 'list_share.freezed.dart';
part 'list_share.g.dart';

enum ListPermission {
  @JsonValue('view')
  view,
  @JsonValue('edit')
  edit,
}

@freezed
abstract class ListShare with _$ListShare {
  const factory ListShare({
    String? id,
    required String actor,
    required String list,
    required ListPermission permission,
  }) = _ListShare;

  factory ListShare.fromJson(Map<String, dynamic> json) =>
      _$ListShareFromJson(json);
}
