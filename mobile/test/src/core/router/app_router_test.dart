import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/core/router/app_router.dart';
import 'package:soundcheck_flutter/src/core/services/push_notification_service.dart';
import 'package:soundcheck_flutter/src/features/auth/domain/user.dart';
import 'package:soundcheck_flutter/src/features/onboarding/presentation/onboarding_provider.dart';

const _user = User(
  id: 'me',
  email: 'me@example.com',
  username: 'me',
  isVerified: false,
  isActive: true,
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
);

void main() {
  late Completer<User?> session;
  late _PushService push;
  late GoRouter router;
  late ProviderContainer container;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester tester) async {
    session = Completer<User?>();
    push = _PushService();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          dioClientProvider.overrideWithValue(_OfflineClient()),
          pushNotificationServiceProvider.overrideWithValue(push),
          authStateProvider.overrideWithBuild((_, _) => session.future),
          onboardingStateProvider.overrideWithBuild((_, _) async => true),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            router = ref.watch(goRouterProvider);
            return MaterialApp.router(routerConfig: router);
          },
        ),
      ),
    );
    await tester.pump();
  }

  List<String> stack() => [
    for (final match in router.routerDelegate.currentConfiguration.matches)
      match.matchedLocation,
  ];

  testWidgets('opens the feed when nothing else was asked for', (tester) async {
    await start(tester);
    session.complete(_user);
    await settle(tester);

    expect(stack(), ['/feed']);
  });

  testWidgets('a tap that launched the app opens its page over the feed', (
    tester,
  ) async {
    await start(tester);
    push.tap('/venues/v1');
    await tester.pump();
    expect(stack(), ['/splash']);

    session.complete(_user);
    await settle(tester);

    expect(stack(), ['/feed', '/venues/v1']);
    router.pop();
    await settle(tester);
    expect(stack(), ['/feed']);
  });

  testWidgets('a tap in the running app leaves a way back', (tester) async {
    await start(tester);
    session.complete(_user);
    await settle(tester);

    push.tap('/venues/v1');
    await settle(tester);

    expect(stack(), ['/feed', '/venues/v1']);
  });

  testWidgets('a link opened while signed out waits for the login', (
    tester,
  ) async {
    await start(tester);
    push.tap('/venues/v1');
    session.complete(null);
    await settle(tester);

    expect(stack(), ['/login']);

    session = Completer<User?>()..complete(_user);
    container.invalidate(authStateProvider);
    await settle(tester);
    expect(stack(), ['/feed', '/venues/v1']);
  });
}

class _PushService extends PushNotificationService {
  final _taps = StreamController<String>.broadcast();

  void tap(String route) => _taps.add(route);

  @override
  Stream<String> get onNotificationTap => _taps.stream;
}

class _OfflineClient extends DioClient {
  _OfflineClient() : super(secureStorage: const FlutterSecureStorage());

  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
  }) async => throw DioException.connectionError(
    requestOptions: RequestOptions(path: path),
    reason: 'offline',
  );
}
