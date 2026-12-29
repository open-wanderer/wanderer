import 'package:flutter/material.dart';
import 'package:flutter_form_builder/flutter_form_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:form_builder_validators/form_builder_validators.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/components/base/wanderer_text_field.dart';
import 'package:wanderer/components/welcome/topography_background.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';

/// Requests a password reset email from the server selected for logging in.
/// The link in it opens the web, where the new password is set.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  final String? initialEmail;

  const ForgotPasswordScreen({super.key, this.initialEmail});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormBuilderState>();
  late String _email = widget.initialEmail ?? '';
  bool _sending = false;
  bool _sent = false;

  Future<void> _submit() async {
    if (_sending || !(_formKey.currentState?.saveAndValidate() ?? false)) {
      return;
    }
    setState(() {
      _email = (_formKey.currentState!.value['email'] as String).trim();
      _sending = true;
    });
    try {
      await ref.read(apiProvider).post('/auth/reset', data: {'email': _email});
      if (mounted) setState(() => _sent = true);
    } catch (_) {
      if (!mounted) return;
      ref
          .read(toastProvider.notifier)
          .add(
            ToastMessage(
              type: ToastType.error,
              icon: FontAwesomeIcons.circleExclamation,
              text: AppLocalizations.of(context)!.forgot_password_error,
            ),
          );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final server = ref
        .read(apiProvider.notifier)
        .serverUrl
        .replaceFirst(RegExp(r'^https?://'), '');

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: TopographyBackground()),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(32),
              child: Column(
                spacing: 12,
                children: [
                  SvgPicture.asset(
                    'assets/svgs/logo_text_twoline_${theme.brightness.name}.svg',
                    semanticsLabel: 'wanderer logo with text',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _sent
                        ? l10n.forgot_password_sent_title
                        : l10n.forgot_password,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (_sent)
                    ..._confirmation(l10n, theme, server)
                  else
                    ..._form(l10n, theme, server),
                ],
              ),
            ),
          ),
          SafeArea(
            child: IconButton(
              icon: const BackButtonIcon(),
              onPressed: () => context.pop(),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _form(AppLocalizations l10n, ThemeData theme, String server) => [
    Text(l10n.forgot_password_text, textAlign: TextAlign.center),
    Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 8,
      children: [
        const FaIcon(FontAwesomeIcons.server, size: 14),
        Flexible(
          child: Text(
            server,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    ),
    FormBuilder(
      key: _formKey,
      autovalidateMode: AutovalidateMode.onUnfocus,
      child: WandererTextField(
        name: 'email',
        label: l10n.email,
        initialValue: _email,
        disabled: _sending,
        autofillHints: const [AutofillHints.email],
        keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        validator: (value) => FormBuilderValidators.compose([
          FormBuilderValidators.required(),
          FormBuilderValidators.email(),
        ])(value?.trim()),
      ),
    ),
    WandererButton(
      primary: true,
      large: true,
      loading: _sending,
      onPressed: _submit,
      child: Text(l10n.forgot_password_send),
    ),
  ];

  List<Widget> _confirmation(
    AppLocalizations l10n,
    ThemeData theme,
    String server,
  ) => [
    Text(
      l10n.forgot_password_sent_text(_email, server),
      textAlign: TextAlign.center,
    ),
    Text(
      l10n.forgot_password_sent_hint,
      textAlign: TextAlign.center,
      style: theme.textTheme.bodySmall,
    ),
    const SizedBox(height: 4),
    WandererButton(
      primary: true,
      large: true,
      onPressed: () => context.pop(),
      child: Text(l10n.back_to_login),
    ),
    TextButton(
      onPressed: () => setState(() => _sent = false),
      child: Text(l10n.forgot_password_other_address),
    ),
  ];
}
