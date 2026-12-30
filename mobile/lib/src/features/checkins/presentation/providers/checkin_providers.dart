import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/error/failures.dart';
import '../../../../core/providers/providers.dart';
import '../../../../shared/services/location_service.dart';
import '../../../bands/domain/band.dart';
import '../../../feed/presentation/providers/feed_providers.dart';
import '../../data/upload_repository.dart';
import '../../domain/checkin.dart';
import '../../domain/nearby_event.dart';
import '../../domain/vibe_tag.dart';
import '../../domain/toast.dart';
import '../../domain/checkin_comment.dart';

part 'checkin_providers.g.dart';

/// Provider for the upload repository (photo uploads to R2)
@Riverpod(keepAlive: true)
UploadRepository uploadRepository(Ref ref) {
  final dioClient = ref.watch(dioClientProvider);
  return UploadRepository(dioClient: dioClient);
}

/// Provider for tracking band search query during check-in
@riverpod
class BandSearchQuery extends _$BandSearchQuery {
  @override
  String build() => '';

  void setQuery(String query) {
    state = query;
  }

  void clear() {
    state = '';
  }
}

/// Provider for searching bands during check-in
@riverpod
Future<List<Band>> searchBandsForCheckin(Ref ref) async {
  final query = ref.watch(bandSearchQueryProvider);
  if (query.isEmpty) return [];

  // Add debounce by delaying the search
  await Future.delayed(const Duration(milliseconds: 300));

  // Check if the query is still the same after debounce
  if (ref.watch(bandSearchQueryProvider) != query) {
    // Query changed during debounce, throw to cancel this request
    throw Exception('Query changed');
  }

  final bandRepository = ref.watch(bandRepositoryProvider);
  final result = await bandRepository.getBands(search: query, limit: 10);
  return result.fold((failure) => throw failure, (bands) => bands);
}

/// Provider for vibe tags
@riverpod
Future<List<VibeTag>> vibeTags(Ref ref) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getVibeTags();
  return result.fold((failure) => throw failure, (tags) => tags);
}

/// Provider for band check-ins
@riverpod
Future<List<CheckIn>> bandCheckIns(Ref ref, String bandId) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getCheckIns(bandId: bandId);
  return result.fold((failure) => throw failure, (checkIns) => checkIns);
}

/// Provider for venue check-ins
@riverpod
Future<List<CheckIn>> venueCheckIns(Ref ref, String venueId) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getCheckIns(venueId: venueId);
  return result.fold((failure) => throw failure, (checkIns) => checkIns);
}

/// Provider for user's check-ins
@riverpod
Future<List<CheckIn>> userCheckIns(Ref ref, String userId) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getCheckIns(userId: userId);
  return result.fold((failure) => throw failure, (checkIns) => checkIns);
}

/// Provider for a single check-in detail
@riverpod
Future<CheckIn> checkInDetail(Ref ref, String checkInId) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getCheckInById(checkInId);
  return result.fold((failure) => throw failure, (checkIn) => checkIn);
}

/// Provider for check-in toasts
@riverpod
Future<List<Toast>> checkInToasts(Ref ref, String checkInId) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getCheckInToasts(checkInId);
  return result.fold((failure) => throw failure, (toasts) => toasts);
}

/// Provider for check-in comments
@riverpod
Future<List<CheckInComment>> checkInComments(Ref ref, String checkInId) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getCheckInComments(checkInId);
  return result.fold((failure) => throw failure, (comments) => comments);
}

// Actions like these are read, not watched, so nothing keeps them alive while
// their request is out. Auto-disposed, they would throw when it comes back.

/// Notifier for toasting/un-toasting check-ins
@Riverpod(keepAlive: true)
class ToastCheckIn extends _$ToastCheckIn {
  @override
  Future<void> build() async {}

  final _inFlight = <String>{};

  /// Returns whether the user now toasts the check-in.
  Future<bool> toggle(String checkInId, bool hasToasted) async {
    if (!_inFlight.add(checkInId)) return hasToasted;
    state = const AsyncValue.loading();

    final repository = ref.read(checkInRepositoryProvider);

    try {
      final result = hasToasted
          ? await repository.untoastCheckIn(checkInId)
          : await repository.toastCheckIn(checkInId);
      result.fold((failure) => throw failure, (_) {});

      // Invalidate related providers
      ref.invalidate(checkInToastsProvider(checkInId));
      ref.invalidate(checkInDetailProvider(checkInId));
      // Change the card in place: a reload would take the reader back to the
      // first page of the feed.
      if (ref.exists(globalFeedProvider)) {
        ref
            .read(globalFeedProvider.notifier)
            .setToasted(checkInId, toasted: !hasToasted);
      }
      if (ref.exists(friendsFeedProvider)) {
        ref
            .read(friendsFeedProvider.notifier)
            .setToasted(checkInId, toasted: !hasToasted);
      }

      state = const AsyncValue.data(null);
      return !hasToasted;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return hasToasted;
    } finally {
      _inFlight.remove(checkInId);
    }
  }
}

/// Toast a check-in, or take the toast back, and say so if that failed.
Future<void> toggleToast(
  BuildContext context,
  WidgetRef ref,
  String checkInId, {
  required bool hasToasted,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  await ref.read(toastCheckInProvider.notifier).toggle(checkInId, hasToasted);
  if (!context.mounted) return;
  final error = ref.read(toastCheckInProvider).error;
  if (error == null) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        error is Failure ? error.message : 'Could not save your toast.',
      ),
    ),
  );
}

/// Notifier for adding comments
@Riverpod(keepAlive: true)
class AddComment extends _$AddComment {
  @override
  Future<void> build() async {}

  Future<CheckInComment?> submit(String checkInId, String comment) async {
    state = const AsyncValue.loading();

    final repository = ref.read(checkInRepositoryProvider);

    try {
      final result = await repository.addComment(checkInId, comment);
      final newComment = result.fold(
        (failure) => throw failure,
        (comment) => comment,
      );

      // Invalidate comments provider
      ref.invalidate(checkInCommentsProvider(checkInId));
      ref.invalidate(checkInDetailProvider(checkInId));
      ref.invalidate(globalFeedProvider);
      ref.invalidate(friendsFeedProvider);

      state = const AsyncValue.data(null);
      return newComment;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return null;
    }
  }
}

/// Notifier for deleting comments
@Riverpod(keepAlive: true)
class DeleteComment extends _$DeleteComment {
  @override
  Future<void> build() async {}

  Future<bool> delete(String checkInId, String commentId) async {
    state = const AsyncValue.loading();

    final repository = ref.read(checkInRepositoryProvider);

    try {
      final result = await repository.deleteComment(checkInId, commentId);
      result.fold((failure) => throw failure, (_) {});

      // Invalidate comments provider
      ref.invalidate(checkInCommentsProvider(checkInId));
      ref.invalidate(checkInDetailProvider(checkInId));

      state = const AsyncValue.data(null);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }
}

/// Provider for user check-in stats
@riverpod
Future<Map<String, dynamic>> userCheckInStats(Ref ref, String userId) async {
  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getUserStats(userId);
  return result.fold((failure) => throw failure, (stats) => stats);
}

/// Provider for bands that recently played at a venue
/// Extracts unique bands from check-ins at this venue
@riverpod
Future<List<CheckInBand>> venueRecentBands(Ref ref, String venueId) async {
  final checkInRepository = ref.watch(checkInRepositoryProvider);
  final result = await checkInRepository.getCheckIns(
    venueId: venueId,
    limit: 20,
  );
  final checkIns = result.fold(
    (failure) => throw failure,
    (checkIns) => checkIns,
  );

  // Extract unique bands from check-ins
  final seenBandIds = <String>{};
  final bands = <CheckInBand>[];

  for (final checkIn in checkIns) {
    final band = checkIn.band;
    if (band != null && !seenBandIds.contains(band.id)) {
      seenBandIds.add(band.id);
      bands.add(band);
    }
    if (bands.length >= 5) break;
  }

  return bands;
}

// ======== EVENT-FIRST CHECK-IN PROVIDERS ========

/// Provider for nearby events based on GPS location
/// Auto-fetches GPS position and calls getNearbyEvents
@riverpod
Future<List<NearbyEvent>> nearbyEvents(Ref ref) async {
  final position = await LocationService.getCurrentPosition();
  if (position == null) throw const LocationFailure();

  final repository = ref.watch(checkInRepositoryProvider);
  final result = await repository.getNearbyEvents(
    position.latitude,
    position.longitude,
  );
  return result.fold((failure) => throw failure, (events) => events);
}

/// Notifier for creating event-first check-ins (single tap)
@Riverpod(keepAlive: true)
class CreateEventCheckIn extends _$CreateEventCheckIn {
  @override
  Future<void> build() async {}

  Future<CheckIn?> submit({
    required String eventId,
    double? locationLat,
    double? locationLon,
  }) async {
    state = const AsyncValue.loading();

    final repository = ref.read(checkInRepositoryProvider);

    try {
      final result = await repository.createEventCheckIn(
        eventId: eventId,
        locationLat: locationLat,
        locationLon: locationLon,
      );
      final checkIn = result.fold(
        (failure) => throw failure,
        (checkIn) => checkIn,
      );

      // Invalidate feed and nearby events to refresh
      ref.invalidate(globalFeedProvider);
      ref.invalidate(friendsFeedProvider);
      ref.invalidate(nearbyEventsProvider);

      state = const AsyncValue.data(null);
      return checkIn;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return null;
    }
  }
}

/// Notifier for creating manual check-ins (band + venue, no event)
/// Fallback when user can't find their show in nearby events
@Riverpod(keepAlive: true)
class CreateManualCheckIn extends _$CreateManualCheckIn {
  @override
  Future<void> build() async {}

  Future<CheckIn?> submit({
    required String bandId,
    required String venueId,
    double? rating,
    String? comment,
    List<String>? vibeTagIds,
    double? locationLat,
    double? locationLon,
  }) async {
    state = const AsyncValue.loading();

    final repository = ref.read(checkInRepositoryProvider);

    try {
      final result = await repository.createManualCheckIn(
        bandId: bandId,
        venueId: venueId,
        rating: rating,
        comment: comment,
        vibeTagIds: vibeTagIds,
        locationLat: locationLat,
        locationLon: locationLon,
      );
      final checkIn = result.fold(
        (failure) => throw failure,
        (checkIn) => checkIn,
      );

      // Invalidate feed and nearby events to refresh
      ref.invalidate(globalFeedProvider);
      ref.invalidate(friendsFeedProvider);
      ref.invalidate(nearbyEventsProvider);

      state = const AsyncValue.data(null);
      return checkIn;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return null;
    }
  }
}

/// Notifier for submitting per-band and venue ratings
@Riverpod(keepAlive: true)
class SubmitRatings extends _$SubmitRatings {
  @override
  Future<void> build() async {}

  Future<CheckIn?> submit(
    String checkinId, {
    List<Map<String, dynamic>>? bandRatings,
    double? venueRating,
  }) async {
    state = const AsyncValue.loading();

    final repository = ref.read(checkInRepositoryProvider);

    try {
      final result = await repository.submitRatings(
        checkinId,
        bandRatings: bandRatings,
        venueRating: venueRating,
      );
      final checkIn = result.fold(
        (failure) => throw failure,
        (checkIn) => checkIn,
      );

      // Invalidate check-in detail to refresh with new ratings
      ref.invalidate(checkInDetailProvider(checkinId));

      state = const AsyncValue.data(null);
      return checkIn;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return null;
    }
  }
}
