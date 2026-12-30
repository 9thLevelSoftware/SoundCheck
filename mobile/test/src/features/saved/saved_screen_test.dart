import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/features/bands/data/wishlist_repository.dart';
import 'package:soundcheck_flutter/src/features/bands/domain/band.dart';
import 'package:soundcheck_flutter/src/features/discover/domain/discovery_models.dart';
import 'package:soundcheck_flutter/src/features/events/data/rsvp_repository.dart';
import 'package:soundcheck_flutter/src/features/events/presentation/providers/event_providers.dart';
import 'package:soundcheck_flutter/src/features/saved/presentation/saved_screen.dart';

void main() {
  late _WishlistFake wishlist;

  Future<void> open(WidgetTester tester) async {
    wishlist = _WishlistFake();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          wishlistRepositoryProvider.overrideWithValue(wishlist),
          rsvpRepositoryProvider.overrideWithValue(_RsvpFake()),
        ],
        child: const MaterialApp(home: SavedScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists the shows the user is going to', (tester) async {
    await open(tester);
    expect(find.text('Big Night'), findsOneWidget);
    expect(find.textContaining('The Hall'), findsOneWidget);
  });

  testWidgets('turns alerts off, and back on when that fails', (tester) async {
    await open(tester);
    await tester.tap(find.text('Wishlist'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Turn off show alerts'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn on show alerts'), findsOneWidget);
    expect(wishlist.alerts, isFalse);

    wishlist.failure = const NetworkFailure('No connection');
    await tester.tap(find.byTooltip('Turn on show alerts'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn on show alerts'), findsOneWidget);
    expect(find.text('No connection'), findsOneWidget);
  });

  testWidgets('removes a band', (tester) async {
    await open(tester);
    await tester.tap(find.text('Wishlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove from wishlist'));
    await tester.pumpAndSettle();
    expect(find.text('The Band'), findsNothing);
    expect(find.text('No bands on your wishlist'), findsOneWidget);
  });
}

class _RsvpFake extends Fake implements RsvpRepository {
  @override
  Future<Either<Failure, List<DiscoverEvent>>> getMyEvents(
    int page, {
    required int limit,
  }) async => const Right([
    DiscoverEvent(
      id: 'e1',
      eventDate: '2027-01-05',
      eventName: 'Big Night',
      venueName: 'The Hall',
    ),
  ]);
}

class _WishlistFake extends Fake implements WishlistRepository {
  Failure? failure;
  bool alerts = true;
  bool saved = true;

  @override
  Future<Either<Failure, List<WishlistItem>>> getPage(
    int page, {
    required int limit,
  }) async => Right([
    if (saved)
      WishlistItem(
        alertsEnabled: alerts,
        band: const Band(
          id: 'b1',
          name: 'The Band',
          averageRating: 4,
          isActive: true,
          createdAt: '2026-01-01',
          updatedAt: '2026-01-01',
        ),
      ),
  ]);

  @override
  Future<Either<Failure, void>> setAlerts(
    String bandId, {
    required bool enabled,
  }) async {
    if (failure != null) return Left(failure!);
    alerts = enabled;
    return const Right(null);
  }

  @override
  Future<Either<Failure, void>> removeByBandId(String bandId) async {
    saved = false;
    return const Right(null);
  }
}
