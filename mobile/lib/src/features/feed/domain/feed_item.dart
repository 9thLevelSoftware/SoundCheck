// ignore_for_file: invalid_annotation_target
import 'package:freezed_annotation/freezed_annotation.dart';

part 'feed_item.freezed.dart';
part 'feed_item.g.dart';

/// A single item in the social activity feed
@freezed
sealed class FeedItem with _$FeedItem {
  const factory FeedItem({
    required String id,
    required String checkinId,
    required String userId,
    required String username,
    required String eventName,
    required String venueName,
    required String createdAt,
    // Null for a manual (band + venue) check-in
    String? eventId,
    String? userAvatarUrl,
    String? photoUrl,
    @Default(false) bool hasBadgeEarned,
    @Default(0) int toastCount,
    @Default(0) int commentCount,
    @Default(false) bool hasUserToasted,
    String? eventDate,
    String? commentPreview,
  }) = _FeedItem;

  factory FeedItem.fromJson(Map<String, dynamic> json) =>
      _$FeedItemFromJson(json);
}

/// A page of feed items with cursor-based pagination
@freezed
sealed class FeedPage with _$FeedPage {
  const factory FeedPage({
    required List<FeedItem> items,
    String? nextCursor,
    @Default(false) bool hasMore,
  }) = _FeedPage;

  factory FeedPage.fromJson(Map<String, dynamic> json) =>
      _$FeedPageFromJson(json);
}

/// Unseen counts per feed tab for badge display
@freezed
sealed class UnseenCounts with _$UnseenCounts {
  const factory UnseenCounts({
    @Default(0) int friends,
    @Default(0) int event,
    @JsonKey(name: 'happening_now') @Default(0) int happeningNow,
  }) = _UnseenCounts;

  factory UnseenCounts.fromJson(Map<String, dynamic> json) =>
      _$UnseenCountsFromJson(json);
}
