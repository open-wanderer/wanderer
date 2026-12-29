// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'list_share.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_ListShare _$ListShareFromJson(Map<String, dynamic> json) => _ListShare(
  id: json['id'] as String?,
  actor: json['actor'] as String,
  list: json['list'] as String,
  permission: $enumDecode(_$ListPermissionEnumMap, json['permission']),
);

Map<String, dynamic> _$ListShareToJson(_ListShare instance) =>
    <String, dynamic>{
      'id': instance.id,
      'actor': instance.actor,
      'list': instance.list,
      'permission': _$ListPermissionEnumMap[instance.permission]!,
    };

const _$ListPermissionEnumMap = {
  ListPermission.view: 'view',
  ListPermission.edit: 'edit',
};
