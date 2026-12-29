import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/features/checkins/domain/nearby_event.dart';
import 'package:soundcheck_flutter/src/features/checkins/presentation/checkin_extras.dart';
import 'package:soundcheck_flutter/src/features/checkins/presentation/event_check_in.dart';

void main() {
  test('check-in is offered on the day and until 6am the next morning', () {
    bool on(DateTime now) => isCheckInDay('2026-07-01', now: now);
    expect(on(DateTime(2026, 7, 1, 20)), isTrue);
    expect(on(DateTime(2026, 7, 2, 2)), isTrue);
    expect(on(DateTime(2026, 7, 2, 7)), isFalse);
    expect(on(DateTime(2026, 6, 30, 23)), isFalse);
    expect(isCheckInDay('not a date'), isFalse);
  });

  test('clock times read the way people write them', () {
    expect(formatClockTime('18:30:00'), '6:30 PM');
    expect(formatClockTime('00:05'), '12:05 AM');
  });

  testWidgets('a check-in with no lineup offers venue rating and photos only', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CheckinExtras(checkinId: 'c1', lineup: [], venueName: 'Shed'),
          ),
        ),
      ),
    );
    expect(find.text('Rate the venue'), findsOneWidget);
    expect(find.text('Add photos'), findsOneWidget);
    expect(find.textContaining('Rate the band'), findsNothing);

    await tester.tap(find.text('Rate the venue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Shed'), findsWidgets);
  });
}
