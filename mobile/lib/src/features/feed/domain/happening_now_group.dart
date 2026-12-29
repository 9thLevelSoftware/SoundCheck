import 'package:freezed_annotation/freezed_annotation.dart';

part 'happening_now_group.freezed.dart';
part 'happening_now_group.g.dart';

/// A group of friends at the same event (Happening Now tab)
@freezed
sealed class HappeningNowGroup with _$HappeningNowGroup {
  const factory HappeningNowGroup({
    required String eventId,
    required String eventName,
    required String venueName,
    required List<HappeningNowFriend> friends,
    required int totalFriendCount,
    required String lastCheckinAt,
  }) = _HappeningNowGroup;

  factory HappeningNowGroup.fromJson(Map<String, dynamic> json) =>
      _$HappeningNowGroupFromJson(json);
}

/// A friend in a Happening Now group
@freezed
sealed class HappeningNowFriend with _$HappeningNowFriend {
  const factory HappeningNowFriend({
    required String userId,
    required String username,
    String? profileImageUrl,
  }) = _HappeningNowFriend;

  factory HappeningNowFriend.fromJson(Map<String, dynamic> json) =>
      _$HappeningNowFriendFromJson(json);
}
