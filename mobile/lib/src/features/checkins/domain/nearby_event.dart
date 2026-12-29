import 'package:freezed_annotation/freezed_annotation.dart';

part 'nearby_event.freezed.dart';
part 'nearby_event.g.dart';

/// NearbyEvent - An event near the user's GPS location
/// Used for the event-first check-in flow
@freezed
sealed class NearbyEvent with _$NearbyEvent {
  const NearbyEvent._();

  const factory NearbyEvent({
    required String id,
    required String eventDate,
    String? eventName,
    String? doorsTime,
    String? startTime,
    String? endTime,
    @Default(false) bool isCancelled,
    @Default(false) bool isSoldOut,
    String? source,
    String? description,
    String? ticketUrl,
    double? ticketPriceMin,
    double? ticketPriceMax,
    double? distanceKm,
    int? checkinCount,
    NearbyEventVenue? venue,
    List<NearbyEventLineup>? lineup,
    // backward compat
    String? bandId,
    NearbyEventBand? band,
  }) = _NearbyEvent;

  factory NearbyEvent.fromJson(Map<String, dynamic> json) =>
      _$NearbyEventFromJson(json);

  /// Everyone on the bill. Older events only carry a single band.
  List<NearbyEventLineup> get bands {
    if (lineup case final entries? when entries.isNotEmpty) return entries;
    if (band case final only?) {
      return [
        NearbyEventLineup(bandId: only.id, isHeadliner: true, band: only),
      ];
    }
    return const [];
  }

  String get title =>
      eventName ?? band?.name ?? bands.firstOrNull?.band?.name ?? 'Live show';
}

/// '20:00:00' as '8:00 PM'. Text in another form is returned as it is.
String formatClockTime(String time) {
  final parts = time.split(':');
  final hour = int.tryParse(parts.first);
  if (parts.length < 2 || hour == null) return time;
  final suffix = hour < 12 ? 'AM' : 'PM';
  return '${hour % 12 == 0 ? 12 : hour % 12}:${parts[1]} $suffix';
}

/// Venue info nested in a nearby event
@freezed
sealed class NearbyEventVenue with _$NearbyEventVenue {
  const factory NearbyEventVenue({
    required String id,
    required String name,
    String? city,
    String? state,
    String? imageUrl,
  }) = _NearbyEventVenue;

  factory NearbyEventVenue.fromJson(Map<String, dynamic> json) =>
      _$NearbyEventVenueFromJson(json);
}

/// Band info nested in a nearby event
@freezed
sealed class NearbyEventBand with _$NearbyEventBand {
  const factory NearbyEventBand({
    required String id,
    required String name,
    String? genre,
    String? imageUrl,
  }) = _NearbyEventBand;

  factory NearbyEventBand.fromJson(Map<String, dynamic> json) =>
      _$NearbyEventBandFromJson(json);
}

/// Lineup entry for an event (band performing at a set)
@freezed
sealed class NearbyEventLineup with _$NearbyEventLineup {
  const factory NearbyEventLineup({
    required String bandId,
    int? setOrder,
    @Default(false) bool isHeadliner,
    NearbyEventBand? band,
  }) = _NearbyEventLineup;

  factory NearbyEventLineup.fromJson(Map<String, dynamic> json) =>
      _$NearbyEventLineupFromJson(json);
}
