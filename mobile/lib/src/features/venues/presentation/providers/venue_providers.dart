import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/providers.dart';
import '../../../../shared/paging/paged_list_notifier.dart';
import '../../domain/venue.dart';
import '../venue_filters_notifier.dart';
import '../venue_filters_state.dart';

final venueListProvider =
    NotifierProvider.autoDispose<VenueListNotifier, PagedItems<Venue>>(
      VenueListNotifier.new,
    );

/// The venues that match the chosen filters, in the chosen order.
class VenueListNotifier extends PagedListNotifier<Venue> {
  late VenueFiltersState _filters;

  @override
  PagedItems<Venue> build() {
    _filters = ref.watch(venueFiltersProvider);
    return startOver();
  }

  @override
  Future<List<Venue>> fetchPage(int page) async {
    final types = _filters.venueTypes;
    final result = await ref
        .read(venueRepositoryProvider)
        .getVenues(
          venueType: types.isEmpty
              ? null
              : types.map((type) => type.apiValue).join(','),
          minRating: _filters.minRating,
          minCapacity: _filters.minCapacity,
          maxCapacity: _filters.maxCapacity,
          sortBy: _filters.sortBy.apiValue,
          page: page,
          limit: PagedListNotifier.pageSize,
        );
    return result.venues;
  }
}
