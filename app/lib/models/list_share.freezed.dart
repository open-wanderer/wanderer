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
mixin _$ListShareExpand {

 Actor? get actor;
/// Create a copy of ListShareExpand
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ListShareExpandCopyWith<ListShareExpand> get copyWith => _$ListShareExpandCopyWithImpl<ListShareExpand>(this as ListShareExpand, _$identity);

  /// Serializes this ListShareExpand to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as ListShareExpand;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ListShareExpand&&(identical(other.actor, _this.actor) || other.actor == _this.actor));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as ListShareExpand;
  return Object.hash(runtimeType,_this.actor);
}

@override
String toString() {
  final _this = this as ListShareExpand;
  return 'ListShareExpand(actor: ${_this.actor})';
}


}

/// @nodoc
abstract mixin class $ListShareExpandCopyWith<$Res>  {
  factory $ListShareExpandCopyWith(ListShareExpand value, $Res Function(ListShareExpand) _then) = _$ListShareExpandCopyWithImpl;
@useResult
$Res call({
 Actor? actor
});


$ActorCopyWith<$Res>? get actor;

}
/// @nodoc
class _$ListShareExpandCopyWithImpl<$Res>
    implements $ListShareExpandCopyWith<$Res> {
  _$ListShareExpandCopyWithImpl(this._self, this._then);

  final ListShareExpand _self;
  final $Res Function(ListShareExpand) _then;

/// Create a copy of ListShareExpand
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? actor = freezed,}) {
  return _then(ListShareExpand(
actor: freezed == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as Actor?,
  ));
}
/// Create a copy of ListShareExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorCopyWith<$Res>? get actor {
    if (_self.actor == null) {
    return null;
  }

  return $ActorCopyWith<$Res>(_self.actor!, (value) {
    return _then(_self.copyWith(actor: value));
  });
}
}


/// Adds pattern-matching-related methods to [ListShareExpand].
extension ListShareExpandPatterns on ListShareExpand {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ListShareExpand value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ListShareExpand() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ListShareExpand value)  $default,){
final _that = this;
switch (_that) {
case _ListShareExpand():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ListShareExpand value)?  $default,){
final _that = this;
switch (_that) {
case _ListShareExpand() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( Actor? actor)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ListShareExpand() when $default != null:
return $default(_that.actor);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( Actor? actor)  $default,) {final _that = this;
switch (_that) {
case _ListShareExpand():
return $default(_that.actor);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( Actor? actor)?  $default,) {final _that = this;
switch (_that) {
case _ListShareExpand() when $default != null:
return $default(_that.actor);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _ListShareExpand implements ListShareExpand {
  const _ListShareExpand({this.actor});
  factory _ListShareExpand.fromJson(Map<String, dynamic> json) => _$ListShareExpandFromJson(json);

@override final  Actor? actor;

/// Create a copy of ListShareExpand
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ListShareExpandCopyWith<_ListShareExpand> get copyWith => __$ListShareExpandCopyWithImpl<_ListShareExpand>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$ListShareExpandToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ListShareExpand&&(identical(other.actor, actor) || other.actor == actor));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,actor);
}

@override
String toString() {
    return 'ListShareExpand(actor: $actor)';
}


}

/// @nodoc
abstract mixin class _$ListShareExpandCopyWith<$Res> implements $ListShareExpandCopyWith<$Res> {
  factory _$ListShareExpandCopyWith(_ListShareExpand value, $Res Function(_ListShareExpand) _then) = __$ListShareExpandCopyWithImpl;
@override @useResult
$Res call({
 Actor? actor
});


@override $ActorCopyWith<$Res>? get actor;

}
/// @nodoc
class __$ListShareExpandCopyWithImpl<$Res>
    implements _$ListShareExpandCopyWith<$Res> {
  __$ListShareExpandCopyWithImpl(this._self, this._then);

  final _ListShareExpand _self;
  final $Res Function(_ListShareExpand) _then;

/// Create a copy of ListShareExpand
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? actor = freezed,}) {
  return _then(_ListShareExpand(
actor: freezed == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as Actor?,
  ));
}

/// Create a copy of ListShareExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorCopyWith<$Res>? get actor {
    if (_self.actor == null) {
    return null;
  }

  return $ActorCopyWith<$Res>(_self.actor!, (value) {
    return _then(_self.copyWith(actor: value));
  });
}
}


/// @nodoc
mixin _$ListShare {

 String? get id; String get actor; String get list; ListPermission get permission; ListShareExpand? get expand;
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
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ListShare&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.actor, _this.actor) || other.actor == _this.actor)&&(identical(other.list, _this.list) || other.list == _this.list)&&(identical(other.permission, _this.permission) || other.permission == _this.permission)&&(identical(other.expand, _this.expand) || other.expand == _this.expand));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as ListShare;
  return Object.hash(runtimeType,_this.id,_this.actor,_this.list,_this.permission,_this.expand);
}

@override
String toString() {
  final _this = this as ListShare;
  return 'ListShare(id: ${_this.id}, actor: ${_this.actor}, list: ${_this.list}, permission: ${_this.permission}, expand: ${_this.expand})';
}


}

/// @nodoc
abstract mixin class $ListShareCopyWith<$Res>  {
  factory $ListShareCopyWith(ListShare value, $Res Function(ListShare) _then) = _$ListShareCopyWithImpl;
@useResult
$Res call({
 String? id, String actor, String list, ListPermission permission, ListShareExpand? expand
});


$ListShareExpandCopyWith<$Res>? get expand;

}
/// @nodoc
class _$ListShareCopyWithImpl<$Res>
    implements $ListShareCopyWith<$Res> {
  _$ListShareCopyWithImpl(this._self, this._then);

  final ListShare _self;
  final $Res Function(ListShare) _then;

/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = freezed,Object? actor = null,Object? list = null,Object? permission = null,Object? expand = freezed,}) {
  return _then(ListShare(
id: freezed == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String?,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,list: null == list ? _self.list : list // ignore: cast_nullable_to_non_nullable
as String,permission: null == permission ? _self.permission : permission // ignore: cast_nullable_to_non_nullable
as ListPermission,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as ListShareExpand?,
  ));
}
/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ListShareExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $ListShareExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String? id,  String actor,  String list,  ListPermission permission,  ListShareExpand? expand)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ListShare() when $default != null:
return $default(_that.id,_that.actor,_that.list,_that.permission,_that.expand);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String? id,  String actor,  String list,  ListPermission permission,  ListShareExpand? expand)  $default,) {final _that = this;
switch (_that) {
case _ListShare():
return $default(_that.id,_that.actor,_that.list,_that.permission,_that.expand);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String? id,  String actor,  String list,  ListPermission permission,  ListShareExpand? expand)?  $default,) {final _that = this;
switch (_that) {
case _ListShare() when $default != null:
return $default(_that.id,_that.actor,_that.list,_that.permission,_that.expand);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _ListShare implements ListShare {
  const _ListShare({this.id, required this.actor, required this.list, required this.permission, this.expand});
  factory _ListShare.fromJson(Map<String, dynamic> json) => _$ListShareFromJson(json);

@override final  String? id;
@override final  String actor;
@override final  String list;
@override final  ListPermission permission;
@override final  ListShareExpand? expand;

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
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ListShare&&(identical(other.id, id) || other.id == id)&&(identical(other.actor, actor) || other.actor == actor)&&(identical(other.list, list) || other.list == list)&&(identical(other.permission, permission) || other.permission == permission)&&(identical(other.expand, expand) || other.expand == expand));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,actor,list,permission,expand);
}

@override
String toString() {
    return 'ListShare(id: $id, actor: $actor, list: $list, permission: $permission, expand: $expand)';
}


}

/// @nodoc
abstract mixin class _$ListShareCopyWith<$Res> implements $ListShareCopyWith<$Res> {
  factory _$ListShareCopyWith(_ListShare value, $Res Function(_ListShare) _then) = __$ListShareCopyWithImpl;
@override @useResult
$Res call({
 String? id, String actor, String list, ListPermission permission, ListShareExpand? expand
});


@override $ListShareExpandCopyWith<$Res>? get expand;

}
/// @nodoc
class __$ListShareCopyWithImpl<$Res>
    implements _$ListShareCopyWith<$Res> {
  __$ListShareCopyWithImpl(this._self, this._then);

  final _ListShare _self;
  final $Res Function(_ListShare) _then;

/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = freezed,Object? actor = null,Object? list = null,Object? permission = null,Object? expand = freezed,}) {
  return _then(_ListShare(
id: freezed == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String?,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,list: null == list ? _self.list : list // ignore: cast_nullable_to_non_nullable
as String,permission: null == permission ? _self.permission : permission // ignore: cast_nullable_to_non_nullable
as ListPermission,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as ListShareExpand?,
  ));
}

/// Create a copy of ListShare
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ListShareExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $ListShareExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
}
}

// dart format on
