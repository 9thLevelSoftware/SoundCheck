import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/core/theme/app_theme.dart';
import 'package:soundcheck_flutter/src/features/auth/domain/user.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/profile_screen.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/providers/profile_providers.dart';
import 'package:soundcheck_flutter/src/features/subscription/presentation/subscription_providers.dart';

void main() {
  // With the app's own theme: its buttons ask for all the width there is, and
  // one of them in a Row used to leave this screen blank.
  testWidgets('lays out in the app theme', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateProvider.overrideWith(_SignedIn.new),
          isPremiumProvider.overrideWithValue(false),
          concertCredProvider.overrideWith(
            (_, _) async => throw const NetworkFailure(),
          ),
          userRecentCheckinsProvider.overrideWith((_, _) async => const []),
          userBadgesProvider.overrideWith((_, _) async => const []),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const ProfileScreen(),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(tester.takeException(), isNull);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('zoe'), findsOneWidget);
  });
}

class _SignedIn extends AuthState {
  @override
  Future<User?> build() async => const User(
    id: 'u1',
    email: 'zoe@example.com',
    username: 'zoe',
    isVerified: false,
    isActive: true,
    createdAt: '2026-01-01T00:00:00Z',
    updatedAt: '2026-01-01T00:00:00Z',
  );

  @override
  Future<void> refreshUser() async {}
}
