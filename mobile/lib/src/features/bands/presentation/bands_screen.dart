import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/providers/providers.dart';
import '../domain/band.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/band_card.dart';
import '../../../shared/widgets/band_card_skeleton.dart';
import '../../../shared/widgets/empty_state_widget.dart';
import '../../../shared/paging/paged_list_notifier.dart';
import '../../../shared/paging/paged_list_view.dart';
import 'band_filters_notifier.dart';
import 'band_filters_state.dart';
import 'widgets/band_filters_sheet.dart';

final bandListProvider =
    NotifierProvider.autoDispose<BandListNotifier, PagedItems<Band>>(
      BandListNotifier.new,
    );

/// The bands that match the chosen filters, in the chosen order.
class BandListNotifier extends PagedListNotifier<Band> {
  late BandFiltersState _filters;

  @override
  PagedItems<Band> build() {
    _filters = ref.watch(bandFiltersProvider);
    return startOver();
  }

  @override
  Future<List<Band>> fetchPage(int page) async {
    final result = await ref
        .read(bandRepositoryProvider)
        .getBands(
          genre: _filters.genres.isEmpty ? null : _filters.genres.join(','),
          minRating: _filters.minRating,
          sortBy: _filters.sortBy.apiValue,
          page: page,
          limit: PagedListNotifier.pageSize,
        );
    return result.fold((failure) => throw failure, (bands) => bands);
  }
}

class BandsScreen extends ConsumerWidget {
  const BandsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bandPage = ref.watch(bandListProvider);
    final filters = ref.watch(bandFiltersProvider);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Bands'),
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
                    builder: (context) => const BandFiltersSheet(),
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
                      if (filters.genres.isNotEmpty)
                        ...filters.genres.map(
                          (genre) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Chip(
                              label: Text(genre),
                              deleteIcon: const Icon(Icons.close, size: 16),
                              onDeleted: () {
                                ref
                                    .read(bandFiltersProvider.notifier)
                                    .toggleGenre(genre);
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
                                  .read(bandFiltersProvider.notifier)
                                  .setMinRating(null);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: PagedListView<Band>(
                page: bandPage,
                onLoadMore: ref.read(bandListProvider.notifier).loadMore,
                onRefresh: ref.read(bandListProvider.notifier).refresh,
                skeleton: const BandCardSkeleton(),
                itemBuilder: (band) => BandCard(
                  band: band,
                  onTap: () => context.push('/bands/${band.id}'),
                ),
                empty: filters.hasActiveFilters
                    ? EmptyStateWidget(
                        type: EmptyStateType.noSearchResults,
                        customTitle: 'No Bands Found',
                        customMessage:
                            'No bands match your current filters. Try adjusting your filter criteria.',
                        actionLabel: 'Clear Filters',
                        onAction: ref
                            .read(bandFiltersProvider.notifier)
                            .clearAll,
                      )
                    : EmptyStateWidget(
                        type: EmptyStateType.noBands,
                        onAction: ref.read(bandListProvider.notifier).refresh,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
