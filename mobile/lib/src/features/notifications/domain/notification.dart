import 'package:freezed_annotation/freezed_annotation.dart';
import '../../auth/domain/user.dart';
import '../../badges/domain/badge.dart';
import '../../checkins/domain/checkin.dart';

part 'notification.freezed.dart';
part 'notification.g.dart';

/// NotificationType enum
enum NotificationType {
  toast,
  comment,
  badgeEarned,
  friendCheckin,
  showReminder,
  newFollower,
  eventCancelled,
  eventRescheduled,
}

extension NotificationTypeExtension on NotificationType {
  String get value {
    switch (this) {
      case NotificationType.toast:
        return 'toast';
      case NotificationType.comment:
        return 'comment';
      case NotificationType.badgeEarned:
        return 'badge_earned';
      case NotificationType.friendCheckin:
        return 'friend_checkin';
      case NotificationType.showReminder:
        return 'show_reminder';
      case NotificationType.newFollower:
        return 'new_follower';
      case NotificationType.eventCancelled:
        return 'event_cancelled';
      case NotificationType.eventRescheduled:
        return 'event_rescheduled';
    }
  }

  static NotificationType fromString(String value) {
    switch (value) {
      case 'toast':
        return NotificationType.toast;
      case 'comment':
        return NotificationType.comment;
      case 'badge_earned':
        return NotificationType.badgeEarned;
      case 'friend_checkin':
        return NotificationType.friendCheckin;
      case 'show_reminder':
        return NotificationType.showReminder;
      case 'new_follower':
        return NotificationType.newFollower;
      case 'event_cancelled':
        return NotificationType.eventCancelled;
      case 'event_rescheduled':
        return NotificationType.eventRescheduled;
      default:
        return NotificationType.toast;
    }
  }
}

/// AppNotification - Notification entity
/// Named AppNotification to avoid conflict with Flutter's Notification class
@freezed
sealed class AppNotification with _$AppNotification {
  const factory AppNotification({
    required String id,
    required String userId,
    required String type,
    required String createdAt,
    String? updatedAt,
    String? title,
    String? message,
    String? checkinId,
    String? fromUserId,
    String? badgeId,
    String? showId,
    @Default(false) bool isRead,
    // Populated fields
    User? fromUser,
    NotificationCheckIn? checkin,
    Badge? badge,
    NotificationShow? show,
  }) = _AppNotification;

  factory AppNotification.fromJson(Map<String, dynamic> json) =>
      _$AppNotificationFromJson(json);
}

/// The parts of a check-in the notifications API embeds
@freezed
sealed class NotificationCheckIn with _$NotificationCheckIn {
  const factory NotificationCheckIn({
    required String id,
    String? noteText,
    CheckInBand? band,
    CheckInVenue? venue,
  }) = _NotificationCheckIn;

  factory NotificationCheckIn.fromJson(Map<String, dynamic> json) =>
      _$NotificationCheckInFromJson(json);
}

/// The parts of an event the notifications API embeds
@freezed
sealed class NotificationShow with _$NotificationShow {
  const factory NotificationShow({
    required String id,
    String? showDate,
    CheckInBand? band,
    CheckInVenue? venue,
  }) = _NotificationShow;

  factory NotificationShow.fromJson(Map<String, dynamic> json) =>
      _$NotificationShowFromJson(json);
}

/// Notification feed with pagination
@freezed
sealed class NotificationFeed with _$NotificationFeed {
  const factory NotificationFeed({
    required List<AppNotification> notifications,
    required int unreadCount,
    required int total,
    required bool hasMore,
  }) = _NotificationFeed;

  factory NotificationFeed.fromJson(Map<String, dynamic> json) =>
      _$NotificationFeedFromJson(json);
}
