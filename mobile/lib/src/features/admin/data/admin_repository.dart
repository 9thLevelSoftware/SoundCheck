import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/providers/providers.dart';

/// Reported or automatically flagged content waiting for a decision.
class ModerationItem {
  const ModerationItem({
    required this.id,
    required this.contentType,
    required this.contentId,
    required this.source,
    this.authorId,
    this.authorUsername,
    this.contentText,
    this.imageUrls = const [],
    this.reportCount = 0,
    this.reportReasons = const [],
    this.reportDescriptions = const [],
  });

  factory ModerationItem.fromJson(Map<String, dynamic> json) {
    List<String> strings(String key) => [
      ...?(json[key] as List?)?.whereType<String>(),
    ];
    return ModerationItem(
      id: json['id'] as String,
      contentType: json['contentType'] as String,
      contentId: json['contentId'] as String,
      source: json['source'] as String,
      authorId: json['authorId'] as String?,
      authorUsername: json['authorUsername'] as String?,
      contentText: json['contentText'] as String?,
      imageUrls: strings('imageUrls'),
      reportCount: json['reportCount'] as int? ?? 0,
      reportReasons: strings('reportReasons'),
      reportDescriptions: strings('reportDescriptions'),
    );
  }

  final String id;
  final String contentType;
  final String contentId;
  final String source;
  final String? authorId;
  final String? authorUsername;
  final String? contentText;
  final List<String> imageUrls;
  final int reportCount;
  final List<String> reportReasons;
  final List<String> reportDescriptions;
}

/// Someone asking to manage a venue or band page.
class PendingClaim {
  const PendingClaim({
    required this.id,
    required this.entityType,
    required this.entityId,
    this.entityName,
    this.userId,
    this.userName,
    this.userEmail,
    this.evidenceText,
    this.evidenceUrl,
  });

  factory PendingClaim.fromJson(Map<String, dynamic> json) => PendingClaim(
    id: json['id'] as String,
    entityType: json['entityType'] as String,
    entityId: json['entityId'] as String,
    entityName: json['entityName'] as String?,
    userId: json['userId'] as String?,
    userName: json['userName'] as String?,
    userEmail: json['userEmail'] as String?,
    evidenceText: json['evidenceText'] as String?,
    evidenceUrl: json['evidenceUrl'] as String?,
  );

  final String id;
  final String entityType;
  final String entityId;
  final String? entityName;
  final String? userId;
  final String? userName;
  final String? userEmail;
  final String? evidenceText;
  final String? evidenceUrl;
}

enum ModerationAction {
  approve('approved'),
  remove('removed'),
  warn('user_warned');

  const ModerationAction(this.value);

  final String value;
}

/// Admin endpoints. The server checks for admin rights on every call.
class AdminRepository {
  AdminRepository(this._client);

  final DioClient _client;

  Future<({List<ModerationItem> items, int total})> getModerationQueue() async {
    final response = await _client.get(
      '/admin/moderation',
      queryParameters: {'page': 1, 'limit': 50},
    );
    return (
      items: [
        for (final item in response.data['data'] as List)
          ModerationItem.fromJson(item as Map<String, dynamic>),
      ],
      total: response.data['pagination']['total'] as int,
    );
  }

  Future<void> review(String itemId, ModerationAction action, String notes) =>
      _client.patch(
        '/admin/moderation/$itemId',
        data: {
          'action': action.value,
          if (notes.trim().isNotEmpty) 'notes': notes.trim(),
        },
      );

  Future<List<PendingClaim>> getPendingClaims() async {
    final response = await _client.get('/admin/claims/pending');
    return [
      for (final claim in response.data['data'] as List)
        PendingClaim.fromJson(claim as Map<String, dynamic>),
    ];
  }

  Future<void> reviewClaim(
    String claimId, {
    required bool approve,
    String notes = '',
  }) => _client.put(
    '/admin/claims/$claimId/review',
    data: {
      'status': approve ? 'approved' : 'denied',
      if (notes.trim().isNotEmpty) 'reviewNotes': notes.trim(),
    },
  );
}

final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => AdminRepository(ref.watch(dioClientProvider)),
);

final moderationQueueProvider =
    FutureProvider.autoDispose<({List<ModerationItem> items, int total})>(
      (ref) => ref.watch(adminRepositoryProvider).getModerationQueue(),
    );

final pendingClaimsProvider = FutureProvider.autoDispose<List<PendingClaim>>(
  (ref) => ref.watch(adminRepositoryProvider).getPendingClaims(),
);
