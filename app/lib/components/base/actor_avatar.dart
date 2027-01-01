import 'package:cached_network_image/cached_network_image.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/util/image_cache.dart';

// ---------------------------------------------------------------------------
// Actor avatar — the single avatar widget for every surface that shows a
// person (bottom bar, profile header, trail card/list/panel, comments, summit
// logs, lists).
//
// Two properties matter and both used to be missing outside the profile
// screen:
//
//   * a load failure renders an explicit glyph. The inline call sites this
//     replaced wrote `onBackgroundImageError: (_, _) => FaIcon(...)`, but
//     that callback is an `ImageErrorListener` returning void — the icon was
//     built and thrown away, leaving a bare grey circle.
//   * every avatar goes through the image disk cache, online or not, so one
//     seen before also shows offline.
// ---------------------------------------------------------------------------

/// Test seam for the avatar image provider. `CachedNetworkImageProvider`'s
/// cache manager does real file/network I/O that never completes inside a
/// widget test's FakeAsync zone, so the load-failure regression tests inject
/// `NetworkImage.new` here to route the failure through the test HTTP client.
/// Null (always, in production) means [CachedNetworkImageProvider].
@visibleForTesting
ImageProvider Function(String url)? debugAvatarImageProviderFactory;

ImageProvider _avatarImage(String url) =>
    debugAvatarImageProviderFactory?.call(url) ??
    wandererImageProvider(url);

/// The signed-in user's avatar comes from the auth state, which knows about a
/// changed picture first; everyone else's from [imageUrl].
///
/// Takes the author's identity as loose parts rather than an [Actor] because
/// the trail card and list item are handed a `TrailSummary`, which for a
/// search result has only a flat avatar URL and never a real actor object.
/// Use the [ActorAvatar.fromActor] constructor where a full [Actor] is in
/// hand.
class ActorAvatar extends ConsumerWidget {
  /// The author's actor record id. Null when the author could not be
  /// resolved at all.
  final String? actorId;

  /// Absolute avatar URL, when the author's actor is known and has one.
  final String? imageUrl;

  /// Username seeding the remote initials fallback. Null suppresses that
  /// fallback in favour of the glyph — a local trail with an unresolved
  /// author has no meaningful seed, and "Unknown" would only be one more
  /// failing network fetch.
  final String? nameSeed;

  final double radius;

  /// Shown behind the image while it loads, and behind the glyph.
  final Color? backgroundColor;

  const ActorAvatar({
    super.key,
    required this.actorId,
    required this.imageUrl,
    required this.nameSeed,
    required this.radius,
    this.backgroundColor,
  });

  ActorAvatar.fromActor({
    super.key,
    Actor? actor,
    required this.radius,
    this.backgroundColor,
  }) : actorId = actor?.id,
      imageUrl = actor?.icon,
      nameSeed = actor?.preferredUsername;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _NetworkAvatar(
      url: _url(ref),
      isOnline: ref.watch(onlineStatusProvider),
      radius: radius,
      backgroundColor: backgroundColor ?? Colors.grey.shade300,
    );
  }

  String? _url(WidgetRef ref) {
    final authUser = ref.watch(authProvider).value;
    if (authUser != null && actorId != null && actorId == authUser.actorId) {
      return authUser.getFileUrl(authUser.serverUrl, authUser.avatar) ??
          _initialsUrl(authUser.preferredUsername);
    }

    if (imageUrl?.isNotEmpty == true) return imageUrl;

    // The initials fallback is gated on a resolved author: with no actorId
    // the display name is a placeholder ("Unknown"), and seeding the remote
    // service with it would just be one more network fetch that fails
    // wherever this matters most — offline, on a trail that has not synced.
    if (actorId != null && nameSeed?.isNotEmpty == true) {
      return _initialsUrl(nameSeed!);
    }

    return null;
  }

  static String _initialsUrl(String seed) =>
      'https://api.dicebear.com/7.x/initials/png?seed=$seed&backgroundType=gradientLinear';
}

/// The avatar image, or a plain circle with a person glyph actually painted
/// inside it when there is no [url] or it fails to load, via a `_failed` state
/// flag. `onBackgroundImageError` is an `ImageErrorListener` returning void, so
/// returning a widget from it — as every inline call site used to — draws
/// nothing at all.
class _NetworkAvatar extends StatefulWidget {
  final String? url;
  final bool isOnline;
  final double radius;
  final Color backgroundColor;

  const _NetworkAvatar({
    required this.url,
    required this.isOnline,
    required this.radius,
    required this.backgroundColor,
  });

  @override
  State<_NetworkAvatar> createState() => _NetworkAvatarState();
}

class _NetworkAvatarState extends State<_NetworkAvatar> {
  bool _failed = false;

  @override
  void didUpdateWidget(covariant _NetworkAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final backOnline = !oldWidget.isOnline && widget.isOnline;
    if (oldWidget.url != widget.url || backOnline) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    if (url == null || _failed) {
      return CircleAvatar(
        radius: widget.radius,
        backgroundColor: widget.backgroundColor,
        child: FaIcon(FontAwesomeIcons.user, size: widget.radius),
      );
    }

    return CircleAvatar(
      radius: widget.radius,
      backgroundColor: widget.backgroundColor,
      backgroundImage: _avatarImage(url),
      onBackgroundImageError: (_, _) {
        if (mounted) setState(() => _failed = true);
      },
    );
  }
}
