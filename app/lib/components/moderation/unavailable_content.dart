import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/base/wanderer_empty_state.dart';

/// Whether [error] is the server's answer for content of a suspended account:
/// 403 with the code `suspended` under `data.content`.
bool isSuspendedContent(Object error) {
  if (error is! DioException || error.response?.statusCode != 403) return false;
  final body = error.response?.data;
  final data = body is Map ? body['data'] : null;
  final content = data is Map ? data['content'] : null;
  return content is Map && content['code'] == 'suspended';
}

/// A calm full screen for an account or content that is suspended, with a way
/// back. Nothing on it acts on the account.
class UnavailableContentScreen extends StatelessWidget {
  final String title;

  /// The line under the title. Left out when empty.
  final String body;

  /// The handle of the account, shown above the title. Left out when null.
  final String? handle;

  const UnavailableContentScreen({
    super.key,
    required this.title,
    this.body = '',
    this.handle,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: WandererEmptyState(
        icon: FontAwesomeIcons.userSlash,
        title: title,
        body: body,
        caption: handle,
      ),
    );
  }
}
