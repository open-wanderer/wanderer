import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wanderer/components/base/mention_suggestions.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/util/mentions.dart';

/// Replaces opening a link in the browser in widget tests. Always null in
/// production.
@visibleForTesting
Future<bool> Function(Uri uri)? debugOpenExternalLink;

/// Formatted text written by a user: a comment, description or bio. Mentions
/// open the profile in the app, all other links the browser.
class UserHtml extends ConsumerWidget {
  final String data;

  /// Who wrote the text. Mentions without a domain and relative links refer to
  /// their server.
  final Actor? author;

  final Map<String, Style> style;

  const UserHtml({
    super.key,
    required this.data,
    required this.author,
    this.style = const {},
  });

  String? get _remoteDomain {
    final author = this.author;
    if (author == null || author.isLocal) return null;
    return author.domain;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Html(
      data: data,
      style: {
        ...style,
        'a.mention': Style(
          backgroundColor: mentionBackground(theme),
          color: theme.colorScheme.onSurface,
          textDecoration: TextDecoration.none,
        ),
      },
      onLinkTap: (url, attributes, _) {
        if (url != null) _open(context, ref, url, attributes['class']);
      },
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    String href,
    String? cssClass,
  ) async {
    final handle = profileHandleFromLink(
      href,
      cssClass: cssClass,
      contentDomain: _remoteDomain,
    );
    if (handle != null) {
      context.push('/profile/${Uri.encodeComponent(handle)}');
      return;
    }

    var uri = Uri.tryParse(href);
    if (uri == null) return;
    if (!uri.hasScheme) {
      final domain = _remoteDomain;
      final server = domain == null
          ? ref.read(apiProvider.notifier).serverUrl
          : 'https://$domain';
      uri = Uri.tryParse(server)?.resolveUri(uri);
    }
    // Others could start any app.
    if (uri == null ||
        !const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
      return;
    }
    try {
      await (debugOpenExternalLink?.call(uri) ??
          launchUrl(uri, mode: LaunchMode.externalApplication));
    } on PlatformException {
      // No app can open it.
    }
  }
}
