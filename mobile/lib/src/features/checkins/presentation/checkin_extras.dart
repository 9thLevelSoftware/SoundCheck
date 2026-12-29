import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../domain/nearby_event.dart';
import 'photo_upload_sheet.dart';
import 'providers/checkin_providers.dart';
import 'rating_bottom_sheet.dart';

/// Rate the bands, rate the venue and add photos to your own check-in.
class CheckinExtras extends ConsumerStatefulWidget {
  const CheckinExtras({
    required this.checkinId,
    required this.lineup,
    this.venueName,
    this.photoCount = 0,
    super.key,
  });

  final String checkinId;
  final List<NearbyEventLineup> lineup;
  final String? venueName;
  final int photoCount;

  @override
  ConsumerState<CheckinExtras> createState() => _CheckinExtrasState();
}

class _CheckinExtrasState extends ConsumerState<CheckinExtras> {
  bool _bandsRated = false;
  bool _venueRated = false;
  int _addedPhotos = 0;

  Future<void> _rate(int tab) async {
    final saved = await RatingBottomSheet.show(
      context,
      checkinId: widget.checkinId,
      lineup: widget.lineup,
      venueName: widget.venueName,
      initialTab: tab,
    );
    if (saved != true || !mounted) return;
    setState(() {
      if (tab == 0) _bandsRated = true;
      if (tab == 1) _venueRated = true;
    });
  }

  void _addPhotos() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => PhotoUploadSheet(
        checkinId: widget.checkinId,
        existingPhotoCount: widget.photoCount + _addedPhotos,
        onComplete: (updated) {
          ref.invalidate(checkInDetailProvider(widget.checkinId));
          if (!mounted) return;
          setState(
            () => _addedPhotos =
                (updated.imageUrls?.length ?? 0) - widget.photoCount,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Add to your check-in',
          style: TextStyle(
            color: AppTheme.textSecondary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        if (widget.lineup.isNotEmpty) ...[
          _ExtraTile(
            icon: Icons.star,
            iconColor: AppTheme.voltLime,
            label: widget.lineup.length == 1
                ? 'Rate the band'
                : 'Rate the bands',
            completed: _bandsRated,
            onTap: () => _rate(0),
          ),
          const SizedBox(height: 8),
        ],
        _ExtraTile(
          icon: Icons.location_on,
          iconColor: AppTheme.hotOrange,
          label: 'Rate the venue',
          completed: _venueRated,
          onTap: () => _rate(1),
        ),
        const SizedBox(height: 8),
        _ExtraTile(
          icon: Icons.camera_alt,
          iconColor: AppTheme.electricBlue,
          label: 'Add photos',
          completed: _addedPhotos > 0,
          onTap: _addPhotos,
        ),
      ],
    );
  }
}

class _ExtraTile extends StatelessWidget {
  const _ExtraTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.completed,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final bool completed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label${completed ? ", completed" : ""}',
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: completed
                  ? AppTheme.voltLime.withValues(alpha: 0.5)
                  : Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: iconColor, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (completed)
                const Icon(
                  Icons.check_circle,
                  color: AppTheme.voltLime,
                  size: 24,
                )
              else
                const Icon(Icons.chevron_right, color: AppTheme.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
