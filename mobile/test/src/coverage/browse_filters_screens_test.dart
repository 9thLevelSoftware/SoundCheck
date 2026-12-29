import 'dart:async';

import 'package:dartz/dartz.dart' hide State;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/features/bands/data/band_repository.dart';
import 'package:soundcheck_flutter/src/features/bands/domain/band.dart';
import 'package:soundcheck_flutter/src/features/bands/presentation/band_filters_notifier.dart';
import 'package:soundcheck_flutter/src/features/bands/presentation/bands_screen.dart';
import 'package:soundcheck_flutter/src/features/bands/presentation/widgets/band_filters_sheet.dart';
import 'package:soundcheck_flutter/src/features/discover/presentation/providers/discover_providers.dart';
import 'package:soundcheck_flutter/src/features/venues/data/venue_repository.dart';
import 'package:soundcheck_flutter/src/features/venues/domain/paginated_venues.dart';
import 'package:soundcheck_flutter/src/features/venues/domain/venue.dart';
import 'package:soundcheck_flutter/src/features/venues/presentation/providers/venue_providers.dart';
import 'package:soundcheck_flutter/src/features/venues/presentation/venue_filters_notifier.dart';
import 'package:soundcheck_flutter/src/features/venues/presentation/venue_filters_state.dart';
import 'package:soundcheck_flutter/src/features/venues/presentation/venues_screen.dart';
import 'package:soundcheck_flutter/src/features/venues/presentation/widgets/venue_filters_sheet.dart';
import 'package:soundcheck_flutter/src/shared/widgets/error_state_widget.dart';

void main() {
  testWidgets('BandsScreen exposes empty, active-filter, and sheet behavior', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        bandRepositoryProvider.overrideWithValue(_BandRepositoryFake()),
        genreListProvider.overrideWith((ref) async => ['Rock', 'Metal']),
      ],
    );
    addTearDown(container.dispose);
    final filterSubscription = container.listen(
      bandFiltersProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(filterSubscription.close);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: BandsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bands'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.filter_list));
    await tester.pumpAndSettle();
    expect(find.byType(BandFiltersSheet), findsOneWidget);
    expect(find.text('Filters & Sort'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Genre'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Genre'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(FilterChip, 'Rock'),
      300,
      scrollable: find.byType(Scrollable).last,
    );

    await tester.tap(find.widgetWithText(FilterChip, 'Rock'));
    await tester.pump();
    expect(container.read(bandFiltersProvider).genres, ['Rock']);
    expect(find.text('Clear All'), findsOneWidget);

    await tester.tap(find.text('Clear All'));
    await tester.pump();
    expect(container.read(bandFiltersProvider).hasActiveFilters, isFalse);
    await tester.ensureVisible(find.text('Apply Filters'));
    await tester.tap(find.text('Apply Filters'));
    await tester.pumpAndSettle();
    expect(find.byType(BandFiltersSheet), findsNothing);

    container.read(bandFiltersProvider.notifier).toggleGenre('Metal');
    await tester.pumpAndSettle();
    expect(find.text('No Bands Found'), findsOneWidget);
    expect(find.text('Metal'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pumpAndSettle();
    expect(container.read(bandFiltersProvider).hasActiveFilters, isFalse);
  });

  testWidgets('VenueFiltersSheet applies type, rating, and capacity', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final subscription = container.listen(
      venueFiltersProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: VenueFiltersSheet())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Filters & Sort'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Venue Type'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Venue Type'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(FilterChip, 'Concert Hall'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilterChip, 'Concert Hall'));
    await tester.pump();
    expect(container.read(venueFiltersProvider).venueTypes, [
      VenueType.concertHall,
    ]);

    await tester.ensureVisible(find.widgetWithText(TextField, 'Min'));
    await tester.enterText(find.widgetWithText(TextField, 'Min'), '250');
    await tester.enterText(find.widgetWithText(TextField, 'Max'), '5000');
    await tester.pump();
    expect(container.read(venueFiltersProvider).minCapacity, 250);
    expect(container.read(venueFiltersProvider).maxCapacity, 5000);
    // The cursor stays behind the last digit while typing.
    final max = tester.widget<TextField>(find.widgetWithText(TextField, 'Max'));
    expect(max.controller!.selection.baseOffset, 4);

    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged?.call(4);
    await tester.pump();
    expect(container.read(venueFiltersProvider).minRating, 4);
    expect(find.text('Clear All'), findsOneWidget);
    await tester.tap(find.text('Clear All'));
    await tester.pump();
    expect(container.read(venueFiltersProvider), const VenueFiltersState());
    expect(max.controller!.text, isEmpty);
  });

  test('the venue list loads page by page and sends every filter', () async {
    final repository = _VenueRepositoryFake([
      _page(List.generate(20, _venue)),
      _page([_venue(20)]),
      _page([_venue(30)]),
    ]);
    final container = _venueContainer(repository);

    await pumpEventQueue();
    expect(container.read(venueListProvider).items, hasLength(20));

    await container.read(venueListProvider.notifier).loadMore();
    expect(container.read(venueListProvider).items, hasLength(21));
    expect(container.read(venueListProvider).hasMore, isFalse);

    container.read(venueFiltersProvider.notifier)
      ..setVenueTypes([VenueType.club, VenueType.concertHall])
      ..setCapacityRange(min: 100, max: 2000)
      ..setMinRating(4);
    await pumpEventQueue();
    expect(repository.requests.last, {
      'venueType': 'club,concert_hall',
      'minRating': 4.0,
      'minCapacity': 100,
      'maxCapacity': 2000,
      'sort': 'name',
      'page': 1,
    });
    expect(container.read(venueListProvider).items.single.id, 'venue-30');
  });

  test('an answer for filters that have changed since is not shown', () async {
    final slow = Completer<PaginatedVenues>();
    final repository = _VenueRepositoryFake([
      slow.future,
      _page([_venue(2)]),
    ]);
    final container = _venueContainer(repository);
    await pumpEventQueue();

    container.read(venueFiltersProvider.notifier).setMinRating(4);
    await pumpEventQueue();
    slow.complete(_page([_venue(1)]));
    await pumpEventQueue();

    expect(container.read(venueListProvider).items.single.id, 'venue-2');
  });

  testWidgets('BandsScreen says when loading failed, and retries', (
    tester,
  ) async {
    final repository = _BandRepositoryFake(
      failure: const NetworkFailure('offline'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bandRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(home: BandsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ErrorStateWidget), findsOneWidget);

    repository.failure = null;
    tester.widget<ErrorStateWidget>(find.byType(ErrorStateWidget)).onRetry!();
    await tester.pumpAndSettle();
    expect(find.byType(ErrorStateWidget), findsNothing);
  });

  testWidgets('VenuesScreen loads the next page at the end and can retry it', (
    tester,
  ) async {
    final repository = _VenueRepositoryFake([
      _page(List.generate(20, _venue)),
      const NetworkFailure('offline'),
      _page([_venue(20)]),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [venueRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(home: VenuesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(repository.requests, hasLength(1));

    await tester.scrollUntilVisible(find.text('Retry'), 500, maxScrolls: 100);
    expect(repository.requests, hasLength(2));

    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Venue 20'), 500);
    expect(repository.requests, hasLength(3));
  });

  testWidgets('VenuesScreen renders an empty result and opens filters', (
    tester,
  ) async {
    final repository = _VenueRepositoryFake([
      const PaginatedVenues(venues: [], total: 0, page: 1, totalPages: 1),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [venueRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(home: VenuesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Venues'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.filter_list));
    await tester.pumpAndSettle();
    expect(find.byType(VenueFiltersSheet), findsOneWidget);
  });
}

Venue _venue(int index) {
  return Venue(
    id: 'venue-$index',
    name: 'Venue $index',
    averageRating: 4,
    isActive: true,
    createdAt: '2026-01-01T00:00:00Z',
    updatedAt: '2026-01-01T00:00:00Z',
  );
}

PaginatedVenues _page(List<Venue> venues) =>
    PaginatedVenues(venues: venues, total: 0, page: 1, totalPages: 1);

ProviderContainer _venueContainer(VenueRepository repository) {
  final container = ProviderContainer(
    overrides: [venueRepositoryProvider.overrideWithValue(repository)],
  );
  addTearDown(container.dispose);
  container.listen(venueListProvider, (_, _) {}, fireImmediately: true);
  return container;
}

class _BandRepositoryFake extends Fake implements BandRepository {
  _BandRepositoryFake({this.failure});

  Failure? failure;

  @override
  Future<Either<Failure, List<Band>>> getBands({
    String? search,
    String? genre,
    double? minRating,
    String? sortBy,
    int page = 1,
    int limit = 20,
  }) async => failure == null ? const Right([]) : Left(failure!);
}

class _VenueRepositoryFake extends VenueRepository {
  _VenueRepositoryFake(List<Object> outcomes)
    : _outcomes = [...outcomes],
      super(dioClient: DioClient(secureStorage: const FlutterSecureStorage()));

  final List<Object> _outcomes;
  final requests = <Map<String, Object>>[];

  @override
  Future<PaginatedVenues> getVenues({
    required int page,
    required int limit,
    String? search,
    String? city,
    String? venueType,
    double? minRating,
    int? minCapacity,
    int? maxCapacity,
    String? sortBy,
  }) async {
    requests.add({
      'venueType': ?venueType,
      'minRating': ?minRating,
      'minCapacity': ?minCapacity,
      'maxCapacity': ?maxCapacity,
      'sort': ?sortBy,
      'page': page,
    });
    final outcome = _outcomes.removeAt(0);
    if (outcome is PaginatedVenues) return outcome;
    if (outcome is Future<PaginatedVenues>) return outcome;
    throw outcome;
  }
}
