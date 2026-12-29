import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/error_state_widget.dart';
import '../../auth/domain/user.dart';

enum FollowList {
  followers('Followers', 'No followers yet'),
  following('Following', 'Not following anyone yet');

  const FollowList(this.title, this.emptyMessage);

  final String title;
  final String emptyMessage;
}

typedef FollowPage = ({List<User> users, int total});
typedef _ListKey = ({String userId, FollowList list});

const _pageSize = 50;

/// Pages of a user's followers, or of the users they follow.
final followListProvider = AsyncNotifierProvider.autoDispose
    .family<FollowListNotifier, FollowPage, _ListKey>(FollowListNotifier.new);

class FollowListNotifier extends AsyncNotifier<FollowPage> {
  FollowListNotifier(this._key);

  final _ListKey _key;
  bool _loadingMore = false;
  int _page = 1;

  @override
  Future<FollowPage> build() {
    _page = 1;
    return _fetch(1);
  }

  Future<FollowPage> _fetch(int page) async {
    final response = await ref
        .read(dioClientProvider)
        .get(
          '/users/${_key.userId}/${_key.list.name}',
          queryParameters: {'page': page, 'limit': _pageSize},
        );
    final data = response.data['data'] as Map<String, dynamic>;
    return (
      users: [
        for (final user in data['users'] as List)
          User.fromJson(user as Map<String, dynamic>),
      ],
      total: data['total'] as int,
    );
  }

  /// Throws if the page cannot be loaded; what is shown already stays.
  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || _loadingMore) return;
    _loadingMore = true;
    try {
      final next = await _fetch(_page + 1);
      if (!ref.mounted) return;
      _page++;
      // Someone may have followed in between and pushed a user onto this page.
      final known = {for (final user in current.users) user.id};
      final users = [
        ...current.users,
        ...next.users.where((user) => !known.contains(user.id)),
      ];
      state = AsyncData((
        users: users,
        total: next.users.isEmpty ? users.length : next.total,
      ));
    } finally {
      _loadingMore = false;
    }
  }
}

class FollowListScreen extends ConsumerWidget {
  const FollowListScreen({required this.userId, required this.list, super.key});

  final String userId;
  final FollowList list;

  Future<void> _loadMore(
    BuildContext context,
    FollowListNotifier notifier,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await notifier.loadMore();
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not load more. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = followListProvider((userId: userId, list: list));
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(list.title),
      ),
      body: BrandGradientBackground(
        heroAsset: AppTheme.profileBackdropAsset,
        heroOpacity: 0.24,
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(provider.future),
          child: ref
              .watch(provider)
              .when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, stack) => ListView(
                  children: [
                    ErrorStateWidget(
                      error: error,
                      stackTrace: stack,
                      onRetry: () => ref.invalidate(provider),
                    ),
                  ],
                ),
                data: (page) => page.users.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(AppTheme.spacing32),
                        children: [
                          Text(list.emptyMessage, textAlign: TextAlign.center),
                        ],
                      )
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount:
                            page.users.length +
                            (page.users.length < page.total ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index == page.users.length) {
                            return TextButton(
                              onPressed: () => _loadMore(
                                context,
                                ref.read(provider.notifier),
                              ),
                              child: const Text('Show more'),
                            );
                          }
                          return _UserTile(user: page.users[index]);
                        },
                      ),
              ),
        ),
      ),
    );
  }
}

class _UserTile extends StatelessWidget {
  const _UserTile({required this.user});

  final User user;

  @override
  Widget build(BuildContext context) {
    final photo = user.profileImageUrl;
    final name = [?user.firstName, ?user.lastName].join(' ').trim();
    return ListTile(
      leading: CircleAvatar(
        backgroundImage: photo == null
            ? null
            : CachedNetworkImageProvider(photo),
        child: photo == null ? Text(user.username[0].toUpperCase()) : null,
      ),
      title: Text(name.isEmpty ? user.username : name),
      subtitle: name.isEmpty ? null : Text('@${user.username}'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/users/${user.id}'),
    );
  }
}

/// Follower and following counts, each opening its list.
class FollowCounts extends StatelessWidget {
  const FollowCounts({required this.user, super.key});

  final User user;

  @override
  Widget build(BuildContext context) {
    Widget count(int value, String label, FollowList list) => TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacing8),
        foregroundColor: AppTheme.textPrimary,
      ),
      onPressed: () => context.push('/users/${user.id}/${list.name}'),
      child: Text('$value $label'),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        count(
          user.followersCount,
          user.followersCount == 1 ? 'follower' : 'followers',
          FollowList.followers,
        ),
        count(user.followingCount, 'following', FollowList.following),
      ],
    );
  }
}
