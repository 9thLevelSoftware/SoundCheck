import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/features/admin/data/admin_repository.dart';
import 'package:soundcheck_flutter/src/features/admin/presentation/admin_screen.dart';

void main() {
  late _Admin admin;

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [adminRepositoryProvider.overrideWithValue(admin)],
        child: const MaterialApp(home: AdminScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() => admin = _Admin());

  testWidgets('removes reported content with a note', (tester) async {
    await pump(tester);
    expect(find.text('Comment by zoe'), findsOneWidget);
    expect(find.text('2 reports: hate speech'), findsOneWidget);

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'slur');
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();

    expect(admin.calls, ['m1 removed slur']);
    expect(find.text('Nothing is waiting for review'), findsOneWidget);
  });

  testWidgets('cancelling or failing leaves the item in the queue', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Warn'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(admin.calls, isEmpty);

    admin.failure = const NetworkFailure('offline');
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep').last);
    await tester.pumpAndSettle();
    expect(find.text('offline'), findsOneWidget);
    expect(find.text('Comment by zoe'), findsOneWidget);
  });

  testWidgets('approves a claim', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Claims'));
    await tester.pumpAndSettle();
    expect(find.text('The Hall'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve').last);
    await tester.pumpAndSettle();
    expect(admin.calls, ['c1 true']);
    expect(find.text('No claims are waiting for review'), findsOneWidget);
  });
}

class _Admin extends AdminRepository {
  _Admin() : super(DioClient(secureStorage: const FlutterSecureStorage()));

  final calls = <String>[];
  Failure? failure;

  @override
  Future<({List<ModerationItem> items, int total})> getModerationQueue() async {
    final items = [
      if (calls.isEmpty)
        const ModerationItem(
          id: 'm1',
          contentType: 'comment',
          contentId: 'x',
          source: 'user_report',
          authorId: 'u1',
          authorUsername: 'zoe',
          contentText: 'something nasty',
          reportCount: 2,
          reportReasons: ['hate_speech'],
        ),
    ];
    return (items: items, total: items.length);
  }

  @override
  Future<void> review(
    String itemId,
    ModerationAction action,
    String notes,
  ) async {
    if (failure case final failure?) throw failure;
    calls.add('$itemId ${action.value} $notes');
  }

  @override
  Future<List<PendingClaim>> getPendingClaims() async => [
    if (calls.isEmpty)
      const PendingClaim(
        id: 'c1',
        entityType: 'venue',
        entityId: 'v1',
        entityName: 'The Hall',
      ),
  ];

  @override
  Future<void> reviewClaim(
    String claimId, {
    required bool approve,
    String notes = '',
  }) async {
    calls.add('$claimId $approve');
  }
}
