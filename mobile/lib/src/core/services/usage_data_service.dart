import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'analytics_service.dart';
import 'crash_reporting_service.dart';
import 'log_service.dart';

/// Whether this phone sends usage statistics (Firebase) and crash reports
/// (Sentry). It belongs to the phone, not the account: both start before
/// anybody has signed in.
class UsageDataService {
  const UsageDataService();

  static const preferenceKey = 'share_usage_data';

  /// On unless the user turned it off. If the choice can't be read, nothing is
  /// sent, because the user may have refused.
  Future<bool> isEnabled() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.getBool(preferenceKey) ?? true;
    } catch (error, stackTrace) {
      LogService.e('Could not read the usage data choice', error, stackTrace);
      return false;
    }
  }

  /// Starts reporting the way the user chose. Called once, before the app runs.
  Future<void> start() async {
    final enabled = await isEnabled();
    if (enabled) await CrashReportingService.init();
    await AnalyticsService.initialize();
    await AnalyticsService.setCollectionEnabled(enabled);
  }

  /// Saves the choice first, so that it holds from the next start even if one
  /// of the services fails to change now.
  Future<void> setEnabled(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(preferenceKey, enabled)) {
      throw StateError('Could not save the usage data choice');
    }
    await AnalyticsService.setCollectionEnabled(enabled);
    if (enabled) {
      if (!CrashReportingService.isInitialized) {
        await CrashReportingService.init();
      }
    } else {
      await CrashReportingService.close();
    }
  }
}

final usageDataServiceProvider = Provider((_) => const UsageDataService());

final usageDataSharingProvider = AsyncNotifierProvider(UsageDataSharing.new);

class UsageDataSharing extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => ref.watch(usageDataServiceProvider).isEnabled();

  Future<void> setEnabled(bool enabled) async {
    try {
      await ref.read(usageDataServiceProvider).setEnabled(enabled);
    } finally {
      // Show what was saved, whether or not everything went through.
      state = AsyncData(await ref.read(usageDataServiceProvider).isEnabled());
    }
  }
}
