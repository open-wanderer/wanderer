import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_search_provider.dart';
import 'package:wanderer/provider/list/own_lists_provider.dart';
import 'package:wanderer/provider/profile/profile_counts_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_lists_provider.dart';
import 'package:wanderer/provider/profile/profile_trails_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';
import 'package:wanderer/util/list/form_data.dart';
import 'package:wanderer/util/share/trail_access.dart';

part 'list_save_provider.g.dart';

/// Creates, updates and deletes lists, and refreshes every view that shows
/// them. All methods throw when the server refuses the change.
@Riverpod(keepAlive: true)
class ListSave extends _$ListSave {
  /// The search index takes a moment to pick up a change.
  static const _indexDelay = Duration(seconds: 2);

  Timer? _indexed;

  @override
  void build() {
    ref.onDispose(() => _indexed?.cancel());
  }

  Future<WandererList> create({
    required String author,
    required String name,
    required String description,
    required bool public,
    required List<String> trails,
    File? image,
  }) async {
    final response = await ref
        .read(apiProvider)
        .put(
          '/list/form',
          data: await listFormData(
            author: author,
            name: name,
            description: description,
            public: public,
            trails: trails,
            newImage: image,
          ),
        );
    ref.invalidate(ownListsProvider);
    _refresh();
    return WandererList.fromJson(response.data);
  }

  /// Adds the trail [trailId] to the end of the list [id] or takes it out,
  /// without touching the other trails.
  Future<WandererList> setTrail(
    String id,
    String trailId, {
    required bool included,
  }) async {
    final response = await ref
        .read(apiProvider)
        .post('/list/$id', data: {included ? 'trails+' : 'trails-': trailId});
    ref.invalidate(listProvider(id));
    _refresh();
    return WandererList.fromJson(response.data);
  }

  /// [trails] is null when they did not change.
  Future<void> updateList(
    String id, {
    required String name,
    required String description,
    required bool public,
    List<String>? trails,
    File? newImage,
    bool removeImage = false,
  }) async {
    await ref
        .read(apiProvider)
        .post(
          '/list/form/$id',
          data: await listFormData(
            id: id,
            name: name,
            description: description,
            public: public,
            trails: trails,
            newImage: newImage,
            removeImage: removeImage,
          ),
        );
    ref.invalidate(listProvider(id));
    _refresh();
  }

  /// Leaves [listProvider] alone: the page of the deleted list may still be
  /// on screen while it closes.
  Future<void> delete(String id) async {
    await ref.read(apiProvider).delete('/list/$id');
    _refresh();
  }

  /// Makes the user's own trails with these [ids] public.
  Future<void> publishTrails(Iterable<String> ids) async {
    final api = ref.read(apiProvider);
    try {
      for (final id in ids) {
        await api.post(
          '/trail/form/$id',
          data: FormData.fromMap({'id': id, 'public': 'true'}),
        );
        ref.invalidate(trailProvider(id));
      }
    } finally {
      final username = ref.read(authProvider).value?.preferredUsername;
      if (username != null) {
        ref.invalidate(profileTrailsProvider('@$username'));
      }
    }
  }

  /// Lets the people in [missing] view the trails they are missing.
  Future<void> shareTrails(List<MissingAccess> missing) async {
    try {
      await grantMissingAccess(ref.read(apiProvider), missing);
    } finally {
      for (final trailId in {for (final entry in missing) entry.trailId}) {
        ref.invalidate(trailProvider(trailId));
      }
    }
  }

  void _refresh() {
    final username = ref.read(authProvider).value?.preferredUsername;
    ref.invalidate(profileCountsProvider);
    if (username != null) ref.invalidate(profileFeedProvider('@$username'));

    void refreshSearched() {
      ref.invalidate(listSearchProvider);
      if (username != null) ref.invalidate(profileListsProvider('@$username'));
    }

    refreshSearched();
    _indexed?.cancel();
    _indexed = Timer(_indexDelay, refreshSearched);
  }
}
