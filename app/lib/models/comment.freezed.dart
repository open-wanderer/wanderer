// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'comment.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$CommentExpand {

 Actor get author;
/// Create a copy of CommentExpand
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CommentExpandCopyWith<CommentExpand> get copyWith => _$CommentExpandCopyWithImpl<CommentExpand>(this as CommentExpand, _$identity);

  /// Serializes this CommentExpand to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as CommentExpand;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is CommentExpand&&(identical(other.author, _this.author) || other.author == _this.author));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as CommentExpand;
  return Object.hash(runtimeType,_this.author);
}

@override
String toString() {
  final _this = this as CommentExpand;
  return 'CommentExpand(author: ${_this.author})';
}


}

/// @nodoc
abstract mixin class $CommentExpandCopyWith<$Res>  {
  factory $CommentExpandCopyWith(CommentExpand value, $Res Function(CommentExpand) _then) = _$CommentExpandCopyWithImpl;
@useResult
$Res call({
 Actor author
});


$ActorCopyWith<$Res> get author;

}
/// @nodoc
class _$CommentExpandCopyWithImpl<$Res>
    implements $CommentExpandCopyWith<$Res> {
  _$CommentExpandCopyWithImpl(this._self, this._then);

  final CommentExpand _self;
  final $Res Function(CommentExpand) _then;

/// Create a copy of CommentExpand
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? author = null,}) {
  return _then(CommentExpand(
author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as Actor,
  ));
}
/// Create a copy of CommentExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorCopyWith<$Res> get author {
  
  return $ActorCopyWith<$Res>(_self.author, (value) {
    return _then(_self.copyWith(author: value));
  });
}
}


/// Adds pattern-matching-related methods to [CommentExpand].
extension CommentExpandPatterns on CommentExpand {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _CommentExpand value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _CommentExpand() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _CommentExpand value)  $default,){
final _that = this;
switch (_that) {
case _CommentExpand():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _CommentExpand value)?  $default,){
final _that = this;
switch (_that) {
case _CommentExpand() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( Actor author)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _CommentExpand() when $default != null:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( Actor author)  $default,) {final _that = this;
switch (_that) {
case _CommentExpand():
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( Actor author)?  $default,) {final _that = this;
switch (_that) {
case _CommentExpand() when $default != null:
return $default(_that.author);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _CommentExpand implements CommentExpand {
  const _CommentExpand({required this.author});
  factory _CommentExpand.fromJson(Map<String, dynamic> json) => _$CommentExpandFromJson(json);

@override final  Actor author;

/// Create a copy of CommentExpand
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$CommentExpandCopyWith<_CommentExpand> get copyWith => __$CommentExpandCopyWithImpl<_CommentExpand>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$CommentExpandToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _CommentExpand&&(identical(other.author, author) || other.author == author));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,author);
}

@override
String toString() {
    return 'CommentExpand(author: $author)';
}


}

/// @nodoc
abstract mixin class _$CommentExpandCopyWith<$Res> implements $CommentExpandCopyWith<$Res> {
  factory _$CommentExpandCopyWith(_CommentExpand value, $Res Function(_CommentExpand) _then) = __$CommentExpandCopyWithImpl;
@override @useResult
$Res call({
 Actor author
});


@override $ActorCopyWith<$Res> get author;

}
/// @nodoc
class __$CommentExpandCopyWithImpl<$Res>
    implements _$CommentExpandCopyWith<$Res> {
  __$CommentExpandCopyWithImpl(this._self, this._then);

  final _CommentExpand _self;
  final $Res Function(_CommentExpand) _then;

/// Create a copy of CommentExpand
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? author = null,}) {
  return _then(_CommentExpand(
author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as Actor,
  ));
}

/// Create a copy of CommentExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorCopyWith<$Res> get author {
  
  return $ActorCopyWith<$Res>(_self.author, (value) {
    return _then(_self.copyWith(author: value));
  });
}
}


/// @nodoc
mixin _$Comment {

 String get id; String get text; String get author; String get trail; DateTime get created; DateTime get updated; String? get iri; CommentExpand? get expand;/// The block of the signed-in user that covers [author], as the server
/// answered.
@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? get viewerBlock;
/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$CommentCopyWith<Comment> get copyWith => _$CommentCopyWithImpl<Comment>(this as Comment, _$identity);

  /// Serializes this Comment to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as Comment;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Comment&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.text, _this.text) || other.text == _this.text)&&(identical(other.author, _this.author) || other.author == _this.author)&&(identical(other.trail, _this.trail) || other.trail == _this.trail)&&(identical(other.created, _this.created) || other.created == _this.created)&&(identical(other.updated, _this.updated) || other.updated == _this.updated)&&(identical(other.iri, _this.iri) || other.iri == _this.iri)&&(identical(other.expand, _this.expand) || other.expand == _this.expand)&&(identical(other.viewerBlock, _this.viewerBlock) || other.viewerBlock == _this.viewerBlock));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as Comment;
  return Object.hash(runtimeType,_this.id,_this.text,_this.author,_this.trail,_this.created,_this.updated,_this.iri,_this.expand,_this.viewerBlock);
}

@override
String toString() {
  final _this = this as Comment;
  return 'Comment(id: ${_this.id}, text: ${_this.text}, author: ${_this.author}, trail: ${_this.trail}, created: ${_this.created}, updated: ${_this.updated}, iri: ${_this.iri}, expand: ${_this.expand}, viewerBlock: ${_this.viewerBlock})';
}


}

/// @nodoc
abstract mixin class $CommentCopyWith<$Res>  {
  factory $CommentCopyWith(Comment value, $Res Function(Comment) _then) = _$CommentCopyWithImpl;
@useResult
$Res call({
 String id, String text, String author, String trail, DateTime created, DateTime updated, String? iri, CommentExpand? expand,@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? viewerBlock
});


$CommentExpandCopyWith<$Res>? get expand;$ViewerBlockCopyWith<$Res>? get viewerBlock;

}
/// @nodoc
class _$CommentCopyWithImpl<$Res>
    implements $CommentCopyWith<$Res> {
  _$CommentCopyWithImpl(this._self, this._then);

  final Comment _self;
  final $Res Function(Comment) _then;

/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? text = null,Object? author = null,Object? trail = null,Object? created = null,Object? updated = null,Object? iri = freezed,Object? expand = freezed,Object? viewerBlock = freezed,}) {
  return _then(Comment(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,text: null == text ? _self.text : text // ignore: cast_nullable_to_non_nullable
as String,author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as String,trail: null == trail ? _self.trail : trail // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,updated: null == updated ? _self.updated : updated // ignore: cast_nullable_to_non_nullable
as DateTime,iri: freezed == iri ? _self.iri : iri // ignore: cast_nullable_to_non_nullable
as String?,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as CommentExpand?,viewerBlock: freezed == viewerBlock ? _self.viewerBlock : viewerBlock // ignore: cast_nullable_to_non_nullable
as ViewerBlock?,
  ));
}
/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$CommentExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $CommentExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
}/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ViewerBlockCopyWith<$Res>? get viewerBlock {
    if (_self.viewerBlock == null) {
    return null;
  }

  return $ViewerBlockCopyWith<$Res>(_self.viewerBlock!, (value) {
    return _then(_self.copyWith(viewerBlock: value));
  });
}
}


/// Adds pattern-matching-related methods to [Comment].
extension CommentPatterns on Comment {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Comment value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Comment() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Comment value)  $default,){
final _that = this;
switch (_that) {
case _Comment():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Comment value)?  $default,){
final _that = this;
switch (_that) {
case _Comment() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String text,  String author,  String trail,  DateTime created,  DateTime updated,  String? iri,  CommentExpand? expand, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Comment() when $default != null:
return $default(_that.id,_that.text,_that.author,_that.trail,_that.created,_that.updated,_that.iri,_that.expand,_that.viewerBlock);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String text,  String author,  String trail,  DateTime created,  DateTime updated,  String? iri,  CommentExpand? expand, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock)  $default,) {final _that = this;
switch (_that) {
case _Comment():
return $default(_that.id,_that.text,_that.author,_that.trail,_that.created,_that.updated,_that.iri,_that.expand,_that.viewerBlock);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String text,  String author,  String trail,  DateTime created,  DateTime updated,  String? iri,  CommentExpand? expand, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock)?  $default,) {final _that = this;
switch (_that) {
case _Comment() when $default != null:
return $default(_that.id,_that.text,_that.author,_that.trail,_that.created,_that.updated,_that.iri,_that.expand,_that.viewerBlock);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _Comment implements Comment {
  const _Comment({required this.id, required this.text, required this.author, required this.trail, required this.created, required this.updated, this.iri, this.expand, @JsonKey(name: 'viewer_block', includeToJson: false) this.viewerBlock});
  factory _Comment.fromJson(Map<String, dynamic> json) => _$CommentFromJson(json);

@override final  String id;
@override final  String text;
@override final  String author;
@override final  String trail;
@override final  DateTime created;
@override final  DateTime updated;
@override final  String? iri;
@override final  CommentExpand? expand;
/// The block of the signed-in user that covers [author], as the server
/// answered.
@override@JsonKey(name: 'viewer_block', includeToJson: false) final  ViewerBlock? viewerBlock;

/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$CommentCopyWith<_Comment> get copyWith => __$CommentCopyWithImpl<_Comment>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$CommentToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Comment&&(identical(other.id, id) || other.id == id)&&(identical(other.text, text) || other.text == text)&&(identical(other.author, author) || other.author == author)&&(identical(other.trail, trail) || other.trail == trail)&&(identical(other.created, created) || other.created == created)&&(identical(other.updated, updated) || other.updated == updated)&&(identical(other.iri, iri) || other.iri == iri)&&(identical(other.expand, expand) || other.expand == expand)&&(identical(other.viewerBlock, viewerBlock) || other.viewerBlock == viewerBlock));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,id,text,author,trail,created,updated,iri,expand,viewerBlock);
}

@override
String toString() {
    return 'Comment(id: $id, text: $text, author: $author, trail: $trail, created: $created, updated: $updated, iri: $iri, expand: $expand, viewerBlock: $viewerBlock)';
}


}

/// @nodoc
abstract mixin class _$CommentCopyWith<$Res> implements $CommentCopyWith<$Res> {
  factory _$CommentCopyWith(_Comment value, $Res Function(_Comment) _then) = __$CommentCopyWithImpl;
@override @useResult
$Res call({
 String id, String text, String author, String trail, DateTime created, DateTime updated, String? iri, CommentExpand? expand,@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? viewerBlock
});


@override $CommentExpandCopyWith<$Res>? get expand;@override $ViewerBlockCopyWith<$Res>? get viewerBlock;

}
/// @nodoc
class __$CommentCopyWithImpl<$Res>
    implements _$CommentCopyWith<$Res> {
  __$CommentCopyWithImpl(this._self, this._then);

  final _Comment _self;
  final $Res Function(_Comment) _then;

/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? text = null,Object? author = null,Object? trail = null,Object? created = null,Object? updated = null,Object? iri = freezed,Object? expand = freezed,Object? viewerBlock = freezed,}) {
  return _then(_Comment(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,text: null == text ? _self.text : text // ignore: cast_nullable_to_non_nullable
as String,author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as String,trail: null == trail ? _self.trail : trail // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,updated: null == updated ? _self.updated : updated // ignore: cast_nullable_to_non_nullable
as DateTime,iri: freezed == iri ? _self.iri : iri // ignore: cast_nullable_to_non_nullable
as String?,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as CommentExpand?,viewerBlock: freezed == viewerBlock ? _self.viewerBlock : viewerBlock // ignore: cast_nullable_to_non_nullable
as ViewerBlock?,
  ));
}

/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$CommentExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $CommentExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
}/// Create a copy of Comment
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ViewerBlockCopyWith<$Res>? get viewerBlock {
    if (_self.viewerBlock == null) {
    return null;
  }

  return $ViewerBlockCopyWith<$Res>(_self.viewerBlock!, (value) {
    return _then(_self.copyWith(viewerBlock: value));
  });
}
}

// dart format on
