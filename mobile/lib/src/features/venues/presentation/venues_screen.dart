import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/venue.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/venue_card.dart';
import '../../../shared/widgets/venue_card_skeleton.dart';
import '../../../shared/widgets/empty_state_widget.dart';
import '../../../shared/paging/paged_list_view.dart';
import 'providers/venue_providers.dart';
import 'venue_filters_notifier.dart';
import 'widgets/venue_filters_sheet.dart';

class VenuesScreen extends ConsumerWidget {
  const VenuesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final venuePage = ref.watch(venueListProvider);
    final filters = ref.watch(venueFiltersProvider);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Venues'),
        actions: [
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (context) => const VenueFiltersSheet(),
                  );
                },
                icon: const Icon(Icons.filter_list),
              ),
              if (filters.activeFilterCount > 0)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: AppTheme.primary,
                      shape: BoxShape.circle,
                    ),
                    constraints: const BoxConstraints(
                      minWidth: 16,
                      minHeight: 16,
                    ),
                    child: Text(
                      '${filters.activeFilterCount}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      body: BrandGradientBackground(
        heroAsset: AppTheme.discoverBackdropAsset,
        heroOpacity: 0.24,
        child: Column(
          children: [
            // Quick filter chips
            if (filters.hasActiveFilters)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacing16,
                  vertical: AppTheme.spacing8,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (filters.venueTypes.isNotEmpty)
                        ...filters.venueTypes.map(
                          (type) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Chip(
                              label: Text(_venueTypeLabel(type)),
                              deleteIcon: const Icon(Icons.close, size: 16),
                              onDeleted: () {
                                ref
                                    .read(venueFiltersProvider.notifier)
                                    .toggleVenueType(type);
                              },
                            ),
                          ),
                        ),
                      if (filters.minRating != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Chip(
                            label: Text(
                              '${filters.minRating!.toStringAsFixed(1)}+ stars',
                            ),
                            deleteIcon: const Icon(Icons.close, size: 16),
                            onDeleted: () {
                              ref
                                  .read(venueFiltersProvider.notifier)
                                  .setMinRating(null);
                            },
                          ),
                        ),
                      if (filters.minCapacity != null ||
                          filters.maxCapacity != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Chip(
                            label: Text(
                              'Capacity: ${filters.minCapacity ?? 0}-${filters.maxCapacity ?? '∞'}',
                            ),
                            deleteIcon: const Icon(Icons.close, size: 16),
                            onDeleted: () {
                              ref
                                  .read(venueFiltersProvider.notifier)
                                  .setCapacityRange(min: null, max: null);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: PagedListView<Venue>(
                page: venuePage,
                onLoadMore: ref.read(venueListProvider.notifier).loadMore,
                onRefresh: ref.read(venueListProvider.notifier).refresh,
                skeleton: const VenueCardSkeleton(),
                itemBuilder: (venue) => VenueCard(
                  venue: venue,
                  onTap: () => context.push('/venues/${venue.id}'),
                ),
                empty: filters.hasActiveFilters
                    ? EmptyStateWidget(
                        type: EmptyStateType.noSearchResults,
                        customTitle: 'No Venues Found',
                        customMessage:
                            'No venues match your current filters. Try adjusting your filter criteria.',
                        actionLabel: 'Clear Filters',
                        onAction: ref
                            .read(venueFiltersProvider.notifier)
                            .clearAll,
                      )
                    : EmptyStateWidget(
                        type: EmptyStateType.noVenues,
                        onAction: ref.read(venueListProvider.notifier).refresh,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _venueTypeLabel(VenueType type) {
    switch (type) {
      case VenueType.concertHall:
        return 'Concert Hall';
      case VenueType.club:
        return 'Club';
      case VenueType.arena:
        return 'Arena';
      case VenueType.outdoor:
        return 'Outdoor';
      case VenueType.bar:
        return 'Bar';
      case VenueType.theater:
        return 'Theater';
      case VenueType.stadium:
        return 'Stadium';
      case VenueType.other:
        return 'Other';
    }
  }
}
