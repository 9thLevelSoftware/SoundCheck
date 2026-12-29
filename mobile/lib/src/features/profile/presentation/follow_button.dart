import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../feed/presentation/providers/feed_providers.dart';

/// Whether the signed-in user follows [userId].
final followStatusProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  userId,
) async {
  final response = await ref
      .watch(dioClientProvider)
      .get('/follow/$userId/status');
  return (response.data['data'] as Map<String, dynamic>)['isFollowing'] == true;
});

/// Follow or unfollow another user.
class FollowButton extends ConsumerStatefulWidget {
  const FollowButton({required this.userId, super.key});

  final String userId;

  @override
  ConsumerState<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends ConsumerState<FollowButton> {
  bool _saving = false;

  Future<void> _toggle(bool isFollowing) async {
    setState(() => _saving = true);
    try {
      final client = ref.read(dioClientProvider);
      final path = '/follow/${widget.userId}';
      await (isFollowing ? client.delete(path) : client.post(path));
      if (!mounted) return;
      ref.invalidate(followStatusProvider(widget.userId));
      ref.invalidate(friendsFeedProvider);
      await ref.read(followStatusProvider(widget.userId).future);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isFollowing
                ? 'Could not unfollow. Try again.'
                : 'Could not follow. Try again.',
          ),
          backgroundColor: AppTheme.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFollowing = ref.watch(followStatusProvider(widget.userId)).value;
    final onPressed = _saving || isFollowing == null
        ? null
        : () => _toggle(isFollowing);

    return SizedBox(
      width: double.infinity,
      child: isFollowing == true
          ? OutlinedButton.icon(
              onPressed: onPressed,
              icon: const Icon(Icons.check),
              label: const Text('Following'),
            )
          : ElevatedButton.icon(
              onPressed: onPressed,
              icon: const Icon(Icons.person_add_outlined),
              label: const Text('Follow'),
            ),
    );
  }
}
