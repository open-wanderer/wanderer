// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'wanderer_notification.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$NotificationExpand {

 Actor? get author;
/// Create a copy of NotificationExpand
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$NotificationExpandCopyWith<NotificationExpand> get copyWith => _$NotificationExpandCopyWithImpl<NotificationExpand>(this as NotificationExpand, _$identity);

  /// Serializes this NotificationExpand to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as NotificationExpand;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is NotificationExpand&&(identical(other.author, _this.author) || other.author == _this.author));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as NotificationExpand;
  return Object.hash(runtimeType,_this.author);
}

@override
String toString() {
  final _this = this as NotificationExpand;
  return 'NotificationExpand(author: ${_this.author})';
}


}

/// @nodoc
abstract mixin class $NotificationExpandCopyWith<$Res>  {
  factory $NotificationExpandCopyWith(NotificationExpand value, $Res Function(NotificationExpand) _then) = _$NotificationExpandCopyWithImpl;
@useResult
$Res call({
 Actor? author
});


$ActorCopyWith<$Res>? get author;

}
/// @nodoc
class _$NotificationExpandCopyWithImpl<$Res>
    implements $NotificationExpandCopyWith<$Res> {
  _$NotificationExpandCopyWithImpl(this._self, this._then);

  final NotificationExpand _self;
  final $Res Function(NotificationExpand) _then;

/// Create a copy of NotificationExpand
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? author = freezed,}) {
  return _then(NotificationExpand(
author: freezed == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as Actor?,
  ));
}
/// Create a copy of NotificationExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorCopyWith<$Res>? get author {
    if (_self.author == null) {
    return null;
  }

  return $ActorCopyWith<$Res>(_self.author!, (value) {
    return _then(_self.copyWith(author: value));
  });
}
}


/// Adds pattern-matching-related methods to [NotificationExpand].
extension NotificationExpandPatterns on NotificationExpand {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _NotificationExpand value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _NotificationExpand() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _NotificationExpand value)  $default,){
final _that = this;
switch (_that) {
case _NotificationExpand():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _NotificationExpand value)?  $default,){
final _that = this;
switch (_that) {
case _NotificationExpand() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( Actor? author)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _NotificationExpand() when $default != null:
return $default(_that.author);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( Actor? author)  $default,) {final _that = this;
switch (_that) {
case _NotificationExpand():
return $default(_that.author);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( Actor? author)?  $default,) {final _that = this;
switch (_that) {
case _NotificationExpand() when $default != null:
return $default(_that.author);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _NotificationExpand implements NotificationExpand {
  const _NotificationExpand({this.author});
  factory _NotificationExpand.fromJson(Map<String, dynamic> json) => _$NotificationExpandFromJson(json);

@override final  Actor? author;

/// Create a copy of NotificationExpand
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$NotificationExpandCopyWith<_NotificationExpand> get copyWith => __$NotificationExpandCopyWithImpl<_NotificationExpand>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$NotificationExpandToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _NotificationExpand&&(identical(other.author, author) || other.author == author));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,author);
}

@override
String toString() {
    return 'NotificationExpand(author: $author)';
}


}

/// @nodoc
abstract mixin class _$NotificationExpandCopyWith<$Res> implements $NotificationExpandCopyWith<$Res> {
  factory _$NotificationExpandCopyWith(_NotificationExpand value, $Res Function(_NotificationExpand) _then) = __$NotificationExpandCopyWithImpl;
@override @useResult
$Res call({
 Actor? author
});


@override $ActorCopyWith<$Res>? get author;

}
/// @nodoc
class __$NotificationExpandCopyWithImpl<$Res>
    implements _$NotificationExpandCopyWith<$Res> {
  __$NotificationExpandCopyWithImpl(this._self, this._then);

  final _NotificationExpand _self;
  final $Res Function(_NotificationExpand) _then;

/// Create a copy of NotificationExpand
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? author = freezed,}) {
  return _then(_NotificationExpand(
author: freezed == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as Actor?,
  ));
}

/// Create a copy of NotificationExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorCopyWith<$Res>? get author {
    if (_self.author == null) {
    return null;
  }

  return $ActorCopyWith<$Res>(_self.author!, (value) {
    return _then(_self.copyWith(author: value));
  });
}
}


/// @nodoc
mixin _$WandererNotification {

 String get id;@JsonKey(unknownEnumValue: NotificationType.unknown) NotificationType get type; Map<String, dynamic>? get metadata; bool get seen; DateTime get created; NotificationExpand? get expand;
/// Create a copy of WandererNotification
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$WandererNotificationCopyWith<WandererNotification> get copyWith => _$WandererNotificationCopyWithImpl<WandererNotification>(this as WandererNotification, _$identity);

  /// Serializes this WandererNotification to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as WandererNotification;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is WandererNotification&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.type, _this.type) || other.type == _this.type)&&const DeepCollectionEquality().equals(other.metadata, _this.metadata)&&(identical(other.seen, _this.seen) || other.seen == _this.seen)&&(identical(other.created, _this.created) || other.created == _this.created)&&(identical(other.expand, _this.expand) || other.expand == _this.expand));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as WandererNotification;
  return Object.hash(runtimeType,_this.id,_this.type,const DeepCollectionEquality().hash(_this.metadata),_this.seen,_this.created,_this.expand);
}

@override
String toString() {
  final _this = this as WandererNotification;
  return 'WandererNotification(id: ${_this.id}, type: ${_this.type}, metadata: ${_this.metadata}, seen: ${_this.seen}, created: ${_this.created}, expand: ${_this.expand})';
}


}

/// @nodoc
abstract mixin class $WandererNotificationCopyWith<$Res>  {
  factory $WandererNotificationCopyWith(WandererNotification value, $Res Function(WandererNotification) _then) = _$WandererNotificationCopyWithImpl;
@useResult
$Res call({
 String id,@JsonKey(unknownEnumValue: NotificationType.unknown) NotificationType type, Map<String, dynamic>? metadata, bool seen, DateTime created, NotificationExpand? expand
});


$NotificationExpandCopyWith<$Res>? get expand;

}
/// @nodoc
class _$WandererNotificationCopyWithImpl<$Res>
    implements $WandererNotificationCopyWith<$Res> {
  _$WandererNotificationCopyWithImpl(this._self, this._then);

  final WandererNotification _self;
  final $Res Function(WandererNotification) _then;

/// Create a copy of WandererNotification
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? type = null,Object? metadata = freezed,Object? seen = null,Object? created = null,Object? expand = freezed,}) {
  return _then(WandererNotification(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as NotificationType,metadata: freezed == metadata ? _self.metadata : metadata // ignore: cast_nullable_to_non_nullable
as Map<String, dynamic>?,seen: null == seen ? _self.seen : seen // ignore: cast_nullable_to_non_nullable
as bool,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as NotificationExpand?,
  ));
}
/// Create a copy of WandererNotification
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$NotificationExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $NotificationExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
}
}


/// Adds pattern-matching-related methods to [WandererNotification].
extension WandererNotificationPatterns on WandererNotification {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _WandererNotification value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _WandererNotification() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _WandererNotification value)  $default,){
final _that = this;
switch (_that) {
case _WandererNotification():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _WandererNotification value)?  $default,){
final _that = this;
switch (_that) {
case _WandererNotification() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id, @JsonKey(unknownEnumValue: NotificationType.unknown)  NotificationType type,  Map<String, dynamic>? metadata,  bool seen,  DateTime created,  NotificationExpand? expand)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _WandererNotification() when $default != null:
return $default(_that.id,_that.type,_that.metadata,_that.seen,_that.created,_that.expand);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id, @JsonKey(unknownEnumValue: NotificationType.unknown)  NotificationType type,  Map<String, dynamic>? metadata,  bool seen,  DateTime created,  NotificationExpand? expand)  $default,) {final _that = this;
switch (_that) {
case _WandererNotification():
return $default(_that.id,_that.type,_that.metadata,_that.seen,_that.created,_that.expand);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id, @JsonKey(unknownEnumValue: NotificationType.unknown)  NotificationType type,  Map<String, dynamic>? metadata,  bool seen,  DateTime created,  NotificationExpand? expand)?  $default,) {final _that = this;
switch (_that) {
case _WandererNotification() when $default != null:
return $default(_that.id,_that.type,_that.metadata,_that.seen,_that.created,_that.expand);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _WandererNotification extends WandererNotification {
  const _WandererNotification({required this.id, @JsonKey(unknownEnumValue: NotificationType.unknown) required this.type,  Map<String, dynamic>? metadata, this.seen = false, required this.created, this.expand}): _metadata = metadata,super._();
  factory _WandererNotification.fromJson(Map<String, dynamic> json) => _$WandererNotificationFromJson(json);

@override final  String id;
@override@JsonKey(unknownEnumValue: NotificationType.unknown) final  NotificationType type;
 final  Map<String, dynamic>? _metadata;
@override Map<String, dynamic>? get metadata {
  final value = _metadata;
  if (value == null) return null;
  if (_metadata is EqualUnmodifiableMapView) return _metadata;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(value);
}

@override@JsonKey() final  bool seen;
@override final  DateTime created;
@override final  NotificationExpand? expand;

/// Create a copy of WandererNotification
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$WandererNotificationCopyWith<_WandererNotification> get copyWith => __$WandererNotificationCopyWithImpl<_WandererNotification>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$WandererNotificationToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _WandererNotification&&(identical(other.id, id) || other.id == id)&&(identical(other.type, type) || other.type == type)&&const DeepCollectionEquality().equals(other.metadata, _metadata)&&(identical(other.seen, seen) || other.seen == seen)&&(identical(other.created, created) || other.created == created)&&(identical(other.expand, expand) || other.expand == expand));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,type,const DeepCollectionEquality().hash(_metadata),seen,created,expand);
}

@override
String toString() {
    return 'WandererNotification(id: $id, type: $type, metadata: $metadata, seen: $seen, created: $created, expand: $expand)';
}


}

/// @nodoc
abstract mixin class _$WandererNotificationCopyWith<$Res> implements $WandererNotificationCopyWith<$Res> {
  factory _$WandererNotificationCopyWith(_WandererNotification value, $Res Function(_WandererNotification) _then) = __$WandererNotificationCopyWithImpl;
@override @useResult
$Res call({
 String id,@JsonKey(unknownEnumValue: NotificationType.unknown) NotificationType type, Map<String, dynamic>? metadata, bool seen, DateTime created, NotificationExpand? expand
});


@override $NotificationExpandCopyWith<$Res>? get expand;

}
/// @nodoc
class __$WandererNotificationCopyWithImpl<$Res>
    implements _$WandererNotificationCopyWith<$Res> {
  __$WandererNotificationCopyWithImpl(this._self, this._then);

  final _WandererNotification _self;
  final $Res Function(_WandererNotification) _then;

/// Create a copy of WandererNotification
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? type = null,Object? metadata = freezed,Object? seen = null,Object? created = null,Object? expand = freezed,}) {
  return _then(_WandererNotification(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as NotificationType,metadata: freezed == metadata ? _self._metadata : metadata // ignore: cast_nullable_to_non_nullable
as Map<String, dynamic>?,seen: null == seen ? _self.seen : seen // ignore: cast_nullable_to_non_nullable
as bool,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as NotificationExpand?,
  ));
}

/// Create a copy of WandererNotification
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$NotificationExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $NotificationExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
}
}

// dart format on
