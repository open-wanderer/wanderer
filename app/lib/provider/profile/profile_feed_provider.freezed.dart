// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'profile_feed_provider.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ProfileFeedState implements DiagnosticableTreeMixin {

 List<FeedItem> get items; int get page; int get perPage; int get totalPages; int get totalItems;/// True only while a next-page fetch is actually in flight.
///
/// Distinct from [hasMore], which merely says another page *exists*. The
/// feed's trailing skeleton is gated on this: keyed on [hasMore] it stayed
/// mounted from first paint on any multi-page profile, and since its
/// shimmer drives a repeating ticker, that scheduled a frame every vsync
/// forever on an idle screen.
 bool get isLoadingMore;/// The last next-page fetch failed. Scrolling then stops asking and the
/// timeline offers a retry; the entries already loaded stay on screen.
 bool get loadMoreFailed;
/// Create a copy of ProfileFeedState
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ProfileFeedStateCopyWith<ProfileFeedState> get copyWith => _$ProfileFeedStateCopyWithImpl<ProfileFeedState>(this as ProfileFeedState, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as ProfileFeedState;
  properties
    ..add(DiagnosticsProperty('type', 'ProfileFeedState'))
    ..add(DiagnosticsProperty('items', _this.items))..add(DiagnosticsProperty('page', _this.page))..add(DiagnosticsProperty('perPage', _this.perPage))..add(DiagnosticsProperty('totalPages', _this.totalPages))..add(DiagnosticsProperty('totalItems', _this.totalItems))..add(DiagnosticsProperty('isLoadingMore', _this.isLoadingMore))..add(DiagnosticsProperty('loadMoreFailed', _this.loadMoreFailed));
}

@override
bool operator ==(Object other) {
  final _this = this as ProfileFeedState;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ProfileFeedState&&const DeepCollectionEquality().equals(other.items, _this.items)&&(identical(other.page, _this.page) || other.page == _this.page)&&(identical(other.perPage, _this.perPage) || other.perPage == _this.perPage)&&(identical(other.totalPages, _this.totalPages) || other.totalPages == _this.totalPages)&&(identical(other.totalItems, _this.totalItems) || other.totalItems == _this.totalItems)&&(identical(other.isLoadingMore, _this.isLoadingMore) || other.isLoadingMore == _this.isLoadingMore)&&(identical(other.loadMoreFailed, _this.loadMoreFailed) || other.loadMoreFailed == _this.loadMoreFailed));
}


@override
int get hashCode {
  final _this = this as ProfileFeedState;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.items),_this.page,_this.perPage,_this.totalPages,_this.totalItems,_this.isLoadingMore,_this.loadMoreFailed);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as ProfileFeedState;
  return 'ProfileFeedState(items: ${_this.items}, page: ${_this.page}, perPage: ${_this.perPage}, totalPages: ${_this.totalPages}, totalItems: ${_this.totalItems}, isLoadingMore: ${_this.isLoadingMore}, loadMoreFailed: ${_this.loadMoreFailed})';
}


}

/// @nodoc
abstract mixin class $ProfileFeedStateCopyWith<$Res>  {
  factory $ProfileFeedStateCopyWith(ProfileFeedState value, $Res Function(ProfileFeedState) _then) = _$ProfileFeedStateCopyWithImpl;
@useResult
$Res call({
 List<FeedItem> items, int page, int perPage, int totalPages, int totalItems, bool isLoadingMore, bool loadMoreFailed
});




}
/// @nodoc
class _$ProfileFeedStateCopyWithImpl<$Res>
    implements $ProfileFeedStateCopyWith<$Res> {
  _$ProfileFeedStateCopyWithImpl(this._self, this._then);

  final ProfileFeedState _self;
  final $Res Function(ProfileFeedState) _then;

/// Create a copy of ProfileFeedState
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? items = null,Object? page = null,Object? perPage = null,Object? totalPages = null,Object? totalItems = null,Object? isLoadingMore = null,Object? loadMoreFailed = null,}) {
  return _then(ProfileFeedState(
items: null == items ? _self.items : items // ignore: cast_nullable_to_non_nullable
as List<FeedItem>,page: null == page ? _self.page : page // ignore: cast_nullable_to_non_nullable
as int,perPage: null == perPage ? _self.perPage : perPage // ignore: cast_nullable_to_non_nullable
as int,totalPages: null == totalPages ? _self.totalPages : totalPages // ignore: cast_nullable_to_non_nullable
as int,totalItems: null == totalItems ? _self.totalItems : totalItems // ignore: cast_nullable_to_non_nullable
as int,isLoadingMore: null == isLoadingMore ? _self.isLoadingMore : isLoadingMore // ignore: cast_nullable_to_non_nullable
as bool,loadMoreFailed: null == loadMoreFailed ? _self.loadMoreFailed : loadMoreFailed // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

}


/// Adds pattern-matching-related methods to [ProfileFeedState].
extension ProfileFeedStatePatterns on ProfileFeedState {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ProfileFeedState value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ProfileFeedState() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ProfileFeedState value)  $default,){
final _that = this;
switch (_that) {
case _ProfileFeedState():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ProfileFeedState value)?  $default,){
final _that = this;
switch (_that) {
case _ProfileFeedState() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<FeedItem> items,  int page,  int perPage,  int totalPages,  int totalItems,  bool isLoadingMore,  bool loadMoreFailed)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ProfileFeedState() when $default != null:
return $default(_that.items,_that.page,_that.perPage,_that.totalPages,_that.totalItems,_that.isLoadingMore,_that.loadMoreFailed);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<FeedItem> items,  int page,  int perPage,  int totalPages,  int totalItems,  bool isLoadingMore,  bool loadMoreFailed)  $default,) {final _that = this;
switch (_that) {
case _ProfileFeedState():
return $default(_that.items,_that.page,_that.perPage,_that.totalPages,_that.totalItems,_that.isLoadingMore,_that.loadMoreFailed);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<FeedItem> items,  int page,  int perPage,  int totalPages,  int totalItems,  bool isLoadingMore,  bool loadMoreFailed)?  $default,) {final _that = this;
switch (_that) {
case _ProfileFeedState() when $default != null:
return $default(_that.items,_that.page,_that.perPage,_that.totalPages,_that.totalItems,_that.isLoadingMore,_that.loadMoreFailed);case _:
  return null;

}
}

}

/// @nodoc


class _ProfileFeedState extends ProfileFeedState with DiagnosticableTreeMixin {
  const _ProfileFeedState({required  List<FeedItem> items, required this.page, required this.perPage, required this.totalPages, required this.totalItems, this.isLoadingMore = false, this.loadMoreFailed = false}): _items = items,super._();
  

 final  List<FeedItem> _items;
@override List<FeedItem> get items {
  if (_items is EqualUnmodifiableListView) return _items;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_items);
}

@override final  int page;
@override final  int perPage;
@override final  int totalPages;
@override final  int totalItems;
/// True only while a next-page fetch is actually in flight.
///
/// Distinct from [hasMore], which merely says another page *exists*. The
/// feed's trailing skeleton is gated on this: keyed on [hasMore] it stayed
/// mounted from first paint on any multi-page profile, and since its
/// shimmer drives a repeating ticker, that scheduled a frame every vsync
/// forever on an idle screen.
@override@JsonKey() final  bool isLoadingMore;
/// The last next-page fetch failed. Scrolling then stops asking and the
/// timeline offers a retry; the entries already loaded stay on screen.
@override@JsonKey() final  bool loadMoreFailed;

/// Create a copy of ProfileFeedState
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ProfileFeedStateCopyWith<_ProfileFeedState> get copyWith => __$ProfileFeedStateCopyWithImpl<_ProfileFeedState>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'ProfileFeedState'))
    ..add(DiagnosticsProperty('items', items))..add(DiagnosticsProperty('page', page))..add(DiagnosticsProperty('perPage', perPage))..add(DiagnosticsProperty('totalPages', totalPages))..add(DiagnosticsProperty('totalItems', totalItems))..add(DiagnosticsProperty('isLoadingMore', isLoadingMore))..add(DiagnosticsProperty('loadMoreFailed', loadMoreFailed));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ProfileFeedState&&const DeepCollectionEquality().equals(other.items, _items)&&(identical(other.page, page) || other.page == page)&&(identical(other.perPage, perPage) || other.perPage == perPage)&&(identical(other.totalPages, totalPages) || other.totalPages == totalPages)&&(identical(other.totalItems, totalItems) || other.totalItems == totalItems)&&(identical(other.isLoadingMore, isLoadingMore) || other.isLoadingMore == isLoadingMore)&&(identical(other.loadMoreFailed, loadMoreFailed) || other.loadMoreFailed == loadMoreFailed));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(_items),page,perPage,totalPages,totalItems,isLoadingMore,loadMoreFailed);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'ProfileFeedState(items: $items, page: $page, perPage: $perPage, totalPages: $totalPages, totalItems: $totalItems, isLoadingMore: $isLoadingMore, loadMoreFailed: $loadMoreFailed)';
}


}

/// @nodoc
abstract mixin class _$ProfileFeedStateCopyWith<$Res> implements $ProfileFeedStateCopyWith<$Res> {
  factory _$ProfileFeedStateCopyWith(_ProfileFeedState value, $Res Function(_ProfileFeedState) _then) = __$ProfileFeedStateCopyWithImpl;
@override @useResult
$Res call({
 List<FeedItem> items, int page, int perPage, int totalPages, int totalItems, bool isLoadingMore, bool loadMoreFailed
});




}
/// @nodoc
class __$ProfileFeedStateCopyWithImpl<$Res>
    implements _$ProfileFeedStateCopyWith<$Res> {
  __$ProfileFeedStateCopyWithImpl(this._self, this._then);

  final _ProfileFeedState _self;
  final $Res Function(_ProfileFeedState) _then;

/// Create a copy of ProfileFeedState
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? items = null,Object? page = null,Object? perPage = null,Object? totalPages = null,Object? totalItems = null,Object? isLoadingMore = null,Object? loadMoreFailed = null,}) {
  return _then(_ProfileFeedState(
items: null == items ? _self._items : items // ignore: cast_nullable_to_non_nullable
as List<FeedItem>,page: null == page ? _self.page : page // ignore: cast_nullable_to_non_nullable
as int,perPage: null == perPage ? _self.perPage : perPage // ignore: cast_nullable_to_non_nullable
as int,totalPages: null == totalPages ? _self.totalPages : totalPages // ignore: cast_nullable_to_non_nullable
as int,totalItems: null == totalItems ? _self.totalItems : totalItems // ignore: cast_nullable_to_non_nullable
as int,isLoadingMore: null == isLoadingMore ? _self.isLoadingMore : isLoadingMore // ignore: cast_nullable_to_non_nullable
as bool,loadMoreFailed: null == loadMoreFailed ? _self.loadMoreFailed : loadMoreFailed // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

// dart format on
