// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'feed_item.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$FeedItem implements DiagnosticableTreeMixin {

 String get id; String get actor; String get type; String get created;
/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$FeedItemCopyWith<FeedItem> get copyWith => _$FeedItemCopyWithImpl<FeedItem>(this as FeedItem, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as FeedItem;
  properties
    ..add(DiagnosticsProperty('type', 'FeedItem'))
    ..add(DiagnosticsProperty('id', _this.id))..add(DiagnosticsProperty('actor', _this.actor))..add(DiagnosticsProperty('type', _this.type))..add(DiagnosticsProperty('created', _this.created));
}

@override
bool operator ==(Object other) {
  final _this = this as FeedItem;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is FeedItem&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.actor, _this.actor) || other.actor == _this.actor)&&(identical(other.type, _this.type) || other.type == _this.type)&&(identical(other.created, _this.created) || other.created == _this.created));
}


@override
int get hashCode {
  final _this = this as FeedItem;
  return Object.hash(runtimeType,_this.id,_this.actor,_this.type,_this.created);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as FeedItem;
  return 'FeedItem(id: ${_this.id}, actor: ${_this.actor}, type: ${_this.type}, created: ${_this.created})';
}


}

/// @nodoc
abstract mixin class $FeedItemCopyWith<$Res>  {
  factory $FeedItemCopyWith(FeedItem value, $Res Function(FeedItem) _then) = _$FeedItemCopyWithImpl;
@useResult
$Res call({
 String id, String actor, String type, String created
});




}
/// @nodoc
class _$FeedItemCopyWithImpl<$Res>
    implements $FeedItemCopyWith<$Res> {
  _$FeedItemCopyWithImpl(this._self, this._then);

  final FeedItem _self;
  final $Res Function(FeedItem) _then;

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? actor = null,Object? type = null,Object? created = null,}) {
  return _then(_self.copyWith(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [FeedItem].
extension FeedItemPatterns on FeedItem {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( FeedItemTrail value)?  trail,TResult Function( FeedItemList value)?  list,TResult Function( FeedItemSummitLog value)?  summitLog,required TResult orElse(),}){
final _that = this;
switch (_that) {
case FeedItemTrail() when trail != null:
return trail(_that);case FeedItemList() when list != null:
return list(_that);case FeedItemSummitLog() when summitLog != null:
return summitLog(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( FeedItemTrail value)  trail,required TResult Function( FeedItemList value)  list,required TResult Function( FeedItemSummitLog value)  summitLog,}){
final _that = this;
switch (_that) {
case FeedItemTrail():
return trail(_that);case FeedItemList():
return list(_that);case FeedItemSummitLog():
return summitLog(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( FeedItemTrail value)?  trail,TResult? Function( FeedItemList value)?  list,TResult? Function( FeedItemSummitLog value)?  summitLog,}){
final _that = this;
switch (_that) {
case FeedItemTrail() when trail != null:
return trail(_that);case FeedItemList() when list != null:
return list(_that);case FeedItemSummitLog() when summitLog != null:
return summitLog(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String id,  String actor,  String type,  String created,  Trail trail)?  trail,TResult Function( String id,  String actor,  String type,  String created,  WandererList list,  List<ListPreviewTrail> previewTrails)?  list,TResult Function( String id,  String actor,  String type,  String created,  SummitLog log)?  summitLog,required TResult orElse(),}) {final _that = this;
switch (_that) {
case FeedItemTrail() when trail != null:
return trail(_that.id,_that.actor,_that.type,_that.created,_that.trail);case FeedItemList() when list != null:
return list(_that.id,_that.actor,_that.type,_that.created,_that.list,_that.previewTrails);case FeedItemSummitLog() when summitLog != null:
return summitLog(_that.id,_that.actor,_that.type,_that.created,_that.log);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String id,  String actor,  String type,  String created,  Trail trail)  trail,required TResult Function( String id,  String actor,  String type,  String created,  WandererList list,  List<ListPreviewTrail> previewTrails)  list,required TResult Function( String id,  String actor,  String type,  String created,  SummitLog log)  summitLog,}) {final _that = this;
switch (_that) {
case FeedItemTrail():
return trail(_that.id,_that.actor,_that.type,_that.created,_that.trail);case FeedItemList():
return list(_that.id,_that.actor,_that.type,_that.created,_that.list,_that.previewTrails);case FeedItemSummitLog():
return summitLog(_that.id,_that.actor,_that.type,_that.created,_that.log);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String id,  String actor,  String type,  String created,  Trail trail)?  trail,TResult? Function( String id,  String actor,  String type,  String created,  WandererList list,  List<ListPreviewTrail> previewTrails)?  list,TResult? Function( String id,  String actor,  String type,  String created,  SummitLog log)?  summitLog,}) {final _that = this;
switch (_that) {
case FeedItemTrail() when trail != null:
return trail(_that.id,_that.actor,_that.type,_that.created,_that.trail);case FeedItemList() when list != null:
return list(_that.id,_that.actor,_that.type,_that.created,_that.list,_that.previewTrails);case FeedItemSummitLog() when summitLog != null:
return summitLog(_that.id,_that.actor,_that.type,_that.created,_that.log);case _:
  return null;

}
}

}

/// @nodoc


class FeedItemTrail with DiagnosticableTreeMixin implements FeedItem {
  const FeedItemTrail({required this.id, required this.actor, required this.type, required this.created, required this.trail});
  

@override final  String id;
@override final  String actor;
@override final  String type;
@override final  String created;
 final  Trail trail;

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$FeedItemTrailCopyWith<FeedItemTrail> get copyWith => _$FeedItemTrailCopyWithImpl<FeedItemTrail>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'FeedItem.trail'))
    ..add(DiagnosticsProperty('id', id))..add(DiagnosticsProperty('actor', actor))..add(DiagnosticsProperty('type', type))..add(DiagnosticsProperty('created', created))..add(DiagnosticsProperty('trail', trail));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is FeedItemTrail&&(identical(other.id, id) || other.id == id)&&(identical(other.actor, actor) || other.actor == actor)&&(identical(other.type, type) || other.type == type)&&(identical(other.created, created) || other.created == created)&&(identical(other.trail, trail) || other.trail == trail));
}


@override
int get hashCode {
    return Object.hash(runtimeType,id,actor,type,created,trail);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'FeedItem.trail(id: $id, actor: $actor, type: $type, created: $created, trail: $trail)';
}


}

/// @nodoc
abstract mixin class $FeedItemTrailCopyWith<$Res> implements $FeedItemCopyWith<$Res> {
  factory $FeedItemTrailCopyWith(FeedItemTrail value, $Res Function(FeedItemTrail) _then) = _$FeedItemTrailCopyWithImpl;
@override @useResult
$Res call({
 String id, String actor, String type, String created, Trail trail
});


$TrailCopyWith<$Res> get trail;

}
/// @nodoc
class _$FeedItemTrailCopyWithImpl<$Res>
    implements $FeedItemTrailCopyWith<$Res> {
  _$FeedItemTrailCopyWithImpl(this._self, this._then);

  final FeedItemTrail _self;
  final $Res Function(FeedItemTrail) _then;

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? actor = null,Object? type = null,Object? created = null,Object? trail = null,}) {
  return _then(FeedItemTrail(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as String,trail: null == trail ? _self.trail : trail // ignore: cast_nullable_to_non_nullable
as Trail,
  ));
}

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TrailCopyWith<$Res> get trail {
  
  return $TrailCopyWith<$Res>(_self.trail, (value) {
    return _then(_self.copyWith(trail: value));
  });
}
}

/// @nodoc


class FeedItemList with DiagnosticableTreeMixin implements FeedItem {
  const FeedItemList({required this.id, required this.actor, required this.type, required this.created, required this.list,  List<ListPreviewTrail> previewTrails = const []}): _previewTrails = previewTrails;
  

@override final  String id;
@override final  String actor;
@override final  String type;
@override final  String created;
 final  WandererList list;
 final  List<ListPreviewTrail> _previewTrails;
@JsonKey() List<ListPreviewTrail> get previewTrails {
  if (_previewTrails is EqualUnmodifiableListView) return _previewTrails;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_previewTrails);
}


/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$FeedItemListCopyWith<FeedItemList> get copyWith => _$FeedItemListCopyWithImpl<FeedItemList>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'FeedItem.list'))
    ..add(DiagnosticsProperty('id', id))..add(DiagnosticsProperty('actor', actor))..add(DiagnosticsProperty('type', type))..add(DiagnosticsProperty('created', created))..add(DiagnosticsProperty('list', list))..add(DiagnosticsProperty('previewTrails', previewTrails));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is FeedItemList&&(identical(other.id, id) || other.id == id)&&(identical(other.actor, actor) || other.actor == actor)&&(identical(other.type, type) || other.type == type)&&(identical(other.created, created) || other.created == created)&&(identical(other.list, list) || other.list == list)&&const DeepCollectionEquality().equals(other.previewTrails, _previewTrails));
}


@override
int get hashCode {
    return Object.hash(runtimeType,id,actor,type,created,list,const DeepCollectionEquality().hash(_previewTrails));
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'FeedItem.list(id: $id, actor: $actor, type: $type, created: $created, list: $list, previewTrails: $previewTrails)';
}


}

/// @nodoc
abstract mixin class $FeedItemListCopyWith<$Res> implements $FeedItemCopyWith<$Res> {
  factory $FeedItemListCopyWith(FeedItemList value, $Res Function(FeedItemList) _then) = _$FeedItemListCopyWithImpl;
@override @useResult
$Res call({
 String id, String actor, String type, String created, WandererList list, List<ListPreviewTrail> previewTrails
});


$WandererListCopyWith<$Res> get list;

}
/// @nodoc
class _$FeedItemListCopyWithImpl<$Res>
    implements $FeedItemListCopyWith<$Res> {
  _$FeedItemListCopyWithImpl(this._self, this._then);

  final FeedItemList _self;
  final $Res Function(FeedItemList) _then;

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? actor = null,Object? type = null,Object? created = null,Object? list = null,Object? previewTrails = null,}) {
  return _then(FeedItemList(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as String,list: null == list ? _self.list : list // ignore: cast_nullable_to_non_nullable
as WandererList,previewTrails: null == previewTrails ? _self._previewTrails : previewTrails // ignore: cast_nullable_to_non_nullable
as List<ListPreviewTrail>,
  ));
}

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$WandererListCopyWith<$Res> get list {
  
  return $WandererListCopyWith<$Res>(_self.list, (value) {
    return _then(_self.copyWith(list: value));
  });
}
}

/// @nodoc


class FeedItemSummitLog with DiagnosticableTreeMixin implements FeedItem {
  const FeedItemSummitLog({required this.id, required this.actor, required this.type, required this.created, required this.log});
  

@override final  String id;
@override final  String actor;
@override final  String type;
@override final  String created;
 final  SummitLog log;

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$FeedItemSummitLogCopyWith<FeedItemSummitLog> get copyWith => _$FeedItemSummitLogCopyWithImpl<FeedItemSummitLog>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'FeedItem.summitLog'))
    ..add(DiagnosticsProperty('id', id))..add(DiagnosticsProperty('actor', actor))..add(DiagnosticsProperty('type', type))..add(DiagnosticsProperty('created', created))..add(DiagnosticsProperty('log', log));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is FeedItemSummitLog&&(identical(other.id, id) || other.id == id)&&(identical(other.actor, actor) || other.actor == actor)&&(identical(other.type, type) || other.type == type)&&(identical(other.created, created) || other.created == created)&&(identical(other.log, log) || other.log == log));
}


@override
int get hashCode {
    return Object.hash(runtimeType,id,actor,type,created,log);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'FeedItem.summitLog(id: $id, actor: $actor, type: $type, created: $created, log: $log)';
}


}

/// @nodoc
abstract mixin class $FeedItemSummitLogCopyWith<$Res> implements $FeedItemCopyWith<$Res> {
  factory $FeedItemSummitLogCopyWith(FeedItemSummitLog value, $Res Function(FeedItemSummitLog) _then) = _$FeedItemSummitLogCopyWithImpl;
@override @useResult
$Res call({
 String id, String actor, String type, String created, SummitLog log
});


$SummitLogCopyWith<$Res> get log;

}
/// @nodoc
class _$FeedItemSummitLogCopyWithImpl<$Res>
    implements $FeedItemSummitLogCopyWith<$Res> {
  _$FeedItemSummitLogCopyWithImpl(this._self, this._then);

  final FeedItemSummitLog _self;
  final $Res Function(FeedItemSummitLog) _then;

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? actor = null,Object? type = null,Object? created = null,Object? log = null,}) {
  return _then(FeedItemSummitLog(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as String,type: null == type ? _self.type : type // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as String,log: null == log ? _self.log : log // ignore: cast_nullable_to_non_nullable
as SummitLog,
  ));
}

/// Create a copy of FeedItem
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$SummitLogCopyWith<$Res> get log {
  
  return $SummitLogCopyWith<$Res>(_self.log, (value) {
    return _then(_self.copyWith(log: value));
  });
}
}

// dart format on
