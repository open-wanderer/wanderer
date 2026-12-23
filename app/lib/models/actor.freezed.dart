// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'actor.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$Actor {

 String get id; String get collectionId; String get collectionName; DateTime get created; DateTime get updated; String get username;@JsonKey(name: 'preferred_username') String get preferredUsername; String? get domain; String? get summary; String? get published;@JsonKey(name: 'follower_count') int? get followerCount;@JsonKey(name: 'following_count') int? get followingCount; String get iri; String get inbox; String? get outbox; String? get icon; String? get followers; String? get following;@JsonKey(name: 'is_local') bool get isLocal;@JsonKey(name: 'actor_type') String? get actorType;@JsonKey(name: 'public_key') String get publicKey;@JsonKey(name: 'last_fetched') String get lastFetched; String get user;/// The block of the signed-in user on this actor, as the server answered.
/// Read only: the own profile is written to the device from this model.
@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? get viewerBlock;
/// Create a copy of Actor
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ActorCopyWith<Actor> get copyWith => _$ActorCopyWithImpl<Actor>(this as Actor, _$identity);

  /// Serializes this Actor to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as Actor;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Actor&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.collectionId, _this.collectionId) || other.collectionId == _this.collectionId)&&(identical(other.collectionName, _this.collectionName) || other.collectionName == _this.collectionName)&&(identical(other.created, _this.created) || other.created == _this.created)&&(identical(other.updated, _this.updated) || other.updated == _this.updated)&&(identical(other.username, _this.username) || other.username == _this.username)&&(identical(other.preferredUsername, _this.preferredUsername) || other.preferredUsername == _this.preferredUsername)&&(identical(other.domain, _this.domain) || other.domain == _this.domain)&&(identical(other.summary, _this.summary) || other.summary == _this.summary)&&(identical(other.published, _this.published) || other.published == _this.published)&&(identical(other.followerCount, _this.followerCount) || other.followerCount == _this.followerCount)&&(identical(other.followingCount, _this.followingCount) || other.followingCount == _this.followingCount)&&(identical(other.iri, _this.iri) || other.iri == _this.iri)&&(identical(other.inbox, _this.inbox) || other.inbox == _this.inbox)&&(identical(other.outbox, _this.outbox) || other.outbox == _this.outbox)&&(identical(other.icon, _this.icon) || other.icon == _this.icon)&&(identical(other.followers, _this.followers) || other.followers == _this.followers)&&(identical(other.following, _this.following) || other.following == _this.following)&&(identical(other.isLocal, _this.isLocal) || other.isLocal == _this.isLocal)&&(identical(other.actorType, _this.actorType) || other.actorType == _this.actorType)&&(identical(other.publicKey, _this.publicKey) || other.publicKey == _this.publicKey)&&(identical(other.lastFetched, _this.lastFetched) || other.lastFetched == _this.lastFetched)&&(identical(other.user, _this.user) || other.user == _this.user)&&(identical(other.viewerBlock, _this.viewerBlock) || other.viewerBlock == _this.viewerBlock));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as Actor;
  return Object.hashAll([runtimeType,_this.id,_this.collectionId,_this.collectionName,_this.created,_this.updated,_this.username,_this.preferredUsername,_this.domain,_this.summary,_this.published,_this.followerCount,_this.followingCount,_this.iri,_this.inbox,_this.outbox,_this.icon,_this.followers,_this.following,_this.isLocal,_this.actorType,_this.publicKey,_this.lastFetched,_this.user,_this.viewerBlock]);
}

@override
String toString() {
  final _this = this as Actor;
  return 'Actor(id: ${_this.id}, collectionId: ${_this.collectionId}, collectionName: ${_this.collectionName}, created: ${_this.created}, updated: ${_this.updated}, username: ${_this.username}, preferredUsername: ${_this.preferredUsername}, domain: ${_this.domain}, summary: ${_this.summary}, published: ${_this.published}, followerCount: ${_this.followerCount}, followingCount: ${_this.followingCount}, iri: ${_this.iri}, inbox: ${_this.inbox}, outbox: ${_this.outbox}, icon: ${_this.icon}, followers: ${_this.followers}, following: ${_this.following}, isLocal: ${_this.isLocal}, actorType: ${_this.actorType}, publicKey: ${_this.publicKey}, lastFetched: ${_this.lastFetched}, user: ${_this.user}, viewerBlock: ${_this.viewerBlock})';
}


}

/// @nodoc
abstract mixin class $ActorCopyWith<$Res>  {
  factory $ActorCopyWith(Actor value, $Res Function(Actor) _then) = _$ActorCopyWithImpl;
@useResult
$Res call({
 String id, String collectionId, String collectionName, DateTime created, DateTime updated, String username,@JsonKey(name: 'preferred_username') String preferredUsername, String? domain, String? summary, String? published,@JsonKey(name: 'follower_count') int? followerCount,@JsonKey(name: 'following_count') int? followingCount, String iri, String inbox, String? outbox, String? icon, String? followers, String? following,@JsonKey(name: 'is_local') bool isLocal,@JsonKey(name: 'actor_type') String? actorType,@JsonKey(name: 'public_key') String publicKey,@JsonKey(name: 'last_fetched') String lastFetched, String user,@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? viewerBlock
});


$ViewerBlockCopyWith<$Res>? get viewerBlock;

}
/// @nodoc
class _$ActorCopyWithImpl<$Res>
    implements $ActorCopyWith<$Res> {
  _$ActorCopyWithImpl(this._self, this._then);

  final Actor _self;
  final $Res Function(Actor) _then;

/// Create a copy of Actor
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? collectionId = null,Object? collectionName = null,Object? created = null,Object? updated = null,Object? username = null,Object? preferredUsername = null,Object? domain = freezed,Object? summary = freezed,Object? published = freezed,Object? followerCount = freezed,Object? followingCount = freezed,Object? iri = null,Object? inbox = null,Object? outbox = freezed,Object? icon = freezed,Object? followers = freezed,Object? following = freezed,Object? isLocal = null,Object? actorType = freezed,Object? publicKey = null,Object? lastFetched = null,Object? user = null,Object? viewerBlock = freezed,}) {
  return _then(Actor(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,collectionId: null == collectionId ? _self.collectionId : collectionId // ignore: cast_nullable_to_non_nullable
as String,collectionName: null == collectionName ? _self.collectionName : collectionName // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,updated: null == updated ? _self.updated : updated // ignore: cast_nullable_to_non_nullable
as DateTime,username: null == username ? _self.username : username // ignore: cast_nullable_to_non_nullable
as String,preferredUsername: null == preferredUsername ? _self.preferredUsername : preferredUsername // ignore: cast_nullable_to_non_nullable
as String,domain: freezed == domain ? _self.domain : domain // ignore: cast_nullable_to_non_nullable
as String?,summary: freezed == summary ? _self.summary : summary // ignore: cast_nullable_to_non_nullable
as String?,published: freezed == published ? _self.published : published // ignore: cast_nullable_to_non_nullable
as String?,followerCount: freezed == followerCount ? _self.followerCount : followerCount // ignore: cast_nullable_to_non_nullable
as int?,followingCount: freezed == followingCount ? _self.followingCount : followingCount // ignore: cast_nullable_to_non_nullable
as int?,iri: null == iri ? _self.iri : iri // ignore: cast_nullable_to_non_nullable
as String,inbox: null == inbox ? _self.inbox : inbox // ignore: cast_nullable_to_non_nullable
as String,outbox: freezed == outbox ? _self.outbox : outbox // ignore: cast_nullable_to_non_nullable
as String?,icon: freezed == icon ? _self.icon : icon // ignore: cast_nullable_to_non_nullable
as String?,followers: freezed == followers ? _self.followers : followers // ignore: cast_nullable_to_non_nullable
as String?,following: freezed == following ? _self.following : following // ignore: cast_nullable_to_non_nullable
as String?,isLocal: null == isLocal ? _self.isLocal : isLocal // ignore: cast_nullable_to_non_nullable
as bool,actorType: freezed == actorType ? _self.actorType : actorType // ignore: cast_nullable_to_non_nullable
as String?,publicKey: null == publicKey ? _self.publicKey : publicKey // ignore: cast_nullable_to_non_nullable
as String,lastFetched: null == lastFetched ? _self.lastFetched : lastFetched // ignore: cast_nullable_to_non_nullable
as String,user: null == user ? _self.user : user // ignore: cast_nullable_to_non_nullable
as String,viewerBlock: freezed == viewerBlock ? _self.viewerBlock : viewerBlock // ignore: cast_nullable_to_non_nullable
as ViewerBlock?,
  ));
}
/// Create a copy of Actor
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


/// Adds pattern-matching-related methods to [Actor].
extension ActorPatterns on Actor {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Actor value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Actor() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Actor value)  $default,){
final _that = this;
switch (_that) {
case _Actor():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Actor value)?  $default,){
final _that = this;
switch (_that) {
case _Actor() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String collectionId,  String collectionName,  DateTime created,  DateTime updated,  String username, @JsonKey(name: 'preferred_username')  String preferredUsername,  String? domain,  String? summary,  String? published, @JsonKey(name: 'follower_count')  int? followerCount, @JsonKey(name: 'following_count')  int? followingCount,  String iri,  String inbox,  String? outbox,  String? icon,  String? followers,  String? following, @JsonKey(name: 'is_local')  bool isLocal, @JsonKey(name: 'actor_type')  String? actorType, @JsonKey(name: 'public_key')  String publicKey, @JsonKey(name: 'last_fetched')  String lastFetched,  String user, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Actor() when $default != null:
return $default(_that.id,_that.collectionId,_that.collectionName,_that.created,_that.updated,_that.username,_that.preferredUsername,_that.domain,_that.summary,_that.published,_that.followerCount,_that.followingCount,_that.iri,_that.inbox,_that.outbox,_that.icon,_that.followers,_that.following,_that.isLocal,_that.actorType,_that.publicKey,_that.lastFetched,_that.user,_that.viewerBlock);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String collectionId,  String collectionName,  DateTime created,  DateTime updated,  String username, @JsonKey(name: 'preferred_username')  String preferredUsername,  String? domain,  String? summary,  String? published, @JsonKey(name: 'follower_count')  int? followerCount, @JsonKey(name: 'following_count')  int? followingCount,  String iri,  String inbox,  String? outbox,  String? icon,  String? followers,  String? following, @JsonKey(name: 'is_local')  bool isLocal, @JsonKey(name: 'actor_type')  String? actorType, @JsonKey(name: 'public_key')  String publicKey, @JsonKey(name: 'last_fetched')  String lastFetched,  String user, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock)  $default,) {final _that = this;
switch (_that) {
case _Actor():
return $default(_that.id,_that.collectionId,_that.collectionName,_that.created,_that.updated,_that.username,_that.preferredUsername,_that.domain,_that.summary,_that.published,_that.followerCount,_that.followingCount,_that.iri,_that.inbox,_that.outbox,_that.icon,_that.followers,_that.following,_that.isLocal,_that.actorType,_that.publicKey,_that.lastFetched,_that.user,_that.viewerBlock);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String collectionId,  String collectionName,  DateTime created,  DateTime updated,  String username, @JsonKey(name: 'preferred_username')  String preferredUsername,  String? domain,  String? summary,  String? published, @JsonKey(name: 'follower_count')  int? followerCount, @JsonKey(name: 'following_count')  int? followingCount,  String iri,  String inbox,  String? outbox,  String? icon,  String? followers,  String? following, @JsonKey(name: 'is_local')  bool isLocal, @JsonKey(name: 'actor_type')  String? actorType, @JsonKey(name: 'public_key')  String publicKey, @JsonKey(name: 'last_fetched')  String lastFetched,  String user, @JsonKey(name: 'viewer_block', includeToJson: false)  ViewerBlock? viewerBlock)?  $default,) {final _that = this;
switch (_that) {
case _Actor() when $default != null:
return $default(_that.id,_that.collectionId,_that.collectionName,_that.created,_that.updated,_that.username,_that.preferredUsername,_that.domain,_that.summary,_that.published,_that.followerCount,_that.followingCount,_that.iri,_that.inbox,_that.outbox,_that.icon,_that.followers,_that.following,_that.isLocal,_that.actorType,_that.publicKey,_that.lastFetched,_that.user,_that.viewerBlock);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _Actor extends Actor {
  const _Actor({required this.id, required this.collectionId, required this.collectionName, required this.created, required this.updated, required this.username, @JsonKey(name: 'preferred_username') required this.preferredUsername, this.domain, this.summary, this.published, @JsonKey(name: 'follower_count') this.followerCount, @JsonKey(name: 'following_count') this.followingCount, required this.iri, required this.inbox, this.outbox, this.icon, this.followers, this.following, @JsonKey(name: 'is_local') this.isLocal = false, @JsonKey(name: 'actor_type') this.actorType, @JsonKey(name: 'public_key') required this.publicKey, @JsonKey(name: 'last_fetched') required this.lastFetched, required this.user, @JsonKey(name: 'viewer_block', includeToJson: false) this.viewerBlock}): super._();
  factory _Actor.fromJson(Map<String, dynamic> json) => _$ActorFromJson(json);

@override final  String id;
@override final  String collectionId;
@override final  String collectionName;
@override final  DateTime created;
@override final  DateTime updated;
@override final  String username;
@override@JsonKey(name: 'preferred_username') final  String preferredUsername;
@override final  String? domain;
@override final  String? summary;
@override final  String? published;
@override@JsonKey(name: 'follower_count') final  int? followerCount;
@override@JsonKey(name: 'following_count') final  int? followingCount;
@override final  String iri;
@override final  String inbox;
@override final  String? outbox;
@override final  String? icon;
@override final  String? followers;
@override final  String? following;
@override@JsonKey(name: 'is_local') final  bool isLocal;
@override@JsonKey(name: 'actor_type') final  String? actorType;
@override@JsonKey(name: 'public_key') final  String publicKey;
@override@JsonKey(name: 'last_fetched') final  String lastFetched;
@override final  String user;
/// The block of the signed-in user on this actor, as the server answered.
/// Read only: the own profile is written to the device from this model.
@override@JsonKey(name: 'viewer_block', includeToJson: false) final  ViewerBlock? viewerBlock;

/// Create a copy of Actor
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ActorCopyWith<_Actor> get copyWith => __$ActorCopyWithImpl<_Actor>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$ActorToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Actor&&(identical(other.id, id) || other.id == id)&&(identical(other.collectionId, collectionId) || other.collectionId == collectionId)&&(identical(other.collectionName, collectionName) || other.collectionName == collectionName)&&(identical(other.created, created) || other.created == created)&&(identical(other.updated, updated) || other.updated == updated)&&(identical(other.username, username) || other.username == username)&&(identical(other.preferredUsername, preferredUsername) || other.preferredUsername == preferredUsername)&&(identical(other.domain, domain) || other.domain == domain)&&(identical(other.summary, summary) || other.summary == summary)&&(identical(other.published, published) || other.published == published)&&(identical(other.followerCount, followerCount) || other.followerCount == followerCount)&&(identical(other.followingCount, followingCount) || other.followingCount == followingCount)&&(identical(other.iri, iri) || other.iri == iri)&&(identical(other.inbox, inbox) || other.inbox == inbox)&&(identical(other.outbox, outbox) || other.outbox == outbox)&&(identical(other.icon, icon) || other.icon == icon)&&(identical(other.followers, followers) || other.followers == followers)&&(identical(other.following, following) || other.following == following)&&(identical(other.isLocal, isLocal) || other.isLocal == isLocal)&&(identical(other.actorType, actorType) || other.actorType == actorType)&&(identical(other.publicKey, publicKey) || other.publicKey == publicKey)&&(identical(other.lastFetched, lastFetched) || other.lastFetched == lastFetched)&&(identical(other.user, user) || other.user == user)&&(identical(other.viewerBlock, viewerBlock) || other.viewerBlock == viewerBlock));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hashAll([runtimeType,id,collectionId,collectionName,created,updated,username,preferredUsername,domain,summary,published,followerCount,followingCount,iri,inbox,outbox,icon,followers,following,isLocal,actorType,publicKey,lastFetched,user,viewerBlock]);
}

@override
String toString() {
    return 'Actor(id: $id, collectionId: $collectionId, collectionName: $collectionName, created: $created, updated: $updated, username: $username, preferredUsername: $preferredUsername, domain: $domain, summary: $summary, published: $published, followerCount: $followerCount, followingCount: $followingCount, iri: $iri, inbox: $inbox, outbox: $outbox, icon: $icon, followers: $followers, following: $following, isLocal: $isLocal, actorType: $actorType, publicKey: $publicKey, lastFetched: $lastFetched, user: $user, viewerBlock: $viewerBlock)';
}


}

/// @nodoc
abstract mixin class _$ActorCopyWith<$Res> implements $ActorCopyWith<$Res> {
  factory _$ActorCopyWith(_Actor value, $Res Function(_Actor) _then) = __$ActorCopyWithImpl;
@override @useResult
$Res call({
 String id, String collectionId, String collectionName, DateTime created, DateTime updated, String username,@JsonKey(name: 'preferred_username') String preferredUsername, String? domain, String? summary, String? published,@JsonKey(name: 'follower_count') int? followerCount,@JsonKey(name: 'following_count') int? followingCount, String iri, String inbox, String? outbox, String? icon, String? followers, String? following,@JsonKey(name: 'is_local') bool isLocal,@JsonKey(name: 'actor_type') String? actorType,@JsonKey(name: 'public_key') String publicKey,@JsonKey(name: 'last_fetched') String lastFetched, String user,@JsonKey(name: 'viewer_block', includeToJson: false) ViewerBlock? viewerBlock
});


@override $ViewerBlockCopyWith<$Res>? get viewerBlock;

}
/// @nodoc
class __$ActorCopyWithImpl<$Res>
    implements _$ActorCopyWith<$Res> {
  __$ActorCopyWithImpl(this._self, this._then);

  final _Actor _self;
  final $Res Function(_Actor) _then;

/// Create a copy of Actor
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? collectionId = null,Object? collectionName = null,Object? created = null,Object? updated = null,Object? username = null,Object? preferredUsername = null,Object? domain = freezed,Object? summary = freezed,Object? published = freezed,Object? followerCount = freezed,Object? followingCount = freezed,Object? iri = null,Object? inbox = null,Object? outbox = freezed,Object? icon = freezed,Object? followers = freezed,Object? following = freezed,Object? isLocal = null,Object? actorType = freezed,Object? publicKey = null,Object? lastFetched = null,Object? user = null,Object? viewerBlock = freezed,}) {
  return _then(_Actor(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,collectionId: null == collectionId ? _self.collectionId : collectionId // ignore: cast_nullable_to_non_nullable
as String,collectionName: null == collectionName ? _self.collectionName : collectionName // ignore: cast_nullable_to_non_nullable
as String,created: null == created ? _self.created : created // ignore: cast_nullable_to_non_nullable
as DateTime,updated: null == updated ? _self.updated : updated // ignore: cast_nullable_to_non_nullable
as DateTime,username: null == username ? _self.username : username // ignore: cast_nullable_to_non_nullable
as String,preferredUsername: null == preferredUsername ? _self.preferredUsername : preferredUsername // ignore: cast_nullable_to_non_nullable
as String,domain: freezed == domain ? _self.domain : domain // ignore: cast_nullable_to_non_nullable
as String?,summary: freezed == summary ? _self.summary : summary // ignore: cast_nullable_to_non_nullable
as String?,published: freezed == published ? _self.published : published // ignore: cast_nullable_to_non_nullable
as String?,followerCount: freezed == followerCount ? _self.followerCount : followerCount // ignore: cast_nullable_to_non_nullable
as int?,followingCount: freezed == followingCount ? _self.followingCount : followingCount // ignore: cast_nullable_to_non_nullable
as int?,iri: null == iri ? _self.iri : iri // ignore: cast_nullable_to_non_nullable
as String,inbox: null == inbox ? _self.inbox : inbox // ignore: cast_nullable_to_non_nullable
as String,outbox: freezed == outbox ? _self.outbox : outbox // ignore: cast_nullable_to_non_nullable
as String?,icon: freezed == icon ? _self.icon : icon // ignore: cast_nullable_to_non_nullable
as String?,followers: freezed == followers ? _self.followers : followers // ignore: cast_nullable_to_non_nullable
as String?,following: freezed == following ? _self.following : following // ignore: cast_nullable_to_non_nullable
as String?,isLocal: null == isLocal ? _self.isLocal : isLocal // ignore: cast_nullable_to_non_nullable
as bool,actorType: freezed == actorType ? _self.actorType : actorType // ignore: cast_nullable_to_non_nullable
as String?,publicKey: null == publicKey ? _self.publicKey : publicKey // ignore: cast_nullable_to_non_nullable
as String,lastFetched: null == lastFetched ? _self.lastFetched : lastFetched // ignore: cast_nullable_to_non_nullable
as String,user: null == user ? _self.user : user // ignore: cast_nullable_to_non_nullable
as String,viewerBlock: freezed == viewerBlock ? _self.viewerBlock : viewerBlock // ignore: cast_nullable_to_non_nullable
as ViewerBlock?,
  ));
}

/// Create a copy of Actor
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
