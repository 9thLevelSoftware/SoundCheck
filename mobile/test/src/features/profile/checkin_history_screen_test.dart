import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/features/checkins/data/checkin_repository.dart';
import 'package:soundcheck_flutter/src/features/checkins/domain/checkin.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/checkin_history_screen.dart';

void main() {
  testWidgets('scrolls through every check-in of the user', (tester) async {
    final repository = _CheckInFake();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [checkInRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(home: CheckinHistoryScreen(userId: 'zoe')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Band 0'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Band 20'), 400, maxScrolls: 60);
    expect(repository.requests, ['zoe 1', 'zoe 2']);
  });
}

class _CheckInFake extends Fake implements CheckInRepository {
  final requests = <String>[];

  @override
  Future<Either<Failure, List<CheckIn>>> getCheckIns({
    String? venueId,
    String? bandId,
    String? userId,
    int page = 1,
    int limit = 20,
  }) async {
    requests.add('$userId $page');
    return Right([
      for (var i = (page - 1) * limit; i < (page == 1 ? limit : 21); i++)
        CheckIn(
          id: 'c$i',
          userId: 'zoe',
          createdAt: '2026-07-27T20:00:00Z',
          updatedAt: '2026-07-27T20:00:00Z',
          band: CheckInBand(id: 'b$i', name: 'Band $i'),
        ),
    ]);
  }
}
