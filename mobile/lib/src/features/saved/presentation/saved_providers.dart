import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/failures.dart';
import '../../../core/providers/providers.dart';
import '../../../shared/paging/paged_list_notifier.dart';
import '../../bands/data/wishlist_repository.dart';
import '../../discover/domain/discovery_models.dart';
import '../../events/presentation/providers/event_providers.dart';

/// The upcoming shows the user is going to.
final myShowsProvider =
    NotifierProvider.autoDispose<MyShowsNotifier, PagedItems<DiscoverEvent>>(
      MyShowsNotifier.new,
    );

class MyShowsNotifier extends PagedListNotifier<DiscoverEvent> {
  @override
  PagedItems<DiscoverEvent> build() => startOver();

  @override
  Future<List<DiscoverEvent>> fetchPage(int page) async {
    final result = await ref
        .read(rsvpRepositoryProvider)
        .getMyEvents(page, limit: PagedListNotifier.pageSize);
    return result.fold((failure) => throw failure, (events) => events);
  }
}

/// The bands on the user's wishlist.
final myWishlistProvider =
    NotifierProvider.autoDispose<MyWishlistNotifier, PagedItems<WishlistItem>>(
      MyWishlistNotifier.new,
    );

class MyWishlistNotifier extends PagedListNotifier<WishlistItem> {
  WishlistRepository get _repository => ref.read(wishlistRepositoryProvider);

  @override
  PagedItems<WishlistItem> build() => startOver();

  @override
  Future<List<WishlistItem>> fetchPage(int page) async {
    final result = await _repository.getPage(
      page,
      limit: PagedListNotifier.pageSize,
    );
    return result.fold((failure) => throw failure, (items) => items);
  }

  /// Returns why it failed, or null.
  Future<Failure?> setAlerts(String bandId, {required bool enabled}) async {
    _showAlerts(bandId, enabled: enabled);
    final result = await _repository.setAlerts(bandId, enabled: enabled);
    return result.fold((failure) {
      if (ref.mounted) _showAlerts(bandId, enabled: !enabled);
      return failure;
    }, (_) => null);
  }

  /// Returns why it failed, or null.
  Future<Failure?> remove(String bandId) async {
    final result = await _repository.removeByBandId(bandId);
    return result.fold((failure) => failure, (_) {
      // Later rows have moved up a place, so load the pages again.
      if (ref.mounted) refresh();
      return null;
    });
  }

  void _showAlerts(String bandId, {required bool enabled}) {
    state = PagedItems(
      items: [
        for (final item in state.items)
          item.band.id == bandId
              ? WishlistItem(band: item.band, alertsEnabled: enabled)
              : item,
      ],
      hasMore: state.hasMore,
      isLoading: state.isLoading,
      error: state.error,
    );
  }
}
