import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/cupertino.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/app.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/presentation/android_auto_settings_screen.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/presentation/cast_device_settings_screen.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/genre_detail_screen.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/desktop_settings_screen.dart';
import 'package:navis/src/features/integrations/presentation/integration_service_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/features/settings/presentation/haptics_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_screen.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:navis/src/utils/connectivity.dart';

import '../../helpers/stub_library_sync_engine.dart';
import '../../helpers/test_database.dart';

class _InitProbe extends StatefulWidget {
  const _InitProbe(this.onInit);

  final VoidCallback onInit;

  @override
  State<_InitProbe> createState() => _InitProbeState();
}

class _InitProbeState extends State<_InitProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('Probe'));
}

class _StaticReachabilityController extends ServerReachabilityController {
  new(this._state);

  final ServerReachabilityState _state;
  int retryCalls = 0;

  @override
  ServerReachabilityState build() => _state;

  @override
  Future<void> retryNow() async {
    retryCalls++;
  }

  void set(ServerReachabilityState next) => state = next;
}

class _TestServerConfigNotifier extends ServerConfigNotifier {
  new(this._initial);

  ServerConfigModel? _initial;

  @override
  Future<ServerConfigModel?> build() async => _initial;

  @override
  Future<void> refresh() async {
    state = AsyncData(_initial);
  }

  @override
  Future<void> save(ServerConfigModel config) async {
    _initial = config;
    state = AsyncData(config);
  }

  Future<void> clear() async {
    _initial = null;
    state = const AsyncData(null);
  }
}

class _CallbackSignOutService implements SignOutService {
  @override
  Future<void> get pendingSignOut async {}

  new(this._onSignOut);

  final Future<void> Function({required bool wipeLocalData}) _onSignOut;

  @override
  Future<void> signOut({required bool wipeLocalData}) {
    return _onSignOut(wipeLocalData: wipeLocalData);
  }
}

class _StaticLibrarySyncController extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async {
    return const LibrarySyncState.idle();
  }

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async {
    return const LibrarySyncState.idle();
  }
}

/// Records which artists and albums the detail pages ask to be hydrated.
class _RecordingLibrarySyncController extends _StaticLibrarySyncController {
  static final List<String> requests = <String>[];

  @override
  Future<LibrarySyncState?> hydrateOpenedArtist(String artistId) async {
    requests.add('artist:$artistId');
    return null;
  }

  @override
  Future<LibrarySyncState?> hydrateOpenedAlbum(String albumId) async {
    requests.add('album:$albumId');
    return null;
  }
}

class _StaticRequiredLibraryRebuildController
    extends RequiredLibraryRebuildController {
  new() : super(RequiredLibraryRebuildReason.initialLogin);

  @override
  RequiredLibraryRebuildState build() => const RequiredLibraryRebuildState(
    status: RequiredLibraryRebuildStatus.waitingForNetwork,
  );
}

class _StaticCacheUpgradeRebuildController
    extends RequiredLibraryRebuildController {
  new() : super(RequiredLibraryRebuildReason.cacheUpgrade);

  @override
  RequiredLibraryRebuildState build() => const RequiredLibraryRebuildState(
    status: RequiredLibraryRebuildStatus.waitingForNetwork,
  );
}

class _CompletedCacheUpgradeRebuildController
    extends RequiredLibraryRebuildController {
  new() : super(RequiredLibraryRebuildReason.cacheUpgrade);

  @override
  RequiredLibraryRebuildState build() => const RequiredLibraryRebuildState(
    status: RequiredLibraryRebuildStatus.complete,
  );
}

class _NoopScrobbleDispatchController extends ScrobbleDispatchController {
  @override
  int build() => 0;
}

const _testApp = NavisApp(splashFactory: NoSplash.splashFactory);

Future<ProviderContainer> _createContainerWithDatabase({
  List<Override> overrides = const <Override>[],
  bool initialSyncRequired = false,
  String appVersion = '1.5.0',
  int onboardingVersion = currentOnboardingVersion,
}) async {
  final database = createTestDatabase();
  await database.cacheSystemStateDao.markVersion(1005);
  final container = ProviderContainer(
    overrides: withTestDatabase(
      database,
      overrides: <Override>[
        // The real store waits on a platform channel that never answers under
        // fake async, leaving its read deadline timer pending at teardown.
        externalScrobbleCredentialStoreProvider.overrideWithValue(
          CloneDiagnosticsExternalScrobbleCredentialStore(),
        ),
        packageInfoProvider.overrideWith(
          (ref) async => PackageInfo(
            appName: 'Navis',
            packageName: 'navis',
            version: appVersion,
            buildNumber: '10500',
          ),
        ),
        initialSyncRequiredProvider.overrideWithValue(
          AsyncData(initialSyncRequired),
        ),
        onboardingVersionProvider.overrideWithValue(
          AsyncData(onboardingVersion),
        ),
        ...overrides,
      ],
    ),
  );
  addTearDown(() async {
    container.dispose();
    await database.close();
  });
  return container;
}

/// Signs out from the server settings of the real shell and router.
Future<ProviderContainer> _signOutFromServerSettings(
  WidgetTester tester, {
  required String button,
  required Future<void> Function(
    _TestServerConfigNotifier notifier,
    ProviderContainer container,
  )
  onSignOut,
}) async {
  late _TestServerConfigNotifier notifier;
  // Set before the tap that reads it.
  late final ProviderContainer container;
  container = await _createContainerWithDatabase(
    overrides: [
      serverConfigProvider.overrideWith(
        () => notifier = _TestServerConfigNotifier(
          const ServerConfigModel(
            url: 'https://example.com',
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
        ),
      ),
      serverReachabilityControllerProvider.overrideWith(
        () => _StaticReachabilityController(
          const ServerReachabilityState(
            status: ServerReachabilityStatus.online,
          ),
        ),
      ),
      signOutServiceProvider.overrideWithValue(
        _CallbackSignOutService(
          ({required wipeLocalData}) => onSignOut(notifier, container),
        ),
      ),
      librarySyncControllerProvider.overrideWith(
        _StaticLibrarySyncController.new,
      ),
      homeRecentlyPlayedProvider.overrideWithValue(
        const AsyncData(<SongsTableData>[]),
      ),
      radioStationsProvider.overrideWith(
        (ref) async => const <InternetRadioStation>[],
      ),
      homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
      homeFrequentAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
      homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
      artistInfoProvider.overrideWith((ref, artistId) async => null),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: _testApp),
  );
  await tester.pumpAndSettle();
  container.read(appRouterProvider).go('/settings/server');
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.text('Sign Out'));
  await tester.tap(find.text('Sign Out'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(button));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  for (final extra in <Object?>[
    null,
    // A stale extra from older history entries is ignored.
    'cover_art_album_album-1',
  ]) {
    for (final reduceMotion in [false, true]) {
      testWidgets(
        'desktop album route fades without source Hero for $extra, reduced=$reduceMotion',
        (tester) async {
          final container = await _createContainerWithDatabase(
            overrides: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
              librarySyncControllerProvider.overrideWith(
                _StaticLibrarySyncController.new,
              ),
            ],
          );
          final router = container.read(appRouterProvider);
          GoRoute? albumRoute;
          void visit(RouteBase route) {
            if (route is GoRoute) {
              if (route.path == 'albums/:id') albumRoute = route;
              route.routes.forEach(visit);
            } else if (route is StatefulShellRoute) {
              for (final branch in route.branches) {
                branch.routes.forEach(visit);
              }
            }
          }

          router.configuration.routes.forEach(visit);
          expect(albumRoute, isNotNull);
          final state = GoRouterState(
            router.configuration,
            uri: Uri.parse('/library/albums/album-1'),
            matchedLocation: '/library/albums/album-1',
            fullPath: '/library/albums/:id',
            pathParameters: const {'id': 'album-1'},
            pageKey: const ValueKey('album-1'),
            extra: extra,
          );
          final clock = AnimationController(vsync: const TestVSync());
          addTearDown(clock.dispose);
          const preview = Center(child: Text('Album destination'));
          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(
                size: const Size(1200, 800),
                disableAnimations: reduceMotion,
              ),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: AdaptiveContextScope(
                  adaptiveContext: resolveAdaptiveContext(
                    desktopRuntime: true,
                    viewportSize: const Size(1200, 800),
                    safePadding: EdgeInsets.zero,
                  ),
                  child: Builder(
                    builder: (context) {
                      final page = albumRoute!.pageBuilder!(
                        context,
                        state,
                      ) as CustomTransitionPage<void>;
                      expect(
                        page.transitionDuration,
                        reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                      );
                      expect(
                        page.reverseTransitionDuration,
                        page.transitionDuration,
                      );
                      clock.duration = page.transitionDuration;
                      return AnimatedBuilder(
                        animation: clock,
                        builder: (context, _) => page.transitionsBuilder(
                          context,
                          clock,
                          const AlwaysStoppedAnimation<double>(0),
                          preview,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          clock.forward();
          await tester.pump();
          expect(find.byType(SlideTransition), findsNothing);
          expect(find.byType(Hero), findsNothing);
          if (reduceMotion) {
            expect(find.byType(FadeTransition), findsNothing);
            expect(clock.status, AnimationStatus.completed);
          } else {
            final position = tester.getRect(find.text('Album destination'));
            await tester.pump(const Duration(milliseconds: 90));
            final opacity = tester
                .widget<FadeTransition>(find.byType(FadeTransition))
                .opacity
                .value;
            expect(opacity, allOf(greaterThan(0), lessThan(1)));
            expect(tester.getRect(find.text('Album destination')), position);
            await tester.pump(const Duration(milliseconds: 90));
            expect(clock.value, closeTo(1, 0.000001));
            await tester.pump(const Duration(milliseconds: 1));
            expect(clock.status, AnimationStatus.completed);
            expect(
              tester
                  .widget<FadeTransition>(find.byType(FadeTransition))
                  .opacity
                  .value,
              1,
            );
            clock.reverse();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 180));
            expect(clock.value, closeTo(0, 0.000001));
            await tester.pump(const Duration(milliseconds: 1));
            expect(clock.status, AnimationStatus.dismissed);
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
  testWidgets('redirects unauthenticated user to /login', (tester) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Connect to your Subsonic or Navidrome server.'),
      findsOneWidget,
    );
  });

  testWidgets('stays on login while auth state is loading', (tester) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncLoading<ServerConfigModel?>(),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Connect to your Subsonic or Navidrome server.'),
      findsOneWidget,
    );
  });

  testWidgets('shows home shell when authenticated', (tester) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
        scrobbleDispatchControllerProvider.overrideWith(
          _NoopScrobbleDispatchController.new,
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('desktopSidebarRegion')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      findsOneWidget,
    );
    expect(find.text('Unknown track'), findsNothing);
  });

  for (final desktop in [false, true]) {
    testWidgets(
      'the Haptics page ${desktop ? 'redirects to Settings on '
                'desktop' : 'opens on a phone'}',
      (tester) async {
        debugDesktopRuntimeOverride = desktop;
        addTearDown(() => debugDesktopRuntimeOverride = null);
        final container = await _createContainerWithDatabase(
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(
                ServerConfigModel(
                  url: 'https://example.com',
                  username: 'alice',
                  password: 'secret',
                  apiVersion: '1.16.1',
                ),
              ),
            ),
            serverReachabilityControllerProvider.overrideWith(
              () => _StaticReachabilityController(
                const ServerReachabilityState(
                  status: ServerReachabilityStatus.online,
                ),
              ),
            ),
            librarySyncControllerProvider.overrideWith(
              _StaticLibrarySyncController.new,
            ),
            homeRecentlyPlayedProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            radioStationsProvider.overrideWith(
              (ref) async => const <InternetRadioStation>[],
            ),
            homeRecentlyAddedProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            homeFrequentAlbumsProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            homeRandomAlbumsProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            artistInfoProvider.overrideWith((ref, artistId) async => null),
            scrobbleDispatchControllerProvider.overrideWith(
              _NoopScrobbleDispatchController.new,
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: _testApp),
        );
        await tester.pumpAndSettle();
        final router = container.read(appRouterProvider);
        router.go(SettingsPage.haptics.location);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          desktop ? AppRoutes.settings : SettingsPage.haptics.location,
        );
        expect(
          find.byType(HapticsSettingsScreen),
          desktop ? findsNothing : findsOneWidget,
        );
      },
    );
  }

  testWidgets('fresh authenticated profile stays on required library setup', (
    tester,
  ) async {
    final container = await _createContainerWithDatabase(
      initialSyncRequired: true,
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              id: 1,
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        requiredLibraryRebuildControllerProvider(
          RequiredLibraryRebuildReason.initialLogin,
        ).overrideWith(_StaticRequiredLibraryRebuildController.new),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('Building Your Library'), findsOneWidget);
    expect(find.byKey(const ValueKey('desktopSidebarRegion')), findsNothing);
    expect(find.byKey(const ValueKey('requiredSyncSignOut')), findsOneWidget);
  });

  testWidgets(
    'older app cache epoch routes a committed profile to renewal before onboarding',
    (tester) async {
      final container = await _createContainerWithDatabase(
        onboardingVersion: 0,
        appVersion: '1.5.0',
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            AsyncData(
              ServerConfigModel(
                id: 1,
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
                lastSynced: DateTime(2026, 8, 26),
              ),
            ),
          ),
          requiredLibraryRebuildControllerProvider(
            RequiredLibraryRebuildReason.cacheUpgrade,
          ).overrideWith(_StaticCacheUpgradeRebuildController.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
          serverReachabilityControllerProvider.overrideWith(
            () => _StaticReachabilityController(
              const ServerReachabilityState(
                status: ServerReachabilityStatus.online,
              ),
            ),
          ),
        ],
      );

      await tester.runAsync(() async {
        await container
            .read(navisDatabaseProvider)
            .cacheSystemStateDao
            .markVersion(1004);
        expect(
          await container.read(cacheSystemUpgradeNeededProvider.future),
          isTrue,
        );
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: _testApp),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();

      final router = container.read(appRouterProvider);
      expect(router.state.matchedLocation, '/library-rebuild');
      expect(
        router.routeInformationProvider.value.uri.queryParameters['reason'],
        'cache-upgrade',
      );
      expect(
        router
            .routeInformationProvider
            .value
            .uri
            .queryParameters['homeWarmupEligible'],
        '1',
      );
      expect(find.byKey(const ValueKey('requiredSyncSignOut')), findsOneWidget);
    },
  );

  testWidgets('without a server an older cache epoch opens the app', (
    tester,
  ) async {
    final reachability = _StaticReachabilityController(
      const ServerReachabilityState(status: ServerReachabilityStatus.checking),
    );
    final container = await _createContainerWithDatabase(
      appVersion: '1.6.0',
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          AsyncData(
            ServerConfigModel(
              id: 1,
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
              lastSynced: DateTime(2026, 8, 26),
            ),
          ),
        ),
        requiredLibraryRebuildControllerProvider(
          RequiredLibraryRebuildReason.cacheUpgrade,
        ).overrideWith(_StaticCacheUpgradeRebuildController.new),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        serverReachabilityControllerProvider.overrideWith(() => reachability),
        requiredLibraryRebuildControllerProvider(
          RequiredLibraryRebuildReason.manualCacheReset,
        ).overrideWith(_StaticCacheUpgradeRebuildController.new),
        // The server is not in the database: a real engine would find no lease.
        librarySyncEngineProvider.overrideWithValue(
          StubLibrarySyncEngine.returning(const LibrarySyncState.idle()),
        ),
        cacheUpgradeIdleWaitProvider.overrideWithValue(Duration.zero),
        networkReconciliationProvider.overrideWithValue(
          () async => (connected: true, serverReachable: true),
        ),
        syncNetworkPolicyProvider.overrideWithValue(
          resolveSyncNetworkPolicy(
            networkType: NetworkType.wifi,
            nativeMetered: false,
            backgroundSyncUnmeteredOnly: true,
          ),
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );
    await tester.runAsync(
      () => container.read(cacheSystemUpgradeNeededProvider.future),
    );
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await settle();
    final router = container.read(appRouterProvider);
    expect(router.state.matchedLocation, '/library-rebuild');

    reachability.set(
      const ServerReachabilityState(status: ServerReachabilityStatus.offline),
    );
    await settle();
    expect(router.state.matchedLocation, AppRoutes.home);
    expect(find.byType(RequiredLibraryRebuildScreen), findsNothing);

    router.go(AppRoutes.library);
    await settle();
    expect(router.state.matchedLocation, AppRoutes.library);

    reachability.set(
      const ServerReachabilityState(status: ServerReachabilityStatus.online),
    );
    await settle();
    expect(router.state.matchedLocation, '/library-rebuild');
    expect(find.byType(RequiredLibraryRebuildScreen), findsOneWidget);

    // A reset the user started is that renewal; it keeps its own route.
    router.go(
      requiredLibraryRebuildRoute(
        RequiredLibraryRebuildReason.manualCacheReset,
      ),
    );
    await settle();
    expect(router.state.uri.queryParameters['reason'], 'manual-cache-reset');
  });

  testWidgets('initial library build has priority over onboarding', (
    tester,
  ) async {
    final container = await _createContainerWithDatabase(
      initialSyncRequired: true,
      onboardingVersion: 0,
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              id: 1,
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        requiredLibraryRebuildControllerProvider(
          RequiredLibraryRebuildReason.initialLogin,
        ).overrideWith(_StaticRequiredLibraryRebuildController.new),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    final router = container.read(appRouterProvider);
    expect(router.state.matchedLocation, '/initial-sync');
    expect(
      router
          .routeInformationProvider
          .value
          .uri
          .queryParameters['homeWarmupEligible'],
      '1',
    );
    expect(find.text('Building Your Library'), findsOneWidget);
  });

  testWidgets('completed cache renewal goes directly to onboarding', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/library-rebuild',
      routes: <RouteBase>[
        GoRoute(
          path: '/library-rebuild',
          builder: (context, state) => const RequiredLibraryRebuildScreen(
            reason: RequiredLibraryRebuildReason.cacheUpgrade,
            homeWarmupEligible: true,
          ),
        ),
        GoRoute(
          path: '/onboarding',
          builder: (context, state) =>
              const Scaffold(body: Text('Onboarding destination')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWith(
            (ref) => Stream.value(const AppSettingsModel.defaults()),
          ),
          onboardingVersionProvider.overrideWithValue(const AsyncData(0)),
          requiredLibraryRebuildControllerProvider(
            RequiredLibraryRebuildReason.cacheUpgrade,
          ).overrideWith(_CompletedCacheUpgradeRebuildController.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
        child: MaterialApp.router(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Onboarding destination'), findsOneWidget);
    expect(
      router.routeInformationProvider.value.uri.queryParameters['homeWarmup'],
      '1',
    );
  });

  for (final (name, size, desktopRuntime) in <(String, Size, bool)>[
    ('phone', Size(400, 800), false),
    ('tablet rail', Size(1100, 800), false),
    ('desktop', Size(1100, 800), true),
  ]) {
    testWidgets('offline leaves no banner and moves nothing on a $name', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = size * 2
        ..padding = const FakeViewPadding(top: 48)
        ..viewPadding = const FakeViewPadding(top: 48);
      addTearDown(tester.view.reset);
      final reachability = _StaticReachabilityController(
        const ServerReachabilityState(status: ServerReachabilityStatus.online),
      );
      final container = await _createContainerWithDatabase(
        overrides: [
          desktopPresentationRuntimeProvider.overrideWithValue(desktopRuntime),
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
            ),
          ),
          serverReachabilityControllerProvider.overrideWith(() => reachability),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
          homeRecentlyPlayedProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          radioStationsProvider.overrideWith(
            (ref) async => const <InternetRadioStation>[],
          ),
          homeRecentlyAddedProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeFrequentAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          artistInfoProvider.overrideWith((ref, artistId) async => null),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: _testApp),
      );
      await tester.pumpAndSettle();
      container.read(appRouterProvider).go(AppRoutes.library);
      await tester.pumpAndSettle();

      final page = find
          .descendant(
            of: find.byType(StatefulNavigationShell),
            matching: find.byType(Scaffold),
          )
          .first;
      final tiles = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('railNavTile-'),
      );
      List<Rect> rects() => <Rect>[
        tester.getRect(page),
        for (final e in tiles.evaluate())
          tester.getRect(find.byWidget(e.widget)),
      ];
      final online = rects();
      expect(find.byKey(OfflineGlyph.glyphKey), findsNothing);

      reachability.set(
        const ServerReachabilityState(status: ServerReachabilityStatus.offline),
      );
      await tester.pumpAndSettle();
      // No banner, and no destination or page moved by a pixel.
      expect(find.text('Offline. Retrying…'), findsNothing);
      expect(rects(), online);
      // Offline shows exactly one glyph: in the sidebar or the page header.
      expect(find.byKey(OfflineGlyph.glyphKey), findsOneWidget);

      reachability.set(
        const ServerReachabilityState(status: ServerReachabilityStatus.online),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Offline to online raises the Back Online notice; the glyph leaves in
      // place.
      expect(find.text('Back Online'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byKey(OfflineGlyph.glyphKey), findsNothing);
      expect(rects(), online);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a muted Back Online shows no pill but is announced', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(400, 800) * 2;
    addTearDown(tester.view.reset);
    final reachability = _StaticReachabilityController(
      const ServerReachabilityState(status: ServerReachabilityStatus.online),
    );
    final container = await _createContainerWithDatabase(
      overrides: [
        desktopPresentationRuntimeProvider.overrideWithValue(false),
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        appSettingsProvider.overrideWith(
          (ref) => Stream.value(
            const AppSettingsModel.defaults().copyWith(
              mutedNotices: {AppNoticeCategory.backOnline},
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(() => reachability),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();
    reachability.set(
      const ServerReachabilityState(status: ServerReachabilityStatus.offline),
    );
    await tester.pumpAndSettle();
    tester.takeAnnouncements();
    reachability.set(
      const ServerReachabilityState(status: ServerReachabilityStatus.online),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Back Online'), findsNothing);
    expect(
      tester.takeAnnouncements(),
      contains(isAccessibilityAnnouncement('Back Online')),
    );
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('app notices rest above the bottom nav', (tester) async {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(400, 800) * 2
      ..padding = const FakeViewPadding(top: 48)
      ..viewPadding = const FakeViewPadding(top: 48);
    addTearDown(tester.view.reset);
    final reachability = _StaticReachabilityController(
      const ServerReachabilityState(
        status: ServerReachabilityStatus.offline,
        consecutiveFailureCount: 4,
      ),
    );
    final container = await _createContainerWithDatabase(
      overrides: [
        desktopPresentationRuntimeProvider.overrideWithValue(false),
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(() => reachability),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    container
        .read(appNoticeDiagnosticsProvider.notifier)
        .show(message: 'Notice under the strip', level: AppNoticeLevel.info);
    await tester.pumpAndSettle();
    final notice = find.text('Notice under the strip');
    expect(notice, findsOneWidget);
    final navTop = tester.getTopLeft(find.byType(NavigationBar)).dy;
    expect(tester.getBottomLeft(notice).dy, lessThanOrEqualTo(navTop - 8));
    expect(tester.getBottomLeft(notice).dy, greaterThan(navTop - 8 - 48));
    // Lets the offline arrival label's timer run out.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('supports route params for detail pages', (tester) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/library/artists/artist-42');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Artist'), findsOneWidget);

    router.go('/settings/cache');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Storage & Cache'), findsWidgets);

    // Flush any pending Riverpod retry timers (e.g. from the artist provider
    // failing its HTTP call in the test environment) to avoid a pending-timer
    // assertion after widget disposal.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('routes the genre page and the Library pages deep link', (
    tester,
  ) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go(AppRoutes.genre('drum/bass'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(GenreDetailScreen), findsOneWidget);
    expect(
      tester.widget<GenreDetailScreen>(find.byType(GenreDetailScreen)).genreKey,
      'drum/bass',
    );

    router.go(AppRoutes.interfaceLibraryPages);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widget<InterfaceSettingsScreen>(find.byType(InterfaceSettingsScreen))
          .focus,
      SettingsSearchItem.libraryPages,
    );

    router.go('/settings/appearance');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(AppearanceSettingsScreen), findsOneWidget);
    for (final page in AppearancePage.values) {
      router.go(page.location);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(router.state.matchedLocation, page.location);
      // The root stays under its sub-page in the stack; the top one is shown.
      expect(
        tester
            .widgetList<AppearanceSettingsScreen>(
              find.byType(AppearanceSettingsScreen),
            )
            .last
            .page,
        page,
      );
    }

    // Each Downloads route builds its own screen: the settings page at the
    // root, the two-tab manager one level down under Manage.
    router.go(SettingsPage.downloads.location);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadSettingsScreen), findsOneWidget);
    expect(find.byType(DownloadsScreen), findsNothing);
    router.go(AppRoutes.downloadsManage);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadsScreen), findsOneWidget);

    // Every Integrations service opens its own detail page, e.g. the
    // `/settings/integrations/last-fm` deep link.
    expect(IntegrationsPage.lastFm.location, '/settings/integrations/last-fm');
    for (final page in IntegrationsPage.values) {
      router.go(page.location);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(router.state.matchedLocation, page.location);
      expect(
        tester
            .widgetList<IntegrationServiceScreen>(
              find.byType(IntegrationServiceScreen),
            )
            .last
            .page,
        page,
      );
    }

    // Flush any pending Riverpod retry timers (e.g. from the artist provider
    // failing its HTTP call in the test environment) to avoid a pending-timer
    // assertion after widget disposal.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets(
    'the Updates service page redirects to the list where updates are unavailable',
    (tester) async {
      final container = await _createContainerWithDatabase(
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
            ),
          ),
          serverReachabilityControllerProvider.overrideWith(
            () => _StaticReachabilityController(
              const ServerReachabilityState(
                status: ServerReachabilityStatus.online,
              ),
            ),
          ),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
          homeRecentlyPlayedProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          radioStationsProvider.overrideWith(
            (ref) async => const <InternetRadioStation>[],
          ),
          homeRecentlyAddedProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeFrequentAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          artistInfoProvider.overrideWith((ref, artistId) async => null),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: _testApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      router.go(IntegrationsPage.updates.location);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(router.state.matchedLocation, SettingsPage.integrations.location);
      expect(find.byType(IntegrationServiceScreen), findsNothing);

      // Other service pages are not redirected.
      router.go(IntegrationsPage.deezer.location);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(router.state.matchedLocation, IntegrationsPage.deezer.location);

      // The Android Auto page exists on Android only.
      router.go(SettingsPage.androidAuto.location);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(router.state.matchedLocation, AppRoutes.settings);
      expect(find.byType(AndroidAutoSettingsScreen), findsNothing);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      router.go(SettingsPage.androidAuto.location);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(router.state.matchedLocation, SettingsPage.androidAuto.location);
      debugDefaultTargetPlatformOverride = null;

      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets('a UPnP device id round-trips through the cast settings route', (
    tester,
  ) async {
    const deviceId = 'uuid:2fac1234-31f8-11b4-a222-08002b34c003';
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
      ],
    );
    final match = container
        .read(appRouterProvider)
        .configuration
        .findMatch(Uri.parse(AppRoutes.castDeviceSettings(deviceId)));
    expect(match.isError, isFalse);
    expect(match.pathParameters['deviceId'], deviceId);
  });

  for (final enabled in [true, false]) {
    testWidgets(
      'the cast settings route ${enabled ? 'opens' : 'redirects to Settings'} '
      'when casting is ${enabled ? 'on' : 'off'}',
      (tester) async {
        const deviceId = 'uuid:2fac1234-31f8-11b4-a222-08002b34c003';
        final container = await _createContainerWithDatabase(
          overrides: [
            castingEnabledProvider.overrideWithValue(enabled),
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(
                ServerConfigModel(
                  url: 'https://example.com',
                  username: 'alice',
                  password: 'secret',
                  apiVersion: '1.16.1',
                ),
              ),
            ),
            serverReachabilityControllerProvider.overrideWith(
              () => _StaticReachabilityController(
                const ServerReachabilityState(
                  status: ServerReachabilityStatus.online,
                ),
              ),
            ),
            librarySyncControllerProvider.overrideWith(
              _StaticLibrarySyncController.new,
            ),
            homeRecentlyPlayedProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            radioStationsProvider.overrideWith(
              (ref) async => const <InternetRadioStation>[],
            ),
            homeRecentlyAddedProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            homeFrequentAlbumsProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            homeRandomAlbumsProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: _testApp),
        );
        await tester.pumpAndSettle();

        final router = container.read(appRouterProvider);
        router.go(AppRoutes.castDeviceSettings(deviceId));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        if (enabled) {
          expect(
            tester
                .widget<CastDeviceSettingsScreen>(
                  find.byType(CastDeviceSettingsScreen),
                )
                .deviceId,
            deviceId,
          );
        } else {
          expect(find.byType(CastDeviceSettingsScreen), findsNothing);
          expect(
            router.routerDelegate.currentConfiguration.uri.path,
            AppRoutes.settings,
          );
        }
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  }

  testWidgets('routes the ReplayGain deep link to the ReplayGain section', (
    tester,
  ) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go(SettingsPage.playback.location);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widget<PlaybackSettingsScreen>(find.byType(PlaybackSettingsScreen))
          .focus,
      isNull,
    );

    // An unknown focus value lands on the page top with nothing revealed.
    router.go('${SettingsPage.playback.location}?focus=bogus');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widget<PlaybackSettingsScreen>(find.byType(PlaybackSettingsScreen))
          .focus,
      isNull,
    );
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels,
      0,
    );

    router.go(AppRoutes.playbackReplayGain);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widget<PlaybackSettingsScreen>(find.byType(PlaybackSettingsScreen))
          .focus,
      SettingsSearchItem.replayGain,
    );

    // The Appearance root carries the focus too (Performance Mode lives there).
    router.go(AppRoutes.settingsFocus(SettingsSearchItem.performanceMode));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widget<AppearanceSettingsScreen>(
            find.byType(AppearanceSettingsScreen),
          )
          .focus,
      SettingsSearchItem.performanceMode,
    );

    await tester.pump(const Duration(milliseconds: 500));
  });

  group('detail pages follow their id', () {
    // `router.go` between two ids of one detail route reuses the page's
    // State unless the id keys the page, so the second id would never be
    // hydrated and would show the first one's content.
    Future<GoRouter> openApp(WidgetTester tester) async {
      _RecordingLibrarySyncController.requests.clear();
      final container = await _createContainerWithDatabase(
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
            ),
          ),
          serverReachabilityControllerProvider.overrideWith(
            () => _StaticReachabilityController(
              const ServerReachabilityState(
                status: ServerReachabilityStatus.online,
              ),
            ),
          ),
          librarySyncControllerProvider.overrideWith(
            _RecordingLibrarySyncController.new,
          ),
          homeRecentlyPlayedProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          radioStationsProvider.overrideWith(
            (ref) async => const <InternetRadioStation>[],
          ),
          homeRecentlyAddedProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeFrequentAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          artistInfoProvider.overrideWith((ref, artistId) async => null),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: _testApp),
      );
      await tester.pumpAndSettle();
      return container.read(appRouterProvider);
    }

    Future<void> goTo(WidgetTester tester, GoRouter router, String path) async {
      router.go(path);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('going from one artist to another hydrates the second', (
      tester,
    ) async {
      final router = await openApp(tester);

      await goTo(tester, router, '/library/artists/ext-deezer-artist-1');
      await goTo(tester, router, '/library/artists/ext-deezer-artist-2');

      expect(_RecordingLibrarySyncController.requests, <String>[
        'artist:ext-deezer-artist-1',
        'artist:ext-deezer-artist-2',
      ]);
      // Leaves the page so its hydration timeout does not outlive the test.
      await goTo(tester, router, '/settings/cache');
    });

    testWidgets('going from one album to another hydrates the second', (
      tester,
    ) async {
      final router = await openApp(tester);

      await goTo(tester, router, '/library/albums/ext-deezer-album-1');
      await goTo(tester, router, '/library/albums/ext-deezer-album-2');

      expect(_RecordingLibrarySyncController.requests, <String>[
        'album:ext-deezer-album-1',
        'album:ext-deezer-album-2',
      ]);
      await goTo(tester, router, '/settings/cache');
    });
  });

  testWidgets('retired Settings paths redirect to their new pages', (
    tester,
  ) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/settings/external-services');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(router.state.matchedLocation, '/settings/integrations');
    expect(find.text('Online Services'), findsOneWidget);

    router.go('/settings/group-listening');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(router.state.matchedLocation, '/settings/server');

    router.go('/settings/themes?x=1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(router.state.matchedLocation, '/settings/appearance');
    expect(
      tester
          .widget<AppearanceSettingsScreen>(
            find.byType(AppearanceSettingsScreen),
          )
          .page,
      isNull,
    );
    await tester.pump(const Duration(milliseconds: 500));

    debugDesktopRuntimeOverride = true;
    addTearDown(() => debugDesktopRuntimeOverride = null);
    router.go('/settings/desktop-window');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(router.state.matchedLocation, '/settings/desktop');
    expect(find.byType(DesktopSettingsScreen), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));

    // Desktop settings are desktop only, like the old desktop-window path.
    debugDesktopRuntimeOverride = false;
    router.go('/settings/desktop');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(router.state.matchedLocation, '/settings');
    await tester.pumpAndSettle();
    expect(find.byType(DesktopSettingsScreen), findsNothing);
  });

  testWidgets(
    'a library rebuild route without a known destructive reason opens Home',
    (tester) async {
      final container = await _createContainerWithDatabase(
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
            ),
          ),
          serverReachabilityControllerProvider.overrideWith(
            () => _StaticReachabilityController(
              const ServerReachabilityState(
                status: ServerReachabilityStatus.online,
              ),
            ),
          ),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
          homeRecentlyPlayedProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          radioStationsProvider.overrideWith(
            (ref) async => const <InternetRadioStation>[],
          ),
          homeRecentlyAddedProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeFrequentAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: _testApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      for (final location in const <String>[
        '/library-rebuild',
        '/library-rebuild?reason=unknown',
        '/library-rebuild?reason=initial-login',
      ]) {
        router.go(location);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(router.state.matchedLocation, AppRoutes.home, reason: location);
        expect(find.byType(RequiredLibraryRebuildScreen), findsNothing);
      }
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets('fade-only album detail does not travel during the route fade', (
    tester,
  ) async {
    final child = SizedBox(key: UniqueKey());

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) {
            final page = buildSlideFadePage<void>(
              context: context,
              key: const ValueKey<String>('mobile-album-detail'),
              fadeOnly: true,
              child: child,
            ) as CustomTransitionPage<void>;
            expect(page.transitionDuration, const Duration(milliseconds: 180));
            expect(
              page.reverseTransitionDuration,
              const Duration(milliseconds: 180),
            );
            return page.transitionsBuilder(
              context,
              const AlwaysStoppedAnimation<double>(0.5),
              const AlwaysStoppedAnimation<double>(0),
              child,
            );
          },
        ),
      ),
    );

    expect(find.byKey(child.key!), findsOneWidget);
    expect(find.byType(FadeTransition), findsOneWidget);
    expect(find.byType(SlideTransition), findsNothing);
  });

  testWidgets('reduced motion removes the detail-route fade and slide', (
    tester,
  ) async {
    final child = SizedBox(key: UniqueKey());

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              final page = buildSlideFadePage<void>(
                context: context,
                key: const ValueKey<String>('detail'),
                child: child,
              ) as CustomTransitionPage<void>;
              expect(page.transitionDuration, Duration.zero);
              expect(page.reverseTransitionDuration, Duration.zero);
              return page.transitionsBuilder(
                context,
                const AlwaysStoppedAnimation<double>(0.5),
                const AlwaysStoppedAnimation<double>(0),
                child,
              );
            },
          ),
        ),
      ),
    );

    expect(find.byKey(child.key!), findsOneWidget);
    expect(find.byType(FadeTransition), findsNothing);
    expect(find.byType(SlideTransition), findsNothing);
  });

  testWidgets('keeps the current route across a sync timestamp update', (
    tester,
  ) async {
    const config = ServerConfigModel(
      id: 1,
      url: 'https://example.com',
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    );
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigProvider.overrideWith(
          () => _TestServerConfigNotifier(config),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
        scrobbleDispatchControllerProvider.overrideWith(
          _NoopScrobbleDispatchController.new,
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/library');
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, '/library');

    await container
        .read(serverConfigProvider.notifier)
        .save(config.copyWith(lastSynced: DateTime.utc(2026, 8, 10)));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(container.read(appRouterProvider), same(router));
    expect(router.state.matchedLocation, '/library');
  });

  testWidgets('iOS detail pages keep the edge-swipe back gesture', (
    tester,
  ) async {
    late Page<void> page;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Builder(
          builder: (context) {
            page = buildSlideFadePage<void>(
              context: context,
              key: const ValueKey('detail'),
              child: const SizedBox(),
            );
            return const SizedBox();
          },
        ),
      ),
    );
    expect(
      page.createRoute(tester.element(find.byType(SizedBox))),
      isA<CupertinoRouteTransitionMixin<void>>(),
    );
  });

  for (final (platform, reduce) in <(TargetPlatform, bool)>[
    (TargetPlatform.android, false),
    (TargetPlatform.android, true),
    (TargetPlatform.iOS, false),
    (TargetPlatform.iOS, true),
  ]) {
    testWidgets('album route page on $platform, reduced=$reduce', (
      tester,
    ) async {
      final container = await _createContainerWithDatabase(
        overrides: [
          serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      );
      final router = container.read(appRouterProvider);
      GoRoute? albumRoute;
      void visit(RouteBase route) {
        if (route is GoRoute) {
          if (route.path == 'albums/:id') albumRoute = route;
          route.routes.forEach(visit);
        } else if (route is StatefulShellRoute) {
          for (final branch in route.branches) {
            branch.routes.forEach(visit);
          }
        }
      }

      router.configuration.routes.forEach(visit);
      final state = GoRouterState(
        router.configuration,
        uri: Uri.parse('/library/albums/album-1'),
        matchedLocation: '/library/albums/album-1',
        fullPath: '/library/albums/:id',
        pathParameters: const {'id': 'album-1'},
        pageKey: const ValueKey('album-1'),
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      late Page<void> page;
      late Route<void> route;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform),
          home: Builder(
            builder: (context) {
              page = albumRoute!.pageBuilder!(context, state) as Page<void>;
              route = page.createRoute(context);
              return const SizedBox();
            },
          ),
        ),
      );
      if (platform == TargetPlatform.iOS) {
        // Edge-swipe back needs a Cupertino route; reduced motion keeps it
        // but removes its slide.
        expect(route, isA<PageRoute<void>>());
        final pageRoute = route as PageRoute<void>;
        expect(
          pageRoute.transitionDuration,
          reduce ? Duration.zero : const Duration(milliseconds: 500),
        );
        expect(
          pageRoute.reverseTransitionDuration,
          reduce ? Duration.zero : const Duration(milliseconds: 500),
        );
        expect(route, isA<CupertinoRouteTransitionMixin<void>>());
      } else {
        expect(page, isA<CustomTransitionPage<void>>());
        final custom = page as CustomTransitionPage<void>;
        expect(
          custom.transitionDuration,
          reduce ? Duration.zero : const Duration(milliseconds: 180),
        );
      }
    });
  }

  for (final reduce in [false, true]) {
    testWidgets('iOS edge-swipe back pops the album page, reduced=$reduce', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                buildSlideFadePage<void>(
                  context: context,
                  key: const ValueKey('detail'),
                  fadeOnly: true,
                  child: const Scaffold(body: Text('Detail page')),
                ).createRoute(context),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Detail page'), findsOneWidget);

      await tester.timedDragFrom(
        const Offset(4, 300),
        const Offset(500, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('Detail page'), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    });
  }

  testWidgets('toggling Reduce Motion keeps an open iOS page alive', (
    tester,
  ) async {
    var inits = 0;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => buildSlideFadePage<void>(
            context: context,
            key: state.pageKey,
            child: const Scaffold(body: Text('Root')),
          ),
        ),
        GoRoute(
          path: '/detail',
          pageBuilder: (context, state) => buildSlideFadePage<void>(
            context: context,
            key: state.pageKey,
            child: _InitProbe(() => inits++),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: ThemeData(platform: TargetPlatform.iOS),
        routerConfig: router,
      ),
    );
    unawaited(router.push<void>('/detail'));
    await tester.pumpAndSettle();
    expect(inits, 1);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pumpAndSettle();
    expect(inits, 1, reason: 'the page state must survive the toggle');
    expect(find.text('Probe'), findsOneWidget);

    // The open route now pops without travel.
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Probe'), findsNothing);
  });

  testWidgets('every AppRoutes location resolves to a real route', (
    tester,
  ) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
      ],
    );
    final configuration = container.read(appRouterProvider).configuration;
    final locations = <String>[
      AppRoutes.home,
      AppRoutes.library,
      AppRoutes.search,
      AppRoutes.settings,
      AppRoutes.login,
      AppRoutes.initialSync,
      AppRoutes.libraryRebuild,
      AppRoutes.onboardingReview,
      AppRoutes.album('al/bum?#1'),
      AppRoutes.artist('artist 1'),
      AppRoutes.genre('drum/bass'),
      AppRoutes.interfaceLibraryPages,
      AppRoutes.playbackReplayGain,
      AppRoutes.artistTopTracks('artist-1'),
      AppRoutes.playlist('playlist-1'),
      AppRoutes.listenBrainzWeekly('patch/1'),
      AppRoutes.likedAlbums,
      AppRoutes.likedArtists,
      AppRoutes.matchFlow,
      AppRoutes.matchFlowSearch('flow-1'),
      AppRoutes.downloadsManage,
      AppRoutes.castDeviceSettings('tv/1'),
      AppRoutes.changelog,
      AppRoutes.privacy,
      AppRoutes.licenses,
      for (final page in SettingsPage.values) page.location,
      for (final page in AppearancePage.values) page.location,
      for (final page in IntegrationsPage.values) page.location,
    ];
    for (final location in locations) {
      final match = configuration.findMatch(Uri.parse(location));
      expect(match.isError, isFalse, reason: location);
      expect(match.isEmpty, isFalse, reason: location);
    }
    expect(
      configuration
          .findMatch(Uri.parse(AppRoutes.album('al/bum?#1')))
          .pathParameters['id'],
      'al/bum?#1',
    );
    expect(
      configuration
          .findMatch(Uri.parse(AppRoutes.genre('drum/bass')))
          .pathParameters['key'],
      'drum/bass',
    );
  });

  testWidgets('contains all expected route paths', (tester) async {
    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
      ],
    );

    final router = container.read(appRouterProvider);

    final configuredLocations = <String>{};
    void collect(RouteBase route, [String prefix = '']) {
      if (route case GoRoute(:final path, routes: final routes)) {
        final full = path.startsWith('/') ? path : '$prefix/$path';
        configuredLocations.add(full.replaceAll('//', '/'));
        for (final child in routes) {
          collect(child, full);
        }
      } else if (route case StatefulShellRoute(:final branches)) {
        for (final branch in branches) {
          for (final route in branch.routes) {
            collect(route, prefix);
          }
        }
      }
    }

    router.configuration.routes.forEach(collect);

    expect(configuredLocations, contains('/login'));
    expect(configuredLocations, contains('/initial-sync'));
    expect(configuredLocations, contains('/library-rebuild'));
    expect(configuredLocations, contains('/'));
    expect(configuredLocations, contains('/library'));
    expect(configuredLocations, contains('/library/artists/:id'));
    expect(configuredLocations, contains('/library/albums/:id'));
    expect(configuredLocations, contains('/library/genres/:key'));
    expect(configuredLocations, contains('/search'));
    expect(configuredLocations, contains('/library/playlists/:id'));
    expect(configuredLocations, contains('/settings'));
    expect(configuredLocations, contains('/settings/server'));
    expect(configuredLocations, contains('/settings/integrations'));
    expect(configuredLocations, isNot(contains('/settings/audiomuse')));
    expect(configuredLocations, contains('/settings/cache'));
    expect(configuredLocations, contains('/settings/sync'));
    expect(configuredLocations, contains('/settings/playback'));
    expect(configuredLocations, contains('/settings/appearance'));
    for (final page in AppearancePage.values) {
      expect(configuredLocations, contains(page.location));
    }
    for (final page in IntegrationsPage.values) {
      expect(configuredLocations, contains(page.location));
    }
    expect(configuredLocations, contains('/settings/interface'));

    // /queue is now a modal sheet (NavService.showQueue), not a GoRouter route.
    // /downloads will be re-added in Phase 8.

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sign out from server settings routes user to /login', (
    tester,
  ) async {
    late _TestServerConfigNotifier notifier;

    final container = await _createContainerWithDatabase(
      overrides: [
        serverConfigProvider.overrideWith(
          () => notifier = _TestServerConfigNotifier(
            const ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => _StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        signOutServiceProvider.overrideWithValue(
          _CallbackSignOutService(({required wipeLocalData}) async {
            await notifier.clear();
          }),
        ),
        librarySyncControllerProvider.overrideWith(
          _StaticLibrarySyncController.new,
        ),
        homeRecentlyPlayedProvider.overrideWithValue(
          const AsyncData(<SongsTableData>[]),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
        homeFrequentAlbumsProvider.overrideWithValue(
          const AsyncData(<Album>[]),
        ),
        homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
        artistInfoProvider.overrideWith((ref, artistId) async => null),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: _testApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/settings/server');
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Sign Out'));
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out (Keep Local Data)'));
    await tester.pumpAndSettle();

    expect(
      find.text('Connect to your Subsonic or Navidrome server.'),
      findsOneWidget,
    );
  });

  // The redirect to /login takes the app shell and its notices with it.
  for (final (name, loginFirst) in [
    ('built before the sign-out ended', true),
    ('built after it', false),
  ]) {
    testWidgets('a failed wipe from server settings is said on the login '
        'screen $name', (tester) async {
      final gate = Completer<void>();
      await _signOutFromServerSettings(
        tester,
        button: 'Sign Out and Clear Local Data',
        onSignOut: (notifier, container) async {
          if (loginFirst) {
            await notifier.clear();
            await gate.future;
          }
          container
              .read(signOutWipeFailedProvider.notifier)
              .setWipeFailed(true);
          if (!loginFirst) await notifier.clear();
        },
      );
      if (loginFirst) {
        expect(
          find.text('Connect to your Subsonic or Navidrome server.'),
          findsOneWidget,
        );
        gate.complete();
        await tester.pumpAndSettle();
      }

      expect(
        find.text(
          'Signed out, but some local data is still on this device. To remove '
          'it, sign in again, then choose Sign Out and Clear Local Data.',
        ),
        findsOneWidget,
      );
      expect(find.text('Signed out and local data cleared.'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
    });
  }

  // Neither the password nor the row went: the app stays signed in.
  for (final (name, button, wipeFails) in [
    ('wipe', 'Sign Out and Clear Local Data', true),
    ('keep-data sign-out', 'Sign Out (Keep Local Data)', false),
  ]) {
    testWidgets('a $name that left the session active says so on server '
        'settings', (tester) async {
      final container = await _signOutFromServerSettings(
        tester,
        button: button,
        onSignOut: (_, container) async => container
            .read(signOutWipeFailedProvider.notifier)
            .setWipeFailed(wipeFails),
      );

      expect(
        find.text('Could not complete sign out. Try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('Signed out'), findsNothing);
      expect(
        container
            .read(appRouterProvider)
            .routerDelegate
            .currentConfiguration
            .uri
            .path,
        '/settings/server',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));
    });
  }

  group('navigation source guard', () {
    // Files outside lib/src/routing that may drive the router directly, and
    // why. Every entry must still contain a direct call, so stale entries fail.
    const allowedDirectRouterFiles = <String, String>{
      'lib/src/features/auth/presentation/login_screen.dart':
          'signing in replaces the whole app location',
      'lib/src/features/settings/presentation/server_settings_screen.dart':
          'signing out replaces the whole app location',
      'lib/src/features/onboarding/presentation/onboarding_screen.dart':
          'finishing first-run onboarding enters the app',
      'lib/src/features/library/presentation/required_library_rebuild_screen.dart':
          'a completed rebuild leaves the full-screen flow',
      'lib/src/features/settings/presentation/cache_settings_screen.dart':
          'a cache reset enters the full-screen rebuild flow',
      'lib/src/features/player/presentation/playback_recovery_provider.dart':
          'playback recovery enters the full-screen rebuild flow',
      'lib/src/utils/sync_diagnostics_server.dart':
          'the diagnostics API drives the router deliberately',
    };
    final directRouterCall = RegExp(
      r'(?:\b(?:context|router|_router)|GoRouter\.of\([^)]*\)|'
      r'read\(\s*appRouterProvider\s*\)|\b_router\(\))\s*\.\s*'
      r'(?:go|push|pushReplacement|replace|restore)\s*(?:<[^>]*>)?\s*\(',
    );
    final routeLiteral = RegExp(
      r'''['"]/(?:library|settings|search|login|onboarding|initial-sync)\b''',
    );

    Iterable<({String path, String source})> libSources() sync* {
      for (final entity in Directory('lib').listSync(recursive: true)) {
        final path = entity.path.replaceAll(r'\', '/');
        if (entity is! File ||
            !path.endsWith('.dart') ||
            path.endsWith('.g.dart') ||
            path.endsWith('.freezed.dart') ||
            path.startsWith('lib/l10n/')) {
          continue;
        }
        yield (path: path, source: _blankComments(entity.readAsStringSync()));
      }
    }

    String location(String source, int offset) =>
        '${'\n'.allMatches(source.substring(0, offset)).length + 1}';

    test('feature code navigates through NavService', () {
      final violations = <String>[];
      final unusedAllowances = allowedDirectRouterFiles.keys.toSet();
      for (final file in libSources()) {
        if (file.path.startsWith('lib/src/routing/')) {
          continue;
        }
        final matches = directRouterCall.allMatches(file.source).toList();
        if (matches.isEmpty) {
          continue;
        }
        if (unusedAllowances.remove(file.path)) {
          continue;
        }
        for (final match in matches) {
          violations.add(
            '${file.path}:${location(file.source, match.start)}: '
            '${match.group(0)}',
          );
        }
      }
      expect(
        violations,
        isEmpty,
        reason: 'Use NavService for app navigation:\n${violations.join('\n')}',
      );
      expect(
        unusedAllowances,
        isEmpty,
        reason: 'Remove stale direct-router allowances.',
      );
    });

    test('route locations are only written in app_routes.dart', () {
      final violations = <String>[
        for (final file in libSources())
          if (file.path != 'lib/src/routing/app_routes.dart')
            for (final match in routeLiteral.allMatches(file.source))
              '${file.path}:${location(file.source, match.start)}: '
                  '${match.group(0)}',
      ];
      expect(
        violations,
        isEmpty,
        reason: 'Build locations with AppRoutes:\n${violations.join('\n')}',
      );
    });
  });
}

/// Replaces comments with spaces, keeping newlines so offsets map to lines.
String _blankComments(String source) {
  return source.replaceAllMapped(
    RegExp(r'//[^\n]*|/\*[\s\S]*?\*/'),
    (match) => match.group(0)!.replaceAll(RegExp(r'[^\n]'), ' '),
  );
}
