import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/providers/providers.dart';
import '../../data/notification_repository.dart';
import '../../domain/notification.dart';

part 'notification_providers.g.dart';

/// Provider for the notification repository
@Riverpod(keepAlive: true)
NotificationRepository notificationRepository(Ref ref) {
  final dioClient = ref.watch(dioClientProvider);
  return NotificationRepository(dioClient: dioClient);
}

/// Provider for notification feed
@riverpod
Future<NotificationFeed> notificationFeed(Ref ref) async {
  final repository = ref.watch(notificationRepositoryProvider);
  final result = await repository.getNotifications();
  return result.fold((failure) => throw failure, (feed) => feed);
}

/// Provider for unread notification count
@riverpod
Future<int> unreadNotificationCount(Ref ref) async {
  final repository = ref.watch(notificationRepositoryProvider);
  final result = await repository.getUnreadCount();
  return result.fold((failure) => throw failure, (count) => count);
}

// Actions like these are read, not watched, so nothing keeps them alive while
// their request is out. Auto-disposed, they would throw when it comes back.

/// Notifier for marking notification as read
@Riverpod(keepAlive: true)
class MarkNotificationAsRead extends _$MarkNotificationAsRead {
  @override
  Future<void> build() async {}

  Future<bool> markAsRead(String notificationId) async {
    state = const AsyncValue.loading();

    final repository = ref.read(notificationRepositoryProvider);

    final result = await repository.markAsRead(notificationId);
    return result.fold(
      (failure) {
        state = AsyncValue.error(failure, StackTrace.current);
        return false;
      },
      (_) {
        ref.invalidate(notificationFeedProvider);
        ref.invalidate(unreadNotificationCountProvider);
        state = const AsyncValue.data(null);
        return true;
      },
    );
  }
}

/// Notifier for marking all notifications as read
@Riverpod(keepAlive: true)
class MarkAllNotificationsAsRead extends _$MarkAllNotificationsAsRead {
  @override
  Future<void> build() async {}

  Future<int> markAllAsRead() async {
    state = const AsyncValue.loading();

    final repository = ref.read(notificationRepositoryProvider);

    try {
      final result = await repository.markAllAsRead();
      final count = result.fold((failure) => throw failure, (c) => c);

      // Invalidate related providers
      ref.invalidate(notificationFeedProvider);
      ref.invalidate(unreadNotificationCountProvider);

      state = const AsyncValue.data(null);
      return count;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return 0;
    }
  }
}

/// Notifier for deleting a notification
@Riverpod(keepAlive: true)
class DeleteNotification extends _$DeleteNotification {
  @override
  Future<void> build() async {}

  Future<bool> delete(String notificationId) async {
    state = const AsyncValue.loading();

    final repository = ref.read(notificationRepositoryProvider);

    final result = await repository.deleteNotification(notificationId);
    return result.fold(
      (failure) {
        state = AsyncValue.error(failure, StackTrace.current);
        return false;
      },
      (_) {
        ref.invalidate(notificationFeedProvider);
        ref.invalidate(unreadNotificationCountProvider);
        state = const AsyncValue.data(null);
        return true;
      },
    );
  }
}
