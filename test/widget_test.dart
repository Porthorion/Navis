import 'dart:async';

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/src/app.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/performance/data/performance_channel.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import 'helpers/test_theme.dart';

/// Overrides that prevent Drift streams (and their periodic timers) from being
/// subscribed in widget tests.  Without these, `tester.pump()` enters an
/// infinite loop servicing Drift's internal change-check timer.
List<Override> _noDbOverrides({
  List<Override> extras = const [],
  AppSettingsModel settings = const AppSettingsModel.defaults(),
  bool performanceModeOff = true,
}) {
  return [
    // Performance Mode reads its stored preference from the database.
    if (performanceModeOff)
      performanceModeActiveProvider.overrideWithValue(false),
    // Prevent the database from being accessed at all.
    appSettingsProvider.overrideWith((_) => Stream.value(settings)),
    onboardingVersionProvider.overrideWithValue(
      const AsyncData(currentOnboardingVersion),
    ),
    retainedServerProvider.overrideWith((_) async => null),
    ...extras,
  ];
}

class _StaticAudioBootstrapController extends AudioBootstrapController {
  new({required this._state});

  final AudioBootstrapState _state;

  @override
  AudioBootstrapState build() => _state;

  @override
  void ensureInitialized() {}
}

class _FakePlaybackRecoveryService implements PlaybackRecoveryService {
  int retryCalls = 0;
  int restartCalls = 0;
  int copyCalls = 0;

  @override
  Future<void> restartNavis() async => restartCalls++;

  @override
  Future<void> copyDetails() async => copyCalls++;
  int resetCalls = 0;
  bool? signOutWipeLocalData;

  @override
  void retryPlayback() => retryCalls += 1;

  @override
  Future<void> resetLibraryCacheAndRetry() async {
    resetCalls += 1;
  }

  @override
  Future<void> signOut({required bool wipeLocalData}) async {
    signOutWipeLocalData = wipeLocalData;
  }
}

void main() {
  testWidgets(
    'Auto switches cached light and OLED themes with system brightness',
    (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            extras: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
              themeModeProvider.overrideWithValue('system'),
              oledForAutoProvider.overrideWithValue(true),
            ],
          ),
          child: testNavisApp,
        ),
      );
      await tester.pump();
      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      final light = app().theme!.colorScheme;
      expect(light, buildLightTheme(defaultColorSchemeSeedColor).colorScheme);
      expect(app().darkTheme, isNull);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pump();
      final oled = app().darkTheme!.colorScheme;
      expect(oled, buildOledTheme(defaultColorSchemeSeedColor).colorScheme);
      expect(app().theme, isNull);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pump();
      expect(app().theme!.colorScheme, light);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pump();
      expect(app().darkTheme!.colorScheme, oled);
    },
  );

  group('Scheduled Auto', () {
    Future<MaterialApp Function()> pumpScheduled(
      WidgetTester tester, {
      required String source,
      required bool oled,
      required DateTime Function() now,
    }) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            extras: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
              themeModeProvider.overrideWithValue('system'),
              oledForAutoProvider.overrideWithValue(oled),
              autoThemeSourceProvider.overrideWithValue(source),
              nowProvider.overrideWithValue(now),
            ],
          ),
          child: testNavisApp,
        ),
      );
      await tester.pump();
      return () => tester.widget<MaterialApp>(find.byType(MaterialApp));
    }

    testWidgets('theme changes ease unless Reduce Motion is on', (
      tester,
    ) async {
      var app = await pumpScheduled(
        tester,
        source: 'schedule',
        oled: true,
        now: () => DateTime(2026, 10, 8, 12),
      );
      expect(app().themeAnimationDuration, isNot(Duration.zero));
      // No MediaQuery sits above MaterialApp: the platform flag decides.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      app = await pumpScheduled(
        tester,
        source: 'schedule',
        oled: true,
        now: () => DateTime(2026, 10, 8, 12),
      );
      expect(app().themeAnimationDuration, Duration.zero);
    });

    testWidgets('Reduce Motion applies live, without a rebuild from state', (
      tester,
    ) async {
      final app = await pumpScheduled(
        tester,
        source: 'schedule',
        oled: true,
        now: () => DateTime(2026, 10, 8, 12),
      );
      expect(app().themeAnimationDuration, isNot(Duration.zero));
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      expect(app().themeAnimationDuration, Duration.zero);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      await tester.pump();
      expect(app().themeAnimationDuration, isNot(Duration.zero));
    });

    testWidgets('the schedule picks light outside the window', (tester) async {
      // Platform is light too, so also assert the explicit mode.
      final app = await pumpScheduled(
        tester,
        source: 'schedule',
        oled: true,
        now: () => DateTime(2026, 10, 8, 12),
      );
      expect(app().themeMode, ThemeMode.light);
      expect(app().theme, isNotNull);
      expect(app().darkTheme, isNull);
    });

    testWidgets('the schedule picks OLED dark inside the window even on a '
        'light device', (tester) async {
      final app = await pumpScheduled(
        tester,
        source: 'schedule',
        oled: true,
        now: () => DateTime(2026, 10, 8, 23),
      );
      expect(app().themeMode, ThemeMode.dark);
      expect(app().theme, isNull);
      expect(
        app().darkTheme!.colorScheme,
        buildOledTheme(defaultColorSchemeSeedColor).colorScheme,
      );
    });

    testWidgets('the schedule picks regular dark without OLED', (tester) async {
      final app = await pumpScheduled(
        tester,
        source: 'schedule',
        oled: false,
        now: () => DateTime(2026, 10, 8, 23),
      );
      expect(app().themeMode, ThemeMode.dark);
      expect(
        app().darkTheme!.colorScheme,
        buildDarkTheme(defaultColorSchemeSeedColor).colorScheme,
      );
    });

    testWidgets('the schedule ignores a dark device outside the window', (
      tester,
    ) async {
      final app = await pumpScheduled(
        tester,
        source: 'schedule',
        oled: true,
        now: () => DateTime(2026, 10, 8, 12),
      );
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pump();
      expect(app().themeMode, ThemeMode.light);
      expect(app().darkTheme, isNull);
    });

    testWidgets('the device source stays on the system mode', (tester) async {
      final app = await pumpScheduled(
        tester,
        source: 'device',
        oled: true,
        // Inside the default window, but the device source ignores it.
        now: () => DateTime(2026, 10, 8, 23),
      );
      expect(app().themeMode, ThemeMode.system);
      expect(app().darkTheme, isNull);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pump();
      expect(app().themeMode, ThemeMode.system);
      expect(app().darkTheme, isNotNull);
    });
  });

  testWidgets(
    'the device brightness callback feeds platformBrightnessProvider',
    (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            extras: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
            ],
          ),
          child: testNavisApp,
        ),
      );
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      expect(container.read(platformBrightnessProvider), Brightness.light);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pump();
      expect(container.read(platformBrightnessProvider), Brightness.dark);
    },
  );

  testWidgets('resuming re-seeds the device brightness and the Auto window', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    var clock = DateTime(2026, 10, 8, 12);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _noDbOverrides(
          extras: [
            serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
            themeModeProvider.overrideWithValue('system'),
            autoThemeSourceProvider.overrideWithValue('schedule'),
            nowProvider.overrideWithValue(() => clock),
          ],
        ),
        child: testNavisApp,
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    expect(container.read(effectiveDarkProvider), isFalse);
    // A callback missed while suspended leaves both stale.
    container.read(platformBrightnessProvider.notifier).set(Brightness.light);
    clock = DateTime(2026, 10, 8, 23);
    expect(container.read(effectiveDarkProvider), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(container.read(effectiveDarkProvider), isTrue);
    expect(container.read(platformBrightnessProvider), Brightness.dark);
  });

  testWidgets('the app root keeps media info prefetched', (tester) async {
    var built = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: _noDbOverrides(
          extras: [
            serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
            mediaInfoPrefetchProvider.overrideWith((_) => built++),
          ],
        ),
        child: testNavisApp,
      ),
    );
    await tester.pump();
    expect(built, 1);
  });

  testWidgets('resuming re-checks the scheduled Night style', (tester) async {
    var clock = DateTime(2026, 10, 8, 12);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _noDbOverrides(
          settings: const AppSettingsModel.defaults().copyWith(
            nightScheduleEnabled: true,
          ),
          extras: [
            nowProvider.overrideWithValue(() => clock),
            serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
          ],
        ),
        child: testNavisApp,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    expect(
      container.read(effectiveColorStyleProvider),
      NavisColorStyle.neutral,
    );

    clock = DateTime(2026, 10, 8, 23);
    expect(
      container.read(effectiveColorStyleProvider),
      NavisColorStyle.neutral,
    );

    <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump();

    expect(container.read(effectiveColorStyleProvider), NavisColorStyle.night);
  });

  testWidgets('shows login screen while unauthenticated', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _noDbOverrides(
          extras: [
            serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
          ],
        ),
        child: testNavisApp,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.text('Connect to your Subsonic or Navidrome server.'),
      findsOneWidget,
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
  });

  testWidgets(
    'root region paints transparent bars with theme-following icons',
    (tester) async {
      for (final mode in <String>['light', 'dark']) {
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey<String>(mode),
            overrides: _noDbOverrides(
              settings: const AppSettingsModel.defaults().copyWith(
                themeMode: mode,
              ),
              extras: [
                serverConfigStateProvider.overrideWithValue(
                  const AsyncData(null),
                ),
              ],
            ),
            child: const NavisApp(splashFactory: NoSplash.splashFactory),
          ),
        );
        await tester.pump();
        await tester.pump();

        final icons = mode == 'light' ? Brightness.dark : Brightness.light;
        final styles = tester
            .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
              find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            )
            .map((r) => r.value);
        expect(
          styles,
          contains(
            isA<SystemUiOverlayStyle>()
                .having((v) => v.statusBarColor, 'status', Colors.transparent)
                .having((v) => v.statusBarIconBrightness, 'status icons', icons)
                .having(
                  (v) => v.systemNavigationBarColor,
                  'nav',
                  Colors.transparent,
                )
                .having(
                  (v) => v.systemNavigationBarIconBrightness,
                  'nav icons',
                  icons,
                ),
          ),
          reason: mode,
        );
      }
    },
  );

  for (final reduce in [true, false]) {
    testWidgets(
      'the startup overlay ${reduce ? "exits at once under Reduce "
                "Motion" : "plays the ring and exit animation"}',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduce);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        var dismissed = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: _noDbOverrides(
              extras: [
                serverConfigStateProvider.overrideWithValue(
                  const AsyncData(null),
                ),
                audioBootstrapControllerProvider.overrideWith(
                  () => _StaticAudioBootstrapController(
                    state: const AudioBootstrapState(
                      status: AudioBootstrapStatus.ready,
                    ),
                  ),
                ),
              ],
            ),
            child: NavisApp(
              requirePlaybackBootstrap: true,
              splashFactory: NoSplash.splashFactory,
              onBootstrapOverlayDismissed: () => dismissed++,
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();
        if (reduce) {
          expect(dismissed, 1);
        } else {
          expect(dismissed, 0);
          await tester.pump(const Duration(milliseconds: 500));
          expect(dismissed, 0);
          // The 260 ms hold is a timer, so frames stop in between.
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(dismissed, 1);
        }
      },
    );
  }

  testWidgets('shows playback bootstrap loading gate when required', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _noDbOverrides(
          extras: [
            serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
            audioBootstrapControllerProvider.overrideWith(
              () => _StaticAudioBootstrapController(
                state: const AudioBootstrapState.initializing(),
              ),
            ),
          ],
        ),
        child: const NavisApp(
          requirePlaybackBootstrap: true,
          splashFactory: NoSplash.splashFactory,
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester.getCenter(find.byKey(const ValueKey<String>('bootstrap-logo'))),
      tester.getCenter(find.byType(CircularProgressIndicator)),
    );
  });

  testWidgets('keeps showing the loading gate when playback bootstrap fails', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _noDbOverrides(
          extras: [
            serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
            audioBootstrapControllerProvider.overrideWith(
              () => _StaticAudioBootstrapController(
                state: const AudioBootstrapState.failed('failed'),
              ),
            ),
          ],
        ),
        child: const NavisApp(
          requirePlaybackBootstrap: true,
          splashFactory: NoSplash.splashFactory,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Preparing Playback'), findsOneWidget);
    expect(find.text('Restoring your listening session…'), findsOneWidget);
    expect(find.text('Playback initialization failed'), findsNothing);
    expect(find.text('Retry playback startup'), findsNothing);
  });

  testWidgets(
    'shows recovery actions exactly five seconds after the overlay appears',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            extras: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
              audioBootstrapControllerProvider.overrideWith(
                () => _StaticAudioBootstrapController(
                  state: const AudioBootstrapState.failed('failed'),
                ),
              ),
            ],
          ),
          child: const NavisApp(
            requirePlaybackBootstrap: true,
            splashFactory: NoSplash.splashFactory,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Continue to Sign In'), findsNothing);

      await tester.pump(const Duration(milliseconds: 4999));
      expect(find.text('Restart Navis'), findsNothing);
      expect(find.text('Copy Details'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Restart Navis'), findsOneWidget);
      expect(find.text('Copy Details'), findsOneWidget);
      expect(find.text('Continue to Sign In'), findsOneWidget);

      await tester.tap(find.text('Continue to Sign In'));
      await tester.pump();
      expect(
        find.text('Connect to your Subsonic or Navidrome server.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'recovery panel restarts and copies through its existing service',
    (tester) async {
      final recovery = _FakePlaybackRecoveryService();
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            extras: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
              playbackRecoveryServiceProvider.overrideWithValue(recovery),
              audioBootstrapControllerProvider.overrideWith(
                () => _StaticAudioBootstrapController(
                  state: const AudioBootstrapState.initializing(),
                ),
              ),
            ],
          ),
          child: const NavisApp(
            requirePlaybackBootstrap: true,
            splashFactory: NoSplash.splashFactory,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Restart Navis'));
      await tester.pump();
      expect(recovery.restartCalls, 1);
      await tester.tap(find.text('Copy Details'));
      await tester.pump();
      expect(recovery.copyCalls, 1);
      expect(find.text('Startup details copied'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final serverConfig in <AsyncValue<ServerConfigModel?>>[
    const AsyncLoading(),
    AsyncError(const CredentialReadException(), StackTrace.empty),
  ]) {
    testWidgets(
      'startup recovery preserves an unknown session: $serverConfig',
      (tester) async {
        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink()),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: _noDbOverrides(
              extras: [
                serverConfigStateProvider.overrideWithValue(serverConfig),
                appRouterProvider.overrideWithValue(router),
                audioBootstrapControllerProvider.overrideWith(
                  () => _StaticAudioBootstrapController(
                    state: const AudioBootstrapState.failed('failed'),
                  ),
                ),
              ],
            ),
            child: const NavisApp(
              requirePlaybackBootstrap: true,
              splashFactory: NoSplash.splashFactory,
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 10));

        expect(find.text('Continue to Sign In'), findsNothing);
        expect(find.text('Reset Library Cache and Retry'), findsOneWidget);
        expect(find.text('Sign Out (Keep Local Data)'), findsOneWidget);
        expect(find.text('Sign Out and Clear Local Data'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'shows authenticated startup recovery actions after ten seconds',
    (tester) async {
      final recovery = _FakePlaybackRecoveryService();
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink()),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            extras: [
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
              playbackRecoveryServiceProvider.overrideWithValue(recovery),
              appRouterProvider.overrideWithValue(router),
              audioBootstrapControllerProvider.overrideWith(
                () => _StaticAudioBootstrapController(
                  state: const AudioBootstrapState.failed('failed'),
                ),
              ),
            ],
          ),
          child: const NavisApp(
            requirePlaybackBootstrap: true,
            splashFactory: NoSplash.splashFactory,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 10));

      expect(find.text('Reset Library Cache and Retry'), findsOneWidget);
      expect(find.text('Sign Out (Keep Local Data)'), findsOneWidget);
      expect(find.text('Sign Out and Clear Local Data'), findsOneWidget);
    },
  );

  testWidgets('the app root pushes haptics choices into NavisHaptics and '
      'keeps them through a stream error', (tester) async {
    addTearDown(NavisHaptics.resetForTest);
    NavisHaptics.resetForTest();
    final settings = StreamController<AppSettingsModel>();
    addTearDown(settings.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWith((_) => settings.stream),
          onboardingVersionProvider.overrideWithValue(
            const AsyncData(currentOnboardingVersion),
          ),
          retainedServerProvider.overrideWith((_) async => null),
          serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
          performanceModeActiveProvider.overrideWithValue(false),
        ],
        child: testNavisApp,
      ),
    );
    await tester.pump();
    expect(NavisHaptics.prefs, const HapticsPrefs());

    const off = HapticsPrefs(enabled: false, disabledBits: 4);
    settings.add(const AppSettingsModel.defaults().copyWith(hapticsPrefs: off));
    await tester.pump();
    await tester.pump();
    expect(NavisHaptics.prefs, off);

    settings.addError(StateError('stream broke'));
    await tester.pump();
    await tester.pump();
    expect(NavisHaptics.prefs, off);
  });

  group('Performance Mode', () {
    final active = _ActiveNotifier.provider;

    Future<_CapChannel> pump(WidgetTester tester) async {
      final channel = _CapChannel();
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            performanceModeOff: false,
            extras: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
              performanceModeActiveProvider.overrideWith(
                (ref) => ref.watch(active),
              ),
              performanceChannelProvider.overrideWithValue(channel),
            ],
          ),
          child: testNavisApp,
        ),
      );
      await tester.pump();
      return channel;
    }

    bool reduce(WidgetTester tester) =>
        MotionPolicy.of(tester.element(find.byType(Navigator).first))
            .reduceMotion;

    Duration themeDuration(WidgetTester tester) => tester
        .widget<MaterialApp>(find.byType(MaterialApp))
        .themeAnimationDuration;

    testWidgets('app builder sees Reduce Motion only while active', (
      tester,
    ) async {
      await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      expect(reduce(tester), isFalse);
      expect(themeDuration(tester), isNot(Duration.zero));

      container.read(active.notifier).set(true);
      await tester.pump();
      expect(reduce(tester), isTrue);
      expect(themeDuration(tester), Duration.zero);

      container.read(active.notifier).set(false);
      await tester.pump();
      expect(reduce(tester), isFalse);
    });

    testWidgets('toggling keeps the app subtree mounted', (tester) async {
      var dismissed = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: _noDbOverrides(
            performanceModeOff: false,
            extras: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(null),
              ),
              audioBootstrapControllerProvider.overrideWith(
                () => _StaticAudioBootstrapController(
                  state: const AudioBootstrapState(
                    status: AudioBootstrapStatus.ready,
                  ),
                ),
              ),
              performanceModeActiveProvider.overrideWith(
                (ref) => ref.watch(active),
              ),
              performanceChannelProvider.overrideWithValue(_CapChannel()),
            ],
          ),
          child: NavisApp(
            requirePlaybackBootstrap: true,
            splashFactory: NoSplash.splashFactory,
            onBootstrapOverlayDismissed: () => dismissed++,
          ),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(dismissed, 1);
      final overlay = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_AppBootstrapOverlay',
      );
      final before = tester.state(overlay);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );

      container.read(active.notifier).set(true);
      await tester.pump(const Duration(milliseconds: 100));
      container.read(active.notifier).set(false);
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.state(overlay), same(before));
      expect(dismissed, 1);
    });

    testWidgets('caps the refresh rate on Android only, on change', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final channel = await pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      expect(channel.calls, isEmpty);
      container.read(active.notifier).set(true);
      await tester.pump();
      container.read(active.notifier).set(false);
      await tester.pump();
      expect(channel.calls, [true, false]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('sends no refresh cap off Android', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final channel = await pump(tester);
      ProviderScope.containerOf(tester.element(find.byType(MaterialApp)))
          .read(active.notifier)
          .set(true);
      await tester.pump();
      expect(channel.calls, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

class _ActiveNotifier extends Notifier<bool> {
  static final provider = NotifierProvider<_ActiveNotifier, bool>(
    _ActiveNotifier.new,
  );

  @override
  bool build() => false;

  // ignore: use_setters_to_change_properties, avoid_positional_boolean_parameters, a Notifier cannot expose a setter.
  void set(bool value) => state = value;
}

class _CapChannel extends PerformanceChannel {
  final List<bool> calls = <bool>[];

  @override
  Future<void> setRefreshRateCap({required bool capped}) async =>
      calls.add(capped);
}
