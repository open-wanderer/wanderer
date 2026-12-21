import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/components/welcome/oauth_provider_buttons.dart';
import 'package:wanderer/components/welcome/server_compatibility_alert.dart';
import 'package:wanderer/components/welcome/server_selctor.dart';
import 'package:wanderer/components/welcome/topography_background.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/auth_methods_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/router_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/welcome/server_selection_provider.dart';

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverSelection = ref.watch(serverSelectionProvider);
    final authState = ref.watch(authProvider);
    final isServerIncompatible = ref.watch(selectedServerIncompatibleProvider);
    final canSignIn =
        serverSelection.value?.selectedServer != null && !isServerIncompatible;

    final router = ref.watch(routerProvider);

    final serverUrl = serverSelection.value?.selectedServer?.url;
    // Hidden only once the server says so: an older server without the flag,
    // or a failed fetch, keeps the button.
    final signupDisabled =
        serverUrl != null &&
        (ref.watch(authMethodsProvider(serverUrl)).value?.signupDisabled ??
            false);

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: TopographyBackground()),

          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32.0),
                    // The free space of a tall screen is split into four equal
                    // gaps by `spaceBetween`: one above the logo and three
                    // below the title, so the sign-in controls stay at the
                    // bottom. A short screen has none and scrolls. The
                    // layout is not measured with `IntrinsicHeight`, because
                    // a list tile reports a height that is too small at large
                    // text sizes.
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const SizedBox.shrink(),
                        Column(
                          children: [
                            SvgPicture.asset(
                              "assets/svgs/logo_text_${Theme.of(context).brightness.name}.svg",
                              semanticsLabel: 'wanderer logo',
                              height: 80,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              "${AppLocalizations.of(context)!.welcome_to} wanderer",
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: -0.5,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox.shrink(),
                        const SizedBox.shrink(),
                        Column(
                          children: [
                            ServerSelector(),
                            if (isServerIncompatible) ...[
                              const SizedBox(height: 12),
                              const ServerCompatibilityAlert(),
                            ],
                            const SizedBox(height: 24),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                WandererButton(
                                  onPressed: authState.isLoading
                                      ? null
                                      : () => {router.push('/login')},
                                  primary: true,
                                  disabled: !canSignIn,
                                  child: Text(
                                    AppLocalizations.of(context)!.login,
                                  ),
                                ),
                                if (!signupDisabled) ...[
                                  const SizedBox(height: 12),
                                  WandererButton(
                                    onPressed: authState.isLoading
                                        ? null
                                        : () => {router.push('/register')},
                                    secondary: true,
                                    disabled: !canSignIn,
                                    child: Text(
                                      AppLocalizations.of(context)!.register,
                                    ),
                                  ),
                                ],
                                if (serverSelection.value?.selectedServer !=
                                    null)
                                  OAuthProviderButtons(
                                    serverUrl: serverSelection
                                        .value!
                                        .selectedServer!
                                        .url,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 32),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
