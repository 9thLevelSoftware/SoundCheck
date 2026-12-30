import 'dart:async';

import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../../../../core/providers/providers.dart';
import '../../../bands/presentation/providers/band_providers.dart';
import '../../../feed/presentation/providers/feed_providers.dart';
import '../../../profile/presentation/checkin_history_screen.dart';
import '../../../profile/presentation/providers/profile_providers.dart';
import 'checkin_providers.dart';

/// Reload what shows check-ins, after one was added, rated or deleted.
///
/// The tabs stay alive in the background, so without this they keep showing
/// what they loaded before. Pass `ref.invalidate` and the auth notifier.
void refreshCheckins(
  void Function(ProviderOrFamily provider) invalidate,
  AuthState auth,
) {
  for (final provider in <ProviderOrFamily>[
    globalFeedProvider,
    friendsFeedProvider,
    happeningNowProvider,
    nearbyEventsProvider,
    userCheckInsProvider,
    userRecentCheckinsProvider,
    checkinHistoryProvider,
    concertCredProvider,
    userBadgesProvider,
    bandGlobalCheckinsProvider,
    bandUserCheckinsProvider,
  ]) {
    invalidate(provider);
  }
  // The counts on the profile belong to the user.
  unawaited(auth.refreshUser());
}
