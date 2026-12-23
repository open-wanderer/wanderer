// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'viewer_block.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$ViewerBlock {

 String get id; String get created;
/// Create a copy of ViewerBlock
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ViewerBlockCopyWith<ViewerBlock> get copyWith => _$ViewerBlockCopyWithImpl<ViewerBlock>(this as ViewerBlock, _$identity);

  /// Serializes this ViewerBlock to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as ViewerBlock;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ViewerBlock&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.created, _this.created) || other.created == _this.created));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as ViewerBlock;
  return Object.hash(runtimeType,_this.id,_this.created);
}

@override
String toString() {
  final _this = this as ViewerBlock;
  return 'ViewerBlock(id: ${_this.id}, created: ${_this.created})';
}


}

/// @nodoc
abstract mixin class $ViewerBlockCopyWith<$Res>  {
  factory $ViewerBlockCopyWith(ViewerBlock value, $Res Function(ViewerBlock) _then) = _$ViewerBlockCopyWithImpl;
@useResult
$Res call({
 String id, String created
});




}
/// @nodoc
class _$ViewerBlockCopyWithImpl<$Res>
    implements $ViewerBlockCopyWith<$Res> {
  _$ViewerBlockCopyWithImpl(this._self, this._then);

  final ViewerBlock _self;
  final $Res Function(ViewerBlock) _then;

/// Create a copy of ViewerBlock
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? created = null,}) {
  return _then(ViewerBlock(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [ViewerBlock].
extension ViewerBlockPatterns on ViewerBlock {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ViewerBlock value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ViewerBlock() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ViewerBlock value)  $default,){
final _that = this;
switch (_that) {
case _ViewerBlock():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ViewerBlock value)?  $default,){
final _that = this;
switch (_that) {
case _ViewerBlock() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String created)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ViewerBlock() when $default != null:
return $default(_that.id,_that.created);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String created)  $default,) {final _that = this;
switch (_that) {
case _ViewerBlock():
return $default(_that.id,_that.created);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String created)?  $default,) {final _that = this;
switch (_that) {
case _ViewerBlock() when $default != null:
return $default(_that.id,_that.created);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _ViewerBlock implements ViewerBlock {
  const _ViewerBlock({required this.id, required this.created});
  factory _ViewerBlock.fromJson(Map<String, dynamic> json) => _$ViewerBlockFromJson(json);

@override final  String id;
@override final  String created;

/// Create a copy of ViewerBlock
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ViewerBlockCopyWith<_ViewerBlock> get copyWith => __$ViewerBlockCopyWithImpl<_ViewerBlock>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$ViewerBlockToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ViewerBlock&&(identical(other.id, id) || other.id == id)&&(identical(other.created, created) || other.created == created));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,created);
}

@override
String toString() {
    return 'ViewerBlock(id: $id, created: $created)';
}


}

/// @nodoc
abstract mixin class _$ViewerBlockCopyWith<$Res> implements $ViewerBlockCopyWith<$Res> {
  factory _$ViewerBlockCopyWith(_ViewerBlock value, $Res Function(_ViewerBlock) _then) = __$ViewerBlockCopyWithImpl;
@override @useResult
$Res call({
 String id, String created
});




}
/// @nodoc
class __$ViewerBlockCopyWithImpl<$Res>
    implements _$ViewerBlockCopyWith<$Res> {
  __$ViewerBlockCopyWithImpl(this._self, this._then);

  final _ViewerBlock _self;
  final $Res Function(_ViewerBlock) _then;

/// Create a copy of ViewerBlock
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? created = null,}) {
  return _then(_ViewerBlock(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
