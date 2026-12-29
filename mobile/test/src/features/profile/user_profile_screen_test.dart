import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/features/auth/domain/user.dart';
import 'package:soundcheck_flutter/src/features/checkins/domain/checkin.dart';
import 'package:soundcheck_flutter/src/features/checkins/presentation/providers/checkin_providers.dart';
import 'package:soundcheck_flutter/src/features/profile/data/block_repository.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/providers/block_providers.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/user_profile_screen.dart';

User _user(String id) => User(
  id: id,
  email: '$id@example.com',
  username: id,
  isVerified: false,
  isActive: true,
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
);

void main() {
  Future<_FollowClient> pump(
    WidgetTester tester, {
    bool blockFails = false,
  }) async {
    final client = _FollowClient();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          dioClientProvider.overrideWithValue(client),
          authStateProvider.overrideWithBuild((_, _) async => _user('me')),
          userPublicProfileProvider.overrideWith((_, id) async => _user(id)),
          blockRepositoryProvider.overrideWithValue(
            _BlockRepository(client, fails: blockFails),
          ),
          userCheckInsProvider.overrideWith(
            (_, id) async => const [
              CheckIn(
                id: 'c1',
                userId: 'zoe',
                createdAt: '2026-07-27T20:00:00Z',
                updatedAt: '2026-07-27T20:00:00Z',
                band: CheckInBand(id: 'b1', name: 'The Headliners'),
              ),
            ],
          ),
        ],
        child: const MaterialApp(home: UserProfileScreen(userId: 'zoe')),
      ),
    );
    await tester.pumpAndSettle();
    return client;
  }

  testWidgets('follows and unfollows, and shows their check-ins', (
    tester,
  ) async {
    final client = await pump(tester);
    expect(find.text('The Headliners'), findsOneWidget);

    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(find.text('Following'), findsOneWidget);

    await tester.tap(find.text('Following'));
    await tester.pumpAndSettle();
    expect(find.text('Follow'), findsOneWidget);
    expect(client.writes, ['POST /follow/zoe', 'DELETE /follow/zoe']);
  });

  testWidgets('a failed block is not reported as done', (tester) async {
    await pump(tester, blockFails: true);
    await tester.ensureVisible(find.text('Block'));
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Block'));
    await tester.pumpAndSettle();
    expect(find.text('Could not block this user. Try again.'), findsOneWidget);
    expect(find.textContaining('has been blocked'), findsNothing);
  });

  testWidgets('offers to report the user', (tester) async {
    await pump(tester);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Spam'), findsWidgets);
  });
}

class _BlockRepository extends BlockRepository {
  _BlockRepository(DioClient client, {required this.fails})
    : super(dioClient: client);

  final bool fails;

  @override
  Future<Either<Failure, bool>> isBlocked(String userId) async =>
      const Right(false);

  @override
  Future<Either<Failure, void>> blockUser(String userId) async =>
      fails ? const Left(NetworkFailure('offline')) : const Right(null);
}

class _FollowClient extends DioClient {
  _FollowClient() : super(secureStorage: const FlutterSecureStorage());

  bool following = false;
  final writes = <String>[];

  Response _ok(String path) => Response(
    requestOptions: RequestOptions(path: path),
    data: {
      'data': {'isFollowing': following},
    },
  );

  @override
  Future<Response> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async => _ok(path);

  @override
  Future<Response> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    writes.add('POST $path');
    following = true;
    return _ok(path);
  }

  @override
  Future<Response> delete(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    writes.add('DELETE $path');
    following = false;
    return _ok(path);
  }
}
