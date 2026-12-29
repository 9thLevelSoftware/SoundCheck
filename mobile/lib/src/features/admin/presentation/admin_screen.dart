import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;
import 'package:go_router/go_router.dart';

import '../../../core/error/failures.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/utils/open_link.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../../shared/widgets/error_state_widget.dart';
import '../data/admin_repository.dart';

/// Reported content and ownership claims. Linked from Settings for admins.
class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const Text('Moderation'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Reports'),
              Tab(text: 'Claims'),
            ],
          ),
        ),
        body: const BrandGradientBackground(
          child: TabBarView(children: [_ReportsTab(), _ClaimsTab()]),
        ),
      ),
    );
  }
}

/// Ask for a note, then run [action]. Returns whether it was carried out.
Future<bool> _decide(
  BuildContext context, {
  required String title,
  required String explanation,
  required String confirmLabel,
  required Future<void> Function(String notes) action,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final notes = await showDialog<String>(
    context: context,
    builder: (_) => _NotesDialog(
      title: title,
      explanation: explanation,
      confirmLabel: confirmLabel,
    ),
  );
  if (notes == null) return false;
  try {
    await action(notes);
    messenger.showSnackBar(const SnackBar(content: Text('Done')));
    return true;
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          error is Failure ? error.message : 'That did not work. Try again.',
        ),
        backgroundColor: AppTheme.error,
      ),
    );
    return false;
  }
}

class _NotesDialog extends StatefulWidget {
  const _NotesDialog({
    required this.title,
    required this.explanation,
    required this.confirmLabel,
  });

  final String title;
  final String explanation;
  final String confirmLabel;

  @override
  State<_NotesDialog> createState() => _NotesDialogState();
}

class _NotesDialogState extends State<_NotesDialog> {
  final _notes = TextEditingController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.explanation),
          const SizedBox(height: AppTheme.spacing16),
          TextField(
            controller: _notes,
            maxLength: 1000,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_notes.text),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _AdminList<T> extends ConsumerWidget {
  const _AdminList({
    required this.provider,
    required this.value,
    required this.emptyMessage,
    required this.itemBuilder,
    this.footer,
  });

  final ProviderBase<Object?> provider;
  final AsyncValue<List<T>> value;
  final String emptyMessage;
  final Widget Function(T item) itemBuilder;
  final String? footer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(provider),
      child: value.when(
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
        data: (items) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(AppTheme.spacing16),
          children: [
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(AppTheme.spacing32),
                child: Text(emptyMessage, textAlign: TextAlign.center),
              ),
            for (final item in items) itemBuilder(item),
            if (footer != null) Text(footer!, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _ReportsTab extends ConsumerWidget {
  const _ReportsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(moderationQueueProvider);
    final hidden = (queue.value?.total ?? 0) - (queue.value?.items.length ?? 0);
    return _AdminList<ModerationItem>(
      provider: moderationQueueProvider,
      value: queue.whenData((value) => value.items),
      emptyMessage: 'Nothing is waiting for review',
      itemBuilder: (item) => _ReportCard(key: ValueKey(item.id), item: item),
      footer: hidden > 0 ? '$hidden more after these' : null,
    );
  }
}

class _ReportCard extends ConsumerWidget {
  const _ReportCard({required this.item, super.key});

  final ModerationItem item;

  String get _label => switch (item.contentType) {
    'user' => 'Account',
    'comment' => 'Comment',
    'photo' => 'Photo',
    _ => 'Check-in',
  };

  Future<void> _review(
    BuildContext context,
    WidgetRef ref,
    ModerationAction action,
  ) async {
    final isAccount = item.contentType == 'user';
    final (title, explanation, confirm) = switch (action) {
      ModerationAction.approve => (
        'Keep it?',
        'It stays visible, or becomes visible again, and the reports are '
            'dismissed.',
        'Keep',
      ),
      ModerationAction.warn => (
        'Warn the author?',
        'They get a notification that it breaks the community rules.'
            '${item.source == 'auto_safesearch' ? ' It stays hidden.' : ' It stays visible.'}',
        'Warn',
      ),
      ModerationAction.remove when isAccount => (
        'Deactivate this account?',
        'The person can no longer sign in. The app has no button to undo this.',
        'Deactivate',
      ),
      ModerationAction.remove => (
        'Remove it?',
        'Nobody will see it any more, and the author is told.',
        'Remove',
      ),
    };
    final done = await _decide(
      context,
      title: title,
      explanation: explanation,
      confirmLabel: confirm,
      action: (notes) =>
          ref.read(adminRepositoryProvider).review(item.id, action, notes),
    );
    if (done && context.mounted) ref.invalidate(moderationQueueProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reasons = item.reportReasons
        .map((reason) => reason.replaceAll('_', ' '))
        .join(', ');
    final gone = item.authorId == null;
    return GlassPanel(
      margin: const EdgeInsets.only(bottom: AppTheme.spacing16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$_label by ${item.authorUsername ?? 'unknown'}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            item.source == 'auto_safesearch'
                ? 'Flagged by the photo check'
                : '${item.reportCount} '
                      '${item.reportCount == 1 ? 'report' : 'reports'}: '
                      '$reasons',
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
          if (gone)
            const Text('This was already deleted.')
          else if (item.contentText case final text?)
            Padding(
              padding: const EdgeInsets.only(top: AppTheme.spacing8),
              child: Text(text),
            ),
          if (item.imageUrls.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppTheme.spacing8),
              child: SizedBox(
                height: 160,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final url in item.imageUrls)
                      Padding(
                        padding: const EdgeInsets.only(
                          right: AppTheme.spacing8,
                        ),
                        child: CachedNetworkImage(
                          imageUrl: url,
                          errorWidget: (_, _, _) =>
                              const Icon(Icons.broken_image_outlined),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          for (final description in item.reportDescriptions.take(5))
            Padding(
              padding: const EdgeInsets.only(top: AppTheme.spacing8),
              child: Text(
                'Reporter: $description',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          Wrap(
            children: [
              if (!gone)
                TextButton(
                  onPressed: () => context.push('/users/${item.authorId}'),
                  child: const Text('Author'),
                ),
              TextButton(
                onPressed: () =>
                    _review(context, ref, ModerationAction.approve),
                child: const Text('Keep'),
              ),
              if (!gone) ...[
                TextButton(
                  onPressed: () => _review(context, ref, ModerationAction.warn),
                  child: const Text('Warn'),
                ),
                TextButton(
                  onPressed: () =>
                      _review(context, ref, ModerationAction.remove),
                  style: TextButton.styleFrom(foregroundColor: AppTheme.error),
                  child: Text(
                    item.contentType == 'user' ? 'Deactivate' : 'Remove',
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _ClaimsTab extends ConsumerWidget {
  const _ClaimsTab();

  Future<void> _review(
    BuildContext context,
    WidgetRef ref,
    PendingClaim claim, {
    required bool approve,
  }) async {
    final name = claim.entityName ?? 'this ${claim.entityType}';
    final done = await _decide(
      context,
      title: approve ? 'Approve this claim?' : 'Deny this claim?',
      explanation: approve
          ? '${claim.userName ?? 'They'} will be able to edit $name.'
          : 'The person can see your note.',
      confirmLabel: approve ? 'Approve' : 'Deny',
      action: (notes) => ref
          .read(adminRepositoryProvider)
          .reviewClaim(claim.id, approve: approve, notes: notes),
    );
    if (done && context.mounted) ref.invalidate(pendingClaimsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _AdminList<PendingClaim>(
      provider: pendingClaimsProvider,
      value: ref.watch(pendingClaimsProvider),
      emptyMessage: 'No claims are waiting for review',
      itemBuilder: (claim) => GlassPanel(
        key: ValueKey(claim.id),
        margin: const EdgeInsets.only(bottom: AppTheme.spacing16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              claim.entityName ?? 'Unknown ${claim.entityType}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              [
                claim.entityType == 'venue' ? 'Venue' : 'Band',
                ?claim.userName,
                ?claim.userEmail,
              ].join(' · '),
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            if (claim.evidenceText case final text?)
              Padding(
                padding: const EdgeInsets.only(top: AppTheme.spacing8),
                child: Text(text),
              ),
            if (claim.evidenceUrl case final url?)
              TextButton(
                onPressed: () => openLink(context, url),
                child: Text(url, overflow: TextOverflow.ellipsis),
              ),
            Wrap(
              children: [
                TextButton(
                  onPressed: () => context.push(
                    claim.entityType == 'venue'
                        ? '/venues/${claim.entityId}'
                        : '/bands/${claim.entityId}',
                  ),
                  child: const Text('Open page'),
                ),
                TextButton(
                  onPressed: () => _review(context, ref, claim, approve: true),
                  child: const Text('Approve'),
                ),
                TextButton(
                  onPressed: () => _review(context, ref, claim, approve: false),
                  style: TextButton.styleFrom(foregroundColor: AppTheme.error),
                  child: const Text('Deny'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
