import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/services/location_service.dart';
import '../../feed/presentation/providers/feed_providers.dart';
import '../../sharing/presentation/celebration_screen.dart';
import '../domain/nearby_event.dart';
import 'providers/checkin_providers.dart';

/// Whether to offer a check-in for a show on [eventDate] (YYYY-MM-DD).
///
/// Only a rough guide for the button: the API holds the real rule, on the
/// venue's clock. A show that runs past midnight still belongs to its own date.
bool isCheckInDay(String eventDate, {DateTime? now}) {
  final date = DateTime.tryParse(eventDate);
  if (date == null) return false;
  final clock = now ?? DateTime.now();
  final night = clock.hour < 6
      ? clock.subtract(const Duration(days: 1))
      : clock;
  bool sameDay(DateTime other) =>
      date.year == other.year &&
      date.month == other.month &&
      date.day == other.day;
  return sameDay(clock) || sameDay(night);
}

/// Whether the show is over: its date has gone by, and it is no longer a day
/// on which the user can check in.
bool isPastShow(String eventDate, {DateTime? now}) {
  final date = DateTime.tryParse(eventDate);
  if (date == null) return false;
  final clock = now ?? DateTime.now();
  return DateTime(
        date.year,
        date.month,
        date.day,
      ).isBefore(DateTime(clock.year, clock.month, clock.day)) &&
      !isCheckInDay(eventDate, now: clock);
}

/// Check the user in to [event], then replace the current screen with the
/// celebration screen. Failures are shown in a snackbar.
Future<void> checkInToEvent(
  BuildContext context,
  WidgetRef ref,
  NearbyEvent event, {
  Position? position,
}) async {
  final where = position ?? await LocationService.getCurrentPosition();
  if (!context.mounted) return;

  final checkIn = await ref
      .read(createEventCheckInProvider.notifier)
      .submit(
        eventId: event.id,
        locationLat: where?.latitude,
        locationLon: where?.longitude,
      );
  if (!context.mounted) return;

  if (checkIn != null) {
    ref.read(activeEventIdsProvider.notifier).addEventId(event.id);
    context.pushReplacement(
      '/celebration',
      extra: CelebrationParams(
        checkinId: checkIn.id,
        bandName: event.title,
        venueName: event.venue?.name ?? 'Venue',
        earnedBadges: checkIn.earnedBadges ?? const [],
        lineup: event.bands,
      ),
    );
    return;
  }

  final error = checkInErrorText(ref.read(createEventCheckInProvider).error);
  final isDuplicate = isDuplicateCheckIn(error);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        isDuplicate ? "You've already checked in to this event" : error,
        style: isDuplicate ? const TextStyle(color: Colors.black87) : null,
      ),
      backgroundColor: isDuplicate ? AppTheme.warning : AppTheme.error,
    ),
  );
}

/// The message to show for a failed check-in.
String checkInErrorText(Object? error) {
  final text = (error?.toString() ?? '').replaceFirst('Exception: ', '');
  return text.isEmpty ? 'Failed to check in. Please try again.' : text;
}

bool isDuplicateCheckIn(String error) =>
    error.contains('already') ||
    error.contains('duplicate') ||
    error.contains('409');
