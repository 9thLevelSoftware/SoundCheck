import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/paging/paged_list_notifier.dart';
import '../../../shared/paging/paged_list_view.dart';
import '../../../shared/widgets/band_card_skeleton.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/empty_state_widget.dart';
import '../../checkins/domain/checkin.dart';
import 'profile_screen.dart' show ProfileCheckinCard;

/// All check-ins of a user, newest first.
final checkinHistoryProvider = NotifierProvider.autoDispose
    .family<CheckinHistoryNotifier, PagedItems<CheckIn>, String>(
      CheckinHistoryNotifier.new,
    );

class CheckinHistoryNotifier extends PagedListNotifier<CheckIn> {
  CheckinHistoryNotifier(this._userId);

  final String _userId;

  @override
  PagedItems<CheckIn> build() => startOver();

  @override
  Future<List<CheckIn>> fetchPage(int page) async {
    final result = await ref
        .read(checkInRepositoryProvider)
        .getCheckIns(
          userId: _userId,
          page: page,
          limit: PagedListNotifier.pageSize,
        );
    return result.fold((failure) => throw failure, (checkIns) => checkIns);
  }
}

class CheckinHistoryScreen extends ConsumerWidget {
  const CheckinHistoryScreen({required this.userId, super.key});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = checkinHistoryProvider(userId);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Check-ins'),
      ),
      body: BrandGradientBackground(
        heroAsset: AppTheme.profileBackdropAsset,
        heroOpacity: 0.24,
        child: PagedListView<CheckIn>(
          page: ref.watch(provider),
          onLoadMore: ref.read(provider.notifier).loadMore,
          onRefresh: ref.read(provider.notifier).refresh,
          skeleton: const BandCardSkeleton(),
          itemBuilder: (checkIn) => ProfileCheckinCard(
            checkin: checkIn,
            onTap: () => context.push('/checkins/${checkIn.id}'),
          ),
          empty: const EmptyStateWidget(
            type: EmptyStateType.general,
            customTitle: 'No check-ins yet',
            customMessage: 'Shows appear here after checking in.',
          ),
        ),
      ),
    );
  }
}
