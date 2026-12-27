import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/presentation/cast_device_settings_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/src/features/auth/presentation/login_screen.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/changelog/presentation/changelog_screen.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/home/presentation/trending_detail_screen.dart';
import 'package:navis/src/features/integrations/presentation/integration_service_screen.dart';
import 'package:navis/src/features/integrations/presentation/integrations_settings_screen.dart';
import 'package:navis/src/features/library/presentation/album_detail_screen.dart';
import 'package:navis/src/features/library/presentation/artist_detail_screen.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_playlist_detail_screen.dart';
import 'package:navis/src/features/library/presentation/genre_detail_screen.dart';
import 'package:navis/src/features/library/presentation/library_screen.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_screen.dart';
import 'package:navis/src/features/match_flow/presentation/match_flow_screen.dart';
import 'package:navis/src/features/match_flow/presentation/match_flow_song_search_screen.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_screen.dart';
import 'package:navis/src/features/playlists/presentation/playlist_detail_screen.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/settings/domain/update_delivery_resolver.dart';
import 'package:navis/src/features/settings/presentation/haptics_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/notifications_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/android_auto_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/about_screen.dart';
import 'package:navis/src/features/settings/presentation/cache_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/desktop_shortcuts_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/desktop_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/licenses_screen.dart';
import 'package:navis/src/features/settings/presentation/privacy_screen.dart';
import 'package:navis/src/features/settings/presentation/server_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_screen.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/app_shell.dart';
import 'package:navis/src/routing/route_not_found_screen.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// Returns a [CustomTransitionPage] with a subtle slide-up + fade-in entry
/// (and slide-down + fade-out on pop). Used for all list-to-detail and
/// settings sub-route pushes so navigation feels snappy and polished.
///
/// On iOS this is a Cupertino route so the edge-swipe back gesture works; a
/// custom transition page has no gesture.
Page<T> buildSlideFadePage<T>({
  required BuildContext context,
  required LocalKey key,
  required Widget child,
  bool fadeOnly = false,
}) {
  final motion = MotionPolicy.of(context);
  if (Theme.of(context).platform == TargetPlatform.iOS) {
    return _IosPage<T>(
      key: key,
      child: child,
      reduceMotion: motion.reduceMotion,
    );
  }
  return CustomTransitionPage<T>(
    key: key,
    child: child,
    transitionDuration: fadeOnly ? motion.surface : motion.navigationForward,
    reverseTransitionDuration: fadeOnly
        ? motion.surface
        : motion.navigationReverse,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (motion.reduceMotion) {
        return child;
      }
      if (fadeOnly) {
        return FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
          child: child,
        );
      }
      final fade = CurvedAnimation(
        parent: animation,
        curve: const Interval(0, 0.65, curve: Curves.easeOut),
        reverseCurve: const Interval(0.35, 1, curve: Curves.easeIn),
      );
      final slide =
          Tween<Offset>(begin: const Offset(0, 0.05), end: Offset.zero).animate(
            CurvedAnimation(
              parent: animation,
              curve: Curves.fastEaseInToSlowEaseOut,
              reverseCurve: Curves.fastEaseInToSlowEaseOut.flipped,
            ),
          );
      return FadeTransition(
        opacity: fade,
        child: SlideTransition(position: slide, child: child),
      );
    },
  );
}

/// The iOS page of [buildSlideFadePage]: [CupertinoPage] behaviour, except that
/// reduced motion removes the slide (Flutter's iOS route ignores the
/// accessibility setting). The edge-swipe back gesture stays. One page type for
/// both settings, so toggling Reduce Motion updates the open route in place
/// instead of replacing it and losing the page's state.
class _IosPage<T> extends Page<T> {
  const _IosPage({required this.child, required this.reduceMotion, super.key});

  final Widget child;
  final bool reduceMotion;

  @override
  Route<T> createRoute(BuildContext context) => _IosRoute<T>(this);
}

class _IosRoute<T> extends PageRoute<T> with CupertinoRouteTransitionMixin<T> {
  _IosRoute(_IosPage<T> page) : super(settings: page);

  _IosPage<T> get _page => settings as _IosPage<T>;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  String? get title => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration =>
      _page.reduceMotion ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      _page.reduceMotion ? Duration.zero : super.reverseTransitionDuration;

  /// The open route follows a Reduce Motion toggle; its controller only reads
  /// the durations when it is created.
  @override
  void changedInternalState() {
    controller
      ?..duration = transitionDuration
      ..reverseDuration = reverseTransitionDuration;
    super.changedInternalState();
  }

  @override
  String get debugLabel => '${super.debugLabel}(${settings.name})';
}

/// Desktop-only Settings pages are not reachable on phones and tablets.
String? _desktopOnlyRedirect(BuildContext context, GoRouterState state) =>
    isDesktopRuntime ? null : AppRoutes.settings;

String? _androidOnlyRedirect(BuildContext context, GoRouterState state) =>
    defaultTargetPlatform == TargetPlatform.android ? null : AppRoutes.settings;

/// Haptics settings are not reachable on desktop, where haptics are silent.
String? _mobileOnlyRedirect(BuildContext context, GoRouterState state) =>
    isDesktopRuntime ? AppRoutes.settings : null;

final appRouterProvider = Provider<GoRouter>((ref) {
  // Keep the router instance stable. A sync completion updates the server
  // configuration timestamp and briefly re-evaluates the session phase while
  // its persisted first-sync safety check resolves. Recreating GoRouter during
  // that transient state restarts it at [initialLocation], which can turn a
  // later ready redirect into an unwanted trip to Home.
  //
  // A refresh listenable lets redirects react to real auth/first-sync changes
  // without replacing the current router or its location.
  final sessionPhase = ValueNotifier<SessionRoutePhase>(
    ref.read(sessionRoutePhaseProvider),
  );
  ref.listen<SessionRoutePhase>(sessionRoutePhaseProvider, (_, next) {
    sessionPhase.value = next;
  });
  ref.onDispose(sessionPhase.dispose);
  final onboardingRequired = ValueNotifier<bool?>(
    ref.read(onboardingRequiredProvider),
  );
  ref.listen<bool?>(onboardingRequiredProvider, (_, next) {
    onboardingRequired.value = next;
  });
  ref.onDispose(onboardingRequired.dispose);
  final cacheUpgradeGate = ValueNotifier<bool?>(
    ref.read(cacheUpgradeGateProvider),
  );
  ref.listen<bool?>(cacheUpgradeGateProvider, (_, next) {
    cacheUpgradeGate.value = next;
  });
  ref.onDispose(cacheUpgradeGate.dispose);

  return GoRouter(
    initialLocation: AppRoutes.login,
    refreshListenable: Listenable.merge(<Listenable>[
      sessionPhase,
      cacheUpgradeGate,
      onboardingRequired,
    ]),
    errorBuilder: (context, state) => const RouteNotFoundScreen(),
    redirect: (context, state) {
      final isLoginRoute = state.matchedLocation == AppRoutes.login;
      final isInitialSyncRoute = state.matchedLocation == AppRoutes.initialSync;
      final isOnboardingRoute = state.matchedLocation == AppRoutes.onboarding;
      final isOnboardingReview =
          state.uri.queryParameters[AppRoutes.onboardingReviewParam] == '1';
      final hasHomeWarmupEligibility =
          state.uri.queryParameters['homeWarmupEligible'] == '1';
      final rebuildReason = state.matchedLocation == AppRoutes.libraryRebuild
          ? RequiredLibraryRebuildReason.parse(
              state.uri.queryParameters['reason'],
            )
          : null;
      final isCacheUpgradeRoute =
          rebuildReason == RequiredLibraryRebuildReason.cacheUpgrade;
      if (sessionPhase.value == SessionRoutePhase.loading) {
        return null; // still loading
      }

      if (sessionPhase.value == SessionRoutePhase.unauthenticated) {
        return isLoginRoute ? null : AppRoutes.login;
      }

      if (cacheUpgradeGate.value == null) {
        return null;
      }
      if (cacheUpgradeGate.value == true) {
        // A reset the user started is the renewal too; a second route would
        // stop it and erase again.
        if (rebuildReason == RequiredLibraryRebuildReason.manualCacheReset ||
            rebuildReason == RequiredLibraryRebuildReason.playbackRecovery) {
          return null;
        }
        final shouldCarryHomeWarmup = onboardingRequired.value == true;
        final target = requiredLibraryRebuildRoute(
          RequiredLibraryRebuildReason.cacheUpgrade,
          homeWarmupEligible: shouldCarryHomeWarmup,
        );
        return isCacheUpgradeRoute &&
                hasHomeWarmupEligibility == shouldCarryHomeWarmup
            ? null
            : target;
      }
      if (sessionPhase.value == SessionRoutePhase.initialSyncRequired) {
        if (onboardingRequired.value == null) {
          return isInitialSyncRoute ? null : AppRoutes.initialSync;
        }
        final shouldCarryHomeWarmup = onboardingRequired.value == true;
        final target = shouldCarryHomeWarmup
            ? '${AppRoutes.initialSync}?homeWarmupEligible=1'
            : AppRoutes.initialSync;
        return isInitialSyncRoute &&
                hasHomeWarmupEligibility == shouldCarryHomeWarmup
            ? null
            : target;
      }
      if (onboardingRequired.value == null) {
        return null;
      }
      if (onboardingRequired.value == true) {
        if (isOnboardingRoute) {
          return null;
        }
        return hasHomeWarmupEligibility
            ? '${AppRoutes.onboarding}?homeWarmup=1'
            : AppRoutes.onboarding;
      }

      return switch (sessionPhase.value) {
        SessionRoutePhase.unauthenticated => null,
        SessionRoutePhase.initialSyncRequired =>
          isInitialSyncRoute ? null : AppRoutes.initialSync,
        SessionRoutePhase.ready =>
          (isLoginRoute ||
                  isInitialSyncRoute ||
                  (isOnboardingRoute && !isOnboardingReview) ||
                  // Still required, but the gate opened: the rebuild cannot start yet.
                  (isCacheUpgradeRoute &&
                      ref.read(cacheSystemUpgradeRequiredProvider) == true))
              ? AppRoutes.home
              : null,
        SessionRoutePhase.loading => null,
      };
    },
    routes: <RouteBase>[
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.initialSync,
        builder: (context, state) => RequiredLibraryRebuildScreen(
          reason: RequiredLibraryRebuildReason.initialLogin,
          homeWarmupEligible:
              state.uri.queryParameters['homeWarmupEligible'] == '1',
        ),
      ),
      GoRoute(
        path: AppRoutes.onboarding,
        pageBuilder: (context, state) => buildSlideFadePage(
          context: context,
          key: state.pageKey,
          fadeOnly: true,
          child: OnboardingScreen(
            reviewMode:
                state.uri.queryParameters[AppRoutes.onboardingReviewParam] ==
                '1',
            homeWarmupAfterRebuild:
                state.uri.queryParameters['homeWarmup'] == '1',
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.libraryRebuild,
        // First setup has its own `/initial-sync` route, and this route's
        // reasons clear caches, so a missing, unknown or initial-login reason
        // must never fall back to a destructive reset.
        redirect: (context, state) {
          final reason = RequiredLibraryRebuildReason.parse(
            state.uri.queryParameters['reason'],
          );
          return reason == null ||
                  reason == RequiredLibraryRebuildReason.initialLogin
              ? AppRoutes.home
              : null;
        },
        builder: (context, state) {
          final reason = RequiredLibraryRebuildReason.parse(
            state.uri.queryParameters['reason'],
          )!;
          return RequiredLibraryRebuildScreen(
            reason: reason,
            allowMeteredBroadOverride:
                state.uri.queryParameters['metered'] == '1',
            homeWarmupEligible:
                state.uri.queryParameters['homeWarmupEligible'] == '1',
          );
        },
      ),
      StatefulShellRoute(
        builder: (context, state, navigationShell) {
          return AppShell(navigationShell: navigationShell);
        },
        // [StatefulShellRoute.indexedStack]'s container, except that Settings
        // is wrapped in its two-pane shell. The wrapper wraps the Settings
        // branch's own navigator rather than adding a nested ShellRoute: a
        // page pushed from another tab (cast device settings, a ReplayGain
        // link) would put that second shell's navigator, whose key is
        // constant, in the tree twice.
        navigatorContainerBuilder: (context, navigationShell, children) {
          final current = navigationShell.currentIndex;
          return IndexedStack(
            index: current,
            children: <Widget>[
              for (final (index, child) in children.indexed)
                Offstage(
                  offstage: index != current,
                  child: TickerMode(
                    enabled: index == current,
                    child: index == ShellBranch.settings.index
                        ? SettingsPaneShell(
                            active: index == current,
                            child: child,
                          )
                        : child,
                  ),
                ),
            ],
          );
        },
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.home,
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.library,
                builder: (context, state) => const LibraryScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: AppRoutes.artistSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: ArtistDetailScreen(
                        key: ValueKey<String>(
                          'artist:${state.pathParameters['id']!}',
                        ),
                        artistId: state.pathParameters['id']!,
                        nameHint: state
                            .uri
                            .queryParameters[AppRoutes.detailNameParam],
                      ),
                    ),
                    routes: <RouteBase>[
                      GoRoute(
                        path: AppRoutes.artistTopTracksSegment,
                        pageBuilder: (context, state) => buildSlideFadePage(
                          context: context,
                          key: state.pageKey,
                          child: ArtistTopTracksPlaylistDetailScreen(
                            key: ValueKey<String>(
                              'artist-top-tracks:${state.pathParameters['id']!}',
                            ),
                            artistId: state.pathParameters['id']!,
                          ),
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: AppRoutes.genreSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: GenreDetailScreen(
                        key: ValueKey<String>(
                          'genre:${state.pathParameters['key']!}',
                        ),
                        genreKey: state.pathParameters['key']!,
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.albumSegment,
                    pageBuilder: (context, state) {
                      return buildSlideFadePage(
                        context: context,
                        key: state.pageKey,
                        fadeOnly: true,
                        child: AlbumDetailScreen(
                          key: ValueKey<String>(
                            'album:${state.pathParameters['id']!}',
                          ),
                          albumId: state.pathParameters['id']!,
                          nameHint: state
                              .uri
                              .queryParameters[AppRoutes.detailNameParam],
                          artistNameHint: state
                              .uri
                              .queryParameters[AppRoutes.detailArtistParam],
                        ),
                      );
                    },
                  ),
                  GoRoute(
                    path: AppRoutes.playlistSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: PlaylistDetailScreen(
                        key: ValueKey<String>(
                          'playlist:${state.pathParameters['id']!}',
                        ),
                        playlistId: state.pathParameters['id']!,
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.listenBrainzSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: ListenBrainzWeeklyDetailScreen(
                        key: ValueKey<String>(
                          'listenbrainz:${state.pathParameters['sourcePatch']!}',
                        ),
                        sourcePatch: state.pathParameters['sourcePatch']!,
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.trendingSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: const TrendingDetailScreen(),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.likedArtistsSegment,
                    pageBuilder: (context, state) => buildSlideFadePage<void>(
                      context: context,
                      key: state.pageKey,
                      child: const LikedArtistsAllScreen(),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.likedAlbumsSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: const LikedAlbumsAllScreen(),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.search,
                builder: (context, state) => const SearchScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: AppRoutes.settings,
                builder: (context, state) => const SettingsScreen(),
                routes: <RouteBase>[
                  GoRoute(
                    path: AppRoutes.settingsServerSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: ServerSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsIntegrationsSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: IntegrationsSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                    routes: [
                      for (final page in IntegrationsPage.values)
                        GoRoute(
                          path: page.segment,
                          // The list hides Updates where Navis cannot update
                          // itself; its page is hidden too.
                          redirect: (context, state) =>
                              page == IntegrationsPage.updates &&
                                  !updateUiAvailable
                              ? SettingsPage.integrations.location
                              : null,
                          pageBuilder: (context, state) => buildSlideFadePage(
                            context: context,
                            key: state.pageKey,
                            child: IntegrationServiceScreen(
                              page: page,
                              focus: _settingsFocus(state),
                              focusOpt: _settingsOpt(state),
                            ),
                          ),
                        ),
                    ],
                  ),
                  GoRoute(
                    path: AppRoutes.settingsUnavailableItemsSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: UnavailableReviewScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsCacheSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: CacheSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsDownloadsSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: DownloadSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                    routes: <RouteBase>[
                      GoRoute(
                        path: AppRoutes.downloadsManageSegment,
                        pageBuilder: (context, state) => buildSlideFadePage(
                          context: context,
                          key: state.pageKey,
                          child: const DownloadsScreen(),
                        ),
                      ),
                    ],
                  ),
                  for (final retired
                      in AppRoutes.retiredSettingsSegments.entries)
                    GoRoute(
                      path: retired.key,
                      redirect: (context, state) => retired.value.location,
                    ),
                  GoRoute(
                    path: AppRoutes.settingsEqualizerSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: EqualizerScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsPlaybackSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: PlaybackSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                    routes: <RouteBase>[
                      GoRoute(
                        path: AppRoutes.matchFlowSegment,
                        pageBuilder: (context, state) => buildSlideFadePage(
                          context: context,
                          key: state.pageKey,
                          child: const MatchFlowScreen(),
                        ),
                        routes: <RouteBase>[
                          GoRoute(
                            path: AppRoutes.matchFlowSearchSegment,
                            pageBuilder: (context, state) => buildSlideFadePage(
                              context: context,
                              key: state.pageKey,
                              child: MatchFlowSongSearchScreen(
                                flowId: state.pathParameters['flowId']!,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  GoRoute(
                    path: AppRoutes.castDeviceSettingsSegment,
                    redirect: (context, state) =>
                        ref.read(castingEnabledProvider)
                        ? null
                        : AppRoutes.settings,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: CastDeviceSettingsScreen(
                        deviceId: state.pathParameters['deviceId']!,
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsSyncSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: SyncSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsAppearanceSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: AppearanceSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                    routes: [
                      for (final page in AppearancePage.values)
                        GoRoute(
                          path: page.segment,
                          pageBuilder: (context, state) => buildSlideFadePage(
                            context: context,
                            key: state.pageKey,
                            child: AppearanceSettingsScreen(
                              page: page,
                              focus: _settingsFocus(state),
                              focusOpt: _settingsOpt(state),
                            ),
                          ),
                        ),
                    ],
                  ),
                  GoRoute(
                    path: AppRoutes.settingsInterfaceSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: InterfaceSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                    routes: [
                      GoRoute(
                        path: AppRoutes.androidAutoSegment,
                        redirect: _androidOnlyRedirect,
                        pageBuilder: (context, state) => buildSlideFadePage(
                          context: context,
                          key: state.pageKey,
                          child: AndroidAutoSettingsScreen(
                            focus: _settingsFocus(state),
                            focusOpt: _settingsOpt(state),
                          ),
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: AppRoutes.settingsAboutSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: AboutScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                    routes: [
                      GoRoute(
                        path: AppRoutes.changelogSegment,
                        pageBuilder: (context, state) => buildSlideFadePage(
                          context: context,
                          key: state.pageKey,
                          child: ChangelogScreen(
                            initialVersion:
                                state.uri.queryParameters['version'],
                          ),
                        ),
                      ),
                      GoRoute(
                        path: AppRoutes.privacySegment,
                        pageBuilder: (context, state) => buildSlideFadePage(
                          context: context,
                          key: state.pageKey,
                          child: PrivacyScreen(
                            focus: _settingsFocus(state),
                            focusOpt: _settingsOpt(state),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: AppRoutes.licensesSegment,
                        pageBuilder: (context, state) => buildSlideFadePage(
                          context: context,
                          key: state.pageKey,
                          child: const LicensesScreen(),
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: AppRoutes.settingsNotificationsSegment,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: NotificationsSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsHapticsSegment,
                    redirect: _mobileOnlyRedirect,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: HapticsSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsDesktopSegment,
                    redirect: _desktopOnlyRedirect,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: DesktopSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                  GoRoute(
                    path: AppRoutes.settingsShortcutsSegment,
                    redirect: _desktopOnlyRedirect,
                    pageBuilder: (context, state) => buildSlideFadePage(
                      context: context,
                      key: state.pageKey,
                      child: DesktopShortcutsSettingsScreen(
                        focus: _settingsFocus(state),
                        focusOpt: _settingsOpt(state),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

/// The row a Settings page opens on; an unknown name opens the page top.
SettingsSearchItem? _settingsFocus(GoRouterState state) => SettingsSearchItem
    .values
    .asNameMap()[state.uri.queryParameters[AppRoutes.settingsFocusParam]];

/// The sub-key of a generated Settings entry on the focused row, if any.
String? _settingsOpt(GoRouterState state) =>
    state.uri.queryParameters[AppRoutes.settingsOptParam];
