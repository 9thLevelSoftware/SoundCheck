import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../widgets/error_state_widget.dart';
import 'paged_list_notifier.dart';

/// Shows [PagedItems], asking for the next page when the end comes into view.
class PagedListView<T> extends StatelessWidget {
  const PagedListView({
    required this.page,
    required this.itemBuilder,
    required this.skeleton,
    required this.empty,
    required this.onLoadMore,
    required this.onRefresh,
    super.key,
  });

  final PagedItems<T> page;
  final Widget Function(T item) itemBuilder;
  final Widget skeleton;
  final Widget empty;
  final VoidCallback onLoadMore;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final items = page.items;
    if (items.isEmpty) {
      if (page.isLoading) {
        return ListView.builder(
          padding: const EdgeInsets.all(AppTheme.spacing16),
          itemCount: 5,
          itemBuilder: (context, index) => skeleton,
        );
      }
      final error = page.error;
      return error == null
          ? empty
          : ErrorStateWidget(error: error, onRetry: onRefresh);
    }

    final hasFooter = page.hasMore || page.error != null;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppTheme.spacing16),
        itemCount: items.length + (hasFooter ? 1 : 0),
        itemBuilder: (context, index) =>
            index < items.length ? itemBuilder(items[index]) : _footer(),
      ),
    );
  }

  Widget _footer() {
    if (page.error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppTheme.spacing8),
        child: Column(
          children: [
            const Text('Could not load the list. Check your connection.'),
            TextButton(
              onPressed: page.hasMore ? onLoadMore : onRefresh,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (!page.isLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onLoadMore());
    }
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppTheme.spacing16),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}
