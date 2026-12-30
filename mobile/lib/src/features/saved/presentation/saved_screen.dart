import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/failures.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/paging/paged_list_view.dart';
import '../../../shared/utils/date_formatter.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/empty_state_widget.dart';
import '../../bands/data/wishlist_repository.dart';
import '../../discover/domain/discovery_models.dart';
import 'saved_providers.dart';

/// The shows the user is going to, and the bands on their wishlist.
class SavedScreen extends StatelessWidget {
  const SavedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('My shows & bands'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Going'),
              Tab(text: 'Wishlist'),
            ],
          ),
        ),
        body: const BrandGradientBackground(
          heroAsset: AppTheme.profileBackdropAsset,
          heroOpacity: 0.24,
          child: TabBarView(children: [_GoingTab(), _WishlistTab()]),
        ),
      ),
    );
  }
}

const _loadingRow = SizedBox(
  height: 72,
  child: Center(child: LinearProgressIndicator()),
);

class _GoingTab extends ConsumerWidget {
  const _GoingTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PagedListView<DiscoverEvent>(
      page: ref.watch(myShowsProvider),
      onLoadMore: ref.read(myShowsProvider.notifier).loadMore,
      onRefresh: ref.read(myShowsProvider.notifier).refresh,
      skeleton: _loadingRow,
      itemBuilder: (event) => Card(
        child: ListTile(
          leading: const Icon(Icons.event_available, color: AppTheme.voltLime),
          title: Text(event.eventName ?? event.bandName ?? 'Show'),
          subtitle: Text(
            [
              DateFormatter.formatDate(event.eventDate),
              ?event.venueName,
              ?event.venueCity,
            ].join(' • '),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/events/${event.id}'),
        ),
      ),
      empty: EmptyStateWidget(
        type: EmptyStateType.general,
        customTitle: 'No shows planned',
        customMessage: 'Tap "I\'m Going" on a show and it will be listed here.',
        actionLabel: 'Find shows',
        onAction: () => context.go('/discover'),
      ),
    );
  }
}

class _WishlistTab extends ConsumerWidget {
  const _WishlistTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PagedListView<WishlistItem>(
      page: ref.watch(myWishlistProvider),
      onLoadMore: ref.read(myWishlistProvider.notifier).loadMore,
      onRefresh: ref.read(myWishlistProvider.notifier).refresh,
      skeleton: _loadingRow,
      itemBuilder: (item) => _WishlistTile(item: item),
      empty: EmptyStateWidget(
        type: EmptyStateType.general,
        customTitle: 'No bands on your wishlist',
        customMessage:
            'Add a band from its page and get an alert when it plays near you.',
        actionLabel: 'Browse bands',
        onAction: () => context.push('/bands'),
      ),
    );
  }
}

class _WishlistTile extends ConsumerWidget {
  const _WishlistTile({required this.item});

  final WishlistItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final band = item.band;
    final notifier = ref.read(myWishlistProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);

    Future<void> run(Future<Failure?> action) async {
      final failure = await action;
      if (failure != null) {
        messenger.showSnackBar(SnackBar(content: Text(failure.message)));
      }
    }

    return Card(
      child: ListTile(
        title: Text(band.name),
        subtitle: band.genre == null ? null : Text(band.genre!),
        onTap: () => context.push('/bands/${band.id}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: item.alertsEnabled
                  ? 'Turn off show alerts'
                  : 'Turn on show alerts',
              icon: Icon(
                item.alertsEnabled
                    ? Icons.notifications_active
                    : Icons.notifications_off_outlined,
                color: item.alertsEnabled
                    ? AppTheme.voltLime
                    : AppTheme.textTertiary,
              ),
              onPressed: () => run(
                notifier.setAlerts(band.id, enabled: !item.alertsEnabled),
              ),
            ),
            IconButton(
              tooltip: 'Remove from wishlist',
              icon: const Icon(Icons.bookmark_remove_outlined),
              onPressed: () => run(notifier.remove(band.id)),
            ),
          ],
        ),
      ),
    );
  }
}
