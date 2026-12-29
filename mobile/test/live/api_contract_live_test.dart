// Runs the app's real repositories against a running API and asserts that every
// response parses into the app's models.
//
// Skipped unless SOUNDCHECK_LIVE_API=true. Expects the API on
// http://localhost:3000 with an empty, migrated database:
//
//   SOUNDCHECK_LIVE_API=true flutter test \
//     --dart-define=ENVIRONMENT=dev test/live/api_contract_live_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/core/providers/providers.dart';
import 'package:soundcheck_flutter/src/features/admin/data/admin_repository.dart';
import 'package:soundcheck_flutter/src/features/profile/presentation/follow_list_screen.dart';
import 'package:soundcheck_flutter/src/core/api/dio_client.dart';
import 'package:soundcheck_flutter/src/core/error/failures.dart';
import 'package:soundcheck_flutter/src/features/auth/data/auth_repository.dart';
import 'package:soundcheck_flutter/src/features/auth/domain/user.dart';
import 'package:soundcheck_flutter/src/features/badges/data/badge_repository.dart';
import 'package:soundcheck_flutter/src/features/bands/data/band_repository.dart';
import 'package:soundcheck_flutter/src/features/bands/data/wishlist_repository.dart';
import 'package:soundcheck_flutter/src/features/bands/domain/band.dart';
import 'package:soundcheck_flutter/src/features/checkins/data/checkin_repository.dart';
import 'package:soundcheck_flutter/src/features/discover/data/discovery_repository.dart';
import 'package:soundcheck_flutter/src/features/events/data/rsvp_repository.dart';
import 'package:soundcheck_flutter/src/features/feed/data/feed_repository.dart';
import 'package:soundcheck_flutter/src/features/notifications/data/notification_repository.dart';
import 'package:soundcheck_flutter/src/features/onboarding/data/onboarding_repository.dart';
import 'package:soundcheck_flutter/src/features/profile/data/account_repository.dart';
import 'package:soundcheck_flutter/src/features/profile/data/block_repository.dart';
import 'package:soundcheck_flutter/src/features/profile/data/profile_repository.dart';
import 'package:soundcheck_flutter/src/features/reporting/data/report_repository.dart';
import 'package:soundcheck_flutter/src/features/search/data/search_providers.dart';
import 'package:soundcheck_flutter/src/features/sharing/data/share_repository.dart';
import 'package:soundcheck_flutter/src/features/subscription/data/subscription_repository.dart';
import 'package:soundcheck_flutter/src/features/trending/data/trending_repository.dart';
import 'package:soundcheck_flutter/src/features/venues/data/venue_repository.dart';
import 'package:soundcheck_flutter/src/features/venues/domain/venue.dart';
import 'package:soundcheck_flutter/src/features/verification/data/claim_repository.dart';
import 'package:soundcheck_flutter/src/features/wrapped/data/wrapped_repository.dart';

// Made up per run, for accounts this test registers on a local API
final _password = 'Aa1!${DateTime.now().microsecondsSinceEpoch}';
const _lat = 40.7505;
const _lon = -73.9934;

class _MemoryStorage extends Fake implements FlutterSecureStorage {
  final _values = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values.remove(key);
}

class _Account {
  _Account(this.client, this.user);
  final DioClient client;
  final User user;
}

T _ok<T>(Either<Failure, T> result) =>
    result.fold((f) => fail('${f.runtimeType}: ${f.message}'), (r) => r);

Future<_Account> _signUp(String name) async {
  final storage = _MemoryStorage();
  final client = DioClient(secureStorage: storage);
  final auth = AuthRepository(dioClient: client, secureStorage: storage);
  final email = '$name@example.com';
  _ok(
    await auth.register(
      RegisterRequest(
        email: email,
        password: _password,
        username: name,
        firstName: 'Test',
        lastName: 'User',
      ),
    ),
  );
  final session = _ok(
    await auth.login(LoginRequest(email: email, password: _password)),
  );
  await auth.persistAuthentication(session, isCurrent: () => true);
  return _Account(client, session.user);
}

void main() {
  final live = Platform.environment['SOUNDCHECK_LIVE_API'] == 'true';

  group(
    'live API contract',
    () {
      late _Account ann;
      late _Account bob;
      late Venue venue;
      late Band band;
      late String eventId;
      late String checkinId;
      late String manualCheckinId;

      setUpAll(() async {
        final suffix = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
        ann = await _signUp('ann$suffix');
        bob = await _signUp('bob$suffix');
        venue = await VenueRepository(dioClient: ann.client).createVenue(
          const CreateVenueRequest(
            name: 'Live Contract Hall',
            city: 'New York',
            state: 'NY',
            country: 'US',
            latitude: _lat,
            longitude: _lon,
            venueType: VenueType.club,
          ),
        );
        band = _ok(
          await BandRepository(dioClient: ann.client).createBand(
            CreateBandRequest(name: 'The Contracts $suffix', genre: 'Rock'),
          ),
        );
        // The venue-local calendar date; no clock times, so the whole day is open.
        final today = DateTime.now().toUtc().add(
          Duration(hours: (_lon / 15).round()),
        );
        final event = await ann.client.post(
          '/events',
          data: {
            'venueId': venue.id,
            'bandId': band.id,
            'eventDate': today.toIso8601String().substring(0, 10),
            'eventName': 'Contract Night',
          },
        );
        eventId = event.data['data']['id'] as String;
        await bob.client.post('/follow/${ann.user.id}');
        await ann.client.post('/follow/${bob.user.id}');
      });

      test('nearby events and event check-in', () async {
        final repo = CheckInRepository(dioClient: ann.client);
        final nearby = _ok(await repo.getNearbyEvents(_lat, _lon));
        expect(nearby.map((e) => e.id), contains(eventId));
        final checkin = _ok(
          await repo.createEventCheckIn(
            eventId: eventId,
            locationLat: _lat,
            locationLon: _lon,
          ),
        );
        checkinId = checkin.id;
        expect(checkin.isVerified, isTrue);
        expect(checkin.band?.name, band.name);
        expect(checkin.venue?.name, venue.name);
      });

      test('manual check-in keeps its rating and note', () async {
        final repo = CheckInRepository(dioClient: bob.client);
        final tags = _ok(await repo.getVibeTags());
        final checkin = _ok(
          await repo.createManualCheckIn(
            bandId: band.id,
            venueId: venue.id,
            rating: 4.5,
            comment: 'Loud',
            vibeTagIds: [tags.first.id],
          ),
        );
        manualCheckinId = checkin.id;
        expect(checkin.rating, 4.5);
        expect(checkin.noteText, 'Loud');
        expect(checkin.band?.name, band.name);
        expect(checkin.venue?.name, venue.name);
        expect(checkin.vibeTags, hasLength(1));
      });

      test('ratings', () async {
        final rated = _ok(
          await CheckInRepository(dioClient: ann.client).submitRatings(
            checkinId,
            bandRatings: [
              {'bandId': band.id, 'rating': 5.0},
            ],
            venueRating: 4.0,
          ),
        );
        expect(rated.venueRating, 4.0);
        expect(rated.bandRatings?.single.rating, 5.0);
      });

      test('toasts and comments', () async {
        final repo = CheckInRepository(dioClient: bob.client);
        _ok(await repo.toastCheckIn(checkinId));
        expect(
          _ok(await repo.getCheckInById(checkinId)).hasUserToasted,
          isTrue,
        );
        expect(
          _ok(await repo.getCheckInToasts(checkinId)).single.user?.username,
          bob.user.username,
        );
        final comment = _ok(await repo.addComment(checkinId, 'Nice'));
        expect(comment.content, 'Nice');
        expect(
          _ok(await repo.getCheckInComments(checkinId)).single.user?.username,
          bob.user.username,
        );
        _ok(await repo.addComment(checkinId, 'Again'));
        _ok(await repo.deleteComment(checkinId, comment.id));
        _ok(await repo.untoastCheckIn(checkinId));
        _ok(await repo.toastCheckIn(checkinId));
      });

      test('check-in lists', () async {
        final repo = CheckInRepository(dioClient: ann.client);
        expect(
          _ok(await repo.getCheckIns(userId: ann.user.id)).single.id,
          checkinId,
        );
        expect(_ok(await repo.getCheckIns(venueId: venue.id)), hasLength(2));
        expect(_ok(await repo.getCheckIns(bandId: band.id)), hasLength(2));
        expect(
          _ok(await repo.getUserRecentCheckIns(bob.user.id)),
          hasLength(1),
        );
        expect(_ok(await repo.getFeed()), isNotEmpty);
      });

      test('feeds', () async {
        final repo = FeedRepository(dioClient: bob.client);
        expect(
          _ok(await repo.getFriendsFeed()).items.map((i) => i.checkinId),
          contains(checkinId),
        );
        final global = _ok(await repo.getGlobalFeed());
        expect(
          global.items.map((i) => i.checkinId),
          containsAll([checkinId, manualCheckinId]),
        );
        expect(_ok(await repo.getEventFeed(eventId)).items, hasLength(1));
        expect(_ok(await repo.getHappeningNow()), hasLength(1));
        // Nothing counts as unseen until the tab has been opened once.
        expect(_ok(await repo.getUnseenCounts()).friends, 0);
        _ok(
          await repo.markFeedRead(
            'friends',
            DateTime.now().toUtc().toIso8601String(),
            lastSeenCheckinId: checkinId,
          ),
        );
        expect(_ok(await repo.getUnseenCounts()).friends, 0);
        _ok(await repo.registerDeviceToken('contract-token', 'android'));
        _ok(await repo.unregisterDeviceToken('contract-token'));
      });

      test('notifications', () async {
        final repo = NotificationRepository(dioClient: ann.client);
        final feed = _ok(await repo.getNotifications());
        final types = feed.notifications.map((n) => n.type).toSet();
        expect(types, containsAll(['toast', 'comment', 'new_follower']));
        expect(feed.unreadCount, greaterThan(0));
        expect(_ok(await repo.getUnreadCount()), feed.unreadCount);
        _ok(await repo.markAsRead(feed.notifications.first.id));
        _ok(await repo.deleteNotification(feed.notifications.last.id));
        _ok(await repo.markAllAsRead());
        expect(_ok(await repo.getUnreadCount()), 0);
      });

      test('bands and wishlist', () async {
        final repo = BandRepository(dioClient: ann.client);
        final detail = _ok(await repo.getBandById(band.id));
        expect(detail.upcomingShows, isNotEmpty);
        expect(detail.aggregate?.totalRatings, greaterThan(0));
        expect(_ok(await repo.getBands(search: 'Contracts')), isNotEmpty);
        expect(_ok(await repo.getBands(genre: 'Rock')), isNotEmpty);
        _ok(await repo.getPopularBands());
        _ok(await repo.getTrendingBands());
        _ok(await repo.getGenres());
        final wishlist = WishlistRepository(dioClient: ann.client);
        _ok(await wishlist.add(band.id));
        expect(_ok(await wishlist.isWishlisted(band.id)), isTrue);
        _ok(await wishlist.removeByBandId(band.id));
        expect(_ok(await wishlist.isWishlisted(band.id)), isFalse);
      });

      test('venues', () async {
        final repo = VenueRepository(dioClient: ann.client);
        final detail = await repo.getVenueById(venue.id);
        expect(detail.name, venue.name);
        expect(
          (await repo.getVenues(page: 1, limit: 20, search: 'Contract')).venues,
          isNotEmpty,
        );
        await repo.getVenues(
          page: 1,
          limit: 20,
          city: 'New York',
          venueType: 'club',
          sortBy: 'rating',
        );
        await repo.getPopularVenues();
        expect(
          await repo.getNearbyVenues(latitude: _lat, longitude: _lon),
          isNotEmpty,
        );
      });

      test('discover, trending and search', () async {
        final repo = DiscoveryRepository(dioClient: bob.client);
        expect(
          _ok(await repo.getNearbyUpcoming(lat: _lat, lon: _lon)),
          isNotEmpty,
        );
        expect(
          _ok(await repo.getTrendingNearby(lat: _lat, lon: _lon)),
          isNotEmpty,
        );
        expect(_ok(await repo.getEventsByGenre(genre: 'Rock')), isNotEmpty);
        _ok(await repo.getRecommendations(lat: _lat, lon: _lon));
        _ok(await repo.getRecommendations());
        expect(_ok(await repo.searchEvents(query: 'Contract')), isNotEmpty);
        expect(
          _ok(
            await TrendingRepository(
              dioClient: bob.client,
            ).getTrendingNearby(lat: _lat, lon: _lon),
          ),
          isNotEmpty,
        );
        final search = await bob.client.get(
          '/search',
          queryParameters: {
            'q': 'Contract',
            'types': 'band,venue,event,user',
            'limit': 10,
          },
        );
        final results = SearchResults.fromJson(
          search.data['data'] as Map<String, dynamic>,
        );
        expect(results.bands, isNotEmpty);
        expect(results.venues, isNotEmpty);
        expect(results.events, isNotEmpty);
        final users = await bob.client.get(
          '/search',
          queryParameters: {'q': ann.user.username, 'types': 'user'},
        );
        expect(
          SearchResults.fromJson(
            users.data['data'] as Map<String, dynamic>,
          ).users,
          isNotEmpty,
        );
        await bob.client.get(
          '/search/users',
          queryParameters: {'q': ann.user.username, 'limit': 10},
        );
        await bob.client.get('/discover/users/suggestions');
      });

      test('RSVP', () async {
        final repo = RsvpRepository(dioClient: ann.client);
        expect(_ok(await repo.toggleRsvp(eventId)), isTrue);
        expect(_ok(await repo.getUserRsvps()), contains(eventId));
        final friends = _ok(
          await RsvpRepository(dioClient: bob.client).getFriendsGoing(eventId),
        );
        expect(friends.friends.single.username, ann.user.username);
        expect(_ok(await repo.toggleRsvp(eventId)), isFalse);
      });

      test('badges', () async {
        final repo = BadgeRepository(dioClient: ann.client);
        expect(_ok(await repo.getAllBadges()), isNotEmpty);
        // Awards normally run half a minute after a check-in.
        await ann.client.post('/badges/check-awards');
        expect(_ok(await repo.getMyBadges()), isNotEmpty);
        expect(_ok(await repo.getMyBadges()).first.badge, isNotNull);
        expect(_ok(await repo.getUserBadges(ann.user.id)), isNotEmpty);
        _ok(await repo.getMyProgress());
        _ok(await repo.getRarity());
      });

      test('profiles', () async {
        final repo = ProfileRepository(dioClient: bob.client);
        expect(_ok(await repo.getUserStatistics(ann.user.id)).totalCheckins, 1);
        expect(_ok(await repo.getConcertCred(ann.user.id)).totalShows, 1);
        final profile = await bob.client.get('/users/${ann.user.id}');
        expect(profile.data['data']['username'], ann.user.username);
        final storage = _MemoryStorage();
        final auth = AuthRepository(
          dioClient: ann.client,
          secureStorage: storage,
        );
        expect(_ok(await auth.getMe()).id, ann.user.id);
        final updated = _ok(
          await auth.updateProfile({'bio': 'Hi', 'location': 'NYC'}),
        );
        expect(updated.bio, 'Hi');
        expect(_ok(await auth.checkUsernameAvailability('freename')), isTrue);
        final export = await ann.client.get('/users/export');
        expect(jsonEncode(export.data), contains(checkinId));
      });

      test('onboarding', () async {
        final repo = OnboardingRepository(dioClient: ann.client);
        _ok(await repo.saveGenrePreferences(['Rock', 'Metal', 'Punk']));
        expect(_ok(await repo.getGenrePreferences()), hasLength(3));
        _ok(await repo.completeOnboarding());
        expect(_ok(await repo.isOnboardingComplete()), isTrue);
      });

      test('claims', () async {
        final repo = ClaimRepository(client: ann.client);
        _ok(
          await repo.submitClaim(
            entityType: 'venue',
            entityId: venue.id,
            evidenceText: 'I own this venue.',
          ),
        );
        expect(_ok(await repo.getMyClaims()).single.entityName, venue.name);
      });

      test('wrapped and subscription', () async {
        final repo = WrappedRepository(ann.client);
        final stats = _ok(await repo.getWrappedStats(DateTime.now().year));
        expect(stats.totalShows, 1);
        expect(
          (await repo.getWrappedDetailStats(DateTime.now().year)).isLeft(),
          isTrue,
        );
        expect(
          _ok(await SubscriptionRepository(ann.client).getStatus()).isPremium,
          isFalse,
        );
      });

      test('share card is not throttled by ordinary browsing', () async {
        final result = await ShareRepository(
          ann.client,
        ).generateCheckinCard(checkinId);
        expect(
          result.fold((f) => f, (_) => null),
          isNot(isA<RateLimitFailure>()),
        );
      });

      test('reports and blocks', () async {
        _ok(
          await ReportRepository(dioClient: bob.client).submitReport(
            contentType: 'checkin',
            contentId: checkinId,
            reason: 'spam',
          ),
        );
        final repo = BlockRepository(dioClient: bob.client);
        _ok(await repo.blockUser(ann.user.id));
        expect(_ok(await repo.isBlocked(ann.user.id)), isTrue);
        expect(
          _ok(await repo.getBlockedUsers()).single['blockedUser']['username'],
          ann.user.username,
        );
        final feed = FeedRepository(dioClient: bob.client);
        expect(
          _ok(await feed.getGlobalFeed()).items.map((i) => i.userId),
          isNot(contains(ann.user.id)),
        );
        _ok(await repo.unblockUser(ann.user.id));
      });

      test('follow lists', () async {
        final container = ProviderContainer(
          overrides: [dioClientProvider.overrideWithValue(ann.client)],
        );
        addTearDown(container.dispose);
        // Blocking removed the follows of the earlier tests.
        await bob.client.post('/follow/${ann.user.id}');
        final followers = await container.read(
          followListProvider((
            userId: ann.user.id,
            list: FollowList.followers,
          )).future,
        );
        expect(followers.users.single.id, bob.user.id);
        final profile = await bob.client.get('/users/${ann.user.id}');
        expect(User.fromJson(profile.data['data']).followersCount, 1);
      });

      test('account settings and password', () async {
        final repo = AccountRepository(bob.client);
        final settings = _ok(await repo.getSettings());
        expect(settings.isAdmin, isFalse);
        expect(settings.linkedProviders, isEmpty);
        final wrong = await repo.changePassword(
          currentPassword: 'not it',
          newPassword: '${_password}x',
        );
        expect(
          wrong.fold((failure) => failure.message, (_) => null),
          'That password is not correct',
        );
        _ok(
          await repo.changePassword(
            currentPassword: _password,
            newPassword: '${_password}x',
          ),
        );
        _ok(await repo.getSettings());
        final providers = await bob.client.get('/auth/social/providers');
        expect(providers.data['data']['providers'], isA<List<dynamic>>());
      });

      test(
        'admin review of reports and claims',
        () async {
          final result = await Process.run('psql', [
            Platform.environment['SOUNDCHECK_LIVE_DATABASE_URL']!,
            '-c',
            "UPDATE users SET is_admin = true WHERE id = '${bob.user.id}'",
          ]);
          expect(result.exitCode, 0, reason: '${result.stderr}');
          expect(
            _ok(await AccountRepository(bob.client).getSettings()).isAdmin,
            isTrue,
          );
          final admin = AdminRepository(bob.client);
          ModerationItem? find(List<ModerationItem> items) =>
              items.where((item) => item.contentId == checkinId).firstOrNull;
          final item = find((await admin.getModerationQueue()).items)!;
          expect(item.authorUsername, ann.user.username);
          expect(item.reportReasons, ['spam']);
          await admin.review(item.id, ModerationAction.warn, 'first time');
          expect(find((await admin.getModerationQueue()).items), isNull);
          final notifications = await ann.client.get('/notifications');
          expect(
            jsonEncode(notifications.data),
            contains('moderation_warning'),
          );

          for (final claim in await admin.getPendingClaims()) {
            if (claim.userId == ann.user.id) {
              await admin.reviewClaim(claim.id, approve: false, notes: 'No');
            }
          }
          expect(
            (await admin.getPendingClaims()).map((claim) => claim.userId),
            isNot(contains(ann.user.id)),
          );
        },
        skip: Platform.environment['SOUNDCHECK_LIVE_DATABASE_URL'] == null
            ? 'Set SOUNDCHECK_LIVE_DATABASE_URL to make an admin'
            : false,
      );

      test('account deletion can be requested and cancelled', () async {
        final repo = AccountRepository(ann.client);
        _ok(await repo.requestAccountDeletion());
        final response = await Dio().post<dynamic>(
          'http://localhost:3000/api/users/login',
          data: {'email': ann.user.email, 'password': _password},
          options: Options(validateStatus: (_) => true),
        );
        expect(response.statusCode, isNot(500), reason: '${response.data}');
        _ok(await repo.getDeletionStatus());
        _ok(await repo.cancelDeletion());
      });

      test('logging out ends the session on the server', () async {
        final account = await _signUp(
          'out${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
        );
        final session = await account.client.authSessionStore.readSession();
        final auth = AuthRepository(
          dioClient: account.client,
          secureStorage: _MemoryStorage(),
        );
        _ok(await auth.logout());
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final refresh = await Dio().post<dynamic>(
          'http://localhost:3000/api/tokens/refresh',
          data: {'refreshToken': session!.refreshToken},
          options: Options(validateStatus: (_) => true),
        );
        expect(refresh.statusCode, 401);
      });

      test('check-in deletion', () async {
        _ok(
          await CheckInRepository(
            dioClient: bob.client,
          ).deleteCheckIn(manualCheckinId),
        );
      });
    },
    skip: live ? false : 'Set SOUNDCHECK_LIVE_API=true with a local API',
  );
}
