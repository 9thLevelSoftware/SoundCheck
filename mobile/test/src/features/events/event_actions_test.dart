import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/features/checkins/presentation/event_check_in.dart';
import 'package:soundcheck_flutter/src/features/events/data/rsvp_repository.dart';
import 'package:soundcheck_flutter/src/features/events/presentation/providers/event_providers.dart';
import 'package:soundcheck_flutter/src/features/events/presentation/rsvp_button.dart';
import 'package:soundcheck_flutter/src/shared/widgets/error_state_widget.dart';

void main() {
  test('a show is past once its night is over', () {
    bool past(DateTime now) => isPastShow('2026-07-27', now: now);

    expect(past(DateTime(2026, 7, 26, 12)), isFalse);
    expect(past(DateTime(2026, 7, 27, 23)), isFalse);
    expect(past(DateTime(2026, 7, 28, 2)), isFalse);
    expect(past(DateTime(2026, 7, 28, 7)), isTrue);
    expect(isPastShow('unknown'), isFalse);
  });

  testWidgets('says so when an RSVP was not saved', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rsvpRepositoryProvider.overrideWithValue(_OfflineRsvps()),
          userRsvpsProvider.overrideWith((_) async => <String>{}),
        ],
        child: const MaterialApp(
          home: Scaffold(body: RsvpButton(eventId: 'e1')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(RsvpButton));
    await tester.pumpAndSettle();

    expect(find.text('Failed to update RSVP. Try again.'), findsOneWidget);
  });

  for (final (failure, title) in const [
    (NetworkFailure(), 'No Internet Connection'),
    (NotFoundFailure('gone'), 'Not Found'),
    (ForbiddenFailure('no'), 'Access Denied'),
    (ValidationFailure('bad'), 'Something Went Wrong'),
  ]) {
    testWidgets('an error page tells a ${failure.runtimeType}', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ErrorStateWidget(error: failure),
            ),
          ),
        ),
      );
      expect(find.text(title), findsOneWidget);
    });
  }
}

class _OfflineRsvps extends RsvpRepository {
  _OfflineRsvps()
    : super(dioClient: DioClient(secureStorage: const FlutterSecureStorage()));

  @override
  Future<Either<Failure, bool>> toggleRsvp(String eventId) async =>
      const Left(NetworkFailure());
}
