import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/provider/remote_record_provider.dart';

/// Opens a trail or list that another instance listed.
///
/// Its id belongs to that instance, while the detail screens and everything
/// they open work with the id of the copy stored on this server. This screen
/// looks that id up and hands it to [builder].
class RemoteRecordScreen extends ConsumerWidget {
  /// `trail` or `list`.
  final String collection;
  final String id;
  final String handle;
  final Widget Function(String id) builder;

  const RemoteRecordScreen({
    super.key,
    required this.collection,
    required this.id,
    required this.handle,
    required this.builder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resolved = ref.watch(remoteRecordIdProvider(collection, id, handle));
    final localId = resolved.value;
    if (localId != null) return builder(localId);
    return Scaffold(
      appBar: AppBar(),
      body: resolved.hasError
          ? WandererError(err: resolved.error!)
          : const Center(child: CircularProgressIndicator()),
    );
  }
}
