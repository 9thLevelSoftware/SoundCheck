import 'package:dartz/dartz.dart' show Either;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/failures.dart';
import '../../../core/providers/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/utils/validators.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/error_state_widget.dart';
import '../../auth/data/social_auth_service.dart';
import '../data/account_repository.dart';
import 'providers/profile_providers.dart';

final socialAuthServiceProvider = Provider<SocialAuthService>(
  (ref) => SocialAuthService(dioClient: ref.watch(dioClientProvider)),
);

const _providerNames = {'google': 'Google', 'apple': 'Apple'};

void _show(BuildContext context, String message, {bool isError = false}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: isError ? AppTheme.error : null,
    ),
  );
}

/// Email, password and linked sign-ins.
class AccountSecurityScreen extends ConsumerStatefulWidget {
  const AccountSecurityScreen({super.key});

  @override
  ConsumerState<AccountSecurityScreen> createState() =>
      _AccountSecurityScreenState();
}

class _AccountSecurityScreenState extends ConsumerState<AccountSecurityScreen> {
  bool _busy = false;

  Future<void> _link(String provider) async {
    final name = _providerNames[provider]!;
    setState(() => _busy = true);
    try {
      final service = ref.read(socialAuthServiceProvider);
      if (provider == 'apple') {
        await service.linkApple();
      } else if (!await service.linkGoogle()) {
        return;
      }
      if (mounted) _show(context, 'You can now sign in with $name');
    } on Failure catch (failure) {
      if (mounted) _show(context, failure.message, isError: true);
    } catch (error) {
      // The Apple SDK reports a cancelled sheet as an error.
      if (mounted && !error.toString().toLowerCase().contains('cancel')) {
        _show(context, 'Could not link $name. Try again.', isError: true);
      }
    } finally {
      ref.invalidate(accountSettingsProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlink(String provider) async {
    final name = _providerNames[provider]!;
    final password = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(providerName: name),
    );
    if (password == null || !mounted) return;
    setState(() => _busy = true);
    final result = await ref
        .read(accountRepositoryProvider)
        .unlinkProvider(provider, password);
    ref.invalidate(accountSettingsProvider);
    if (!mounted) return;
    setState(() => _busy = false);
    result.fold(
      (failure) => _show(context, failure.message, isError: true),
      (_) => _show(context, '$name is no longer linked'),
    );
  }

  Widget _providerTile(String provider, AccountSettings settings) {
    final name = _providerNames[provider]!;
    final linked = settings.linkedProviders.contains(provider);
    return ListTile(
      leading: Icon(provider == 'apple' ? Icons.apple : Icons.g_mobiledata),
      title: Text(name),
      subtitle: Text(linked ? 'Linked' : 'Not linked'),
      trailing: TextButton(
        onPressed: _busy
            ? null
            : () => linked ? _unlink(provider) : _link(provider),
        child: Text(linked ? 'Unlink' : 'Link'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(accountSettingsProvider);
    final email = ref.watch(authStateProvider).value?.email;
    final usable = {
      if (supportsGoogleSignIn) 'google',
      if (supportsAppleSignIn) 'apple',
    };

    return _SecurityScaffold(
      title: 'Sign-in and security',
      child: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.email_outlined),
            title: const Text('Email'),
            subtitle: email == null ? null : Text(email),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/profile/settings/security/email'),
          ),
          ListTile(
            leading: const Icon(Icons.password),
            title: const Text('Change password'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/profile/settings/security/password'),
          ),
          const Divider(),
          ...settings.when(
            loading: () => const [Center(child: CircularProgressIndicator())],
            error: (error, stack) => [
              ErrorStateWidget(
                error: error,
                stackTrace: stack,
                onRetry: () => ref.invalidate(accountSettingsProvider),
              ),
            ],
            data: (value) => [
              for (final provider in _providerNames.keys)
                if (value.linkedProviders.contains(provider) ||
                    (value.availableProviders.contains(provider) &&
                        usable.contains(provider)))
                  _providerTile(provider, value),
            ],
          ),
        ],
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.providerName});

  final String providerName;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Unlink ${widget.providerName}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'You will sign in with your email and password from now on. '
            'If you never set a password, use "Forgot password?" on the '
            'sign-in screen first.',
          ),
          const SizedBox(height: AppTheme.spacing16),
          TextField(
            controller: _controller,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: const InputDecoration(labelText: 'Password'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () {
            if (_controller.text.isNotEmpty) {
              Navigator.of(context).pop(_controller.text);
            }
          },
          child: const Text('Unlink'),
        ),
      ],
    );
  }
}

/// Change the account email with a code sent to the new address.
class ChangeEmailScreen extends ConsumerStatefulWidget {
  const ChangeEmailScreen({super.key});

  @override
  ConsumerState<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends ConsumerState<ChangeEmailScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<bool> _run(Future<Either<Failure, void>> Function() action) async {
    setState(() => _busy = true);
    final result = await action();
    if (!mounted) return false;
    setState(() => _busy = false);
    return result.fold((failure) {
      _show(context, failure.message, isError: true);
      return false;
    }, (_) => true);
  }

  Future<void> _sendCode() async {
    if (!_formKey.currentState!.validate()) return;
    final sent = await _run(
      () => ref
          .read(accountRepositoryProvider)
          .requestEmailChange(
            newEmail: _email.text.trim(),
            password: _password.text,
          ),
    );
    if (sent) {
      _code.clear();
      setState(() => _codeSent = true);
    }
  }

  Future<void> _confirm() async {
    if (!_formKey.currentState!.validate()) return;
    final confirmed = await _run(
      () => ref.read(accountRepositoryProvider).confirmEmailChange(_code.text),
    );
    if (!confirmed) return;
    await ref.read(authStateProvider.notifier).refreshUser();
    if (!mounted) return;
    _show(context, 'Your email is now ${_email.text.trim()}');
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    return _SecurityScaffold(
      title: 'Change email',
      child: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppTheme.spacing24),
          children: _codeSent
              ? [
                  Text(
                    'If ${_email.text.trim()} can be used, we sent a 6-digit '
                    'code to it. Enter it here within 15 minutes.',
                  ),
                  const SizedBox(height: AppTheme.spacing16),
                  TextFormField(
                    key: const ValueKey('code'),
                    controller: _code,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(labelText: 'Code'),
                    validator: (value) => (value ?? '').length == 6
                        ? null
                        : 'Enter the 6 digits from the email',
                  ),
                  const SizedBox(height: AppTheme.spacing16),
                  NeonGradientButton(
                    onPressed: _busy ? null : _confirm,
                    label: 'Confirm',
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _codeSent = false),
                    child: const Text('Use a different address or resend'),
                  ),
                ]
              : [
                  TextFormField(
                    key: const ValueKey('email'),
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'New email'),
                    validator: (value) => Validators.email(value?.trim()),
                  ),
                  const SizedBox(height: AppTheme.spacing16),
                  _PasswordField(
                    key: const ValueKey('password'),
                    controller: _password,
                    label: 'Your password',
                    autofillHint: AutofillHints.password,
                    helper: 'No password yet? Set one with "Forgot password?"',
                    validator: _required,
                  ),
                  const SizedBox(height: AppTheme.spacing24),
                  NeonGradientButton(
                    onPressed: _busy ? null : _sendCode,
                    label: 'Send code',
                  ),
                ],
        ),
      ),
    );
  }
}

class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    final result = await ref
        .read(accountRepositoryProvider)
        .changePassword(
          currentPassword: _current.text,
          newPassword: _next.text,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    result.fold((failure) => _show(context, failure.message, isError: true), (
      _,
    ) {
      _show(context, 'Password changed. Your other devices are signed out.');
      context.pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    return _SecurityScaffold(
      title: 'Change password',
      child: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppTheme.spacing24),
          children: [
            _PasswordField(
              controller: _current,
              label: 'Current password',
              autofillHint: AutofillHints.password,
              helper: 'No password yet? Set one with "Forgot password?"',
              validator: _required,
            ),
            const SizedBox(height: AppTheme.spacing16),
            _PasswordField(
              controller: _next,
              label: 'New password',
              autofillHint: AutofillHints.newPassword,
              validator: Validators.password,
            ),
            const SizedBox(height: AppTheme.spacing16),
            _PasswordField(
              controller: _repeat,
              label: 'New password again',
              autofillHint: AutofillHints.newPassword,
              validator: (value) =>
                  value == _next.text ? null : 'The passwords are different',
            ),
            const SizedBox(height: AppTheme.spacing24),
            NeonGradientButton(
              onPressed: _busy ? null : _save,
              label: 'Change password',
            ),
          ],
        ),
      ),
    );
  }
}

String? _required(String? value) =>
    (value ?? '').isEmpty ? 'Enter your password' : null;

class _PasswordField extends StatelessWidget {
  const _PasswordField({
    required this.controller,
    required this.label,
    required this.autofillHint,
    required this.validator,
    super.key,
    this.helper,
  });

  final TextEditingController controller;
  final String label;
  final String autofillHint;
  final String? helper;
  final FormFieldValidator<String> validator;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    obscureText: true,
    autofillHints: [autofillHint],
    decoration: InputDecoration(labelText: label, helperText: helper),
    validator: validator,
  );
}

class _SecurityScaffold extends StatelessWidget {
  const _SecurityScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(backgroundColor: Colors.transparent, title: Text(title)),
    body: BrandGradientBackground(
      heroAsset: AppTheme.profileBackdropAsset,
      heroOpacity: 0.24,
      child: child,
    ),
  );
}
