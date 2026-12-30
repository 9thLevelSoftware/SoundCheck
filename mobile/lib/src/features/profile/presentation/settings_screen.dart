import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'settings_provider.dart';
import 'providers/profile_providers.dart';
import '../../../core/services/log_service.dart';
import '../../../core/services/usage_data_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/providers/providers.dart';
import '../../../core/utils/app_info.dart';
import '../../../shared/utils/open_link.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/error_state_widget.dart';

/// When the account is due to be deleted, or null if no deletion is pending.
final pendingDeletionProvider = FutureProvider.autoDispose<DateTime?>((
  ref,
) async {
  final result = await ref.watch(accountRepositoryProvider).getDeletionStatus();
  return result.fold((_) => null, (request) {
    if (request?['status'] != 'pending') return null;
    return DateTime.tryParse(
      request?['scheduledFor'] as String? ?? '',
    )?.toLocal();
  });
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _exportData(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await ref
          .read(profileRepositoryProvider)
          .downloadDataExport();
      final path = result.fold(
        (failure) => throw failure,
        (filePath) => filePath,
      );
      await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
    } catch (error) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not export your data')),
      );
    }
  }

  Future<void> _cancelDeletion(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await ref.read(accountRepositoryProvider).cancelDeletion();
    ref.invalidate(pendingDeletionProvider);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.isRight()
              ? 'Your account will not be deleted'
              : 'Could not cancel the deletion. Please try again.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notificationSettings = ref.watch(notificationSettingsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        elevation: 0,
        backgroundColor: Colors.transparent,
      ),
      body: BrandGradientBackground(
        heroAsset: AppTheme.profileBackdropAsset,
        heroOpacity: 0.24,
        child: notificationSettings.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, stack) => RefreshIndicator(
            onRefresh: () async => ref.invalidate(notificationSettingsProvider),
            child: ListView(
              children: [
                ErrorStateWidget(
                  error: err,
                  stackTrace: stack,
                  onRetry: () => ref.invalidate(notificationSettingsProvider),
                ),
              ],
            ),
          ),
          data: (pushEnabled) {
            return ListView(
              children: [
                // Appearance Section
                const _SectionHeader(title: 'Appearance'),
                const _SettingsTile(
                  title: 'Theme',
                  subtitle: 'Dark',
                  leading: Icon(Icons.palette_outlined),
                  trailing: Text(
                    'Dark',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
                const Divider(),

                // Notifications Section
                const _SectionHeader(title: 'Notifications'),
                _SettingsTile(
                  title: 'Push Notifications',
                  subtitle: 'Alerts for check-ins, badges, and followers',
                  leading: const Icon(Icons.notifications_outlined),
                  trailing: Switch(
                    value: pushEnabled,
                    onChanged: (value) async {
                      try {
                        await ref
                            .read(notificationSettingsProvider.notifier)
                            .setPushNotifications(value);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Could not update push notifications',
                              ),
                            ),
                          );
                        }
                      }
                    },
                  ),
                ),
                const Divider(),

                if (ref.watch(accountSettingsProvider).value?.isAdmin ??
                    false) ...[
                  const _SectionHeader(title: 'Admin'),
                  _SettingsTile(
                    title: 'Moderation',
                    subtitle: 'Reported content and ownership claims',
                    leading: const Icon(Icons.shield_outlined),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/profile/settings/admin'),
                  ),
                  const Divider(),
                ],

                // Privacy Section
                const _SectionHeader(title: 'Privacy & Legal'),
                _SettingsTile(
                  title: 'Download my data',
                  subtitle: 'Export a copy of your SoundCheck data',
                  leading: const Icon(Icons.download_outlined),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _exportData(context, ref),
                ),
                _SettingsTile(
                  title: 'Share usage and crash data',
                  subtitle: 'From this phone, to help us fix problems',
                  leading: const Icon(Icons.bar_chart),
                  trailing: Switch(
                    value: ref.watch(usageDataSharingProvider).value ?? false,
                    onChanged: (value) async {
                      try {
                        await ref
                            .read(usageDataSharingProvider.notifier)
                            .setEnabled(value);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Something went wrong. Restart the app to '
                                'apply your choice.',
                              ),
                            ),
                          );
                        }
                      }
                    },
                  ),
                ),
                _SettingsTile(
                  title: 'Privacy Policy',
                  leading: const Icon(Icons.privacy_tip_outlined),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    openLink(context, 'https://getsoundcheck.app/privacy');
                  },
                ),
                _SettingsTile(
                  title: 'Terms of Service',
                  leading: const Icon(Icons.description_outlined),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    openLink(context, 'https://getsoundcheck.app/terms');
                  },
                ),
                _SettingsTile(
                  title: 'Blocked Users',
                  subtitle: 'Manage blocked users',
                  leading: const Icon(Icons.block),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/profile/settings/blocked-users'),
                ),
                _SettingsTile(
                  title: 'My Claims',
                  subtitle: 'View your venue and band claims',
                  leading: const Icon(Icons.verified_outlined),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/profile/settings/my-claims'),
                ),
                const Divider(),

                // About Section
                const _SectionHeader(title: 'About'),
                _SettingsTile(
                  title: 'About SoundCheck',
                  subtitle: 'Version ${AppInfo.version}',
                  leading: const Icon(Icons.info_outline),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    showAboutDialog(
                      context: context,
                      applicationName: 'SoundCheck',
                      applicationVersion: AppInfo.version,
                      applicationIcon: const Icon(
                        Icons.music_note,
                        size: 48,
                        color: AppTheme.primary,
                      ),
                      children: [
                        const Text(
                          'Check in at live shows. Track your concert history. '
                          'Share the moment with friends.',
                        ),
                      ],
                    );
                  },
                ),
                _SettingsTile(
                  title: 'Contact Support',
                  leading: const Icon(Icons.support_agent_outlined),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    openLink(context, 'mailto:support@getsoundcheck.app');
                  },
                ),
                const Divider(),

                // Account Section
                const _SectionHeader(title: 'Account'),
                _SettingsTile(
                  title: 'Sign-in and security',
                  subtitle: 'Email, password, Google and Apple',
                  leading: const Icon(Icons.lock_outline),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/profile/settings/security'),
                ),
                if (ref.watch(pendingDeletionProvider).value
                    case final deletionDate?)
                  _SettingsTile(
                    title: 'Keep my account',
                    subtitle:
                        'Set to be deleted on '
                        '${DateFormat.yMMMMd().format(deletionDate)}. '
                        'Tap to cancel.',
                    leading: const Icon(Icons.restore),
                    onTap: () => _cancelDeletion(context, ref),
                  )
                else
                  _SettingsTile(
                    title: 'Delete Account',
                    subtitle: 'Permanently remove your account and data',
                    leading: const Icon(
                      Icons.delete_forever,
                      color: AppTheme.error,
                    ),
                    textColor: AppTheme.error,
                    onTap: () => _showDeleteAccountDialog(context, ref),
                  ),
                _SettingsTile(
                  title: 'Logout',
                  leading: const Icon(Icons.logout, color: AppTheme.error),
                  textColor: AppTheme.error,
                  onTap: () async {
                    final shouldLogout = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('Logout'),
                        content: const Text('Are you sure you want to logout?'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(false),
                            child: const Text('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(true),
                            child: const Text(
                              'Logout',
                              style: TextStyle(color: AppTheme.error),
                            ),
                          ),
                        ],
                      ),
                    );

                    if (shouldLogout == true && context.mounted) {
                      await ref.read(authStateProvider.notifier).logout();
                      if (context.mounted) {
                        context.go('/login');
                      }
                    }
                  },
                ),
                const SizedBox(height: AppTheme.spacing32),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _showDeleteAccountDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Account?'),
        content: const Text(
          'You will be signed out now, and your account and data will be '
          'permanently deleted in 30 days. Until then you can sign in and '
          'cancel from Settings.\n\nAfter 30 days this cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'Delete My Account',
              style: TextStyle(color: AppTheme.error),
            ),
          ),
        ],
      ),
    );

    if (shouldDelete == true && context.mounted) {
      try {
        final accountRepo = ref.read(accountRepositoryProvider);
        final result = await accountRepo.requestAccountDeletion();
        await result.fold(
          (failure) async {
            LogService.e('Account deletion request failed', failure);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Unable to delete account. Please try again later or contact support.',
                  ),
                  backgroundColor: AppTheme.error,
                ),
              );
            }
          },
          (_) async {
            await ref.read(authStateProvider.notifier).logout();
            if (context.mounted) {
              context.go('/login');
            }
          },
        );
      } catch (e) {
        // SEC-063: Log the raw exception for diagnostics but show a
        // generic user-facing message to avoid leaking internal details.
        LogService.e('Account deletion request failed', e);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Unable to delete account. Please try again later or contact support.',
              ),
              backgroundColor: AppTheme.error,
            ),
          );
        }
      }
    }
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacing16,
        AppTheme.spacing24,
        AppTheme.spacing16,
        AppTheme.spacing8,
      ),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: AppTheme.primary,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? textColor;

  const _SettingsTile({
    required this.title,
    required this.leading,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: leading,
      title: Text(
        title,
        style: TextStyle(color: textColor, fontWeight: FontWeight.w500),
      ),
      subtitle: subtitle != null
          ? Text(subtitle!, style: Theme.of(context).textTheme.bodySmall)
          : null,
      trailing: trailing,
      onTap: onTap,
    );
  }
}
