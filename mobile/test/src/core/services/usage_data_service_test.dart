import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundcheck_flutter/src/core/services/usage_data_service.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/providers/profile_providers.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/settings_screen.dart';

void main() {
  testWidgets('the settings switch turns usage data off and keeps it off', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          pendingDeletionProvider.overrideWith((_) async => null),
          accountSettingsProvider.overrideWith(
            (_) async => throw Exception('offline'),
          ),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final toggle = find.descendant(
      of: find.widgetWithText(ListTile, 'Share usage and crash data'),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(toggle).value, isTrue);

    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(await const UsageDataService().isEnabled(), isFalse);
  });

  test('a choice that cannot be saved is reported and not shown', () async {
    final container = ProviderContainer(
      overrides: [
        usageDataServiceProvider.overrideWithValue(const _BrokenService()),
      ],
    );
    addTearDown(container.dispose);
    expect(await container.read(usageDataSharingProvider.future), isTrue);

    await expectLater(
      container.read(usageDataSharingProvider.notifier).setEnabled(false),
      throwsStateError,
    );
    expect(container.read(usageDataSharingProvider).value, isTrue);
  });
}

class _BrokenService extends UsageDataService {
  const _BrokenService();

  @override
  Future<bool> isEnabled() async => true;

  @override
  Future<void> setEnabled(bool enabled) async => throw StateError('no');
}
