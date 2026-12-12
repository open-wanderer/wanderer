import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/components/base/wanderer_offline_banner.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/online_status_provider.dart';

/// Offline banner shown at the top of the settings sub-screens that need the
/// instance. The screens below it stay browsable.
class SettingsOfflineBanner extends ConsumerWidget {
  const SettingsOfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(onlineStatusProvider);
    if (isOnline) return const SizedBox.shrink();

    return WandererOfflineBanner(
      message: AppLocalizations.of(context)!.offline_settings_banner,
    );
  }
}
