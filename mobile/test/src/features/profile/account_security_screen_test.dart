import 'package:dartz/dartz.dart' show Either, Left, Right;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/shared/widgets/brand_widgets.dart';
import 'package:soundcheck_flutter/src/features/auth/domain/user.dart';
import 'package:soundcheck_flutter/src/features/profile/data/account_repository.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/account_security_screen.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/follow_list_screen.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/providers/profile_providers.dart';

const _me = User(id: 'me', username: 'me', email: 'old@example.com');

void main() {
  late _Account account;

  Future<GoRouter> pump(WidgetTester tester, String location) async {
    const base = '/profile/settings/security';
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('home')),
        GoRoute(path: base, builder: (_, _) => const AccountSecurityScreen()),
        GoRoute(
          path: '$base/email',
          builder: (_, _) => const ChangeEmailScreen(),
        ),
        GoRoute(
          path: '$base/password',
          builder: (_, _) => const ChangePasswordScreen(),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          accountRepositoryProvider.overrideWithValue(account),
          authStateProvider.overrideWithBuild((_, _) async => _me),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    router.push('$base$location');
    await tester.pumpAndSettle();
    return router;
  }

  setUp(() => account = _Account());

  testWidgets('changes the email after the code is confirmed', (tester) async {
    await pump(tester, '/email');
    await tester.enterText(find.byKey(const ValueKey('email')), 'nope');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(account.calls, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('email')),
      'new@example.com',
    );
    await tester.enterText(find.byKey(const ValueKey('password')), 'secret');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('code')), '123456');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(account.calls, ['email new@example.com', 'confirm 123456']);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('a refused password change stays on the form', (tester) async {
    account.failure = const ValidationFailure('That password is not correct');
    await pump(tester, '/password');
    final fields = find.byType(TextFormField);
    final next = 'Aa1!${'x' * 6}';
    await tester.enterText(fields.at(0), 'secret');
    await tester.enterText(fields.at(1), next);
    await tester.enterText(fields.at(2), 'other');
    await tester.tap(find.byType(NeonGradientButton));
    await tester.pumpAndSettle();
    expect(find.text('The passwords are different'), findsOneWidget);
    expect(account.calls, isEmpty);

    await tester.enterText(fields.at(2), next);
    await tester.tap(find.byType(NeonGradientButton));
    await tester.pumpAndSettle();
    expect(find.text('That password is not correct'), findsOneWidget);
    expect(account.calls, ['password']);
  });

  testWidgets('offers only sign-ins the server supports', (tester) async {
    account.settings = const AccountSettings();
    await pump(tester, '');
    expect(find.text('old@example.com'), findsOneWidget);
    expect(find.text('Google'), findsNothing);
  });

  testWidgets('unlinks Google after asking for the password', (tester) async {
    account.settings = const AccountSettings(
      linkedProviders: {'google'},
      availableProviders: {'google'},
    );
    await pump(tester, '');
    await tester.tap(find.text('Unlink'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.tap(find.text('Unlink').last);
    await tester.pumpAndSettle();
    expect(account.calls, ['unlink google']);
  });

  testWidgets('follow list shows people and loads more', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          followListProvider((
            userId: 'me',
            list: FollowList.followers,
          )).overrideWith(_Followers.new),
        ],
        child: const MaterialApp(
          home: FollowListScreen(userId: 'me', list: FollowList.followers),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Zoe Z'), findsOneWidget);
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    expect(find.text('ann'), findsOneWidget);
    expect(find.text('Show more'), findsNothing);
  });
}

class _Followers extends FollowListNotifier {
  _Followers() : super((userId: 'me', list: FollowList.followers));

  static const _zoe = User(
    id: 'z',
    username: 'zoe',
    firstName: 'Zoe',
    lastName: 'Z',
  );

  @override
  Future<FollowPage> build() async => (users: const [_zoe], total: 2);

  @override
  Future<void> loadMore() async {
    state = const AsyncData((
      users: [
        _zoe,
        User(id: 'a', username: 'ann'),
      ],
      total: 2,
    ));
  }
}

class _Account extends AccountRepository {
  _Account() : super(DioClient(secureStorage: const FlutterSecureStorage()));

  final calls = <String>[];
  AccountSettings settings = const AccountSettings();
  Failure? failure;

  Either<Failure, void> _record(String call) {
    calls.add(call);
    return failure == null ? const Right(null) : Left(failure!);
  }

  @override
  Future<Either<Failure, AccountSettings>> getSettings() async =>
      Right(settings);

  @override
  Future<Either<Failure, void>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async => _record('password');

  @override
  Future<Either<Failure, void>> requestEmailChange({
    required String newEmail,
    required String password,
  }) async => _record('email $newEmail');

  @override
  Future<Either<Failure, void>> confirmEmailChange(String code) async =>
      _record('confirm $code');

  @override
  Future<Either<Failure, void>> unlinkProvider(
    String provider,
    String password,
  ) async => _record('unlink $provider');
}
