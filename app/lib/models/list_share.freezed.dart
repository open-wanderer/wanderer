// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'list_share.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$ListShare {

 String? get id; String get actor; String get list; ListPermission get permission;
/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ListShareCopyWith<ListShare> get copyWith => _$ListShareCopyWithImpl<ListShare>(this as ListShare, _$identity);

  /// Serializes this ListShare to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as ListShare;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ListShare&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.actor, _this.actor) || other.actor == _this.actor)&&(identical(other.list, _this.list) || other.list == _this.list)&&(identical(other.permission, _this.permission) || other.permission == _this.permission));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as ListShare;
  return Object.hash(runtimeType,_this.id,_this.actor,_this.list,_this.permission);
}

@override
String toString() {
  final _this = this as ListShare;
  return 'ListShare(id: ${_this.id}, actor: ${_this.actor}, list: ${_this.list}, permission: ${_this.permission})';
}


}

/// @nodoc
abstract mixin class $ListShareCopyWith<$Res>  {
  factory $ListShareCopyWith(ListShare value, $Res Function(ListShare) _then) = _$ListShareCopyWithImpl;
@useResult
$Res call({
 String? id, String actor, String list, ListPermission permission
});




}
/// @nodoc
class _$ListShareCopyWithImpl<$Res>
    implements $ListShareCopyWith<$Res> {
  _$ListShareCopyWithImpl(this._self, this._then);

  final ListShare _self;
  final $Res Function(ListShare) _then;

/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = freezed,Object? actor = null,Object? list = null,Object? permission = null,}) {
  return _then(ListShare(
id: freezed == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String?,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,list: null == list ? _self.list : list // ignore: cast_nullable_to_non_nullable
as String,permission: null == permission ? _self.permission : permission // ignore: cast_nullable_to_non_nullable
as ListPermission,
  ));
}

}


/// Adds pattern-matching-related methods to [ListShare].
extension ListSharePatterns on ListShare {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ListShare value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ListShare() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ListShare value)  $default,){
final _that = this;
switch (_that) {
case _ListShare():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ListShare value)?  $default,){
final _that = this;
switch (_that) {
case _ListShare() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String? id,  String actor,  String list,  ListPermission permission)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ListShare() when $default != null:
return $default(_that.id,_that.actor,_that.list,_that.permission);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String? id,  String actor,  String list,  ListPermission permission)  $default,) {final _that = this;
switch (_that) {
case _ListShare():
return $default(_that.id,_that.actor,_that.list,_that.permission);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String? id,  String actor,  String list,  ListPermission permission)?  $default,) {final _that = this;
switch (_that) {
case _ListShare() when $default != null:
return $default(_that.id,_that.actor,_that.list,_that.permission);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _ListShare implements ListShare {
  const _ListShare({this.id, required this.actor, required this.list, required this.permission});
  factory _ListShare.fromJson(Map<String, dynamic> json) => _$ListShareFromJson(json);

@override final  String? id;
@override final  String actor;
@override final  String list;
@override final  ListPermission permission;

/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ListShareCopyWith<_ListShare> get copyWith => __$ListShareCopyWithImpl<_ListShare>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$ListShareToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ListShare&&(identical(other.id, id) || other.id == id)&&(identical(other.actor, actor) || other.actor == actor)&&(identical(other.list, list) || other.list == list)&&(identical(other.permission, permission) || other.permission == permission));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,actor,list,permission);
}

@override
String toString() {
    return 'ListShare(id: $id, actor: $actor, list: $list, permission: $permission)';
}


}

/// @nodoc
abstract mixin class _$ListShareCopyWith<$Res> implements $ListShareCopyWith<$Res> {
  factory _$ListShareCopyWith(_ListShare value, $Res Function(_ListShare) _then) = __$ListShareCopyWithImpl;
@override @useResult
$Res call({
 String? id, String actor, String list, ListPermission permission
});




}
/// @nodoc
class __$ListShareCopyWithImpl<$Res>
    implements _$ListShareCopyWith<$Res> {
  __$ListShareCopyWithImpl(this._self, this._then);

  final _ListShare _self;
  final $Res Function(_ListShare) _then;

/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = freezed,Object? actor = null,Object? list = null,Object? permission = null,}) {
  return _then(_ListShare(
id: freezed == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String?,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,list: null == list ? _self.list : list // ignore: cast_nullable_to_non_nullable
as String,permission: null == permission ? _self.permission : permission // ignore: cast_nullable_to_non_nullable
as ListPermission,
  ));
}


}

// dart format on
