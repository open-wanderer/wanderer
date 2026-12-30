// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'list_share.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_ListShareExpand _$ListShareExpandFromJson(Map<String, dynamic> json) =>
    _ListShareExpand(
      actor: json['actor'] == null
          ? null
          : Actor.fromJson(json['actor'] as Map<String, dynamic>),
    );

Map<String, dynamic> _$ListShareExpandToJson(_ListShareExpand instance) =>
    <String, dynamic>{'actor': instance.actor};

_ListShare _$ListShareFromJson(Map<String, dynamic> json) => _ListShare(
  id: json['id'] as String?,
  actor: json['actor'] as String,
  list: json['list'] as String,
  permission: $enumDecode(_$ListPermissionEnumMap, json['permission']),
  expand: json['expand'] == null
      ? null
      : ListShareExpand.fromJson(json['expand'] as Map<String, dynamic>),
);

Map<String, dynamic> _$ListShareToJson(_ListShare instance) =>
    <String, dynamic>{
      'id': instance.id,
      'actor': instance.actor,
      'list': instance.list,
      'permission': _$ListPermissionEnumMap[instance.permission]!,
      'expand': instance.expand,
    };

const _$ListPermissionEnumMap = {
  ListPermission.view: 'view',
  ListPermission.edit: 'edit',
};
