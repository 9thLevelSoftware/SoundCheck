import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../providers/providers.dart';
import '../services/analytics_service.dart';
import '../services/log_service.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/auth/presentation/register_screen.dart';
import '../../features/auth/presentation/forgot_password_screen.dart';
import '../../features/auth/presentation/reset_password_screen.dart';
import '../../features/feed/presentation/feed_screen.dart';
import '../../features/discover/presentation/discover_screen.dart';
import '../../features/checkins/presentation/checkin_screen.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/profile/presentation/edit_profile_screen.dart';
import '../../features/admin/presentation/admin_screen.dart';
import '../../features/profile/presentation/account_security_screen.dart';
import '../../features/profile/presentation/follow_list_screen.dart';
import '../../features/profile/presentation/settings_screen.dart';
import '../../features/profile/presentation/user_profile_screen.dart';
import '../../features/profile/presentation/blocked_users_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/notifications/presentation/notification_detail_screen.dart';
import '../../features/venues/presentation/venue_detail_screen.dart';
import '../../features/venues/presentation/venues_screen.dart';
import '../../features/bands/presentation/band_detail_screen.dart';
import '../../features/bands/presentation/bands_screen.dart';
import '../../features/saved/presentation/saved_screen.dart';
import '../../features/checkins/presentation/checkin_detail_screen.dart';
import '../../features/badges/presentation/badge_collection_screen.dart';
import '../../features/sharing/presentation/celebration_screen.dart';
import '../../features/events/presentation/event_detail_screen.dart';
import '../../features/onboarding/presentation/onboarding_screen.dart';
import '../../features/onboarding/presentation/genre_picker_screen.dart';
import '../../features/onboarding/presentation/onboarding_provider.dart';
import '../../features/verification/presentation/claim_submission_screen.dart';
import '../../features/verification/presentation/my_claims_screen.dart';
import '../../features/wrapped/presentation/wrapped_story_screen.dart';
import '../../features/wrapped/presentation/wrapped_detail_screen.dart';
import '../../features/subscription/presentation/pro_feature_screen.dart';
import '../../features/subscription/presentation/subscription_providers.dart';
import '../../features/search/presentation/discover_users_screen.dart';
import '../../features/search/presentation/search_screen.dart';
import '../../shared/widgets/brand_widgets.dart';
import '../../shared/widgets/scaffold_with_nav_bar.dart';
import '../../features/profile/presentation/checkin_history_screen.dart';

part 'app_router.g.dart';

// Custom Listenable for auth state changes
class _AuthStateNotifier extends ChangeNotifier {
  _AuthStateNotifier(this._ref) {
    _ref.listen(authStateProvider, (prev, next) {
      notifyListeners();
    });
  }

  final Ref _ref;
}

/// Pages that are meant to have nothing under them.
const _standAlonePages = [
  '/splash',
  '/login',
  '/register',
  '/forgot-password',
  '/reset-password',
  '/onboarding',
];

@riverpod
GoRouter goRouter(Ref ref) {
  // Use ref.listen via refreshListenable instead of ref.watch to avoid
  // rebuilding the entire GoRouter on every auth state change (MOB-014).
  final notifier = _AuthStateNotifier(ref);
  late final GoRouter router;
  final notificationTapSubscription = ref
      .read(pushNotificationServiceProvider)
      .onNotificationTap
      .listen((route) {
        try {
          router.go(route);
        } catch (e, stack) {
          LogService.e(
            'Failed to navigate from push notification tap',
            e,
            stack,
          );
        }
      });

  // Where a link or a tapped notification wanted to go before the session was
  // ready. Splash and login stand in the way, so go there once they are done.
  String? pendingLocation;
  var hasBeenSignedIn = false;

  // A link or a tapped notification opens a page with nothing under it: no
  // back button, and no way out on an iPhone. Put the feed under such a page.
  void keepFeedUnderneath() {
    final matches = router.routerDelegate.currentConfiguration;
    if (matches.matches.length != 1 ||
        matches.matches.first is ShellRouteMatch ||
        _standAlonePages.any(matches.uri.path.startsWith)) {
      return;
    }
    final location = matches.uri.toString();
    final extra = matches.extra;
    scheduleMicrotask(() {
      router.go('/feed');
      unawaited(router.push(location, extra: extra));
    });
  }

  ref.onDispose(() {
    router.routerDelegate.removeListener(keepFeedUnderneath);
    notifier.dispose();
    unawaited(notificationTapSubscription.cancel());
  });

  router = GoRouter(
    initialLocation: '/splash',
    observers: [
      if (AnalyticsService.observer != null) AnalyticsService.observer!,
    ],
    redirect: (context, state) {
      // Read auth/onboarding state lazily inside redirect (triggered by refreshListenable)
      final authState = ref.read(authStateProvider);
      final onboardingState = ref.read(onboardingStateProvider);
      final hasSeenOnboarding = onboardingState.asData?.value ?? true;
      final isLoading = authState.isLoading;
      final isAuthenticated = authState.hasValue && authState.value != null;
      final isError = authState.hasError;
      final isOnAuthPage =
          state.matchedLocation.startsWith('/login') ||
          state.matchedLocation.startsWith('/register') ||
          state.matchedLocation.startsWith('/forgot-password') ||
          state.matchedLocation.startsWith('/reset-password');
      final isOnOnboardingPage = state.matchedLocation.startsWith(
        '/onboarding',
      );

      if (isAuthenticated) {
        hasBeenSignedIn = true;
      } else if (!hasBeenSignedIn &&
          !_standAlonePages.any(state.matchedLocation.startsWith)) {
        // Not after a sign-out: the next person starts at their own feed.
        pendingLocation = state.uri.toString();
      }
      String takePendingLocation() {
        final location = pendingLocation ?? '/feed';
        pendingLocation = null;
        return location;
      }

      // Don't redirect if on auth pages during loading or error state
      // This allows the auth screens to show their own loading/error UI
      if (isOnAuthPage && (isLoading || isError)) {
        return null;
      }

      // Allow onboarding pages for unauthenticated users
      if (isOnOnboardingPage && !isAuthenticated) {
        return null;
      }

      // Only redirect to splash during initial app loading (not auth actions)
      if (isLoading && !isOnAuthPage) {
        return '/splash';
      }

      // First-time user: show onboarding before login
      if (!isAuthenticated &&
          !hasSeenOnboarding &&
          !isOnOnboardingPage &&
          !isOnAuthPage) {
        return '/onboarding';
      }

      if (!isAuthenticated && !isOnAuthPage) {
        return '/login';
      }

      if (isAuthenticated && (isOnAuthPage || isOnOnboardingPage)) {
        return takePendingLocation();
      }

      if (state.matchedLocation == '/splash') {
        return isAuthenticated ? takePendingLocation() : '/login';
      }

      if (isAuthenticated &&
          state.matchedLocation.startsWith('/wrapped/') &&
          state.matchedLocation.endsWith('/detail')) {
        final serverStatus = ref.read(serverSubscriptionStatusProvider);
        final serverIsPremium = serverStatus.asData?.value.isPremium;
        final localIsPremium = ref.read(isPremiumProvider);

        if (serverIsPremium == false ||
            (serverIsPremium == null && !localIsPremium)) {
          return '/pro';
        }
      }

      return null;
    },
    refreshListenable: notifier,
    routes: [
      // Splash Route (for loading state)
      GoRoute(
        path: '/splash',
        builder: (context, state) => const Scaffold(
          body: BrandGradientBackground(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BrandLogoImage(height: 96),
                  SizedBox(height: 24),
                  CircularProgressIndicator(),
                ],
              ),
            ),
          ),
        ),
      ),

      // Auth Routes
      GoRoute(
        path: '/login',
        name: 'login',
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const LoginScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        path: '/register',
        name: 'register',
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const RegisterScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            const begin = Offset(1.0, 0.0);
            const end = Offset.zero;
            const curve = Curves.easeInOut;
            final tween = Tween(
              begin: begin,
              end: end,
            ).chain(CurveTween(curve: curve));
            return SlideTransition(
              position: animation.drive(tween),
              child: child,
            );
          },
        ),
      ),

      // Forgot Password Route
      GoRoute(
        path: '/forgot-password',
        name: 'forgot-password',
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const ForgotPasswordScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            const begin = Offset(1.0, 0.0);
            const end = Offset.zero;
            const curve = Curves.easeInOut;
            final tween = Tween(
              begin: begin,
              end: end,
            ).chain(CurveTween(curve: curve));
            return SlideTransition(
              position: animation.drive(tween),
              child: child,
            );
          },
        ),
      ),

      // Reset Password Route (Deep Link from email)
      GoRoute(
        path: '/reset-password',
        name: 'reset-password',
        pageBuilder: (context, state) {
          final token = state.uri.queryParameters['token'] ?? '';
          return CustomTransitionPage(
            key: state.pageKey,
            child: ResetPasswordScreen(token: token),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Onboarding Routes
      GoRoute(
        path: '/onboarding',
        name: 'onboarding',
        builder: (context, state) => const OnboardingScreen(),
        routes: [
          GoRoute(
            path: 'genres',
            name: 'onboarding-genres',
            builder: (context, state) => const GenrePickerScreen(),
          ),
        ],
      ),

      // Main App Routes with Shell Navigation (4 branches)
      // Feed, Discover, Profile, Notifications
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return ScaffoldWithNavBar(navigationShell: navigationShell);
        },
        branches: [
          // Feed Branch (Home)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/feed',
                name: 'feed',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FeedScreen()),
              ),
            ],
          ),

          // Discover Branch
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/discover',
                name: 'discover',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: DiscoverScreen()),
              ),
            ],
          ),

          // Profile Branch
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                name: 'profile',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: ProfileScreen()),
                routes: [
                  GoRoute(
                    path: 'edit',
                    name: 'edit-profile',
                    pageBuilder: (context, state) {
                      return CustomTransitionPage(
                        key: state.pageKey,
                        child: const EditProfileScreen(),
                        transitionsBuilder:
                            (context, animation, secondaryAnimation, child) {
                              const begin = Offset(1.0, 0.0);
                              const end = Offset.zero;
                              const curve = Curves.easeInOut;
                              final tween = Tween(
                                begin: begin,
                                end: end,
                              ).chain(CurveTween(curve: curve));
                              return SlideTransition(
                                position: animation.drive(tween),
                                child: child,
                              );
                            },
                      );
                    },
                  ),
                  GoRoute(
                    path: 'settings',
                    name: 'settings',
                    pageBuilder: (context, state) {
                      return CustomTransitionPage(
                        key: state.pageKey,
                        child: const SettingsScreen(),
                        transitionsBuilder:
                            (context, animation, secondaryAnimation, child) {
                              const begin = Offset(1.0, 0.0);
                              const end = Offset.zero;
                              const curve = Curves.easeInOut;
                              final tween = Tween(
                                begin: begin,
                                end: end,
                              ).chain(CurveTween(curve: curve));
                              return SlideTransition(
                                position: animation.drive(tween),
                                child: child,
                              );
                            },
                      );
                    },
                    routes: [
                      GoRoute(
                        path: 'security',
                        name: 'account-security',
                        builder: (_, _) => const AccountSecurityScreen(),
                        routes: [
                          GoRoute(
                            path: 'email',
                            builder: (_, _) => const ChangeEmailScreen(),
                          ),
                          GoRoute(
                            path: 'password',
                            builder: (_, _) => const ChangePasswordScreen(),
                          ),
                        ],
                      ),
                      GoRoute(
                        path: 'admin',
                        name: 'admin',
                        builder: (_, _) => const AdminScreen(),
                      ),
                      GoRoute(
                        path: 'blocked-users',
                        name: 'blocked-users',
                        pageBuilder: (context, state) {
                          return CustomTransitionPage(
                            key: state.pageKey,
                            child: const BlockedUsersScreen(),
                            transitionsBuilder:
                                (
                                  context,
                                  animation,
                                  secondaryAnimation,
                                  child,
                                ) {
                                  const begin = Offset(1.0, 0.0);
                                  const end = Offset.zero;
                                  const curve = Curves.easeInOut;
                                  final tween = Tween(
                                    begin: begin,
                                    end: end,
                                  ).chain(CurveTween(curve: curve));
                                  return SlideTransition(
                                    position: animation.drive(tween),
                                    child: child,
                                  );
                                },
                          );
                        },
                      ),
                      GoRoute(
                        path: 'my-claims',
                        name: 'my-claims',
                        pageBuilder: (context, state) {
                          return CustomTransitionPage(
                            key: state.pageKey,
                            child: const MyClaimsScreen(),
                            transitionsBuilder:
                                (
                                  context,
                                  animation,
                                  secondaryAnimation,
                                  child,
                                ) {
                                  const begin = Offset(1.0, 0.0);
                                  const end = Offset.zero;
                                  const curve = Curves.easeInOut;
                                  final tween = Tween(
                                    begin: begin,
                                    end: end,
                                  ).chain(CurveTween(curve: curve));
                                  return SlideTransition(
                                    position: animation.drive(tween),
                                    child: child,
                                  );
                                },
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),

          // Notifications Branch
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/notifications',
                name: 'notifications',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: NotificationsScreen()),
              ),
            ],
          ),
        ],
      ),

      // Check-in Route (Modal/Full Screen)
      GoRoute(
        path: '/checkin',
        name: 'checkin',
        pageBuilder: (context, state) {
          return CustomTransitionPage(
            key: state.pageKey,
            child: CheckInScreen(
              bandId: state.uri.queryParameters['bandId'],
              bandName: state.uri.queryParameters['bandName'],
            ),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(0.0, 1.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Celebration Route (Post Check-in)
      GoRoute(
        path: '/celebration',
        name: 'celebration',
        redirect: (context, state) {
          if (state.extra is! CelebrationParams) return '/feed';
          return null;
        },
        pageBuilder: (context, state) {
          final params = state.extra as CelebrationParams;
          return CustomTransitionPage(
            key: state.pageKey,
            child: CelebrationScreen(params: params),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(0.0, 1.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Badge Collection Route
      GoRoute(
        path: '/badges',
        name: 'badges',
        pageBuilder: (context, state) {
          return CustomTransitionPage(
            key: state.pageKey,
            child: const BadgeCollectionScreen(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      GoRoute(
        path: '/saved',
        name: 'saved',
        builder: (context, state) => const SavedScreen(),
      ),

      GoRoute(
        path: '/bands',
        name: 'bands',
        builder: (context, state) => const BandsScreen(),
      ),

      GoRoute(
        path: '/venues',
        name: 'venues',
        builder: (context, state) => const VenuesScreen(),
      ),

      // Band Detail Route
      GoRoute(
        path: '/bands/:id',
        name: 'band-detail',
        pageBuilder: (context, state) {
          final bandId = state.pathParameters['id']!;
          return CustomTransitionPage(
            key: state.pageKey,
            child: BandDetailScreen(bandId: bandId),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Venue Detail Route
      GoRoute(
        path: '/venues/:id',
        name: 'venue-detail',
        pageBuilder: (context, state) {
          final venueId = state.pathParameters['id']!;
          return CustomTransitionPage(
            key: state.pageKey,
            child: VenueDetailScreen(venueId: venueId),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Event Detail Route
      GoRoute(
        path: '/events/:id',
        name: 'event-detail',
        pageBuilder: (context, state) {
          final eventId = state.pathParameters['id']!;
          return CustomTransitionPage(
            key: state.pageKey,
            child: EventDetailScreen(eventId: eventId),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // User Profile Route (for viewing other users)
      GoRoute(
        path: '/users/:id',
        name: 'user-profile',
        pageBuilder: (context, state) {
          final userId = state.pathParameters['id']!;
          return CustomTransitionPage(
            key: state.pageKey,
            child: UserProfileScreen(userId: userId),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      GoRoute(
        path: '/users/:id/checkins',
        name: 'checkin-history',
        builder: (_, state) =>
            CheckinHistoryScreen(userId: state.pathParameters['id']!),
      ),

      GoRoute(
        path: '/users/:id/:list(followers|following)',
        name: 'follow-list',
        builder: (_, state) => FollowListScreen(
          userId: state.pathParameters['id']!,
          list: FollowList.values.byName(state.pathParameters['list']!),
        ),
      ),

      // Claim Submission Route
      GoRoute(
        path: '/claim/:entityType/:entityId',
        name: 'claim-submission',
        pageBuilder: (context, state) {
          final entityType = state.pathParameters['entityType']!;
          final entityId = state.pathParameters['entityId']!;
          final entityName = state.uri.queryParameters['name'] ?? '';
          return CustomTransitionPage(
            key: state.pageKey,
            child: ClaimSubmissionScreen(
              entityType: entityType,
              entityId: entityId,
              entityName: entityName,
            ),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Check-in Detail Route (for viewing a specific check-in)
      GoRoute(
        path: '/checkins/:id',
        name: 'checkin-detail',
        pageBuilder: (context, state) {
          final checkinId = state.pathParameters['id']!;
          return CustomTransitionPage(
            key: state.pageKey,
            child: CheckInDetailScreen(checkinId: checkinId),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Notification Detail Route (Deep Link from notification)
      GoRoute(
        path: '/notifications/:id',
        name: 'notification-detail',
        builder: (context, state) {
          final notificationId = state.pathParameters['id'];
          return NotificationDetailScreen(notificationId: notificationId);
        },
      ),

      // Global search (bands + venues)
      GoRoute(
        path: '/search',
        name: 'search',
        pageBuilder: (context, state) {
          return CustomTransitionPage(
            key: state.pageKey,
            child: const SearchScreen(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(0.0, 1.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Wrapped Story Route
      GoRoute(
        path: '/wrapped/:year',
        name: 'wrapped',
        pageBuilder: (context, state) {
          final year =
              int.tryParse(state.pathParameters['year'] ?? '') ??
              DateTime.now().year;
          return CustomTransitionPage(
            key: state.pageKey,
            child: WrappedStoryScreen(year: year),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  return FadeTransition(opacity: animation, child: child);
                },
          );
        },
      ),

      // Wrapped Detail Route (premium analytics)
      GoRoute(
        path: '/wrapped/:year/detail',
        name: 'wrapped-detail',
        pageBuilder: (context, state) {
          final year =
              int.tryParse(state.pathParameters['year'] ?? '') ??
              DateTime.now().year;
          return CustomTransitionPage(
            key: state.pageKey,
            child: WrappedDetailScreen(year: year),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Discover Users Route
      GoRoute(
        path: '/discover/users',
        name: 'discover-users',
        pageBuilder: (context, state) {
          return CustomTransitionPage(
            key: state.pageKey,
            child: const DiscoverUsersScreen(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),

      // Pro Feature Screen Route
      GoRoute(
        path: '/pro',
        name: 'pro',
        pageBuilder: (context, state) {
          return CustomTransitionPage(
            key: state.pageKey,
            child: const ProFeatureScreen(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  final tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),
    ],
  );

  router.routerDelegate.addListener(keepFeedUnderneath);
  return router;
}
