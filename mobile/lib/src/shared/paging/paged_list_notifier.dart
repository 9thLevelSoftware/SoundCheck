import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The rows loaded so far of a list that the server hands out in pages.
class PagedItems<T> {
  const PagedItems({
    this.items = const [],
    this.hasMore = true,
    this.isLoading = false,
    this.error,
  });

  final List<T> items;
  final bool hasMore;
  final bool isLoading;

  /// Why the last load failed, or null.
  final Object? error;
}

/// Loads a list page by page.
///
/// A subclass watches its filters in [build] and returns [startOver], so a
/// changed filter loads the list again from its first page.
abstract class PagedListNotifier<T> extends Notifier<PagedItems<T>> {
  static const pageSize = 20;

  int _page = 0;
  int _latestLoad = 0;

  Future<List<T>> fetchPage(int page);

  PagedItems<T> startOver() {
    final load = ++_latestLoad;
    Future.microtask(() => _fetch(load, 1));
    return PagedItems<T>(isLoading: true);
  }

  Future<void> loadMore() async {
    if (state.isLoading || !state.hasMore) return;
    await _load(_page + 1);
  }

  /// Load the first page again, keeping the current rows until it arrives.
  Future<void> refresh() => _load(1);

  Future<void> _load(int page) {
    state = PagedItems(
      items: state.items,
      hasMore: state.hasMore,
      isLoading: true,
    );
    return _fetch(++_latestLoad, page);
  }

  Future<void> _fetch(int load, int page) async {
    // An answer for filters that have changed since must not be shown.
    bool isStale() => !ref.mounted || load != _latestLoad;

    if (isStale()) return;
    try {
      final rows = await fetchPage(page);
      if (isStale()) return;
      _page = page;
      state = PagedItems(
        items: page == 1 ? rows : [...state.items, ...rows],
        hasMore: rows.length == pageSize,
      );
    } catch (error) {
      if (isStale()) return;
      state = PagedItems(
        items: state.items,
        hasMore: state.hasMore,
        error: error,
      );
    }
  }
}
