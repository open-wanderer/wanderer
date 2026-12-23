// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'trail.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$TrailExpand {

 List<Tag>? get tags; Category? get category;@JsonKey(name: 'waypoints_via_trail') List<Waypoint>? get waypointsViaTrail;@JsonKey(name: 'summit_logs_via_trail') List<SummitLog>? get summitLogsViaTrail; Actor? get author;@JsonKey(name: 'comments_via_trail') List<Comment>? get commentsViaTrail;@JsonKey(name: 'gpx_data') String? get gpxData;@JsonKey(includeFromJson: false, includeToJson: false) Gpx? get gpx;@JsonKey(includeFromJson: false, includeToJson: false) String? get elevationSource;@JsonKey(name: 'trail_share_via_trail') List<TrailShare>? get trailShareViaTrail;@JsonKey(name: 'trail_like_via_trail') List<TrailLike>? get trailLikeViaTrail;
/// Create a copy of TrailExpand
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TrailExpandCopyWith<TrailExpand> get copyWith => _$TrailExpandCopyWithImpl<TrailExpand>(this as TrailExpand, _$identity);

  /// Serializes this TrailExpand to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as TrailExpand;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TrailExpand&&const DeepCollectionEquality().equals(other.tags, _this.tags)&&(identical(other.category, _this.category) || other.category == _this.category)&&const DeepCollectionEquality().equals(other.waypointsViaTrail, _this.waypointsViaTrail)&&const DeepCollectionEquality().equals(other.summitLogsViaTrail, _this.summitLogsViaTrail)&&(identical(other.author, _this.author) || other.author == _this.author)&&const DeepCollectionEquality().equals(other.commentsViaTrail, _this.commentsViaTrail)&&(identical(other.gpxData, _this.gpxData) || other.gpxData == _this.gpxData)&&(identical(other.gpx, _this.gpx) || other.gpx == _this.gpx)&&(identical(other.elevationSource, _this.elevationSource) || other.elevationSource == _this.elevationSource)&&const DeepCollectionEquality().equals(other.trailShareViaTrail, _this.trailShareViaTrail)&&const DeepCollectionEquality().equals(other.trailLikeViaTrail, _this.trailLikeViaTrail));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as TrailExpand;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.tags),_this.category,const DeepCollectionEquality().hash(_this.waypointsViaTrail),const DeepCollectionEquality().hash(_this.summitLogsViaTrail),_this.author,const DeepCollectionEquality().hash(_this.commentsViaTrail),_this.gpxData,_this.gpx,_this.elevationSource,const DeepCollectionEquality().hash(_this.trailShareViaTrail),const DeepCollectionEquality().hash(_this.trailLikeViaTrail));
}

@override
String toString() {
  final _this = this as TrailExpand;
  return 'TrailExpand(tags: ${_this.tags}, category: ${_this.category}, waypointsViaTrail: ${_this.waypointsViaTrail}, summitLogsViaTrail: ${_this.summitLogsViaTrail}, author: ${_this.author}, commentsViaTrail: ${_this.commentsViaTrail}, gpxData: ${_this.gpxData}, gpx: ${_this.gpx}, elevationSource: ${_this.elevationSource}, trailShareViaTrail: ${_this.trailShareViaTrail}, trailLikeViaTrail: ${_this.trailLikeViaTrail})';
}


}

/// @nodoc
abstract mixin class $TrailExpandCopyWith<$Res>  {
  factory $TrailExpandCopyWith(TrailExpand value, $Res Function(TrailExpand) _then) = _$TrailExpandCopyWithImpl;
@useResult
$Res call({
 List<Tag>? tags, Category? category,@JsonKey(name: 'waypoints_via_trail') List<Waypoint>? waypointsViaTrail,@JsonKey(name: 'summit_logs_via_trail') List<SummitLog>? summitLogsViaTrail, Actor? author,@JsonKey(name: 'comments_via_trail') List<Comment>? commentsViaTrail,@JsonKey(name: 'gpx_data') String? gpxData,@JsonKey(includeFromJson: false, includeToJson: false) Gpx? gpx,@JsonKey(includeFromJson: false, includeToJson: false) String? elevationSource,@JsonKey(name: 'trail_share_via_trail') List<TrailShare>? trailShareViaTrail,@JsonKey(name: 'trail_like_via_trail') List<TrailLike>? trailLikeViaTrail
});


$CategoryCopyWith<$Res>? get category;$ActorCopyWith<$Res>? get author;

}
/// @nodoc
class _$TrailExpandCopyWithImpl<$Res>
    implements $TrailExpandCopyWith<$Res> {
  _$TrailExpandCopyWithImpl(this._self, this._then);

  final TrailExpand _self;
  final $Res Function(TrailExpand) _then;

/// Create a copy of TrailExpand
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? tags = freezed,Object? category = freezed,Object? waypointsViaTrail = freezed,Object? summitLogsViaTrail = freezed,Object? author = freezed,Object? commentsViaTrail = freezed,Object? gpxData = freezed,Object? gpx = freezed,Object? elevationSource = freezed,Object? trailShareViaTrail = freezed,Object? trailLikeViaTrail = freezed,}) {
  return _then(TrailExpand(
tags: freezed == tags ? _self.tags : tags // ignore: cast_nullable_to_non_nullable
as List<Tag>?,category: freezed == category ? _self.category : category // ignore: cast_nullable_to_non_nullable
as Category?,waypointsViaTrail: freezed == waypointsViaTrail ? _self.waypointsViaTrail : waypointsViaTrail // ignore: cast_nullable_to_non_nullable
as List<Waypoint>?,summitLogsViaTrail: freezed == summitLogsViaTrail ? _self.summitLogsViaTrail : summitLogsViaTrail // ignore: cast_nullable_to_non_nullable
as List<SummitLog>?,author: freezed == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as Actor?,commentsViaTrail: freezed == commentsViaTrail ? _self.commentsViaTrail : commentsViaTrail // ignore: cast_nullable_to_non_nullable
as List<Comment>?,gpxData: freezed == gpxData ? _self.gpxData : gpxData // ignore: cast_nullable_to_non_nullable
as String?,gpx: freezed == gpx ? _self.gpx : gpx // ignore: cast_nullable_to_non_nullable
as Gpx?,elevationSource: freezed == elevationSource ? _self.elevationSource : elevationSource // ignore: cast_nullable_to_non_nullable
as String?,trailShareViaTrail: freezed == trailShareViaTrail ? _self.trailShareViaTrail : trailShareViaTrail // ignore: cast_nullable_to_non_nullable
as List<TrailShare>?,trailLikeViaTrail: freezed == trailLikeViaTrail ? _self.trailLikeViaTrail : trailLikeViaTrail // ignore: cast_nullable_to_non_nullable
as List<TrailLike>?,
  ));
}
/// Create a copy of TrailExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$CategoryCopyWith<$Res>? get category {
    if (_self.category == null) {
    return null;
  }

  return $CategoryCopyWith<$Res>(_self.category!, (value) {
    return _then(_self.copyWith(category: value));
  });
}/// Create a copy of TrailExpand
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


/// Adds pattern-matching-related methods to [TrailExpand].
extension TrailExpandPatterns on TrailExpand {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _TrailExpand value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _TrailExpand() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _TrailExpand value)  $default,){
final _that = this;
switch (_that) {
case _TrailExpand():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _TrailExpand value)?  $default,){
final _that = this;
switch (_that) {
case _TrailExpand() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<Tag>? tags,  Category? category, @JsonKey(name: 'waypoints_via_trail')  List<Waypoint>? waypointsViaTrail, @JsonKey(name: 'summit_logs_via_trail')  List<SummitLog>? summitLogsViaTrail,  Actor? author, @JsonKey(name: 'comments_via_trail')  List<Comment>? commentsViaTrail, @JsonKey(name: 'gpx_data')  String? gpxData, @JsonKey(includeFromJson: false, includeToJson: false)  Gpx? gpx, @JsonKey(includeFromJson: false, includeToJson: false)  String? elevationSource, @JsonKey(name: 'trail_share_via_trail')  List<TrailShare>? trailShareViaTrail, @JsonKey(name: 'trail_like_via_trail')  List<TrailLike>? trailLikeViaTrail)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _TrailExpand() when $default != null:
return $default(_that.tags,_that.category,_that.waypointsViaTrail,_that.summitLogsViaTrail,_that.author,_that.commentsViaTrail,_that.gpxData,_that.gpx,_that.elevationSource,_that.trailShareViaTrail,_that.trailLikeViaTrail);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<Tag>? tags,  Category? category, @JsonKey(name: 'waypoints_via_trail')  List<Waypoint>? waypointsViaTrail, @JsonKey(name: 'summit_logs_via_trail')  List<SummitLog>? summitLogsViaTrail,  Actor? author, @JsonKey(name: 'comments_via_trail')  List<Comment>? commentsViaTrail, @JsonKey(name: 'gpx_data')  String? gpxData, @JsonKey(includeFromJson: false, includeToJson: false)  Gpx? gpx, @JsonKey(includeFromJson: false, includeToJson: false)  String? elevationSource, @JsonKey(name: 'trail_share_via_trail')  List<TrailShare>? trailShareViaTrail, @JsonKey(name: 'trail_like_via_trail')  List<TrailLike>? trailLikeViaTrail)  $default,) {final _that = this;
switch (_that) {
case _TrailExpand():
return $default(_that.tags,_that.category,_that.waypointsViaTrail,_that.summitLogsViaTrail,_that.author,_that.commentsViaTrail,_that.gpxData,_that.gpx,_that.elevationSource,_that.trailShareViaTrail,_that.trailLikeViaTrail);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<Tag>? tags,  Category? category, @JsonKey(name: 'waypoints_via_trail')  List<Waypoint>? waypointsViaTrail, @JsonKey(name: 'summit_logs_via_trail')  List<SummitLog>? summitLogsViaTrail,  Actor? author, @JsonKey(name: 'comments_via_trail')  List<Comment>? commentsViaTrail, @JsonKey(name: 'gpx_data')  String? gpxData, @JsonKey(includeFromJson: false, includeToJson: false)  Gpx? gpx, @JsonKey(includeFromJson: false, includeToJson: false)  String? elevationSource, @JsonKey(name: 'trail_share_via_trail')  List<TrailShare>? trailShareViaTrail, @JsonKey(name: 'trail_like_via_trail')  List<TrailLike>? trailLikeViaTrail)?  $default,) {final _that = this;
switch (_that) {
case _TrailExpand() when $default != null:
return $default(_that.tags,_that.category,_that.waypointsViaTrail,_that.summitLogsViaTrail,_that.author,_that.commentsViaTrail,_that.gpxData,_that.gpx,_that.elevationSource,_that.trailShareViaTrail,_that.trailLikeViaTrail);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _TrailExpand implements TrailExpand {
  const _TrailExpand({ List<Tag>? tags, this.category, @JsonKey(name: 'waypoints_via_trail')  List<Waypoint>? waypointsViaTrail, @JsonKey(name: 'summit_logs_via_trail')  List<SummitLog>? summitLogsViaTrail, this.author, @JsonKey(name: 'comments_via_trail')  List<Comment>? commentsViaTrail, @JsonKey(name: 'gpx_data') this.gpxData, @JsonKey(includeFromJson: false, includeToJson: false) this.gpx, @JsonKey(includeFromJson: false, includeToJson: false) this.elevationSource, @JsonKey(name: 'trail_share_via_trail')  List<TrailShare>? trailShareViaTrail, @JsonKey(name: 'trail_like_via_trail')  List<TrailLike>? trailLikeViaTrail}): _tags = tags,_waypointsViaTrail = waypointsViaTrail,_summitLogsViaTrail = summitLogsViaTrail,_commentsViaTrail = commentsViaTrail,_trailShareViaTrail = trailShareViaTrail,_trailLikeViaTrail = trailLikeViaTrail;
  factory _TrailExpand.fromJson(Map<String, dynamic> json) => _$TrailExpandFromJson(json);

 final  List<Tag>? _tags;
@override List<Tag>? get tags {
  final value = _tags;
  if (value == null) return null;
  if (_tags is EqualUnmodifiableListView) return _tags;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(value);
}

@override final  Category? category;
 final  List<Waypoint>? _waypointsViaTrail;
@override@JsonKey(name: 'waypoints_via_trail') List<Waypoint>? get waypointsViaTrail {
  final value = _waypointsViaTrail;
  if (value == null) return null;
  if (_waypointsViaTrail is EqualUnmodifiableListView) return _waypointsViaTrail;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(value);
}

 final  List<SummitLog>? _summitLogsViaTrail;
@override@JsonKey(name: 'summit_logs_via_trail') List<SummitLog>? get summitLogsViaTrail {
  final value = _summitLogsViaTrail;
  if (value == null) return null;
  if (_summitLogsViaTrail is EqualUnmodifiableListView) return _summitLogsViaTrail;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(value);
}

@override final  Actor? author;
 final  List<Comment>? _commentsViaTrail;
@override@JsonKey(name: 'comments_via_trail') List<Comment>? get commentsViaTrail {
  final value = _commentsViaTrail;
  if (value == null) return null;
  if (_commentsViaTrail is EqualUnmodifiableListView) return _commentsViaTrail;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(value);
}

@override@JsonKey(name: 'gpx_data') final  String? gpxData;
@override@JsonKey(includeFromJson: false, includeToJson: false) final  Gpx? gpx;
@override@JsonKey(includeFromJson: false, includeToJson: false) final  String? elevationSource;
 final  List<TrailShare>? _trailShareViaTrail;
@override@JsonKey(name: 'trail_share_via_trail') List<TrailShare>? get trailShareViaTrail {
  final value = _trailShareViaTrail;
  if (value == null) return null;
  if (_trailShareViaTrail is EqualUnmodifiableListView) return _trailShareViaTrail;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(value);
}

 final  List<TrailLike>? _trailLikeViaTrail;
@override@JsonKey(name: 'trail_like_via_trail') List<TrailLike>? get trailLikeViaTrail {
  final value = _trailLikeViaTrail;
  if (value == null) return null;
  if (_trailLikeViaTrail is EqualUnmodifiableListView) return _trailLikeViaTrail;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(value);
}


/// Create a copy of TrailExpand
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$TrailExpandCopyWith<_TrailExpand> get copyWith => __$TrailExpandCopyWithImpl<_TrailExpand>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$TrailExpandToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _TrailExpand&&const DeepCollectionEquality().equals(other.tags, _tags)&&(identical(other.category, category) || other.category == category)&&const DeepCollectionEquality().equals(other.waypointsViaTrail, _waypointsViaTrail)&&const DeepCollectionEquality().equals(other.summitLogsViaTrail, _summitLogsViaTrail)&&(identical(other.author, author) || other.author == author)&&const DeepCollectionEquality().equals(other.commentsViaTrail, _commentsViaTrail)&&(identical(other.gpxData, gpxData) || other.gpxData == gpxData)&&(identical(other.gpx, gpx) || other.gpx == gpx)&&(identical(other.elevationSource, elevationSource) || other.elevationSource == elevationSource)&&const DeepCollectionEquality().equals(other.trailShareViaTrail, _trailShareViaTrail)&&const DeepCollectionEquality().equals(other.trailLikeViaTrail, _trailLikeViaTrail));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(_tags),category,const DeepCollectionEquality().hash(_waypointsViaTrail),const DeepCollectionEquality().hash(_summitLogsViaTrail),author,const DeepCollectionEquality().hash(_commentsViaTrail),gpxData,gpx,elevationSource,const DeepCollectionEquality().hash(_trailShareViaTrail),const DeepCollectionEquality().hash(_trailLikeViaTrail));
}

@override
String toString() {
    return 'TrailExpand(tags: $tags, category: $category, waypointsViaTrail: $waypointsViaTrail, summitLogsViaTrail: $summitLogsViaTrail, author: $author, commentsViaTrail: $commentsViaTrail, gpxData: $gpxData, gpx: $gpx, elevationSource: $elevationSource, trailShareViaTrail: $trailShareViaTrail, trailLikeViaTrail: $trailLikeViaTrail)';
}


}

/// @nodoc
abstract mixin class _$TrailExpandCopyWith<$Res> implements $TrailExpandCopyWith<$Res> {
  factory _$TrailExpandCopyWith(_TrailExpand value, $Res Function(_TrailExpand) _then) = __$TrailExpandCopyWithImpl;
@override @useResult
$Res call({
 List<Tag>? tags, Category? category,@JsonKey(name: 'waypoints_via_trail') List<Waypoint>? waypointsViaTrail,@JsonKey(name: 'summit_logs_via_trail') List<SummitLog>? summitLogsViaTrail, Actor? author,@JsonKey(name: 'comments_via_trail') List<Comment>? commentsViaTrail,@JsonKey(name: 'gpx_data') String? gpxData,@JsonKey(includeFromJson: false, includeToJson: false) Gpx? gpx,@JsonKey(includeFromJson: false, includeToJson: false) String? elevationSource,@JsonKey(name: 'trail_share_via_trail') List<TrailShare>? trailShareViaTrail,@JsonKey(name: 'trail_like_via_trail') List<TrailLike>? trailLikeViaTrail
});


@override $CategoryCopyWith<$Res>? get category;@override $ActorCopyWith<$Res>? get author;

}
/// @nodoc
class __$TrailExpandCopyWithImpl<$Res>
    implements _$TrailExpandCopyWith<$Res> {
  __$TrailExpandCopyWithImpl(this._self, this._then);

  final _TrailExpand _self;
  final $Res Function(_TrailExpand) _then;

/// Create a copy of TrailExpand
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? tags = freezed,Object? category = freezed,Object? waypointsViaTrail = freezed,Object? summitLogsViaTrail = freezed,Object? author = freezed,Object? commentsViaTrail = freezed,Object? gpxData = freezed,Object? gpx = freezed,Object? elevationSource = freezed,Object? trailShareViaTrail = freezed,Object? trailLikeViaTrail = freezed,}) {
  return _then(_TrailExpand(
tags: freezed == tags ? _self._tags : tags // ignore: cast_nullable_to_non_nullable
as List<Tag>?,category: freezed == category ? _self.category : category // ignore: cast_nullable_to_non_nullable
as Category?,waypointsViaTrail: freezed == waypointsViaTrail ? _self._waypointsViaTrail : waypointsViaTrail // ignore: cast_nullable_to_non_nullable
as List<Waypoint>?,summitLogsViaTrail: freezed == summitLogsViaTrail ? _self._summitLogsViaTrail : summitLogsViaTrail // ignore: cast_nullable_to_non_nullable
as List<SummitLog>?,author: freezed == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as Actor?,commentsViaTrail: freezed == commentsViaTrail ? _self._commentsViaTrail : commentsViaTrail // ignore: cast_nullable_to_non_nullable
as List<Comment>?,gpxData: freezed == gpxData ? _self.gpxData : gpxData // ignore: cast_nullable_to_non_nullable
as String?,gpx: freezed == gpx ? _self.gpx : gpx // ignore: cast_nullable_to_non_nullable
as Gpx?,elevationSource: freezed == elevationSource ? _self.elevationSource : elevationSource // ignore: cast_nullable_to_non_nullable
as String?,trailShareViaTrail: freezed == trailShareViaTrail ? _self._trailShareViaTrail : trailShareViaTrail // ignore: cast_nullable_to_non_nullable
as List<TrailShare>?,trailLikeViaTrail: freezed == trailLikeViaTrail ? _self._trailLikeViaTrail : trailLikeViaTrail // ignore: cast_nullable_to_non_nullable
as List<TrailLike>?,
  ));
}

/// Create a copy of TrailExpand
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$CategoryCopyWith<$Res>? get category {
    if (_self.category == null) {
    return null;
  }

  return $CategoryCopyWith<$Res>(_self.category!, (value) {
    return _then(_self.copyWith(category: value));
  });
}/// Create a copy of TrailExpand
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
mixin _$Trail {

 String get id; String get collectionId; String get name; String? get location;@_NullableDateTimeConverter() DateTime? get date; bool get public; bool get completed; double get distance;@JsonKey(name: 'elevation_gain') double get elevationGain;@JsonKey(name: 'elevation_loss') double get elevationLoss; double get duration;@JsonKey(name: 'moving_duration') double? get movingDuration;@JsonKey(name: 'elevation_dem') bool get elevationDem;@JsonKey(name: 'file_has_elevation') bool get fileHasElevation;@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) TrailDifficulty? get difficulty; double? get lat; double? get lon;@JsonKey(name: 'max_lat') double get maxLat;@JsonKey(name: 'max_lon') double get maxLon;@JsonKey(name: 'min_lat') double get minLat;@JsonKey(name: 'min_lon') double get minLon; int get thumbnail; List<String> get photos; String? get gpx; DateTime get created; DateTime get updated; String? get category; String? get subcategory; List<String> get tags; String? get polyline; String? get domain; String? get iri;@JsonKey(name: 'like_count') int get likeCount; TrailExpand? get expand; String get description; String get author;/// The block of the signed-in user that covers [author], as the server
/// answered. Read only: `Trail.toJson()` feeds the upload form and the
/// library rows, and neither may carry it.
@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? get viewerBlock;/// This `Trail` instance was read from local storage — it is set only by
/// [TrailEntity.toModel], where it is hardcoded `true`.
///
/// **Provenance, not connectivity.** It answers "did this come off the
/// device?", never "is the device offline right now?". For the latter,
/// watch `onlineStatusProvider`. It was called `isOffline` until the two
/// got conflated in a shipped bug: `TrailMap(offline: trail.isOffline)`
/// selected the online basemap style for any trail that was not
/// downloaded, so editing or viewing one with no connection rendered a
/// blank map. Renamed to `isLocal` so the distinction is
/// legible at every call site; every `TrailMap` mount now derives
/// `offline:` from connectivity instead.
///
/// The only live consumers are thumbnail-path selection in
/// `trail_card.dart` and `trail_list_item.dart` (local file vs network
/// image), and the elevation item in `trail_dropdown.dart`, because the
/// device row does not store `elevationDem` and `fileHasElevation`.
/// **Never gate a destructive action, a badge, or tab visibility
/// on this flag** — `TrailEntity.toModel()` hardcodes it `true` for
/// every cached row, so it cannot distinguish one
/// account's own local capture from another account's download.
/// Destructive-action *availability* derives from library membership and
/// authorship; destructive-action *scoping* derives from `owner`/account
/// for local capture state and from `savedByUserIds` membership for a
/// download. Unsynced and downloaded are not mutually exclusive.
 bool get isLocal; List<String> get localPhotos;/// Permanent local identity minted once at first local save. Device-local
/// only — never serialized. `Trail.toJson()` feeds `util/trail/form_data.dart`,
/// so this MUST carry `includeFromJson/includeToJson: false` or a
/// device-local value would leak into the multipart body sent to the
/// server.
@JsonKey(includeFromJson: false, includeToJson: false) String? get localId;/// This trail's upload/sync lifecycle. Device-local only — never
/// serialized, same rationale as [localId].
@JsonKey(includeFromJson: false, includeToJson: false) TrailSyncState get syncState;/// The `validation_gpx_*` code the server refused this trail's upload
/// with. Device-local only, never serialized, same rationale as
/// [localId].
@JsonKey(includeFromJson: false, includeToJson: false) String? get syncErrorCode;/// The captured track as it was before "Follow roads" / "Recalculate
/// heights" ran, so the editor can switch either transform off again.
/// Set only on a fresh recording or import, and dropped once the trail
/// leaves the draft state for the upload queue. Device-local only —
/// never serialized, same rationale as [localId]: the raw track can carry
/// more than the user chose to share.
@JsonKey(includeFromJson: false, includeToJson: false) String? get originalGpxData;/// Whether `expand.gpxData` is [originalGpxData] snapped to roads.
/// Device-local only, meaningful only while [originalGpxData] is set.
@JsonKey(includeFromJson: false, includeToJson: false) bool get trackFollowsRoads;/// Whether `expand.gpxData` carries recalculated heights instead of the
/// captured ones. Device-local only, meaningful only while
/// [originalGpxData] is set.
@JsonKey(includeFromJson: false, includeToJson: false) bool get trackHeightsRecalculated;
/// Create a copy of Trail
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TrailCopyWith<Trail> get copyWith => _$TrailCopyWithImpl<Trail>(this as Trail, _$identity);

  /// Serializes this Trail to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as Trail;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Trail&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.collectionId, _this.collectionId) || other.collectionId == _this.collectionId)&&(identical(other.name, _this.name) || other.name == _this.name)&&(identical(other.location, _this.location) || other.location == _this.location)&&(identical(other.date, _this.date) || other.date == _this.date)&&(identical(other.public, _this.public) || other.public == _this.public)&&(identical(other.completed, _this.completed) || other.completed == _this.completed)&&(identical(other.distance, _this.distance) || other.distance == _this.distance)&&(identical(other.elevationGain, _this.elevationGain) || other.elevationGain == _this.elevationGain)&&(identical(other.elevationLoss, _this.elevationLoss) || other.elevationLoss == _this.elevationLoss)&&(identical(other.duration, _this.duration) || other.duration == _this.duration)&&(identical(other.movingDuration, _this.movingDuration) || other.movingDuration == _this.movingDuration)&&(identical(other.elevationDem, _this.elevationDem) || other.elevationDem == _this.elevationDem)&&(identical(other.fileHasElevation, _this.fileHasElevation) || other.fileHasElevation == _this.fileHasElevation)&&(identical(other.difficulty, _this.difficulty) || other.difficulty == _this.difficulty)&&(identical(other.lat, _this.lat) || other.lat == _this.lat)&&(identical(other.lon, _this.lon) || other.lon == _this.lon)&&(identical(other.maxLat, _this.maxLat) || other.maxLat == _this.maxLat)&&(identical(other.maxLon, _this.maxLon) || other.maxLon == _this.maxLon)&&(identical(other.minLat, _this.minLat) || other.minLat == _this.minLat)&&(identical(other.minLon, _this.minLon) || other.minLon == _this.minLon)&&(identical(other.thumbnail, _this.thumbnail) || other.thumbnail == _this.thumbnail)&&const DeepCollectionEquality().equals(other.photos, _this.photos)&&(identical(other.gpx, _this.gpx) || other.gpx == _this.gpx)&&(identical(other.created, _this.created) || other.created == _this.created)&&(identical(other.updated, _this.updated) || other.updated == _this.updated)&&(identical(other.category, _this.category) || other.category == _this.category)&&(identical(other.subcategory, _this.subcategory) || other.subcategory == _this.subcategory)&&const DeepCollectionEquality().equals(other.tags, _this.tags)&&(identical(other.polyline, _this.polyline) || other.polyline == _this.polyline)&&(identical(other.domain, _this.domain) || other.domain == _this.domain)&&(identical(other.iri, _this.iri) || other.iri == _this.iri)&&(identical(other.likeCount, _this.likeCount) || other.likeCount == _this.likeCount)&&(identical(other.expand, _this.expand) || other.expand == _this.expand)&&(identical(other.description, _this.description) || other.description == _this.description)&&(identical(other.author, _this.author) || other.author == _this.author)&&(identical(other.viewerBlock, _this.viewerBlock) || other.viewerBlock == _this.viewerBlock)&&(identical(other.isLocal, _this.isLocal) || other.isLocal == _this.isLocal)&&const DeepCollectionEquality().equals(other.localPhotos, _this.localPhotos)&&(identical(other.localId, _this.localId) || other.localId == _this.localId)&&(identical(other.syncState, _this.syncState) || other.syncState == _this.syncState)&&(identical(other.syncErrorCode, _this.syncErrorCode) || other.syncErrorCode == _this.syncErrorCode)&&(identical(other.originalGpxData, _this.originalGpxData) || other.originalGpxData == _this.originalGpxData)&&(identical(other.trackFollowsRoads, _this.trackFollowsRoads) || other.trackFollowsRoads == _this.trackFollowsRoads)&&(identical(other.trackHeightsRecalculated, _this.trackHeightsRecalculated) || other.trackHeightsRecalculated == _this.trackHeightsRecalculated));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as Trail;
  return Object.hashAll([runtimeType,_this.id,_this.collectionId,_this.name,_this.location,_this.date,_this.public,_this.completed,_this.distance,_this.elevationGain,_this.elevationLoss,_this.duration,_this.movingDuration,_this.elevationDem,_this.fileHasElevation,_this.difficulty,_this.lat,_this.lon,_this.maxLat,_this.maxLon,_this.minLat,_this.minLon,_this.thumbnail,const DeepCollectionEquality().hash(_this.photos),_this.gpx,_this.created,_this.updated,_this.category,_this.subcategory,const DeepCollectionEquality().hash(_this.tags),_this.polyline,_this.domain,_this.iri,_this.likeCount,_this.expand,_this.description,_this.author,_this.viewerBlock,_this.isLocal,const DeepCollectionEquality().hash(_this.localPhotos),_this.localId,_this.syncState,_this.syncErrorCode,_this.originalGpxData,_this.trackFollowsRoads,_this.trackHeightsRecalculated]);
}

@override
String toString() {
  final _this = this as Trail;
  return 'Trail(id: ${_this.id}, collectionId: ${_this.collectionId}, name: ${_this.name}, location: ${_this.location}, date: ${_this.date}, public: ${_this.public}, completed: ${_this.completed}, distance: ${_this.distance}, elevationGain: ${_this.elevationGain}, elevationLoss: ${_this.elevationLoss}, duration: ${_this.duration}, movingDuration: ${_this.movingDuration}, elevationDem: ${_this.elevationDem}, fileHasElevation: ${_this.fileHasElevation}, difficulty: ${_this.difficulty}, lat: ${_this.lat}, lon: ${_this.lon}, maxLat: ${_this.maxLat}, maxLon: ${_this.maxLon}, minLat: ${_this.minLat}, minLon: ${_this.minLon}, thumbnail: ${_this.thumbnail}, photos: ${_this.photos}, gpx: ${_this.gpx}, created: ${_this.created}, updated: ${_this.updated}, category: ${_this.category}, subcategory: ${_this.subcategory}, tags: ${_this.tags}, polyline: ${_this.polyline}, domain: ${_this.domain}, iri: ${_this.iri}, likeCount: ${_this.likeCount}, expand: ${_this.expand}, description: ${_this.description}, author: ${_this.author}, viewerBlock: ${_this.viewerBlock}, isLocal: ${_this.isLocal}, localPhotos: ${_this.localPhotos}, localId: ${_this.localId}, syncState: ${_this.syncState}, syncErrorCode: ${_this.syncErrorCode}, originalGpxData: ${_this.originalGpxData}, trackFollowsRoads: ${_this.trackFollowsRoads}, trackHeightsRecalculated: ${_this.trackHeightsRecalculated})';
}


}

/// @nodoc
abstract mixin class $TrailCopyWith<$Res>  {
  factory $TrailCopyWith(Trail value, $Res Function(Trail) _then) = _$TrailCopyWithImpl;
@useResult
$Res call({
 String id, String collectionId, String name, String? location,@_NullableDateTimeConverter() DateTime? date, bool public, bool completed, double distance,@JsonKey(name: 'elevation_gain') double elevationGain,@JsonKey(name: 'elevation_loss') double elevationLoss, double duration,@JsonKey(name: 'moving_duration') double? movingDuration,@JsonKey(name: 'elevation_dem') bool elevationDem,@JsonKey(name: 'file_has_elevation') bool fileHasElevation,@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) TrailDifficulty? difficulty, double? lat, double? lon,@JsonKey(name: 'max_lat') double maxLat,@JsonKey(name: 'max_lon') double maxLon,@JsonKey(name: 'min_lat') double minLat,@JsonKey(name: 'min_lon') double minLon, int thumbnail, List<String> photos, String? gpx, DateTime created, DateTime updated, String? category, String? subcategory, List<String> tags, String? polyline, String? domain, String? iri,@JsonKey(name: 'like_count') int likeCount, TrailExpand? expand, String description, String author,@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? viewerBlock, bool isLocal, List<String> localPhotos,@JsonKey(includeFromJson: false, includeToJson: false) String? localId,@JsonKey(includeFromJson: false, includeToJson: false) TrailSyncState syncState,@JsonKey(includeFromJson: false, includeToJson: false) String? syncErrorCode,@JsonKey(includeFromJson: false, includeToJson: false) String? originalGpxData,@JsonKey(includeFromJson: false, includeToJson: false) bool trackFollowsRoads,@JsonKey(includeFromJson: false, includeToJson: false) bool trackHeightsRecalculated
});


$TrailExpandCopyWith<$Res>? get expand;$ViewerBlockCopyWith<$Res>? get viewerBlock;

}
/// @nodoc
class _$TrailCopyWithImpl<$Res>
    implements $TrailCopyWith<$Res> {
  _$TrailCopyWithImpl(this._self, this._then);

  final Trail _self;
  final $Res Function(Trail) _then;

/// Create a copy of Trail
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? collectionId = null,Object? name = null,Object? location = freezed,Object? date = freezed,Object? public = null,Object? completed = null,Object? distance = null,Object? elevationGain = null,Object? elevationLoss = null,Object? duration = null,Object? movingDuration = freezed,Object? elevationDem = null,Object? fileHasElevation = null,Object? difficulty = freezed,Object? lat = freezed,Object? lon = freezed,Object? maxLat = null,Object? maxLon = null,Object? minLat = null,Object? minLon = null,Object? thumbnail = null,Object? photos = null,Object? gpx = freezed,Object? created = null,Object? updated = null,Object? category = freezed,Object? subcategory = freezed,Object? tags = null,Object? polyline = freezed,Object? domain = freezed,Object? iri = freezed,Object? likeCount = null,Object? expand = freezed,Object? description = null,Object? author = null,Object? viewerBlock = freezed,Object? isLocal = null,Object? localPhotos = null,Object? localId = freezed,Object? syncState = null,Object? syncErrorCode = freezed,Object? originalGpxData = freezed,Object? trackFollowsRoads = null,Object? trackHeightsRecalculated = null,}) {
  return _then(Trail(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,collectionId: null == collectionId ? _self.collectionId : collectionId // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,location: freezed == location ? _self.location : location // ignore: cast_nullable_to_non_nullable
as String?,date: freezed == date ? _self.date : date // ignore: cast_nullable_to_non_nullable
as DateTime?,public: null == public ? _self.public : public // ignore: cast_nullable_to_non_nullable
as bool,completed: null == completed ? _self.completed : completed // ignore: cast_nullable_to_non_nullable
as bool,distance: null == distance ? _self.distance : distance // ignore: cast_nullable_to_non_nullable
as double,elevationGain: null == elevationGain ? _self.elevationGain : elevationGain // ignore: cast_nullable_to_non_nullable
as double,elevationLoss: null == elevationLoss ? _self.elevationLoss : elevationLoss // ignore: cast_nullable_to_non_nullable
as double,duration: null == duration ? _self.duration : duration // ignore: cast_nullable_to_non_nullable
as double,movingDuration: freezed == movingDuration ? _self.movingDuration : movingDuration // ignore: cast_nullable_to_non_nullable
as double?,elevationDem: null == elevationDem ? _self.elevationDem : elevationDem // ignore: cast_nullable_to_non_nullable
as bool,fileHasElevation: null == fileHasElevation ? _self.fileHasElevation : fileHasElevation // ignore: cast_nullable_to_non_nullable
as bool,difficulty: freezed == difficulty ? _self.difficulty : difficulty // ignore: cast_nullable_to_non_nullable
as TrailDifficulty?,lat: freezed == lat ? _self.lat : lat // ignore: cast_nullable_to_non_nullable
as double?,lon: freezed == lon ? _self.lon : lon // ignore: cast_nullable_to_non_nullable
as double?,maxLat: null == maxLat ? _self.maxLat : maxLat // ignore: cast_nullable_to_non_nullable
as double,maxLon: null == maxLon ? _self.maxLon : maxLon // ignore: cast_nullable_to_non_nullable
as double,minLat: null == minLat ? _self.minLat : minLat // ignore: cast_nullable_to_non_nullable
as double,minLon: null == minLon ? _self.minLon : minLon // ignore: cast_nullable_to_non_nullable
as double,thumbnail: null == thumbnail ? _self.thumbnail : thumbnail // ignore: cast_nullable_to_non_nullable
as int,photos: null == photos ? _self.photos : photos // ignore: cast_nullable_to_non_nullable
as List<String>,gpx: freezed == gpx ? _self.gpx : gpx // ignore: cast_nullable_to_non_nullable
as String?,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,updated: null == updated ? _self.updated : updated // ignore: cast_nullable_to_non_nullable
as DateTime,category: freezed == category ? _self.category : category // ignore: cast_nullable_to_non_nullable
as String?,subcategory: freezed == subcategory ? _self.subcategory : subcategory // ignore: cast_nullable_to_non_nullable
as String?,tags: null == tags ? _self.tags : tags // ignore: cast_nullable_to_non_nullable
as List<String>,polyline: freezed == polyline ? _self.polyline : polyline // ignore: cast_nullable_to_non_nullable
as String?,domain: freezed == domain ? _self.domain : domain // ignore: cast_nullable_to_non_nullable
as String?,iri: freezed == iri ? _self.iri : iri // ignore: cast_nullable_to_non_nullable
as String?,likeCount: null == likeCount ? _self.likeCount : likeCount // ignore: cast_nullable_to_non_nullable
as int,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as TrailExpand?,description: null == description ? _self.description : description // ignore: cast_nullable_to_non_nullable
as String,author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as String,viewerBlock: freezed == viewerBlock ? _self.viewerBlock : viewerBlock // ignore: cast_nullable_to_non_nullable
as ViewerBlock?,isLocal: null == isLocal ? _self.isLocal : isLocal // ignore: cast_nullable_to_non_nullable
as bool,localPhotos: null == localPhotos ? _self.localPhotos : localPhotos // ignore: cast_nullable_to_non_nullable
as List<String>,localId: freezed == localId ? _self.localId : localId // ignore: cast_nullable_to_non_nullable
as String?,syncState: null == syncState ? _self.syncState : syncState // ignore: cast_nullable_to_non_nullable
as TrailSyncState,syncErrorCode: freezed == syncErrorCode ? _self.syncErrorCode : syncErrorCode // ignore: cast_nullable_to_non_nullable
as String?,originalGpxData: freezed == originalGpxData ? _self.originalGpxData : originalGpxData // ignore: cast_nullable_to_non_nullable
as String?,trackFollowsRoads: null == trackFollowsRoads ? _self.trackFollowsRoads : trackFollowsRoads // ignore: cast_nullable_to_non_nullable
as bool,trackHeightsRecalculated: null == trackHeightsRecalculated ? _self.trackHeightsRecalculated : trackHeightsRecalculated // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}
/// Create a copy of Trail
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TrailExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $TrailExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
}/// Create a copy of Trail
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


/// Adds pattern-matching-related methods to [Trail].
extension TrailPatterns on Trail {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Trail value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Trail() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Trail value)  $default,){
final _that = this;
switch (_that) {
case _Trail():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Trail value)?  $default,){
final _that = this;
switch (_that) {
case _Trail() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String collectionId,  String name,  String? location, @_NullableDateTimeConverter()  DateTime? date,  bool public,  bool completed,  double distance, @JsonKey(name: 'elevation_gain')  double elevationGain, @JsonKey(name: 'elevation_loss')  double elevationLoss,  double duration, @JsonKey(name: 'moving_duration')  double? movingDuration, @JsonKey(name: 'elevation_dem')  bool elevationDem, @JsonKey(name: 'file_has_elevation')  bool fileHasElevation, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  TrailDifficulty? difficulty,  double? lat,  double? lon, @JsonKey(name: 'max_lat')  double maxLat, @JsonKey(name: 'max_lon')  double maxLon, @JsonKey(name: 'min_lat')  double minLat, @JsonKey(name: 'min_lon')  double minLon,  int thumbnail,  List<String> photos,  String? gpx,  DateTime created,  DateTime updated,  String? category,  String? subcategory,  List<String> tags,  String? polyline,  String? domain,  String? iri, @JsonKey(name: 'like_count')  int likeCount,  TrailExpand? expand,  String description,  String author, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock,  bool isLocal,  List<String> localPhotos, @JsonKey(includeFromJson: false, includeToJson: false)  String? localId, @JsonKey(includeFromJson: false, includeToJson: false)  TrailSyncState syncState, @JsonKey(includeFromJson: false, includeToJson: false)  String? syncErrorCode, @JsonKey(includeFromJson: false, includeToJson: false)  String? originalGpxData, @JsonKey(includeFromJson: false, includeToJson: false)  bool trackFollowsRoads, @JsonKey(includeFromJson: false, includeToJson: false)  bool trackHeightsRecalculated)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Trail() when $default != null:
return $default(_that.id,_that.collectionId,_that.name,_that.location,_that.date,_that.public,_that.completed,_that.distance,_that.elevationGain,_that.elevationLoss,_that.duration,_that.movingDuration,_that.elevationDem,_that.fileHasElevation,_that.difficulty,_that.lat,_that.lon,_that.maxLat,_that.maxLon,_that.minLat,_that.minLon,_that.thumbnail,_that.photos,_that.gpx,_that.created,_that.updated,_that.category,_that.subcategory,_that.tags,_that.polyline,_that.domain,_that.iri,_that.likeCount,_that.expand,_that.description,_that.author,_that.viewerBlock,_that.isLocal,_that.localPhotos,_that.localId,_that.syncState,_that.syncErrorCode,_that.originalGpxData,_that.trackFollowsRoads,_that.trackHeightsRecalculated);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String collectionId,  String name,  String? location, @_NullableDateTimeConverter()  DateTime? date,  bool public,  bool completed,  double distance, @JsonKey(name: 'elevation_gain')  double elevationGain, @JsonKey(name: 'elevation_loss')  double elevationLoss,  double duration, @JsonKey(name: 'moving_duration')  double? movingDuration, @JsonKey(name: 'elevation_dem')  bool elevationDem, @JsonKey(name: 'file_has_elevation')  bool fileHasElevation, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  TrailDifficulty? difficulty,  double? lat,  double? lon, @JsonKey(name: 'max_lat')  double maxLat, @JsonKey(name: 'max_lon')  double maxLon, @JsonKey(name: 'min_lat')  double minLat, @JsonKey(name: 'min_lon')  double minLon,  int thumbnail,  List<String> photos,  String? gpx,  DateTime created,  DateTime updated,  String? category,  String? subcategory,  List<String> tags,  String? polyline,  String? domain,  String? iri, @JsonKey(name: 'like_count')  int likeCount,  TrailExpand? expand,  String description,  String author, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock,  bool isLocal,  List<String> localPhotos, @JsonKey(includeFromJson: false, includeToJson: false)  String? localId, @JsonKey(includeFromJson: false, includeToJson: false)  TrailSyncState syncState, @JsonKey(includeFromJson: false, includeToJson: false)  String? syncErrorCode, @JsonKey(includeFromJson: false, includeToJson: false)  String? originalGpxData, @JsonKey(includeFromJson: false, includeToJson: false)  bool trackFollowsRoads, @JsonKey(includeFromJson: false, includeToJson: false)  bool trackHeightsRecalculated)  $default,) {final _that = this;
switch (_that) {
case _Trail():
return $default(_that.id,_that.collectionId,_that.name,_that.location,_that.date,_that.public,_that.completed,_that.distance,_that.elevationGain,_that.elevationLoss,_that.duration,_that.movingDuration,_that.elevationDem,_that.fileHasElevation,_that.difficulty,_that.lat,_that.lon,_that.maxLat,_that.maxLon,_that.minLat,_that.minLon,_that.thumbnail,_that.photos,_that.gpx,_that.created,_that.updated,_that.category,_that.subcategory,_that.tags,_that.polyline,_that.domain,_that.iri,_that.likeCount,_that.expand,_that.description,_that.author,_that.viewerBlock,_that.isLocal,_that.localPhotos,_that.localId,_that.syncState,_that.syncErrorCode,_that.originalGpxData,_that.trackFollowsRoads,_that.trackHeightsRecalculated);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String collectionId,  String name,  String? location, @_NullableDateTimeConverter()  DateTime? date,  bool public,  bool completed,  double distance, @JsonKey(name: 'elevation_gain')  double elevationGain, @JsonKey(name: 'elevation_loss')  double elevationLoss,  double duration, @JsonKey(name: 'moving_duration')  double? movingDuration, @JsonKey(name: 'elevation_dem')  bool elevationDem, @JsonKey(name: 'file_has_elevation')  bool fileHasElevation, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  TrailDifficulty? difficulty,  double? lat,  double? lon, @JsonKey(name: 'max_lat')  double maxLat, @JsonKey(name: 'max_lon')  double maxLon, @JsonKey(name: 'min_lat')  double minLat, @JsonKey(name: 'min_lon')  double minLon,  int thumbnail,  List<String> photos,  String? gpx,  DateTime created,  DateTime updated,  String? category,  String? subcategory,  List<String> tags,  String? polyline,  String? domain,  String? iri, @JsonKey(name: 'like_count')  int likeCount,  TrailExpand? expand,  String description,  String author, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock,  bool isLocal,  List<String> localPhotos, @JsonKey(includeFromJson: false, includeToJson: false)  String? localId, @JsonKey(includeFromJson: false, includeToJson: false)  TrailSyncState syncState, @JsonKey(includeFromJson: false, includeToJson: false)  String? syncErrorCode, @JsonKey(includeFromJson: false, includeToJson: false)  String? originalGpxData, @JsonKey(includeFromJson: false, includeToJson: false)  bool trackFollowsRoads, @JsonKey(includeFromJson: false, includeToJson: false)  bool trackHeightsRecalculated)?  $default,) {final _that = this;
switch (_that) {
case _Trail() when $default != null:
return $default(_that.id,_that.collectionId,_that.name,_that.location,_that.date,_that.public,_that.completed,_that.distance,_that.elevationGain,_that.elevationLoss,_that.duration,_that.movingDuration,_that.elevationDem,_that.fileHasElevation,_that.difficulty,_that.lat,_that.lon,_that.maxLat,_that.maxLon,_that.minLat,_that.minLon,_that.thumbnail,_that.photos,_that.gpx,_that.created,_that.updated,_that.category,_that.subcategory,_that.tags,_that.polyline,_that.domain,_that.iri,_that.likeCount,_that.expand,_that.description,_that.author,_that.viewerBlock,_that.isLocal,_that.localPhotos,_that.localId,_that.syncState,_that.syncErrorCode,_that.originalGpxData,_that.trackFollowsRoads,_that.trackHeightsRecalculated);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _Trail extends Trail {
  const _Trail({required this.id, this.collectionId = 'trails', required this.name, this.location, @_NullableDateTimeConverter() this.date, this.public = false, this.completed = false, this.distance = 0, @JsonKey(name: 'elevation_gain') this.elevationGain = 0, @JsonKey(name: 'elevation_loss') this.elevationLoss = 0, this.duration = 0, @JsonKey(name: 'moving_duration') this.movingDuration, @JsonKey(name: 'elevation_dem') this.elevationDem = false, @JsonKey(name: 'file_has_elevation') this.fileHasElevation = false, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) this.difficulty, this.lat, this.lon, @JsonKey(name: 'max_lat') this.maxLat = 0, @JsonKey(name: 'max_lon') this.maxLon = 0, @JsonKey(name: 'min_lat') this.minLat = 0, @JsonKey(name: 'min_lon') this.minLon = 0, this.thumbnail = 0,  List<String> photos = const [], this.gpx, required this.created, required this.updated, this.category, this.subcategory,  List<String> tags = const [], this.polyline, this.domain, this.iri, @JsonKey(name: 'like_count') this.likeCount = 0, this.expand, this.description = "", this.author = "000000000000000", @JsonKey(name: 'viewer_block', includeToJson: false) this.viewerBlock, this.isLocal = false,  List<String> localPhotos = const [], @JsonKey(includeFromJson: false, includeToJson: false) this.localId, @JsonKey(includeFromJson: false, includeToJson: false) this.syncState = TrailSyncState.synced, @JsonKey(includeFromJson: false, includeToJson: false) this.syncErrorCode, @JsonKey(includeFromJson: false, includeToJson: false) this.originalGpxData, @JsonKey(includeFromJson: false, includeToJson: false) this.trackFollowsRoads = false, @JsonKey(includeFromJson: false, includeToJson: false) this.trackHeightsRecalculated = false}): _photos = photos,_tags = tags,_localPhotos = localPhotos,super._();
  factory _Trail.fromJson(Map<String, dynamic> json) => _$TrailFromJson(json);

@override final  String id;
@override@JsonKey() final  String collectionId;
@override final  String name;
@override final  String? location;
@override@_NullableDateTimeConverter() final  DateTime? date;
@override@JsonKey() final  bool public;
@override@JsonKey() final  bool completed;
@override@JsonKey() final  double distance;
@override@JsonKey(name: 'elevation_gain') final  double elevationGain;
@override@JsonKey(name: 'elevation_loss') final  double elevationLoss;
@override@JsonKey() final  double duration;
@override@JsonKey(name: 'moving_duration') final  double? movingDuration;
@override@JsonKey(name: 'elevation_dem') final  bool elevationDem;
@override@JsonKey(name: 'file_has_elevation') final  bool fileHasElevation;
@override@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) final  TrailDifficulty? difficulty;
@override final  double? lat;
@override final  double? lon;
@override@JsonKey(name: 'max_lat') final  double maxLat;
@override@JsonKey(name: 'max_lon') final  double maxLon;
@override@JsonKey(name: 'min_lat') final  double minLat;
@override@JsonKey(name: 'min_lon') final  double minLon;
@override@JsonKey() final  int thumbnail;
 final  List<String> _photos;
@override@JsonKey() List<String> get photos {
  if (_photos is EqualUnmodifiableListView) return _photos;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_photos);
}

@override final  String? gpx;
@override final  DateTime created;
@override final  DateTime updated;
@override final  String? category;
@override final  String? subcategory;
 final  List<String> _tags;
@override@JsonKey() List<String> get tags {
  if (_tags is EqualUnmodifiableListView) return _tags;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_tags);
}

@override final  String? polyline;
@override final  String? domain;
@override final  String? iri;
@override@JsonKey(name: 'like_count') final  int likeCount;
@override final  TrailExpand? expand;
@override@JsonKey() final  String description;
@override@JsonKey() final  String author;
/// The block of the signed-in user that covers [author], as the server
/// answered. Read only: `Trail.toJson()` feeds the upload form and the
/// library rows, and neither may carry it.
@override@JsonKey(name: 'viewer_block', includeToJson: false) final  ViewerBlock? viewerBlock;
/// This `Trail` instance was read from local storage — it is set only by
/// [TrailEntity.toModel], where it is hardcoded `true`.
///
/// **Provenance, not connectivity.** It answers "did this come off the
/// device?", never "is the device offline right now?". For the latter,
/// watch `onlineStatusProvider`. It was called `isOffline` until the two
/// got conflated in a shipped bug: `TrailMap(offline: trail.isOffline)`
/// selected the online basemap style for any trail that was not
/// downloaded, so editing or viewing one with no connection rendered a
/// blank map. Renamed to `isLocal` so the distinction is
/// legible at every call site; every `TrailMap` mount now derives
/// `offline:` from connectivity instead.
///
/// The only live consumers are thumbnail-path selection in
/// `trail_card.dart` and `trail_list_item.dart` (local file vs network
/// image), and the elevation item in `trail_dropdown.dart`, because the
/// device row does not store `elevationDem` and `fileHasElevation`.
/// **Never gate a destructive action, a badge, or tab visibility
/// on this flag** — `TrailEntity.toModel()` hardcodes it `true` for
/// every cached row, so it cannot distinguish one
/// account's own local capture from another account's download.
/// Destructive-action *availability* derives from library membership and
/// authorship; destructive-action *scoping* derives from `owner`/account
/// for local capture state and from `savedByUserIds` membership for a
/// download. Unsynced and downloaded are not mutually exclusive.
@override@JsonKey() final  bool isLocal;
 final  List<String> _localPhotos;
@override@JsonKey() List<String> get localPhotos {
  if (_localPhotos is EqualUnmodifiableListView) return _localPhotos;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_localPhotos);
}

/// Permanent local identity minted once at first local save. Device-local
/// only — never serialized. `Trail.toJson()` feeds `util/trail/form_data.dart`,
/// so this MUST carry `includeFromJson/includeToJson: false` or a
/// device-local value would leak into the multipart body sent to the
/// server.
@override@JsonKey(includeFromJson: false, includeToJson: false) final  String? localId;
/// This trail's upload/sync lifecycle. Device-local only — never
/// serialized, same rationale as [localId].
@override@JsonKey(includeFromJson: false, includeToJson: false) final  TrailSyncState syncState;
/// The `validation_gpx_*` code the server refused this trail's upload
/// with. Device-local only, never serialized, same rationale as
/// [localId].
@override@JsonKey(includeFromJson: false, includeToJson: false) final  String? syncErrorCode;
/// The captured track as it was before "Follow roads" / "Recalculate
/// heights" ran, so the editor can switch either transform off again.
/// Set only on a fresh recording or import, and dropped once the trail
/// leaves the draft state for the upload queue. Device-local only —
/// never serialized, same rationale as [localId]: the raw track can carry
/// more than the user chose to share.
@override@JsonKey(includeFromJson: false, includeToJson: false) final  String? originalGpxData;
/// Whether `expand.gpxData` is [originalGpxData] snapped to roads.
/// Device-local only, meaningful only while [originalGpxData] is set.
@override@JsonKey(includeFromJson: false, includeToJson: false) final  bool trackFollowsRoads;
/// Whether `expand.gpxData` carries recalculated heights instead of the
/// captured ones. Device-local only, meaningful only while
/// [originalGpxData] is set.
@override@JsonKey(includeFromJson: false, includeToJson: false) final  bool trackHeightsRecalculated;

/// Create a copy of Trail
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$TrailCopyWith<_Trail> get copyWith => __$TrailCopyWithImpl<_Trail>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$TrailToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Trail&&(identical(other.id, id) || other.id == id)&&(identical(other.collectionId, collectionId) || other.collectionId == collectionId)&&(identical(other.name, name) || other.name == name)&&(identical(other.location, location) || other.location == location)&&(identical(other.date, date) || other.date == date)&&(identical(other.public, public) || other.public == public)&&(identical(other.completed, completed) || other.completed == completed)&&(identical(other.distance, distance) || other.distance == distance)&&(identical(other.elevationGain, elevationGain) || other.elevationGain == elevationGain)&&(identical(other.elevationLoss, elevationLoss) || other.elevationLoss == elevationLoss)&&(identical(other.duration, duration) || other.duration == duration)&&(identical(other.movingDuration, movingDuration) || other.movingDuration == movingDuration)&&(identical(other.elevationDem, elevationDem) || other.elevationDem == elevationDem)&&(identical(other.fileHasElevation, fileHasElevation) || other.fileHasElevation == fileHasElevation)&&(identical(other.difficulty, difficulty) || other.difficulty == difficulty)&&(identical(other.lat, lat) || other.lat == lat)&&(identical(other.lon, lon) || other.lon == lon)&&(identical(other.maxLat, maxLat) || other.maxLat == maxLat)&&(identical(other.maxLon, maxLon) || other.maxLon == maxLon)&&(identical(other.minLat, minLat) || other.minLat == minLat)&&(identical(other.minLon, minLon) || other.minLon == minLon)&&(identical(other.thumbnail, thumbnail) || other.thumbnail == thumbnail)&&const DeepCollectionEquality().equals(other.photos, _photos)&&(identical(other.gpx, gpx) || other.gpx == gpx)&&(identical(other.created, created) || other.created == created)&&(identical(other.updated, updated) || other.updated == updated)&&(identical(other.category, category) || other.category == category)&&(identical(other.subcategory, subcategory) || other.subcategory == subcategory)&&const DeepCollectionEquality().equals(other.tags, _tags)&&(identical(other.polyline, polyline) || other.polyline == polyline)&&(identical(other.domain, domain) || other.domain == domain)&&(identical(other.iri, iri) || other.iri == iri)&&(identical(other.likeCount, likeCount) || other.likeCount == likeCount)&&(identical(other.expand, expand) || other.expand == expand)&&(identical(other.description, description) || other.description == description)&&(identical(other.author, author) || other.author == author)&&(identical(other.viewerBlock, viewerBlock) || other.viewerBlock == viewerBlock)&&(identical(other.isLocal, isLocal) || other.isLocal == isLocal)&&const DeepCollectionEquality().equals(other.localPhotos, _localPhotos)&&(identical(other.localId, localId) || other.localId == localId)&&(identical(other.syncState, syncState) || other.syncState == syncState)&&(identical(other.syncErrorCode, syncErrorCode) || other.syncErrorCode == syncErrorCode)&&(identical(other.originalGpxData, originalGpxData) || other.originalGpxData == originalGpxData)&&(identical(other.trackFollowsRoads, trackFollowsRoads) || other.trackFollowsRoads == trackFollowsRoads)&&(identical(other.trackHeightsRecalculated, trackHeightsRecalculated) || other.trackHeightsRecalculated == trackHeightsRecalculated));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hashAll([runtimeType,id,collectionId,name,location,date,public,completed,distance,elevationGain,elevationLoss,duration,movingDuration,elevationDem,fileHasElevation,difficulty,lat,lon,maxLat,maxLon,minLat,minLon,thumbnail,const DeepCollectionEquality().hash(_photos),gpx,created,updated,category,subcategory,const DeepCollectionEquality().hash(_tags),polyline,domain,iri,likeCount,expand,description,author,viewerBlock,isLocal,const DeepCollectionEquality().hash(_localPhotos),localId,syncState,syncErrorCode,originalGpxData,trackFollowsRoads,trackHeightsRecalculated]);
}

@override
String toString() {
    return 'Trail(id: $id, collectionId: $collectionId, name: $name, location: $location, date: $date, public: $public, completed: $completed, distance: $distance, elevationGain: $elevationGain, elevationLoss: $elevationLoss, duration: $duration, movingDuration: $movingDuration, elevationDem: $elevationDem, fileHasElevation: $fileHasElevation, difficulty: $difficulty, lat: $lat, lon: $lon, maxLat: $maxLat, maxLon: $maxLon, minLat: $minLat, minLon: $minLon, thumbnail: $thumbnail, photos: $photos, gpx: $gpx, created: $created, updated: $updated, category: $category, subcategory: $subcategory, tags: $tags, polyline: $polyline, domain: $domain, iri: $iri, likeCount: $likeCount, expand: $expand, description: $description, author: $author, viewerBlock: $viewerBlock, isLocal: $isLocal, localPhotos: $localPhotos, localId: $localId, syncState: $syncState, syncErrorCode: $syncErrorCode, originalGpxData: $originalGpxData, trackFollowsRoads: $trackFollowsRoads, trackHeightsRecalculated: $trackHeightsRecalculated)';
}


}

/// @nodoc
abstract mixin class _$TrailCopyWith<$Res> implements $TrailCopyWith<$Res> {
  factory _$TrailCopyWith(_Trail value, $Res Function(_Trail) _then) = __$TrailCopyWithImpl;
@override @useResult
$Res call({
 String id, String collectionId, String name, String? location,@_NullableDateTimeConverter() DateTime? date, bool public, bool completed, double distance,@JsonKey(name: 'elevation_gain') double elevationGain,@JsonKey(name: 'elevation_loss') double elevationLoss, double duration,@JsonKey(name: 'moving_duration') double? movingDuration,@JsonKey(name: 'elevation_dem') bool elevationDem,@JsonKey(name: 'file_has_elevation') bool fileHasElevation,@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) TrailDifficulty? difficulty, double? lat, double? lon,@JsonKey(name: 'max_lat') double maxLat,@JsonKey(name: 'max_lon') double maxLon,@JsonKey(name: 'min_lat') double minLat,@JsonKey(name: 'min_lon') double minLon, int thumbnail, List<String> photos, String? gpx, DateTime created, DateTime updated, String? category, String? subcategory, List<String> tags, String? polyline, String? domain, String? iri,@JsonKey(name: 'like_count') int likeCount, TrailExpand? expand, String description, String author,@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? viewerBlock, bool isLocal, List<String> localPhotos,@JsonKey(includeFromJson: false, includeToJson: false) String? localId,@JsonKey(includeFromJson: false, includeToJson: false) TrailSyncState syncState,@JsonKey(includeFromJson: false, includeToJson: false) String? syncErrorCode,@JsonKey(includeFromJson: false, includeToJson: false) String? originalGpxData,@JsonKey(includeFromJson: false, includeToJson: false) bool trackFollowsRoads,@JsonKey(includeFromJson: false, includeToJson: false) bool trackHeightsRecalculated
});


@override $TrailExpandCopyWith<$Res>? get expand;@override $ViewerBlockCopyWith<$Res>? get viewerBlock;

}
/// @nodoc
class __$TrailCopyWithImpl<$Res>
    implements _$TrailCopyWith<$Res> {
  __$TrailCopyWithImpl(this._self, this._then);

  final _Trail _self;
  final $Res Function(_Trail) _then;

/// Create a copy of Trail
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? collectionId = null,Object? name = null,Object? location = freezed,Object? date = freezed,Object? public = null,Object? completed = null,Object? distance = null,Object? elevationGain = null,Object? elevationLoss = null,Object? duration = null,Object? movingDuration = freezed,Object? elevationDem = null,Object? fileHasElevation = null,Object? difficulty = freezed,Object? lat = freezed,Object? lon = freezed,Object? maxLat = null,Object? maxLon = null,Object? minLat = null,Object? minLon = null,Object? thumbnail = null,Object? photos = null,Object? gpx = freezed,Object? created = null,Object? updated = null,Object? category = freezed,Object? subcategory = freezed,Object? tags = null,Object? polyline = freezed,Object? domain = freezed,Object? iri = freezed,Object? likeCount = null,Object? expand = freezed,Object? description = null,Object? author = null,Object? viewerBlock = freezed,Object? isLocal = null,Object? localPhotos = null,Object? localId = freezed,Object? syncState = null,Object? syncErrorCode = freezed,Object? originalGpxData = freezed,Object? trackFollowsRoads = null,Object? trackHeightsRecalculated = null,}) {
  return _then(_Trail(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,collectionId: null == collectionId ? _self.collectionId : collectionId // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,location: freezed == location ? _self.location : location // ignore: cast_nullable_to_non_nullable
as String?,date: freezed == date ? _self.date : date // ignore: cast_nullable_to_non_nullable
as DateTime?,public: null == public ? _self.public : public // ignore: cast_nullable_to_non_nullable
as bool,completed: null == completed ? _self.completed : completed // ignore: cast_nullable_to_non_nullable
as bool,distance: null == distance ? _self.distance : distance // ignore: cast_nullable_to_non_nullable
as double,elevationGain: null == elevationGain ? _self.elevationGain : elevationGain // ignore: cast_nullable_to_non_nullable
as double,elevationLoss: null == elevationLoss ? _self.elevationLoss : elevationLoss // ignore: cast_nullable_to_non_nullable
as double,duration: null == duration ? _self.duration : duration // ignore: cast_nullable_to_non_nullable
as double,movingDuration: freezed == movingDuration ? _self.movingDuration : movingDuration // ignore: cast_nullable_to_non_nullable
as double?,elevationDem: null == elevationDem ? _self.elevationDem : elevationDem // ignore: cast_nullable_to_non_nullable
as bool,fileHasElevation: null == fileHasElevation ? _self.fileHasElevation : fileHasElevation // ignore: cast_nullable_to_non_nullable
as bool,difficulty: freezed == difficulty ? _self.difficulty : difficulty // ignore: cast_nullable_to_non_nullable
as TrailDifficulty?,lat: freezed == lat ? _self.lat : lat // ignore: cast_nullable_to_non_nullable
as double?,lon: freezed == lon ? _self.lon : lon // ignore: cast_nullable_to_non_nullable
as double?,maxLat: null == maxLat ? _self.maxLat : maxLat // ignore: cast_nullable_to_non_nullable
as double,maxLon: null == maxLon ? _self.maxLon : maxLon // ignore: cast_nullable_to_non_nullable
as double,minLat: null == minLat ? _self.minLat : minLat // ignore: cast_nullable_to_non_nullable
as double,minLon: null == minLon ? _self.minLon : minLon // ignore: cast_nullable_to_non_nullable
as double,thumbnail: null == thumbnail ? _self.thumbnail : thumbnail // ignore: cast_nullable_to_non_nullable
as int,photos: null == photos ? _self._photos : photos // ignore: cast_nullable_to_non_nullable
as List<String>,gpx: freezed == gpx ? _self.gpx : gpx // ignore: cast_nullable_to_non_nullable
as String?,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,updated: null == updated ? _self.updated : updated // ignore: cast_nullable_to_non_nullable
as DateTime,category: freezed == category ? _self.category : category // ignore: cast_nullable_to_non_nullable
as String?,subcategory: freezed == subcategory ? _self.subcategory : subcategory // ignore: cast_nullable_to_non_nullable
as String?,tags: null == tags ? _self._tags : tags // ignore: cast_nullable_to_non_nullable
as List<String>,polyline: freezed == polyline ? _self.polyline : polyline // ignore: cast_nullable_to_non_nullable
as String?,domain: freezed == domain ? _self.domain : domain // ignore: cast_nullable_to_non_nullable
as String?,iri: freezed == iri ? _self.iri : iri // ignore: cast_nullable_to_non_nullable
as String?,likeCount: null == likeCount ? _self.likeCount : likeCount // ignore: cast_nullable_to_non_nullable
as int,expand: freezed == expand ? _self.expand : expand // ignore: cast_nullable_to_non_nullable
as TrailExpand?,description: null == description ? _self.description : description // ignore: cast_nullable_to_non_nullable
as String,author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as String,viewerBlock: freezed == viewerBlock ? _self.viewerBlock : viewerBlock // ignore: cast_nullable_to_non_nullable
as ViewerBlock?,isLocal: null == isLocal ? _self.isLocal : isLocal // ignore: cast_nullable_to_non_nullable
as bool,localPhotos: null == localPhotos ? _self._localPhotos : localPhotos // ignore: cast_nullable_to_non_nullable
as List<String>,localId: freezed == localId ? _self.localId : localId // ignore: cast_nullable_to_non_nullable
as String?,syncState: null == syncState ? _self.syncState : syncState // ignore: cast_nullable_to_non_nullable
as TrailSyncState,syncErrorCode: freezed == syncErrorCode ? _self.syncErrorCode : syncErrorCode // ignore: cast_nullable_to_non_nullable
as String?,originalGpxData: freezed == originalGpxData ? _self.originalGpxData : originalGpxData // ignore: cast_nullable_to_non_nullable
as String?,trackFollowsRoads: null == trackFollowsRoads ? _self.trackFollowsRoads : trackFollowsRoads // ignore: cast_nullable_to_non_nullable
as bool,trackHeightsRecalculated: null == trackHeightsRecalculated ? _self.trackHeightsRecalculated : trackHeightsRecalculated // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

/// Create a copy of Trail
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TrailExpandCopyWith<$Res>? get expand {
    if (_self.expand == null) {
    return null;
  }

  return $TrailExpandCopyWith<$Res>(_self.expand!, (value) {
    return _then(_self.copyWith(expand: value));
  });
}/// Create a copy of Trail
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

/// @nodoc
mixin _$TrailNear {

 double? get lat; double? get lon; double get radius;
/// Create a copy of TrailNear
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TrailNearCopyWith<TrailNear> get copyWith => _$TrailNearCopyWithImpl<TrailNear>(this as TrailNear, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as TrailNear;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TrailNear&&(identical(other.lat, _this.lat) || other.lat == _this.lat)&&(identical(other.lon, _this.lon) || other.lon == _this.lon)&&(identical(other.radius, _this.radius) || other.radius == _this.radius));
}


@override
int get hashCode {
  final _this = this as TrailNear;
  return Object.hash(runtimeType,_this.lat,_this.lon,_this.radius);
}

@override
String toString() {
  final _this = this as TrailNear;
  return 'TrailNear(lat: ${_this.lat}, lon: ${_this.lon}, radius: ${_this.radius})';
}


}

/// @nodoc
abstract mixin class $TrailNearCopyWith<$Res>  {
  factory $TrailNearCopyWith(TrailNear value, $Res Function(TrailNear) _then) = _$TrailNearCopyWithImpl;
@useResult
$Res call({
 double? lat, double? lon, double radius
});




}
/// @nodoc
class _$TrailNearCopyWithImpl<$Res>
    implements $TrailNearCopyWith<$Res> {
  _$TrailNearCopyWithImpl(this._self, this._then);

  final TrailNear _self;
  final $Res Function(TrailNear) _then;

/// Create a copy of TrailNear
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? lat = freezed,Object? lon = freezed,Object? radius = null,}) {
  return _then(TrailNear(
lat: freezed == lat ? _self.lat : lat // ignore: cast_nullable_to_non_nullable
as double?,lon: freezed == lon ? _self.lon : lon // ignore: cast_nullable_to_non_nullable
as double?,radius: null == radius ? _self.radius : radius // ignore: cast_nullable_to_non_nullable
as double,
  ));
}

}


/// Adds pattern-matching-related methods to [TrailNear].
extension TrailNearPatterns on TrailNear {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _TrailNear value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _TrailNear() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _TrailNear value)  $default,){
final _that = this;
switch (_that) {
case _TrailNear():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _TrailNear value)?  $default,){
final _that = this;
switch (_that) {
case _TrailNear() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( double? lat,  double? lon,  double radius)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _TrailNear() when $default != null:
return $default(_that.lat,_that.lon,_that.radius);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( double? lat,  double? lon,  double radius)  $default,) {final _that = this;
switch (_that) {
case _TrailNear():
return $default(_that.lat,_that.lon,_that.radius);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( double? lat,  double? lon,  double radius)?  $default,) {final _that = this;
switch (_that) {
case _TrailNear() when $default != null:
return $default(_that.lat,_that.lon,_that.radius);case _:
  return null;

}
}

}

/// @nodoc


class _TrailNear implements TrailNear {
  const _TrailNear({this.lat, this.lon, required this.radius});
  

@override final  double? lat;
@override final  double? lon;
@override final  double radius;

/// Create a copy of TrailNear
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$TrailNearCopyWith<_TrailNear> get copyWith => __$TrailNearCopyWithImpl<_TrailNear>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _TrailNear&&(identical(other.lat, lat) || other.lat == lat)&&(identical(other.lon, lon) || other.lon == lon)&&(identical(other.radius, radius) || other.radius == radius));
}


@override
int get hashCode {
    return Object.hash(runtimeType,lat,lon,radius);
}

@override
String toString() {
    return 'TrailNear(lat: $lat, lon: $lon, radius: $radius)';
}


}

/// @nodoc
abstract mixin class _$TrailNearCopyWith<$Res> implements $TrailNearCopyWith<$Res> {
  factory _$TrailNearCopyWith(_TrailNear value, $Res Function(_TrailNear) _then) = __$TrailNearCopyWithImpl;
@override @useResult
$Res call({
 double? lat, double? lon, double radius
});




}
/// @nodoc
class __$TrailNearCopyWithImpl<$Res>
    implements _$TrailNearCopyWith<$Res> {
  __$TrailNearCopyWithImpl(this._self, this._then);

  final _TrailNear _self;
  final $Res Function(_TrailNear) _then;

/// Create a copy of TrailNear
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? lat = freezed,Object? lon = freezed,Object? radius = null,}) {
  return _then(_TrailNear(
lat: freezed == lat ? _self.lat : lat // ignore: cast_nullable_to_non_nullable
as double?,lon: freezed == lon ? _self.lon : lon // ignore: cast_nullable_to_non_nullable
as double?,radius: null == radius ? _self.radius : radius // ignore: cast_nullable_to_non_nullable
as double,
  ));
}


}

/// @nodoc
mixin _$TrailFilter {

 String get q; List<Category> get category; List<Subcategory> get subcategory; List<Tag> get tags; List<TrailDifficulty?> get difficulty; ActorSearchResult? get author; bool? get public; bool? get shared; bool? get private; TrailNear get near; double get distanceMin; double get distanceMax; double get distanceLimit; double get elevationGainMin; double get elevationGainMax; double get elevationGainLimit; double get elevationLossMin; double get elevationLossMax; double get elevationLossLimit; DateTime? get startDate; DateTime? get endDate; bool? get completed; bool? get liked; bool get offlineOnly; TrailFilterSort get sort; SortOrder get sortOrder;
/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TrailFilterCopyWith<TrailFilter> get copyWith => _$TrailFilterCopyWithImpl<TrailFilter>(this as TrailFilter, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as TrailFilter;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TrailFilter&&(identical(other.q, _this.q) || other.q == _this.q)&&const DeepCollectionEquality().equals(other.category, _this.category)&&const DeepCollectionEquality().equals(other.subcategory, _this.subcategory)&&const DeepCollectionEquality().equals(other.tags, _this.tags)&&const DeepCollectionEquality().equals(other.difficulty, _this.difficulty)&&(identical(other.author, _this.author) || other.author == _this.author)&&(identical(other.public, _this.public) || other.public == _this.public)&&(identical(other.shared, _this.shared) || other.shared == _this.shared)&&(identical(other.private, _this.private) || other.private == _this.private)&&(identical(other.near, _this.near) || other.near == _this.near)&&(identical(other.distanceMin, _this.distanceMin) || other.distanceMin == _this.distanceMin)&&(identical(other.distanceMax, _this.distanceMax) || other.distanceMax == _this.distanceMax)&&(identical(other.distanceLimit, _this.distanceLimit) || other.distanceLimit == _this.distanceLimit)&&(identical(other.elevationGainMin, _this.elevationGainMin) || other.elevationGainMin == _this.elevationGainMin)&&(identical(other.elevationGainMax, _this.elevationGainMax) || other.elevationGainMax == _this.elevationGainMax)&&(identical(other.elevationGainLimit, _this.elevationGainLimit) || other.elevationGainLimit == _this.elevationGainLimit)&&(identical(other.elevationLossMin, _this.elevationLossMin) || other.elevationLossMin == _this.elevationLossMin)&&(identical(other.elevationLossMax, _this.elevationLossMax) || other.elevationLossMax == _this.elevationLossMax)&&(identical(other.elevationLossLimit, _this.elevationLossLimit) || other.elevationLossLimit == _this.elevationLossLimit)&&(identical(other.startDate, _this.startDate) || other.startDate == _this.startDate)&&(identical(other.endDate, _this.endDate) || other.endDate == _this.endDate)&&(identical(other.completed, _this.completed) || other.completed == _this.completed)&&(identical(other.liked, _this.liked) || other.liked == _this.liked)&&(identical(other.offlineOnly, _this.offlineOnly) || other.offlineOnly == _this.offlineOnly)&&(identical(other.sort, _this.sort) || other.sort == _this.sort)&&(identical(other.sortOrder, _this.sortOrder) || other.sortOrder == _this.sortOrder));
}


@override
int get hashCode {
  final _this = this as TrailFilter;
  return Object.hashAll([runtimeType,_this.q,const DeepCollectionEquality().hash(_this.category),const DeepCollectionEquality().hash(_this.subcategory),const DeepCollectionEquality().hash(_this.tags),const DeepCollectionEquality().hash(_this.difficulty),_this.author,_this.public,_this.shared,_this.private,_this.near,_this.distanceMin,_this.distanceMax,_this.distanceLimit,_this.elevationGainMin,_this.elevationGainMax,_this.elevationGainLimit,_this.elevationLossMin,_this.elevationLossMax,_this.elevationLossLimit,_this.startDate,_this.endDate,_this.completed,_this.liked,_this.offlineOnly,_this.sort,_this.sortOrder]);
}

@override
String toString() {
  final _this = this as TrailFilter;
  return 'TrailFilter(q: ${_this.q}, category: ${_this.category}, subcategory: ${_this.subcategory}, tags: ${_this.tags}, difficulty: ${_this.difficulty}, author: ${_this.author}, public: ${_this.public}, shared: ${_this.shared}, private: ${_this.private}, near: ${_this.near}, distanceMin: ${_this.distanceMin}, distanceMax: ${_this.distanceMax}, distanceLimit: ${_this.distanceLimit}, elevationGainMin: ${_this.elevationGainMin}, elevationGainMax: ${_this.elevationGainMax}, elevationGainLimit: ${_this.elevationGainLimit}, elevationLossMin: ${_this.elevationLossMin}, elevationLossMax: ${_this.elevationLossMax}, elevationLossLimit: ${_this.elevationLossLimit}, startDate: ${_this.startDate}, endDate: ${_this.endDate}, completed: ${_this.completed}, liked: ${_this.liked}, offlineOnly: ${_this.offlineOnly}, sort: ${_this.sort}, sortOrder: ${_this.sortOrder})';
}


}

/// @nodoc
abstract mixin class $TrailFilterCopyWith<$Res>  {
  factory $TrailFilterCopyWith(TrailFilter value, $Res Function(TrailFilter) _then) = _$TrailFilterCopyWithImpl;
@useResult
$Res call({
 String q, List<Category> category, List<Subcategory> subcategory, List<Tag> tags, List<TrailDifficulty?> difficulty, ActorSearchResult? author, bool? public, bool? shared, bool? private, TrailNear near, double distanceMin, double distanceMax, double distanceLimit, double elevationGainMin, double elevationGainMax, double elevationGainLimit, double elevationLossMin, double elevationLossMax, double elevationLossLimit, DateTime? startDate, DateTime? endDate, bool? completed, bool? liked, bool offlineOnly, TrailFilterSort sort, SortOrder sortOrder
});


$ActorSearchResultCopyWith<$Res>? get author;$TrailNearCopyWith<$Res> get near;

}
/// @nodoc
class _$TrailFilterCopyWithImpl<$Res>
    implements $TrailFilterCopyWith<$Res> {
  _$TrailFilterCopyWithImpl(this._self, this._then);

  final TrailFilter _self;
  final $Res Function(TrailFilter) _then;

/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? q = null,Object? category = null,Object? subcategory = null,Object? tags = null,Object? difficulty = null,Object? author = freezed,Object? public = freezed,Object? shared = freezed,Object? private = freezed,Object? near = null,Object? distanceMin = null,Object? distanceMax = null,Object? distanceLimit = null,Object? elevationGainMin = null,Object? elevationGainMax = null,Object? elevationGainLimit = null,Object? elevationLossMin = null,Object? elevationLossMax = null,Object? elevationLossLimit = null,Object? startDate = freezed,Object? endDate = freezed,Object? completed = freezed,Object? liked = freezed,Object? offlineOnly = null,Object? sort = null,Object? sortOrder = null,}) {
  return _then(TrailFilter(
q: null == q ? _self.q : q // ignore: cast_nullable_to_non_nullable
as String,category: null == category ? _self.category : category // ignore: cast_nullable_to_non_nullable
as List<Category>,subcategory: null == subcategory ? _self.subcategory : subcategory // ignore: cast_nullable_to_non_nullable
as List<Subcategory>,tags: null == tags ? _self.tags : tags // ignore: cast_nullable_to_non_nullable
as List<Tag>,difficulty: null == difficulty ? _self.difficulty : difficulty // ignore: cast_nullable_to_non_nullable
as List<TrailDifficulty?>,author: freezed == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as ActorSearchResult?,public: freezed == public ? _self.public : public // ignore: cast_nullable_to_non_nullable
as bool?,shared: freezed == shared ? _self.shared : shared // ignore: cast_nullable_to_non_nullable
as bool?,private: freezed == private ? _self.private : private // ignore: cast_nullable_to_non_nullable
as bool?,near: null == near ? _self.near : near // ignore: cast_nullable_to_non_nullable
as TrailNear,distanceMin: null == distanceMin ? _self.distanceMin : distanceMin // ignore: cast_nullable_to_non_nullable
as double,distanceMax: null == distanceMax ? _self.distanceMax : distanceMax // ignore: cast_nullable_to_non_nullable
as double,distanceLimit: null == distanceLimit ? _self.distanceLimit : distanceLimit // ignore: cast_nullable_to_non_nullable
as double,elevationGainMin: null == elevationGainMin ? _self.elevationGainMin : elevationGainMin // ignore: cast_nullable_to_non_nullable
as double,elevationGainMax: null == elevationGainMax ? _self.elevationGainMax : elevationGainMax // ignore: cast_nullable_to_non_nullable
as double,elevationGainLimit: null == elevationGainLimit ? _self.elevationGainLimit : elevationGainLimit // ignore: cast_nullable_to_non_nullable
as double,elevationLossMin: null == elevationLossMin ? _self.elevationLossMin : elevationLossMin // ignore: cast_nullable_to_non_nullable
as double,elevationLossMax: null == elevationLossMax ? _self.elevationLossMax : elevationLossMax // ignore: cast_nullable_to_non_nullable
as double,elevationLossLimit: null == elevationLossLimit ? _self.elevationLossLimit : elevationLossLimit // ignore: cast_nullable_to_non_nullable
as double,startDate: freezed == startDate ? _self.startDate : startDate // ignore: cast_nullable_to_non_nullable
as DateTime?,endDate: freezed == endDate ? _self.endDate : endDate // ignore: cast_nullable_to_non_nullable
as DateTime?,completed: freezed == completed ? _self.completed : completed // ignore: cast_nullable_to_non_nullable
as bool?,liked: freezed == liked ? _self.liked : liked // ignore: cast_nullable_to_non_nullable
as bool?,offlineOnly: null == offlineOnly ? _self.offlineOnly : offlineOnly // ignore: cast_nullable_to_non_nullable
as bool,sort: null == sort ? _self.sort : sort // ignore: cast_nullable_to_non_nullable
as TrailFilterSort,sortOrder: null == sortOrder ? _self.sortOrder : sortOrder // ignore: cast_nullable_to_non_nullable
as SortOrder,
  ));
}
/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorSearchResultCopyWith<$Res>? get author {
    if (_self.author == null) {
    return null;
  }

  return $ActorSearchResultCopyWith<$Res>(_self.author!, (value) {
    return _then(_self.copyWith(author: value));
  });
}/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TrailNearCopyWith<$Res> get near {
  
  return $TrailNearCopyWith<$Res>(_self.near, (value) {
    return _then(_self.copyWith(near: value));
  });
}
}


/// Adds pattern-matching-related methods to [TrailFilter].
extension TrailFilterPatterns on TrailFilter {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _TrailFilter value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _TrailFilter() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _TrailFilter value)  $default,){
final _that = this;
switch (_that) {
case _TrailFilter():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _TrailFilter value)?  $default,){
final _that = this;
switch (_that) {
case _TrailFilter() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String q,  List<Category> category,  List<Subcategory> subcategory,  List<Tag> tags,  List<TrailDifficulty?> difficulty,  ActorSearchResult? author,  bool? public,  bool? shared,  bool? private,  TrailNear near,  double distanceMin,  double distanceMax,  double distanceLimit,  double elevationGainMin,  double elevationGainMax,  double elevationGainLimit,  double elevationLossMin,  double elevationLossMax,  double elevationLossLimit,  DateTime? startDate,  DateTime? endDate,  bool? completed,  bool? liked,  bool offlineOnly,  TrailFilterSort sort,  SortOrder sortOrder)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _TrailFilter() when $default != null:
return $default(_that.q,_that.category,_that.subcategory,_that.tags,_that.difficulty,_that.author,_that.public,_that.shared,_that.private,_that.near,_that.distanceMin,_that.distanceMax,_that.distanceLimit,_that.elevationGainMin,_that.elevationGainMax,_that.elevationGainLimit,_that.elevationLossMin,_that.elevationLossMax,_that.elevationLossLimit,_that.startDate,_that.endDate,_that.completed,_that.liked,_that.offlineOnly,_that.sort,_that.sortOrder);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String q,  List<Category> category,  List<Subcategory> subcategory,  List<Tag> tags,  List<TrailDifficulty?> difficulty,  ActorSearchResult? author,  bool? public,  bool? shared,  bool? private,  TrailNear near,  double distanceMin,  double distanceMax,  double distanceLimit,  double elevationGainMin,  double elevationGainMax,  double elevationGainLimit,  double elevationLossMin,  double elevationLossMax,  double elevationLossLimit,  DateTime? startDate,  DateTime? endDate,  bool? completed,  bool? liked,  bool offlineOnly,  TrailFilterSort sort,  SortOrder sortOrder)  $default,) {final _that = this;
switch (_that) {
case _TrailFilter():
return $default(_that.q,_that.category,_that.subcategory,_that.tags,_that.difficulty,_that.author,_that.public,_that.shared,_that.private,_that.near,_that.distanceMin,_that.distanceMax,_that.distanceLimit,_that.elevationGainMin,_that.elevationGainMax,_that.elevationGainLimit,_that.elevationLossMin,_that.elevationLossMax,_that.elevationLossLimit,_that.startDate,_that.endDate,_that.completed,_that.liked,_that.offlineOnly,_that.sort,_that.sortOrder);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String q,  List<Category> category,  List<Subcategory> subcategory,  List<Tag> tags,  List<TrailDifficulty?> difficulty,  ActorSearchResult? author,  bool? public,  bool? shared,  bool? private,  TrailNear near,  double distanceMin,  double distanceMax,  double distanceLimit,  double elevationGainMin,  double elevationGainMax,  double elevationGainLimit,  double elevationLossMin,  double elevationLossMax,  double elevationLossLimit,  DateTime? startDate,  DateTime? endDate,  bool? completed,  bool? liked,  bool offlineOnly,  TrailFilterSort sort,  SortOrder sortOrder)?  $default,) {final _that = this;
switch (_that) {
case _TrailFilter() when $default != null:
return $default(_that.q,_that.category,_that.subcategory,_that.tags,_that.difficulty,_that.author,_that.public,_that.shared,_that.private,_that.near,_that.distanceMin,_that.distanceMax,_that.distanceLimit,_that.elevationGainMin,_that.elevationGainMax,_that.elevationGainLimit,_that.elevationLossMin,_that.elevationLossMax,_that.elevationLossLimit,_that.startDate,_that.endDate,_that.completed,_that.liked,_that.offlineOnly,_that.sort,_that.sortOrder);case _:
  return null;

}
}

}

/// @nodoc


class _TrailFilter extends TrailFilter {
  const _TrailFilter({required this.q, required  List<Category> category,  List<Subcategory> subcategory = const <Subcategory>[], required  List<Tag> tags, required  List<TrailDifficulty?> difficulty, this.author, this.public, this.shared, this.private, required this.near, required this.distanceMin, required this.distanceMax, required this.distanceLimit, required this.elevationGainMin, required this.elevationGainMax, required this.elevationGainLimit, required this.elevationLossMin, required this.elevationLossMax, required this.elevationLossLimit, this.startDate, this.endDate, this.completed, this.liked, this.offlineOnly = false, required this.sort, required this.sortOrder}): _category = category,_subcategory = subcategory,_tags = tags,_difficulty = difficulty,super._();
  

@override final  String q;
 final  List<Category> _category;
@override List<Category> get category {
  if (_category is EqualUnmodifiableListView) return _category;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_category);
}

 final  List<Subcategory> _subcategory;
@override@JsonKey() List<Subcategory> get subcategory {
  if (_subcategory is EqualUnmodifiableListView) return _subcategory;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_subcategory);
}

 final  List<Tag> _tags;
@override List<Tag> get tags {
  if (_tags is EqualUnmodifiableListView) return _tags;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_tags);
}

 final  List<TrailDifficulty?> _difficulty;
@override List<TrailDifficulty?> get difficulty {
  if (_difficulty is EqualUnmodifiableListView) return _difficulty;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_difficulty);
}

@override final  ActorSearchResult? author;
@override final  bool? public;
@override final  bool? shared;
@override final  bool? private;
@override final  TrailNear near;
@override final  double distanceMin;
@override final  double distanceMax;
@override final  double distanceLimit;
@override final  double elevationGainMin;
@override final  double elevationGainMax;
@override final  double elevationGainLimit;
@override final  double elevationLossMin;
@override final  double elevationLossMax;
@override final  double elevationLossLimit;
@override final  DateTime? startDate;
@override final  DateTime? endDate;
@override final  bool? completed;
@override final  bool? liked;
@override@JsonKey() final  bool offlineOnly;
@override final  TrailFilterSort sort;
@override final  SortOrder sortOrder;

/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$TrailFilterCopyWith<_TrailFilter> get copyWith => __$TrailFilterCopyWithImpl<_TrailFilter>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _TrailFilter&&(identical(other.q, q) || other.q == q)&&const DeepCollectionEquality().equals(other.category, _category)&&const DeepCollectionEquality().equals(other.subcategory, _subcategory)&&const DeepCollectionEquality().equals(other.tags, _tags)&&const DeepCollectionEquality().equals(other.difficulty, _difficulty)&&(identical(other.author, author) || other.author == author)&&(identical(other.public, public) || other.public == public)&&(identical(other.shared, shared) || other.shared == shared)&&(identical(other.private, private) || other.private == private)&&(identical(other.near, near) || other.near == near)&&(identical(other.distanceMin, distanceMin) || other.distanceMin == distanceMin)&&(identical(other.distanceMax, distanceMax) || other.distanceMax == distanceMax)&&(identical(other.distanceLimit, distanceLimit) || other.distanceLimit == distanceLimit)&&(identical(other.elevationGainMin, elevationGainMin) || other.elevationGainMin == elevationGainMin)&&(identical(other.elevationGainMax, elevationGainMax) || other.elevationGainMax == elevationGainMax)&&(identical(other.elevationGainLimit, elevationGainLimit) || other.elevationGainLimit == elevationGainLimit)&&(identical(other.elevationLossMin, elevationLossMin) || other.elevationLossMin == elevationLossMin)&&(identical(other.elevationLossMax, elevationLossMax) || other.elevationLossMax == elevationLossMax)&&(identical(other.elevationLossLimit, elevationLossLimit) || other.elevationLossLimit == elevationLossLimit)&&(identical(other.startDate, startDate) || other.startDate == startDate)&&(identical(other.endDate, endDate) || other.endDate == endDate)&&(identical(other.completed, completed) || other.completed == completed)&&(identical(other.liked, liked) || other.liked == liked)&&(identical(other.offlineOnly, offlineOnly) || other.offlineOnly == offlineOnly)&&(identical(other.sort, sort) || other.sort == sort)&&(identical(other.sortOrder, sortOrder) || other.sortOrder == sortOrder));
}


@override
int get hashCode {
    return Object.hashAll([runtimeType,q,const DeepCollectionEquality().hash(_category),const DeepCollectionEquality().hash(_subcategory),const DeepCollectionEquality().hash(_tags),const DeepCollectionEquality().hash(_difficulty),author,public,shared,private,near,distanceMin,distanceMax,distanceLimit,elevationGainMin,elevationGainMax,elevationGainLimit,elevationLossMin,elevationLossMax,elevationLossLimit,startDate,endDate,completed,liked,offlineOnly,sort,sortOrder]);
}

@override
String toString() {
    return 'TrailFilter(q: $q, category: $category, subcategory: $subcategory, tags: $tags, difficulty: $difficulty, author: $author, public: $public, shared: $shared, private: $private, near: $near, distanceMin: $distanceMin, distanceMax: $distanceMax, distanceLimit: $distanceLimit, elevationGainMin: $elevationGainMin, elevationGainMax: $elevationGainMax, elevationGainLimit: $elevationGainLimit, elevationLossMin: $elevationLossMin, elevationLossMax: $elevationLossMax, elevationLossLimit: $elevationLossLimit, startDate: $startDate, endDate: $endDate, completed: $completed, liked: $liked, offlineOnly: $offlineOnly, sort: $sort, sortOrder: $sortOrder)';
}


}

/// @nodoc
abstract mixin class _$TrailFilterCopyWith<$Res> implements $TrailFilterCopyWith<$Res> {
  factory _$TrailFilterCopyWith(_TrailFilter value, $Res Function(_TrailFilter) _then) = __$TrailFilterCopyWithImpl;
@override @useResult
$Res call({
 String q, List<Category> category, List<Subcategory> subcategory, List<Tag> tags, List<TrailDifficulty?> difficulty, ActorSearchResult? author, bool? public, bool? shared, bool? private, TrailNear near, double distanceMin, double distanceMax, double distanceLimit, double elevationGainMin, double elevationGainMax, double elevationGainLimit, double elevationLossMin, double elevationLossMax, double elevationLossLimit, DateTime? startDate, DateTime? endDate, bool? completed, bool? liked, bool offlineOnly, TrailFilterSort sort, SortOrder sortOrder
});


@override $ActorSearchResultCopyWith<$Res>? get author;@override $TrailNearCopyWith<$Res> get near;

}
/// @nodoc
class __$TrailFilterCopyWithImpl<$Res>
    implements _$TrailFilterCopyWith<$Res> {
  __$TrailFilterCopyWithImpl(this._self, this._then);

  final _TrailFilter _self;
  final $Res Function(_TrailFilter) _then;

/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? q = null,Object? category = null,Object? subcategory = null,Object? tags = null,Object? difficulty = null,Object? author = freezed,Object? public = freezed,Object? shared = freezed,Object? private = freezed,Object? near = null,Object? distanceMin = null,Object? distanceMax = null,Object? distanceLimit = null,Object? elevationGainMin = null,Object? elevationGainMax = null,Object? elevationGainLimit = null,Object? elevationLossMin = null,Object? elevationLossMax = null,Object? elevationLossLimit = null,Object? startDate = freezed,Object? endDate = freezed,Object? completed = freezed,Object? liked = freezed,Object? offlineOnly = null,Object? sort = null,Object? sortOrder = null,}) {
  return _then(_TrailFilter(
q: null == q ? _self.q : q // ignore: cast_nullable_to_non_nullable
as String,category: null == category ? _self._category : category // ignore: cast_nullable_to_non_nullable
as List<Category>,subcategory: null == subcategory ? _self._subcategory : subcategory // ignore: cast_nullable_to_non_nullable
as List<Subcategory>,tags: null == tags ? _self._tags : tags // ignore: cast_nullable_to_non_nullable
as List<Tag>,difficulty: null == difficulty ? _self._difficulty : difficulty // ignore: cast_nullable_to_non_nullable
as List<TrailDifficulty?>,author: freezed == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as ActorSearchResult?,public: freezed == public ? _self.public : public // ignore: cast_nullable_to_non_nullable
as bool?,shared: freezed == shared ? _self.shared : shared // ignore: cast_nullable_to_non_nullable
as bool?,private: freezed == private ? _self.private : private // ignore: cast_nullable_to_non_nullable
as bool?,near: null == near ? _self.near : near // ignore: cast_nullable_to_non_nullable
as TrailNear,distanceMin: null == distanceMin ? _self.distanceMin : distanceMin // ignore: cast_nullable_to_non_nullable
as double,distanceMax: null == distanceMax ? _self.distanceMax : distanceMax // ignore: cast_nullable_to_non_nullable
as double,distanceLimit: null == distanceLimit ? _self.distanceLimit : distanceLimit // ignore: cast_nullable_to_non_nullable
as double,elevationGainMin: null == elevationGainMin ? _self.elevationGainMin : elevationGainMin // ignore: cast_nullable_to_non_nullable
as double,elevationGainMax: null == elevationGainMax ? _self.elevationGainMax : elevationGainMax // ignore: cast_nullable_to_non_nullable
as double,elevationGainLimit: null == elevationGainLimit ? _self.elevationGainLimit : elevationGainLimit // ignore: cast_nullable_to_non_nullable
as double,elevationLossMin: null == elevationLossMin ? _self.elevationLossMin : elevationLossMin // ignore: cast_nullable_to_non_nullable
as double,elevationLossMax: null == elevationLossMax ? _self.elevationLossMax : elevationLossMax // ignore: cast_nullable_to_non_nullable
as double,elevationLossLimit: null == elevationLossLimit ? _self.elevationLossLimit : elevationLossLimit // ignore: cast_nullable_to_non_nullable
as double,startDate: freezed == startDate ? _self.startDate : startDate // ignore: cast_nullable_to_non_nullable
as DateTime?,endDate: freezed == endDate ? _self.endDate : endDate // ignore: cast_nullable_to_non_nullable
as DateTime?,completed: freezed == completed ? _self.completed : completed // ignore: cast_nullable_to_non_nullable
as bool?,liked: freezed == liked ? _self.liked : liked // ignore: cast_nullable_to_non_nullable
as bool?,offlineOnly: null == offlineOnly ? _self.offlineOnly : offlineOnly // ignore: cast_nullable_to_non_nullable
as bool,sort: null == sort ? _self.sort : sort // ignore: cast_nullable_to_non_nullable
as TrailFilterSort,sortOrder: null == sortOrder ? _self.sortOrder : sortOrder // ignore: cast_nullable_to_non_nullable
as SortOrder,
  ));
}

/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ActorSearchResultCopyWith<$Res>? get author {
    if (_self.author == null) {
    return null;
  }

  return $ActorSearchResultCopyWith<$Res>(_self.author!, (value) {
    return _then(_self.copyWith(author: value));
  });
}/// Create a copy of TrailFilter
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TrailNearCopyWith<$Res> get near {
  
  return $TrailNearCopyWith<$Res>(_self.near, (value) {
    return _then(_self.copyWith(near: value));
  });
}
}


/// @nodoc
mixin _$TrailFilterValues {

@JsonKey(name: 'min_distance') double get minDistance;@JsonKey(name: 'max_distance') double get maxDistance;@JsonKey(name: 'min_elevation_gain') double get minElevationGain;@JsonKey(name: 'max_elevation_gain') double get maxElevationGain;@JsonKey(name: 'min_elevation_loss') double get minElevationLoss;@JsonKey(name: 'max_elevation_loss') double get maxElevationLoss;@JsonKey(name: 'min_duration') double get minDuration;@JsonKey(name: 'max_duration') double get maxDuration;
/// Create a copy of TrailFilterValues
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TrailFilterValuesCopyWith<TrailFilterValues> get copyWith => _$TrailFilterValuesCopyWithImpl<TrailFilterValues>(this as TrailFilterValues, _$identity);

  /// Serializes this TrailFilterValues to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as TrailFilterValues;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TrailFilterValues&&(identical(other.minDistance, _this.minDistance) || other.minDistance == _this.minDistance)&&(identical(other.maxDistance, _this.maxDistance) || other.maxDistance == _this.maxDistance)&&(identical(other.minElevationGain, _this.minElevationGain) || other.minElevationGain == _this.minElevationGain)&&(identical(other.maxElevationGain, _this.maxElevationGain) || other.maxElevationGain == _this.maxElevationGain)&&(identical(other.minElevationLoss, _this.minElevationLoss) || other.minElevationLoss == _this.minElevationLoss)&&(identical(other.maxElevationLoss, _this.maxElevationLoss) || other.maxElevationLoss == _this.maxElevationLoss)&&(identical(other.minDuration, _this.minDuration) || other.minDuration == _this.minDuration)&&(identical(other.maxDuration, _this.maxDuration) || other.maxDuration == _this.maxDuration));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as TrailFilterValues;
  return Object.hash(runtimeType,_this.minDistance,_this.maxDistance,_this.minElevationGain,_this.maxElevationGain,_this.minElevationLoss,_this.maxElevationLoss,_this.minDuration,_this.maxDuration);
}

@override
String toString() {
  final _this = this as TrailFilterValues;
  return 'TrailFilterValues(minDistance: ${_this.minDistance}, maxDistance: ${_this.maxDistance}, minElevationGain: ${_this.minElevationGain}, maxElevationGain: ${_this.maxElevationGain}, minElevationLoss: ${_this.minElevationLoss}, maxElevationLoss: ${_this.maxElevationLoss}, minDuration: ${_this.minDuration}, maxDuration: ${_this.maxDuration})';
}


}

/// @nodoc
abstract mixin class $TrailFilterValuesCopyWith<$Res>  {
  factory $TrailFilterValuesCopyWith(TrailFilterValues value, $Res Function(TrailFilterValues) _then) = _$TrailFilterValuesCopyWithImpl;
@useResult
$Res call({
@JsonKey(name: 'min_distance') double minDistance,@JsonKey(name: 'max_distance') double maxDistance,@JsonKey(name: 'min_elevation_gain') double minElevationGain,@JsonKey(name: 'max_elevation_gain') double maxElevationGain,@JsonKey(name: 'min_elevation_loss') double minElevationLoss,@JsonKey(name: 'max_elevation_loss') double maxElevationLoss,@JsonKey(name: 'min_duration') double minDuration,@JsonKey(name: 'max_duration') double maxDuration
});




}
/// @nodoc
class _$TrailFilterValuesCopyWithImpl<$Res>
    implements $TrailFilterValuesCopyWith<$Res> {
  _$TrailFilterValuesCopyWithImpl(this._self, this._then);

  final TrailFilterValues _self;
  final $Res Function(TrailFilterValues) _then;

/// Create a copy of TrailFilterValues
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? minDistance = null,Object? maxDistance = null,Object? minElevationGain = null,Object? maxElevationGain = null,Object? minElevationLoss = null,Object? maxElevationLoss = null,Object? minDuration = null,Object? maxDuration = null,}) {
  return _then(TrailFilterValues(
minDistance: null == minDistance ? _self.minDistance : minDistance // ignore: cast_nullable_to_non_nullable
as double,maxDistance: null == maxDistance ? _self.maxDistance : maxDistance // ignore: cast_nullable_to_non_nullable
as double,minElevationGain: null == minElevationGain ? _self.minElevationGain : minElevationGain // ignore: cast_nullable_to_non_nullable
as double,maxElevationGain: null == maxElevationGain ? _self.maxElevationGain : maxElevationGain // ignore: cast_nullable_to_non_nullable
as double,minElevationLoss: null == minElevationLoss ? _self.minElevationLoss : minElevationLoss // ignore: cast_nullable_to_non_nullable
as double,maxElevationLoss: null == maxElevationLoss ? _self.maxElevationLoss : maxElevationLoss // ignore: cast_nullable_to_non_nullable
as double,minDuration: null == minDuration ? _self.minDuration : minDuration // ignore: cast_nullable_to_non_nullable
as double,maxDuration: null == maxDuration ? _self.maxDuration : maxDuration // ignore: cast_nullable_to_non_nullable
as double,
  ));
}

}


/// Adds pattern-matching-related methods to [TrailFilterValues].
extension TrailFilterValuesPatterns on TrailFilterValues {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _TrailFilterValues value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _TrailFilterValues() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _TrailFilterValues value)  $default,){
final _that = this;
switch (_that) {
case _TrailFilterValues():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _TrailFilterValues value)?  $default,){
final _that = this;
switch (_that) {
case _TrailFilterValues() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function(@JsonKey(name: 'min_distance')  double minDistance, @JsonKey(name: 'max_distance')  double maxDistance, @JsonKey(name: 'min_elevation_gain')  double minElevationGain, @JsonKey(name: 'max_elevation_gain')  double maxElevationGain, @JsonKey(name: 'min_elevation_loss')  double minElevationLoss, @JsonKey(name: 'max_elevation_loss')  double maxElevationLoss, @JsonKey(name: 'min_duration')  double minDuration, @JsonKey(name: 'max_duration')  double maxDuration)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _TrailFilterValues() when $default != null:
return $default(_that.minDistance,_that.maxDistance,_that.minElevationGain,_that.maxElevationGain,_that.minElevationLoss,_that.maxElevationLoss,_that.minDuration,_that.maxDuration);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function(@JsonKey(name: 'min_distance')  double minDistance, @JsonKey(name: 'max_distance')  double maxDistance, @JsonKey(name: 'min_elevation_gain')  double minElevationGain, @JsonKey(name: 'max_elevation_gain')  double maxElevationGain, @JsonKey(name: 'min_elevation_loss')  double minElevationLoss, @JsonKey(name: 'max_elevation_loss')  double maxElevationLoss, @JsonKey(name: 'min_duration')  double minDuration, @JsonKey(name: 'max_duration')  double maxDuration)  $default,) {final _that = this;
switch (_that) {
case _TrailFilterValues():
return $default(_that.minDistance,_that.maxDistance,_that.minElevationGain,_that.maxElevationGain,_that.minElevationLoss,_that.maxElevationLoss,_that.minDuration,_that.maxDuration);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function(@JsonKey(name: 'min_distance')  double minDistance, @JsonKey(name: 'max_distance')  double maxDistance, @JsonKey(name: 'min_elevation_gain')  double minElevationGain, @JsonKey(name: 'max_elevation_gain')  double maxElevationGain, @JsonKey(name: 'min_elevation_loss')  double minElevationLoss, @JsonKey(name: 'max_elevation_loss')  double maxElevationLoss, @JsonKey(name: 'min_duration')  double minDuration, @JsonKey(name: 'max_duration')  double maxDuration)?  $default,) {final _that = this;
switch (_that) {
case _TrailFilterValues() when $default != null:
return $default(_that.minDistance,_that.maxDistance,_that.minElevationGain,_that.maxElevationGain,_that.minElevationLoss,_that.maxElevationLoss,_that.minDuration,_that.maxDuration);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _TrailFilterValues implements TrailFilterValues {
  const _TrailFilterValues({@JsonKey(name: 'min_distance') required this.minDistance, @JsonKey(name: 'max_distance') required this.maxDistance, @JsonKey(name: 'min_elevation_gain') required this.minElevationGain, @JsonKey(name: 'max_elevation_gain') required this.maxElevationGain, @JsonKey(name: 'min_elevation_loss') required this.minElevationLoss, @JsonKey(name: 'max_elevation_loss') required this.maxElevationLoss, @JsonKey(name: 'min_duration') required this.minDuration, @JsonKey(name: 'max_duration') required this.maxDuration});
  factory _TrailFilterValues.fromJson(Map<String, dynamic> json) => _$TrailFilterValuesFromJson(json);

@override@JsonKey(name: 'min_distance') final  double minDistance;
@override@JsonKey(name: 'max_distance') final  double maxDistance;
@override@JsonKey(name: 'min_elevation_gain') final  double minElevationGain;
@override@JsonKey(name: 'max_elevation_gain') final  double maxElevationGain;
@override@JsonKey(name: 'min_elevation_loss') final  double minElevationLoss;
@override@JsonKey(name: 'max_elevation_loss') final  double maxElevationLoss;
@override@JsonKey(name: 'min_duration') final  double minDuration;
@override@JsonKey(name: 'max_duration') final  double maxDuration;

/// Create a copy of TrailFilterValues
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$TrailFilterValuesCopyWith<_TrailFilterValues> get copyWith => __$TrailFilterValuesCopyWithImpl<_TrailFilterValues>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$TrailFilterValuesToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _TrailFilterValues&&(identical(other.minDistance, minDistance) || other.minDistance == minDistance)&&(identical(other.maxDistance, maxDistance) || other.maxDistance == maxDistance)&&(identical(other.minElevationGain, minElevationGain) || other.minElevationGain == minElevationGain)&&(identical(other.maxElevationGain, maxElevationGain) || other.maxElevationGain == maxElevationGain)&&(identical(other.minElevationLoss, minElevationLoss) || other.minElevationLoss == minElevationLoss)&&(identical(other.maxElevationLoss, maxElevationLoss) || other.maxElevationLoss == maxElevationLoss)&&(identical(other.minDuration, minDuration) || other.minDuration == minDuration)&&(identical(other.maxDuration, maxDuration) || other.maxDuration == maxDuration));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,minDistance,maxDistance,minElevationGain,maxElevationGain,minElevationLoss,maxElevationLoss,minDuration,maxDuration);
}

@override
String toString() {
    return 'TrailFilterValues(minDistance: $minDistance, maxDistance: $maxDistance, minElevationGain: $minElevationGain, maxElevationGain: $maxElevationGain, minElevationLoss: $minElevationLoss, maxElevationLoss: $maxElevationLoss, minDuration: $minDuration, maxDuration: $maxDuration)';
}


}

/// @nodoc
abstract mixin class _$TrailFilterValuesCopyWith<$Res> implements $TrailFilterValuesCopyWith<$Res> {
  factory _$TrailFilterValuesCopyWith(_TrailFilterValues value, $Res Function(_TrailFilterValues) _then) = __$TrailFilterValuesCopyWithImpl;
@override @useResult
$Res call({
@JsonKey(name: 'min_distance') double minDistance,@JsonKey(name: 'max_distance') double maxDistance,@JsonKey(name: 'min_elevation_gain') double minElevationGain,@JsonKey(name: 'max_elevation_gain') double maxElevationGain,@JsonKey(name: 'min_elevation_loss') double minElevationLoss,@JsonKey(name: 'max_elevation_loss') double maxElevationLoss,@JsonKey(name: 'min_duration') double minDuration,@JsonKey(name: 'max_duration') double maxDuration
});




}
/// @nodoc
class __$TrailFilterValuesCopyWithImpl<$Res>
    implements _$TrailFilterValuesCopyWith<$Res> {
  __$TrailFilterValuesCopyWithImpl(this._self, this._then);

  final _TrailFilterValues _self;
  final $Res Function(_TrailFilterValues) _then;

/// Create a copy of TrailFilterValues
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? minDistance = null,Object? maxDistance = null,Object? minElevationGain = null,Object? maxElevationGain = null,Object? minElevationLoss = null,Object? maxElevationLoss = null,Object? minDuration = null,Object? maxDuration = null,}) {
  return _then(_TrailFilterValues(
minDistance: null == minDistance ? _self.minDistance : minDistance // ignore: cast_nullable_to_non_nullable
as double,maxDistance: null == maxDistance ? _self.maxDistance : maxDistance // ignore: cast_nullable_to_non_nullable
as double,minElevationGain: null == minElevationGain ? _self.minElevationGain : minElevationGain // ignore: cast_nullable_to_non_nullable
as double,maxElevationGain: null == maxElevationGain ? _self.maxElevationGain : maxElevationGain // ignore: cast_nullable_to_non_nullable
as double,minElevationLoss: null == minElevationLoss ? _self.minElevationLoss : minElevationLoss // ignore: cast_nullable_to_non_nullable
as double,maxElevationLoss: null == maxElevationLoss ? _self.maxElevationLoss : maxElevationLoss // ignore: cast_nullable_to_non_nullable
as double,minDuration: null == minDuration ? _self.minDuration : minDuration // ignore: cast_nullable_to_non_nullable
as double,maxDuration: null == maxDuration ? _self.maxDuration : maxDuration // ignore: cast_nullable_to_non_nullable
as double,
  ));
}


}


/// @nodoc
mixin _$TrailBoundingBox {

@JsonKey(name: 'max_lat') double get maxLat;@JsonKey(name: 'min_lat') double get minLat;@JsonKey(name: 'max_lon') double get maxLon;@JsonKey(name: 'min_lon') double get minLon;@JsonKey(name: 'has_trails') bool get hasTrails;
/// Create a copy of TrailBoundingBox
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TrailBoundingBoxCopyWith<TrailBoundingBox> get copyWith => _$TrailBoundingBoxCopyWithImpl<TrailBoundingBox>(this as TrailBoundingBox, _$identity);

  /// Serializes this TrailBoundingBox to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as TrailBoundingBox;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TrailBoundingBox&&(identical(other.maxLat, _this.maxLat) || other.maxLat == _this.maxLat)&&(identical(other.minLat, _this.minLat) || other.minLat == _this.minLat)&&(identical(other.maxLon, _this.maxLon) || other.maxLon == _this.maxLon)&&(identical(other.minLon, _this.minLon) || other.minLon == _this.minLon)&&(identical(other.hasTrails, _this.hasTrails) || other.hasTrails == _this.hasTrails));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as TrailBoundingBox;
  return Object.hash(runtimeType,_this.maxLat,_this.minLat,_this.maxLon,_this.minLon,_this.hasTrails);
}

@override
String toString() {
  final _this = this as TrailBoundingBox;
  return 'TrailBoundingBox(maxLat: ${_this.maxLat}, minLat: ${_this.minLat}, maxLon: ${_this.maxLon}, minLon: ${_this.minLon}, hasTrails: ${_this.hasTrails})';
}


}

/// @nodoc
abstract mixin class $TrailBoundingBoxCopyWith<$Res>  {
  factory $TrailBoundingBoxCopyWith(TrailBoundingBox value, $Res Function(TrailBoundingBox) _then) = _$TrailBoundingBoxCopyWithImpl;
@useResult
$Res call({
@JsonKey(name: 'max_lat') double maxLat,@JsonKey(name: 'min_lat') double minLat,@JsonKey(name: 'max_lon') double maxLon,@JsonKey(name: 'min_lon') double minLon,@JsonKey(name: 'has_trails') bool hasTrails
});




}
/// @nodoc
class _$TrailBoundingBoxCopyWithImpl<$Res>
    implements $TrailBoundingBoxCopyWith<$Res> {
  _$TrailBoundingBoxCopyWithImpl(this._self, this._then);

  final TrailBoundingBox _self;
  final $Res Function(TrailBoundingBox) _then;

/// Create a copy of TrailBoundingBox
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? maxLat = null,Object? minLat = null,Object? maxLon = null,Object? minLon = null,Object? hasTrails = null,}) {
  return _then(TrailBoundingBox(
maxLat: null == maxLat ? _self.maxLat : maxLat // ignore: cast_nullable_to_non_nullable
as double,minLat: null == minLat ? _self.minLat : minLat // ignore: cast_nullable_to_non_nullable
as double,maxLon: null == maxLon ? _self.maxLon : maxLon // ignore: cast_nullable_to_non_nullable
as double,minLon: null == minLon ? _self.minLon : minLon // ignore: cast_nullable_to_non_nullable
as double,hasTrails: null == hasTrails ? _self.hasTrails : hasTrails // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

}


/// Adds pattern-matching-related methods to [TrailBoundingBox].
extension TrailBoundingBoxPatterns on TrailBoundingBox {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _TrailBoundingBox value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _TrailBoundingBox() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _TrailBoundingBox value)  $default,){
final _that = this;
switch (_that) {
case _TrailBoundingBox():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _TrailBoundingBox value)?  $default,){
final _that = this;
switch (_that) {
case _TrailBoundingBox() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function(@JsonKey(name: 'max_lat')  double maxLat, @JsonKey(name: 'min_lat')  double minLat, @JsonKey(name: 'max_lon')  double maxLon, @JsonKey(name: 'min_lon')  double minLon, @JsonKey(name: 'has_trails')  bool hasTrails)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _TrailBoundingBox() when $default != null:
return $default(_that.maxLat,_that.minLat,_that.maxLon,_that.minLon,_that.hasTrails);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function(@JsonKey(name: 'max_lat')  double maxLat, @JsonKey(name: 'min_lat')  double minLat, @JsonKey(name: 'max_lon')  double maxLon, @JsonKey(name: 'min_lon')  double minLon, @JsonKey(name: 'has_trails')  bool hasTrails)  $default,) {final _that = this;
switch (_that) {
case _TrailBoundingBox():
return $default(_that.maxLat,_that.minLat,_that.maxLon,_that.minLon,_that.hasTrails);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function(@JsonKey(name: 'max_lat')  double maxLat, @JsonKey(name: 'min_lat')  double minLat, @JsonKey(name: 'max_lon')  double maxLon, @JsonKey(name: 'min_lon')  double minLon, @JsonKey(name: 'has_trails')  bool hasTrails)?  $default,) {final _that = this;
switch (_that) {
case _TrailBoundingBox() when $default != null:
return $default(_that.maxLat,_that.minLat,_that.maxLon,_that.minLon,_that.hasTrails);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _TrailBoundingBox implements TrailBoundingBox {
  const _TrailBoundingBox({@JsonKey(name: 'max_lat') required this.maxLat, @JsonKey(name: 'min_lat') required this.minLat, @JsonKey(name: 'max_lon') required this.maxLon, @JsonKey(name: 'min_lon') required this.minLon, @JsonKey(name: 'has_trails') this.hasTrails = false});
  factory _TrailBoundingBox.fromJson(Map<String, dynamic> json) => _$TrailBoundingBoxFromJson(json);

@override@JsonKey(name: 'max_lat') final  double maxLat;
@override@JsonKey(name: 'min_lat') final  double minLat;
@override@JsonKey(name: 'max_lon') final  double maxLon;
@override@JsonKey(name: 'min_lon') final  double minLon;
@override@JsonKey(name: 'has_trails') final  bool hasTrails;

/// Create a copy of TrailBoundingBox
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$TrailBoundingBoxCopyWith<_TrailBoundingBox> get copyWith => __$TrailBoundingBoxCopyWithImpl<_TrailBoundingBox>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$TrailBoundingBoxToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _TrailBoundingBox&&(identical(other.maxLat, maxLat) || other.maxLat == maxLat)&&(identical(other.minLat, minLat) || other.minLat == minLat)&&(identical(other.maxLon, maxLon) || other.maxLon == maxLon)&&(identical(other.minLon, minLon) || other.minLon == minLon)&&(identical(other.hasTrails, hasTrails) || other.hasTrails == hasTrails));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,maxLat,minLat,maxLon,minLon,hasTrails);
}

@override
String toString() {
    return 'TrailBoundingBox(maxLat: $maxLat, minLat: $minLat, maxLon: $maxLon, minLon: $minLon, hasTrails: $hasTrails)';
}


}

/// @nodoc
abstract mixin class _$TrailBoundingBoxCopyWith<$Res> implements $TrailBoundingBoxCopyWith<$Res> {
  factory _$TrailBoundingBoxCopyWith(_TrailBoundingBox value, $Res Function(_TrailBoundingBox) _then) = __$TrailBoundingBoxCopyWithImpl;
@override @useResult
$Res call({
@JsonKey(name: 'max_lat') double maxLat,@JsonKey(name: 'min_lat') double minLat,@JsonKey(name: 'max_lon') double maxLon,@JsonKey(name: 'min_lon') double minLon,@JsonKey(name: 'has_trails') bool hasTrails
});




}
/// @nodoc
class __$TrailBoundingBoxCopyWithImpl<$Res>
    implements _$TrailBoundingBoxCopyWith<$Res> {
  __$TrailBoundingBoxCopyWithImpl(this._self, this._then);

  final _TrailBoundingBox _self;
  final $Res Function(_TrailBoundingBox) _then;

/// Create a copy of TrailBoundingBox
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? maxLat = null,Object? minLat = null,Object? maxLon = null,Object? minLon = null,Object? hasTrails = null,}) {
  return _then(_TrailBoundingBox(
maxLat: null == maxLat ? _self.maxLat : maxLat // ignore: cast_nullable_to_non_nullable
as double,minLat: null == minLat ? _self.minLat : minLat // ignore: cast_nullable_to_non_nullable
as double,maxLon: null == maxLon ? _self.maxLon : maxLon // ignore: cast_nullable_to_non_nullable
as double,minLon: null == minLon ? _self.minLon : minLon // ignore: cast_nullable_to_non_nullable
as double,hasTrails: null == hasTrails ? _self.hasTrails : hasTrails // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

// dart format on
