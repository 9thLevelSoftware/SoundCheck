import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/providers/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/brand_widgets.dart';
import '../../../../shared/utils/a11y_utils.dart';
import '../../../../shared/utils/date_formatter.dart';
import '../../../checkins/presentation/providers/checkin_providers.dart';
import '../../../reporting/presentation/widgets/report_bottom_sheet.dart';
import '../../domain/feed_item.dart';

/// Untappd-style balanced feed card showing user + event info + photo + badge indicator
/// Ratings and badges are behind a tap (detail view), not on the card surface
class FeedCard extends ConsumerWidget {
  const FeedCard({required this.item, super.key});

  final FeedItem item;

  String _getTimeAgo(String createdAt) {
    try {
      final dateTime = DateTime.parse(createdAt);
      final now = DateTime.now();
      final difference = now.difference(dateTime);

      if (difference.inMinutes < 1) {
        return 'just now';
      } else if (difference.inMinutes < 60) {
        return '${difference.inMinutes}m ago';
      } else if (difference.inHours < 24) {
        return '${difference.inHours}h ago';
      } else if (difference.inDays < 7) {
        return '${difference.inDays}d ago';
      } else {
        return '${difference.inDays ~/ 7}w ago';
      }
    } catch (e) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeAgo = _getTimeAgo(item.createdAt);
    final currentUserId = ref.watch(authStateProvider).value?.id;
    final isOwnContent = currentUserId != null && item.userId == currentUserId;

    return Semantics(
      label: feedCardSemantics(
        username: item.username,
        eventName: item.eventName,
        venueName: item.venueName,
      ),
      child: GestureDetector(
        onTap: () => context.push('/checkins/${item.checkinId}'),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            gradient: AppTheme.glassGradient,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: AppTheme.neonCyan.withValues(alpha: 0.14),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 18,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: User avatar + action text
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    _UserAvatar(
                      username: item.username,
                      avatarUrl: item.userAvatarUrl,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RichText(
                            text: TextSpan(
                              style: const TextStyle(
                                fontSize: 14,
                                color: AppTheme.textPrimary,
                              ),
                              children: [
                                TextSpan(
                                  text: item.username,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const TextSpan(text: ' checked in at '),
                                TextSpan(
                                  text: item.eventName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.voltLime,
                                  ),
                                ),
                                const TextSpan(text: ' @ '),
                                TextSpan(
                                  text: item.venueName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.voltLime,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (item.eventDate != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                DateFormatter.formatDate(item.eventDate!),
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Report overflow menu (hidden on own content)
                    if (!isOwnContent)
                      PopupMenuButton<String>(
                        icon: const Icon(
                          Icons.more_vert,
                          color: AppTheme.textTertiary,
                          size: 20,
                        ),
                        onSelected: (value) {
                          if (value == 'report') {
                            showReportBottomSheet(
                              context,
                              contentType: 'checkin',
                              contentId: item.checkinId,
                            );
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'report',
                            child: Row(
                              children: [
                                Icon(Icons.flag_outlined, size: 18),
                                SizedBox(width: 8),
                                Text('Report'),
                              ],
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),

              // Photo area or gradient placeholder
              _PhotoArea(
                photoUrl: item.photoUrl,
                hasBadgeEarned: item.hasBadgeEarned,
              ),

              // Footer: Comment preview + Toast + Comment + Timestamp
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      width: 1,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.commentPreview != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          item.commentPreview!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        // Toast button
                        _ActionButton(
                          icon: Icons.sports_bar,
                          label: '${item.toastCount}',
                          isActive: item.hasUserToasted,
                          activeColor: AppTheme.toastGold,
                          onTap: () => toggleToast(
                            context,
                            ref,
                            item.checkinId,
                            hasToasted: item.hasUserToasted,
                          ),
                          semanticLabel: toastButtonSemantics(
                            hasToasted: item.hasUserToasted,
                          ),
                        ),
                        const SizedBox(width: 24),
                        // Comment button
                        _ActionButton(
                          icon: Icons.chat_bubble_outline,
                          label: '${item.commentCount}',
                          isActive: false,
                          onTap: () =>
                              context.push('/checkins/${item.checkinId}'),
                          semanticLabel: commentsButtonSemantics(
                            commentCount: item.commentCount,
                          ),
                        ),
                        const Spacer(),
                        // Timestamp
                        Text(
                          timeAgo,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// User avatar with CachedNetworkImage or initial letter fallback
class _UserAvatar extends StatelessWidget {
  const _UserAvatar({required this.username, this.avatarUrl, double size = 40})
    : _size = size;

  final String username;
  final String? avatarUrl;
  final double _size;

  @override
  Widget build(BuildContext context) {
    if (avatarUrl != null && avatarUrl!.isNotEmpty) {
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: avatarUrl!,
          width: _size,
          height: _size,
          fit: BoxFit.cover,
          placeholder: (context, url) =>
              _InitialAvatar(username: username, size: _size),
          errorWidget: (context, url, error) =>
              _InitialAvatar(username: username, size: _size),
        ),
      );
    }
    return _InitialAvatar(username: username, size: _size);
  }
}

class _InitialAvatar extends StatelessWidget {
  const _InitialAvatar({required this.username, required this.size});

  final String username;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: AppTheme.primaryGradient,
      ),
      child: Center(
        child: Text(
          username.isNotEmpty ? username[0].toUpperCase() : '?',
          style: TextStyle(
            color: Theme.of(context).scaffoldBackgroundColor,
            fontWeight: FontWeight.bold,
            fontSize: size * 0.4,
          ),
        ),
      ),
    );
  }
}

/// Photo area with optional badge earned indicator
class _PhotoArea extends StatelessWidget {
  const _PhotoArea({required this.hasBadgeEarned, this.photoUrl});

  final String? photoUrl;
  final bool hasBadgeEarned;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 200,
      width: double.infinity,
      child: Stack(
        children: [
          // Photo or placeholder
          if (photoUrl != null && photoUrl!.isNotEmpty)
            CachedNetworkImage(
              imageUrl: photoUrl!,
              width: double.infinity,
              height: 200,
              fit: BoxFit.cover,
              placeholder: (context, url) => _GradientPlaceholder(),
              errorWidget: (context, url, error) => _GradientPlaceholder(),
            )
          else
            _GradientPlaceholder(),

          // Bottom gradient overlay for text readability
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              height: 60,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.7),
                  ],
                ),
              ),
            ),
          ),

          // Badge earned indicator (top-right ribbon)
          if (hasBadgeEarned)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.toastGold.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.emoji_events,
                      size: 14,
                      color: Theme.of(context).scaffoldBackgroundColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Badge Earned!',
                      style: TextStyle(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GradientPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 200,
      width: double.infinity,
      child: BrandImagePlaceholder(
        height: 200,
        asset: AppTheme.cardSilverAsset,
        icon: Icons.graphic_eq,
        borderRadius: BorderRadius.zero,
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
    this.activeColor,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;
  final Color? activeColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final color = isActive
        ? (activeColor ?? AppTheme.voltLime)
        : AppTheme.textTertiary;

    return Semantics(
      label: semanticLabel,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
