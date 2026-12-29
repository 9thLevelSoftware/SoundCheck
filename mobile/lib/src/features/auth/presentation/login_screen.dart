import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/providers/providers.dart';
import '../../../core/error/failures.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/utils/validators.dart';
import '../../../shared/utils/haptic_feedback.dart';
import '../data/social_auth_service.dart';
import 'legal_notice.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({
    super.key,
    this.socialAuthService,
    this.supportsAppleSignIn,
  });

  final SocialAuthService? socialAuthService;
  final bool? supportsAppleSignIn;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  SocialAuthService? _socialAuthService;
  bool _isLoading = false;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _initSocialAuth();
  }

  void _initSocialAuth() {
    final injectedService = widget.socialAuthService;
    if (injectedService != null) {
      _socialAuthService = injectedService;
      return;
    }

    final dioClient = ref.read(dioClientProvider);
    _socialAuthService = SocialAuthService(dioClient: dioClient);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    if (!_formKey.currentState!.validate()) {
      await HapticFeedbackUtil.errorVibration();
      return;
    }

    await HapticFeedbackUtil.mediumImpact();
    setState(() => _isLoading = true);

    await ref
        .read(authStateProvider.notifier)
        .login(_emailController.text.trim(), _passwordController.text);

    if (!mounted) return;

    // Check the state for errors (AsyncValue.guard stores errors in state)
    final authState = ref.read(authStateProvider);
    authState.whenOrNull(
      error: (error, stackTrace) async {
        await HapticFeedbackUtil.errorVibration();

        // Extract error message - Failure objects have a message property
        String errorMessage = 'Login failed';

        if (error is AuthFailure) {
          errorMessage = 'Invalid email or password';
        } else if (error is NetworkFailure) {
          errorMessage = error.message;
        } else if (error is Failure) {
          errorMessage = error.message;
        } else {
          final errorString = error.toString();
          if (errorString.contains('401') ||
              errorString.contains('Invalid') ||
              errorString.contains('invalid')) {
            errorMessage = 'Invalid email or password';
          } else if (errorString.contains('network') ||
              errorString.contains('connection')) {
            errorMessage = 'Network error. Please check your connection.';
          } else if (errorString.contains('timeout')) {
            errorMessage = 'Request timed out. Please try again.';
          }
        }

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMessage),
            backgroundColor: AppTheme.error,
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        );
      },
      data: (user) async {
        if (user != null) {
          await HapticFeedbackUtil.successVibration();
          // Navigation is handled by the router redirecting based on auth state
        }
      },
    );

    setState(() => _isLoading = false);
  }

  /// Converts social auth exceptions to user-friendly error messages.
  String _getSocialAuthErrorMessage(dynamic error) {
    if (error is ConflictFailure) return error.message;
    final errorString = error.toString().toLowerCase();
    if (errorString.contains('canceled') || errorString.contains('cancelled')) {
      return 'Sign-in was cancelled';
    } else if (errorString.contains('network')) {
      return 'Network error. Please check your connection.';
    } else if (errorString.contains('popup_closed') ||
        errorString.contains('user_cancelled')) {
      return 'Sign-in was cancelled';
    }
    return 'Sign-in failed. Please try again.';
  }

  Future<void> _handleGoogleSignIn() async {
    await HapticFeedbackUtil.mediumImpact();
    setState(() => _isLoading = true);

    try {
      final service = _socialAuthService;
      final user = service == null
          ? null
          : await ref
                .read(authStateProvider.notifier)
                .signInWithGoogle(service);
      if (!mounted) return;

      if (user != null) {
        await HapticFeedbackUtil.successVibration();
        if (!mounted) return;
        // SEC-060: Use generic success message — do not display user
        // email in UI SnackBars to avoid PII leakage on shared screens.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Signed in with Google successfully'),
            backgroundColor: AppTheme.success,
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      await HapticFeedbackUtil.errorVibration();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_getSocialAuthErrorMessage(e)),
          backgroundColor: AppTheme.error,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleAppleSignIn() async {
    await HapticFeedbackUtil.mediumImpact();
    setState(() => _isLoading = true);

    try {
      final service = _socialAuthService;
      final user = service == null
          ? null
          : await ref.read(authStateProvider.notifier).signInWithApple(service);
      if (!mounted) return;

      if (user != null) {
        await HapticFeedbackUtil.successVibration();
        if (!mounted) return;
        // SEC-060: Use generic success message — do not display user
        // email in UI SnackBars to avoid PII leakage on shared screens.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Signed in with Apple successfully'),
            backgroundColor: AppTheme.success,
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      await HapticFeedbackUtil.errorVibration();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_getSocialAuthErrorMessage(e)),
          backgroundColor: AppTheme.error,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final providers = ref.watch(socialProvidersProvider);
    // Without an answer, offer both: hiding them could lock someone out.
    final available =
        providers.value ??
        (providers.hasError ? const {'google', 'apple'} : const <String>{});
    final showApple =
        available.contains('apple') &&
        (widget.supportsAppleSignIn ?? supportsAppleSignIn);
    final showGoogle = available.contains('google') && supportsGoogleSignIn;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      resizeToAvoidBottomInset: true,
      body: BrandGradientBackground(
        heroAsset: AppTheme.authBackdropAsset,
        heroOpacity: 0.54,
        heroAlignment: Alignment.topCenter,
        child: Stack(
          children: [
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppTheme.spacing24),
                  child: Form(
                    key: _formKey,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const BrandLogoImage(height: 118),
                        const SizedBox(height: AppTheme.spacing20),

                        Text.rich(
                          const TextSpan(
                            children: [
                              TextSpan(text: 'Live music.\n'),
                              TextSpan(
                                text: 'Real connection.',
                                style: TextStyle(color: AppTheme.neonCyan),
                              ),
                            ],
                          ),
                          style: Theme.of(context).textTheme.displaySmall
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                height: 1.05,
                              ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: AppTheme.spacing8),
                        Text(
                          'Check in. Share the moment. Relive every beat.',
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(color: AppTheme.brushedSilver),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: AppTheme.spacing32),

                        // Email Field
                        TextFormField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: 'Email',
                            hintText: 'name@example.com',
                            prefixIcon: const Icon(Icons.email_outlined),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          validator: Validators.email,
                          enabled: !_isLoading,
                        ),
                        const SizedBox(height: AppTheme.spacing16),

                        // Password Field
                        TextFormField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          autofillHints: const [AutofillHints.password],
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _handleLogin(),
                          decoration: InputDecoration(
                            labelText: 'Password',
                            hintText: 'Enter your password',
                            prefixIcon: const Icon(Icons.lock_outlined),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              tooltip: 'Toggle password visibility',
                              onPressed: () async {
                                await HapticFeedbackUtil.selectionClick();
                                setState(
                                  () => _obscurePassword = !_obscurePassword,
                                );
                              },
                            ),
                          ),
                          validator: Validators.password,
                          enabled: !_isLoading,
                        ),

                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () {
                              if (mounted) {
                                context.push('/forgot-password');
                              }
                            },
                            child: const Text(
                              'Forgot password?',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ),
                        ),

                        const SizedBox(height: AppTheme.spacing24),

                        NeonGradientButton(
                          onPressed: _isLoading ? null : _handleLogin,
                          label: 'Login',
                        ),

                        const SizedBox(height: AppTheme.spacing32),

                        if (showApple || showGoogle) ...[
                          // Divider
                          Row(
                            children: [
                              const Expanded(child: Divider()),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Text(
                                  'OR',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppTheme.textSecondary),
                                ),
                              ),
                              const Expanded(child: Divider()),
                            ],
                          ),

                          const SizedBox(height: AppTheme.spacing24),

                          // Social Login Buttons
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (showApple) ...[
                                _SocialLoginButton(
                                  icon: Icons.apple,
                                  onTap: _isLoading ? null : _handleAppleSignIn,
                                ),
                                if (showGoogle) const SizedBox(width: 24),
                              ],
                              if (showGoogle)
                                _SocialLoginButton(
                                  icon: Icons.g_mobiledata, // Google icon
                                  onTap: _isLoading
                                      ? null
                                      : _handleGoogleSignIn,
                                ),
                            ],
                          ),
                          const SizedBox(height: AppTheme.spacing16),
                          // The first sign-in this way creates the account
                          const LegalNotice(
                            action: 'signing in with Google or Apple',
                          ),
                        ],

                        const SizedBox(height: AppTheme.spacing32),

                        // Register Link
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              "Don't have an account? ",
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                            TextButton(
                              onPressed: () async {
                                await HapticFeedbackUtil.lightImpact();
                                if (context.mounted) {
                                  // Clear stack prevents back button to login
                                  context.push('/register');
                                }
                              },
                              child: const Text(
                                'Sign Up',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Loading Overlay
            if (_isLoading)
              Container(
                color: Colors.black.withValues(alpha: 0.3),
                child: const Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}

class _SocialLoginButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;

  const _SocialLoginButton({required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    final isEnabled = onTap != null;
    return Semantics(
      label: icon == Icons.apple ? 'Sign in with Apple' : 'Sign in with Google',
      button: true,
      enabled: isEnabled,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(50),
        child: Opacity(
          opacity: isEnabled ? 1.0 : 0.5,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border.all(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 28, color: AppTheme.textPrimary),
          ),
        ),
      ),
    );
  }
}
