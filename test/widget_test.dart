import 'dart:async';

import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/src/features/auth/presentation/login_screen.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/app.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/performance/data/performance_channel.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_theme.dart';

import 'helpers/reachability_fakes.dart';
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
    databaseDamageProvider.overrideWith(_NoDamage.new),
    databaseNewerProvider.overrideWith(_NotNewer.new),
    appSettingsProvider.overrideWith((_) => Stream.value(settings)),
    onboardingVersionProvider.overrideWithValue(
      const AsyncData(currentOnboardingVersion),
    ),
    retainedServerProvider.overrideWith((_) async => null),
    ...extras,
  ];
}

class _NotNewer extends DatabaseNewerNotifier {
  @override
  bool build() => false;
}

class _NoDamage extends DatabaseDamageNotifier {
  @override
  DatabaseDamage? build() => null;
}

class _StaticAudioBootstrapController extends AudioBootstrapController {
  new({required this._state});

  final AudioBootstrapState _state;

  @override
  AudioBootstrapState build() => _state;

  @override
  void ensureInitialized() {}

  /// Moves the bootstrap state the way the real controller does mid-run.
  // ignore: use_setters_to_change_properties, a Notifier cannot expose a setter.
  void publish(AudioBootstrapState value) => state = value;
}

/// A server-config notifier that fails (or never finishes) on demand and
/// counts how often it was rebuilt, i.e. how often credentials were re-read.
class _ScriptedServerConfig extends ServerConfigNotifier {
  static int builds = 0;
  static Object? failure;

  @override
  Future<ServerConfigModel?> build() {
    builds++;
    final error = failure;
    if (error != null) return Future<ServerConfigModel?>.error(error);
    return Completer<ServerConfigModel?>().future;
  }
}

class _RecordingBootstrap extends _StaticAudioBootstrapController {
  new() : super(state: const AudioBootstrapState.initializing());

  final calls = <String>[];

  @override
  Future<void> abortForSessionTeardown() async => calls.add('abort');

  @override
  Future<void> retry() async => calls.add('retry');
}

class _FakePlaybackRecoveryService implements PlaybackRecoveryService {
  int retryCalls = 0;
  int restartCalls = 0;
  int copyCalls = 0;

  /// When set, [restartNavis] stays pending until it completes.
  Completer<void>? restartGate;

  @override
  Future<void> restartNavis() async {
    restartCalls++;
    await restartGate?.future;
  }

  @override
  Future<void> copyDetails() async => copyCalls++;
  int resetCalls = 0;
  int signOutCalls = 0;
  bool? signOutWipeLocalData;

  /// Holds a reset or sign-out open, or fails it.
  Completer<void>? gate;

  @override
  void retryPlayback() => retryCalls += 1;

  @override
  Future<void> resetLibraryCacheAndRetry() async {
    resetCalls += 1;
    await gate?.future;
  }

  @override
  Future<void> signOut({required bool wipeLocalData}) async {
    signOutCalls += 1;
    signOutWipeLocalData = wipeLocalData;
    await gate?.future;
  }
}

class _FailedWipeSignOut implements SignOutService {
  new(this._report);

  final void Function() _report;

  @override
  Future<void> get pendingSignOut async {}

  @override
  Future<void> signOut({required bool wipeLocalData}) async => _report();
}

/// A session phase tests move by hand; [initial] seeds the next build.
class _PhaseNotifier extends Notifier<SessionRoutePhase> {
  static SessionRoutePhase initial = SessionRoutePhase.loading;
  static final provider = NotifierProvider<_PhaseNotifier, SessionRoutePhase>(
    _PhaseNotifier.new,
  );

  @override
  SessionRoutePhase build() => initial;

  // ignore: use_setters_to_change_properties, a Notifier cannot expose a setter.
  void set(SessionRoutePhase value) => state = value;
}

/// Tells the router's listeners (the startup hold's) mid-build, once armed.
class _NotifyDuringBuild extends StatelessWidget {
  const new({required this.router, required this.armed});

  final GoRouter router;
  final ValueNotifier<bool> armed;

  @override
  Widget build(BuildContext context) {
    if (armed.value) {
      armed.value = false;
      // The router does this itself.
      (router.routerDelegate as ChangeNotifier).notifyListeners();
    }
    return const _Probe('login form');
  }
}

class _Probe extends StatelessWidget {
  const new(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ElevatedButton(onPressed: () {}, child: Text(label)),
    ),
  );
}

/// A router with a sign-in route and a home route, standing in for the app's.
GoRouter _probeRouter(String initialLocation) => GoRouter(
  initialLocation: initialLocation,
  routes: [
    GoRoute(path: '/', builder: (_, _) => const _Probe('home')),
    GoRoute(path: '/login', builder: (_, _) => const _Probe('login form')),
  ],
);

void main() {
  test('Reset Library Cache and Retry starts playback again', () async {
    final bootstrap = _RecordingBootstrap();
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink())],
    );
    addTearDown(router.dispose);
    final container = ProviderContainer(
      overrides: [
        audioBootstrapControllerProvider.overrideWith(() => bootstrap),
        appRouterProvider.overrideWithValue(router),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(playbackRecoveryServiceProvider)
        .resetLibraryCacheAndRetry();

    expect(bootstrap.calls, ['abort', 'retry']);
  });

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

  group('startup session hold', () {
    const holdKey = ValueKey<String>('startup-session-hold');
    const signedIn = AsyncData<ServerConfigModel?>(
      ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
    );

    Future<void> pumpStartup(
      WidgetTester tester, {
      required GoRouter router,
      required SessionRoutePhase phase,
      AsyncValue<ServerConfigModel?> config = signedIn,
      AudioBootstrapState bootstrap = const AudioBootstrapState(
        status: AudioBootstrapStatus.ready,
      ),
      PlaybackRecoveryService? recovery,
      VoidCallback? onAppReady,
      bool scriptedServerConfig = false,
      List<Override> extras = const [],
    }) async {
      _PhaseNotifier.initial = phase;
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: _noDbOverrides(
            extras: [
              serverConfigStateProvider.overrideWithValue(config),
              // The app-level offline glyph scope watches reachability once
              // signed in.
              serverReachabilityControllerProvider.overrideWith(
                OnlineReachability.new,
              ),
              if (scriptedServerConfig)
                serverConfigProvider.overrideWith(_ScriptedServerConfig.new),
              sessionRoutePhaseProvider.overrideWith(
                (ref) => ref.watch(_PhaseNotifier.provider),
              ),
              appRouterProvider.overrideWithValue(router),
              if (recovery != null)
                playbackRecoveryServiceProvider.overrideWithValue(recovery),
              audioBootstrapControllerProvider.overrideWith(
                () => _StaticAudioBootstrapController(state: bootstrap),
              ),
              ...extras,
            ],
          ),
          child: NavisApp(
            requirePlaybackBootstrap: true,
            splashFactory: NoSplash.splashFactory,
            onAppReady: onAppReady,
          ),
        ),
      );
      await tester.pump();
    }

    ProviderContainer containerOf(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

    Finder probe(String label) => find.text(label).hitTestable();

    bool fieldFocused(WidgetTester tester) => tester
        .state<EditableTextState>(find.byType(EditableText))
        .widget
        .focusNode
        .hasPrimaryFocus;

    testWidgets('a dialog opened under the screen takes the keyboard when a '
        'signed-out session lifts it', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await pumpStartup(
        tester,
        router: GoRouter(
          navigatorKey: navigator,
          initialLocation: '/login',
          routes: [
            GoRoute(path: '/login', builder: (_, _) => const _Probe('login')),
          ],
        ),
        phase: SessionRoutePhase.loading,
      );
      unawaited(
        showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => AlertDialog(
            actions: [
              TextButton(onPressed: () {}, child: const Text('dialog button')),
            ],
          ),
        ),
      );
      // The spinner never settles.
      await tester.pump(const Duration(seconds: 1));

      containerOf(tester)
          .read(_PhaseNotifier.provider.notifier)
          .set(SessionRoutePhase.unauthenticated);
      await tester.pumpAndSettle();
      expect(find.byKey(holdKey), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        Focus.of(tester.element(find.text('dialog button'))).hasPrimaryFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('an autofocus field keeps the keyboard on a signed-out start', (
      tester,
    ) async {
      await pumpStartup(
        tester,
        router: GoRouter(
          initialLocation: '/login',
          routes: [
            GoRoute(
              path: '/login',
              builder: (_, _) =>
                  const Scaffold(body: TextField(autofocus: true)),
            ),
          ],
        ),
        phase: SessionRoutePhase.unauthenticated,
      );
      await tester.pumpAndSettle();

      expect(fieldFocused(tester), isTrue);
    });

    testWidgets('an autofocus field keeps the keyboard on a late start', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/login',
        routes: [
          GoRoute(path: '/login', builder: (_, _) => const _Probe('login')),
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: TextField(autofocus: true)),
          ),
        ],
      );
      await pumpStartup(
        tester,
        router: router,
        phase: SessionRoutePhase.loading,
      );
      await tester.pump(const Duration(seconds: 1));
      containerOf(tester)
          .read(_PhaseNotifier.provider.notifier)
          .set(SessionRoutePhase.ready);
      router.go('/');
      await tester.pumpAndSettle();
      expect(find.byKey(holdKey), findsNothing);
      expect(fieldFocused(tester), isTrue);
    });

    group('recovery actions', () {
      const hold = Duration(milliseconds: 800);
      const wipe = 'Sign Out and Clear Local Data';
      const keep = 'Sign Out (Keep Local Data)';
      const confirmKey = ValueKey<String>('startup-question-confirm');
      const cancelKey = ValueKey<String>('startup-question-cancel');

      GoRouter loginRouter() => GoRouter(
        initialLocation: '/login',
        routes: [
          GoRoute(path: '/login', builder: (_, _) => const _Probe('login')),
          GoRoute(path: '/', builder: (_, _) => const _Probe('home')),
        ],
      );

      // The spinner never settles, so pump by hand.
      Future<void> step(WidgetTester tester) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      Future<_FakePlaybackRecoveryService> pumpRecovery(
        WidgetTester tester, {
        Size size = const Size(360, 640),
        double textScale = 1,
      }) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final recovery = _FakePlaybackRecoveryService();
        await pumpStartup(
          tester,
          router: loginRouter(),
          phase: SessionRoutePhase.loading,
          recovery: recovery,
        );
        await tester.pump(const Duration(seconds: 6));
        return recovery;
      }

      Future<void> tapShown(WidgetTester tester, Finder finder) async {
        await tester.pump(hold);
        await tester.ensureVisible(finder);
        await tester.pump();
        await tester.tap(finder);
        await step(tester);
      }

      bool focused(WidgetTester tester, String label) =>
          Focus.of(tester.element(find.text(label))).hasPrimaryFocus;

      Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await step(tester);
      }

      Future<void> tabTo(WidgetTester tester, String label) async {
        for (var i = 0; i < 8; i++) {
          await press(tester, LogicalKeyboardKey.tab);
          if (focused(tester, label)) return;
        }
        fail('Tab never reaches $label');
      }

      Future<void> holdEnter(WidgetTester tester) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await step(tester);
        for (var i = 0; i < 5; i++) {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
          await step(tester);
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await step(tester);
      }

      for (final desktop in [false, true]) {
        testWidgets('Tab and Enter work when the screen appears and after '
            'Cancel, desktop $desktop', (tester) async {
          debugDesktopRuntimeOverride = desktop;
          addTearDown(() => debugDesktopRuntimeOverride = null);
          final recovery = await pumpRecovery(
            tester,
            size: desktop ? const Size(1280, 800) : const Size(360, 640),
          );
          await press(tester, LogicalKeyboardKey.tab);
          await press(tester, LogicalKeyboardKey.enter);
          expect(recovery.restartCalls, 1);

          await tabTo(tester, wipe);
          await press(tester, LogicalKeyboardKey.enter);
          expect(find.byKey(confirmKey), findsOneWidget);
          await press(tester, LogicalKeyboardKey.enter);
          expect(find.byKey(confirmKey), findsNothing);

          await press(tester, LogicalKeyboardKey.tab);
          await press(tester, LogicalKeyboardKey.enter);
          expect(recovery.restartCalls, 2);
          expect(recovery.signOutCalls, 0);
          await tester.pump(hold);
          debugDesktopRuntimeOverride = null;
        });
      }

      testWidgets('a held Enter that opens the question confirms nothing', (
        tester,
      ) async {
        final recovery = await pumpRecovery(tester);
        await tabTo(tester, wipe);
        await holdEnter(tester);
        expect(recovery.signOutCalls, 0);
        await tester.pump(hold);
      });

      testWidgets('a held Enter on the open question confirms nothing', (
        tester,
      ) async {
        final recovery = await pumpRecovery(tester);
        await tapShown(tester, find.text(wipe));
        await holdEnter(tester);
        expect(recovery.signOutCalls, 0);
        await tester.pump(hold);
      });

      testWidgets('system Back while the question is open runs nothing', (
        tester,
      ) async {
        final recovery = await pumpRecovery(tester);
        await tapShown(tester, find.text(wipe));
        await tester.binding.handlePopRoute();
        await step(tester);
        expect(find.byKey(confirmKey), findsOneWidget);
        expect(recovery.signOutCalls, 0);
        await tester.pump(hold);
      });

      testWidgets('the page takes Tab once the screen has lifted', (
        tester,
      ) async {
        var pageTaps = 0;
        final recovery = _FakePlaybackRecoveryService();
        await pumpStartup(
          tester,
          router: GoRouter(
            initialLocation: '/login',
            routes: [
              GoRoute(
                path: '/login',
                builder: (_, _) => Scaffold(
                  body: TextButton(
                    onPressed: () => pageTaps++,
                    child: const Text('page button'),
                  ),
                ),
              ),
            ],
          ),
          phase: SessionRoutePhase.loading,
          recovery: recovery,
        );
        await tester.pump(const Duration(seconds: 6));
        await tabTo(tester, keep);
        await press(tester, LogicalKeyboardKey.enter);
        expect(recovery.signOutCalls, 1);
        containerOf(tester)
            .read(_PhaseNotifier.provider.notifier)
            .set(SessionRoutePhase.unauthenticated);
        await step(tester);
        await step(tester);
        expect(find.byKey(holdKey), findsNothing);

        await press(tester, LogicalKeyboardKey.tab);
        await press(tester, LogicalKeyboardKey.enter);
        expect(pageTaps, 1);
        await tester.pump(hold);
      });

      testWidgets('the wipe warning says what can stay', (tester) async {
        await pumpRecovery(tester);
        await tapShown(tester, find.text(wipe));
        expect(
          find.textContaining('Files in a folder you chose'),
          findsOneWidget,
        );
      });

      for (final (gap, taps) in const [(100, 2), (500, 4), (650, 3)]) {
        testWidgets('$taps quick taps $gap ms apart never confirm', (
          tester,
        ) async {
          final recovery = await pumpRecovery(tester);
          await tapShown(tester, find.text(wipe));
          final at = tester.getCenter(find.byKey(confirmKey));
          for (var i = 0; i < taps; i++) {
            await tester.pump(Duration(milliseconds: gap));
            await tester.tapAt(at);
          }
          await step(tester);
          expect(recovery.signOutCalls, 0);

          // A considered press, once the taps have stopped, confirms.
          await tapShown(tester, find.byKey(confirmKey));
          expect(recovery.signOutCalls, 1);
          expect(recovery.signOutWipeLocalData, isTrue);
          await tester.pump(hold);
        });
      }

      testWidgets('a second tap after Cancel presses nothing', (tester) async {
        final recovery = await pumpRecovery(tester);
        await tapShown(tester, find.text(wipe));
        await tapShown(tester, find.byKey(cancelKey));
        await tester.tap(find.text(keep));
        await step(tester);
        expect(recovery.signOutCalls, 0);
        await tapShown(tester, find.text(keep));
        expect(recovery.signOutCalls, 1);
        await tester.pump(hold);
      });

      testWidgets('a double tap on an action that ends at once runs it once', (
        tester,
      ) async {
        final recovery = await pumpRecovery(tester);
        await tapShown(tester, find.text('Restart Navis'));
        await tester.tap(find.text('Restart Navis'));
        await step(tester);
        expect(recovery.restartCalls, 1);
        await tester.pump(hold);
      });

      testWidgets('the question puts the keyboard on Cancel', (tester) async {
        final recovery = await pumpRecovery(tester);
        await tapShown(tester, find.text(wipe));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await step(tester);
        expect(recovery.signOutCalls, 0);
        expect(find.byKey(confirmKey), findsNothing);
        expect(find.text(keep), findsOneWidget);
        await tester.pump(hold);
      });

      testWidgets('a question opens at its top at large text', (tester) async {
        await pumpRecovery(tester, size: const Size(320, 568), textScale: 2);
        await tapShown(tester, find.text(wipe));
        expect(
          find.text('Sign Out and Clear Local Data?').hitTestable(),
          findsOneWidget,
          reason: 'the title of the question is on screen',
        );
        await tester.pump(hold);
      });

      testWidgets('a failure is scrolled into view at large text', (
        tester,
      ) async {
        final recovery = await pumpRecovery(
          tester,
          size: const Size(320, 568),
          textScale: 2,
        );
        recovery.gate = Completer<void>();
        await tapShown(tester, find.text(wipe));
        await tapShown(tester, find.byKey(confirmKey));
        recovery.gate!.completeError(StateError('no'));
        await step(tester);
        await tester.pump();
        expect(
          find
              .text(
                lookupAppLocalizations(const Locale('en'))
                    .playbackRecoveryActionFailed,
              )
              .hitTestable(),
          findsOneWidget,
        );
        await tester.pump(hold);
      });

      void resolve(WidgetTester tester, {bool leave = false}) {
        final container = containerOf(tester);
        container
            .read(_PhaseNotifier.provider.notifier)
            .set(SessionRoutePhase.ready);
        if (leave) container.read(appRouterProvider).go('/');
      }

      testWidgets('a resolved session that still waits at sign-in keeps every '
          'action working', (tester) async {
        final recovery = await pumpRecovery(tester);
        // The router stays at /login while first-run data is pending.
        resolve(tester);
        await tester.pump(const Duration(seconds: 6));
        await tapShown(tester, find.text(wipe));
        await tapShown(tester, find.byKey(confirmKey));
        expect(recovery.signOutCalls, 1);
        await tester.pump(hold);
      });

      testWidgets('no wipe starts once the screen is leaving', (tester) async {
        final recovery = await pumpRecovery(tester);
        await tapShown(tester, find.text(wipe));
        await tester.pump(hold);
        // The route has changed; the cover is still painted for this frame.
        resolve(tester, leave: true);
        await tester.idle();
        await tester.tap(find.byKey(confirmKey));
        await step(tester);
        expect(recovery.signOutCalls, 0);
        await tester.pump(hold);
      });

      testWidgets('the screen stays while a sign-out runs', (tester) async {
        final recovery = await pumpRecovery(tester);
        recovery.gate = Completer<void>();
        await tapShown(tester, find.text(keep));
        resolve(tester, leave: true);
        await step(tester);
        await step(tester);
        expect(find.byKey(holdKey), findsOneWidget);

        recovery.gate!.complete();
        await step(tester);
        await step(tester);
        expect(find.byKey(holdKey), findsNothing);
        await tester.pump(hold);
      });

      testWidgets('a failed sign-out stays until an action answers it', (
        tester,
      ) async {
        final recovery = await pumpRecovery(tester);
        recovery.gate = Completer<void>();
        await tapShown(tester, find.text(keep));
        resolve(tester, leave: true);
        recovery.gate!.completeError(StateError('no'));
        await step(tester);
        await step(tester);
        expect(find.byKey(holdKey), findsOneWidget);

        recovery.gate = null;
        await tapShown(tester, find.text(keep));
        await step(tester);
        expect(recovery.signOutCalls, 2);
        expect(find.byKey(holdKey), findsNothing);
        await tester.pump(hold);
      });
    });

    testWidgets('a wipe from the startup recovery that failed is said on the '
        'login screen', (tester) async {
      await pumpStartup(
        tester,
        router: GoRouter(
          initialLocation: '/login',
          routes: [
            GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
          ],
        ),
        phase: SessionRoutePhase.loading,
        config: const AsyncLoading(),
        scriptedServerConfig: true,
        extras: [
          signOutServiceProvider.overrideWith(
            (ref) => _FailedWipeSignOut(() {
              ref.read(signOutWipeFailedProvider.notifier).setWipeFailed(true);
              ref
                  .read(_PhaseNotifier.provider.notifier)
                  .set(SessionRoutePhase.unauthenticated);
            }),
          ),
        ],
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign Out and Clear Local Data'));
      await tester.pumpAndSettle();
      // The buttons that just appeared take no press for a moment.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Clear Local Data'));
      await tester.pumpAndSettle();

      expect(find.byKey(holdKey), findsNothing);
      expect(
        find.text(
          'Signed out, but some local data is still on this device. To remove '
          'it, sign in again, then choose Sign Out and Clear Local Data.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final reduce in [true, false]) {
      testWidgets('signed in: the app shows at once and onAppReady fires once '
          '(Reduce Motion: $reduce)', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduce);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        var ready = 0;
        await pumpStartup(
          tester,
          router: _probeRouter('/'),
          phase: SessionRoutePhase.ready,
          onAppReady: () => ready++,
        );
        await tester.pump();
        expect(probe('home'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('bootstrap-logo')),
          findsNothing,
        );
        expect(find.byKey(holdKey), findsNothing);
        expect(ready, 1);
        await tester.pump(const Duration(seconds: 2));
        expect(ready, 1);
      });
    }

    for (final bootstrap in <AudioBootstrapState>[
      const AudioBootstrapState.initializing(),
      const AudioBootstrapState.failed('failed'),
    ]) {
      testWidgets('the app is usable while playback bootstrap is '
          '${bootstrap.status.name}', (tester) async {
        var ready = 0;
        await pumpStartup(
          tester,
          router: _probeRouter('/'),
          phase: SessionRoutePhase.ready,
          bootstrap: bootstrap,
          onAppReady: () => ready++,
        );
        await tester.pump();
        expect(probe('home'), findsOneWidget);
        expect(find.text('Preparing Playback'), findsNothing);
        expect(ready, 0);
        await tester.pump(const Duration(seconds: 6));
        expect(find.text('Restart Navis'), findsNothing);
        expect(find.byKey(holdKey), findsNothing);
      });
    }

    testWidgets('a loading session is covered by a plain hold, not the form', (
      tester,
    ) async {
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        config: const AsyncLoading(),
      );
      expect(find.byKey(holdKey), findsOneWidget);
      expect(probe('login form'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('bootstrap-logo')),
        findsNothing,
      );
      expect(find.text('Preparing Playback'), findsNothing);
    });

    testWidgets('Reduce Motion: the hold animates nothing', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        config: const AsyncLoading(),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(holdKey), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('a ready session still on /login (routing data pending) is '
        'covered until the router leaves /login', (tester) async {
      var ready = 0;
      final router = _probeRouter('/login');
      await pumpStartup(
        tester,
        router: router,
        phase: SessionRoutePhase.ready,
        onAppReady: () => ready++,
      );
      await tester.pump();
      expect(find.byKey(holdKey), findsOneWidget);
      expect(probe('login form'), findsNothing);
      expect(ready, 0);

      router.go('/');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('home'), findsOneWidget);
      expect(ready, 1);

      // The hold never comes back once dismissed.
      router.go('/login');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('login form'), findsOneWidget);
      expect(ready, 1);
    });

    testWidgets('signed out: the login form shows at once', (tester) async {
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.unauthenticated,
        config: const AsyncData(null),
      );
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('login form'), findsOneWidget);
    });

    testWidgets('signed out cold start, then sign in: the hold never paints', (
      tester,
    ) async {
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.unauthenticated,
        config: const AsyncData(null),
      );
      final phase = containerOf(tester).read(_PhaseNotifier.provider.notifier);
      phase.set(SessionRoutePhase.loading);
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('login form'), findsOneWidget);
      phase.set(SessionRoutePhase.ready);
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('login form'), findsOneWidget);
    });

    testWidgets('onAppReady fires once, post-frame, when bootstrap becomes '
        'ready after the hold is gone', (tester) async {
      var ready = 0;
      SchedulerPhase? readyPhase;
      await pumpStartup(
        tester,
        router: _probeRouter('/'),
        phase: SessionRoutePhase.ready,
        bootstrap: const AudioBootstrapState.initializing(),
        onAppReady: () {
          ready++;
          readyPhase = SchedulerBinding.instance.schedulerPhase;
        },
      );
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(ready, 0);

      (containerOf(tester).read(
        audioBootstrapControllerProvider.notifier,
      ) as _StaticAudioBootstrapController).publish(
        const AudioBootstrapState(status: AudioBootstrapStatus.ready),
      );
      await tester.pump();
      await tester.pump();
      expect(ready, 1);
      expect(readyPhase, SchedulerPhase.postFrameCallbacks);
      await tester.pump(const Duration(seconds: 2));
      expect(ready, 1);
    });

    testWidgets('onAppReady is not called while the first frame builds', (
      tester,
    ) async {
      var ready = 0;
      SchedulerPhase? readyPhase;
      await pumpStartup(
        tester,
        router: _probeRouter('/'),
        phase: SessionRoutePhase.ready,
        onAppReady: () {
          ready++;
          readyPhase = SchedulerBinding.instance.schedulerPhase;
        },
      );
      await tester.pump();
      expect(ready, 1);
      expect(readyPhase, SchedulerPhase.postFrameCallbacks);
    });

    testWidgets('the covered sign-in form is hidden from semantics and focus '
        'until the hold lifts', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        config: const AsyncLoading(),
      );
      await tester.pump();
      expect(find.byKey(holdKey), findsOneWidget);
      expect(find.bySemanticsLabel('login form'), findsNothing);
      bool canFocus() =>
          Focus.of(tester.element(find.text('login form', skipOffstage: false)))
              .canRequestFocus;
      expect(canFocus(), isFalse);

      containerOf(tester)
          .read(_PhaseNotifier.provider.notifier)
          .set(SessionRoutePhase.unauthenticated);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(find.bySemanticsLabel('login form'), findsOneWidget);
      expect(canFocus(), isTrue);
      semantics.dispose();
    });

    testWidgets('a real router redirect at init and from its refreshListenable '
        'lifts the hold without errors', (tester) async {
      final signedInFlag = ValueNotifier<bool>(false);
      addTearDown(signedInFlag.dispose);
      var ready = 0;
      final router = GoRouter(
        initialLocation: '/login',
        refreshListenable: signedInFlag,
        redirect: (_, state) =>
            signedInFlag.value && state.uri.path == '/login' ? '/' : null,
        routes: [
          GoRoute(path: '/', builder: (_, _) => const _Probe('home')),
          GoRoute(
            path: '/login',
            builder: (_, _) => const _Probe('login form'),
          ),
        ],
      );
      await pumpStartup(
        tester,
        router: router,
        phase: SessionRoutePhase.ready,
        onAppReady: () => ready++,
      );
      await tester.pump();
      expect(find.byKey(holdKey), findsOneWidget);
      expect(ready, 0);

      signedInFlag.value = true;
      await tester.pump();
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('home'), findsOneWidget);
      expect(ready, 1);
      expect(tester.takeException(), isNull);

      // A redirect already decided at init (the router starts off /login).
      final initial = GoRouter(
        initialLocation: '/login',
        redirect: (_, state) => state.uri.path == '/login' ? '/' : null,
        routes: [
          GoRoute(path: '/', builder: (_, _) => const _Probe('home')),
          GoRoute(
            path: '/login',
            builder: (_, _) => const _Probe('login form'),
          ),
        ],
      );
      await tester.pumpWidget(const SizedBox());
      ready = 0;
      await pumpStartup(
        tester,
        router: initial,
        phase: SessionRoutePhase.ready,
        onAppReady: () => ready++,
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('home'), findsOneWidget);
      expect(ready, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a router notification during a build outside a frame (the '
        'cold-start first attach) never calls setState mid-build', (
      tester,
    ) async {
      final armed = ValueNotifier<bool>(false);
      addTearDown(armed.dispose);
      late GoRouter router;
      router = GoRouter(
        initialLocation: '/login',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const _Probe('home')),
          GoRoute(
            path: '/login',
            builder: (_, _) => _NotifyDuringBuild(router: router, armed: armed),
          ),
        ],
      );
      await pumpStartup(
        tester,
        router: router,
        phase: SessionRoutePhase.loading,
        config: const AsyncLoading(),
      );
      expect(find.byKey(holdKey), findsOneWidget);

      // The first attach builds with the scheduler idle; reproduce a build in
      // that phase for an element under the hold.
      // The router's own Router widget also objects (it is an ancestor of
      // this probe, unlike on the real first attach), so only the hold's
      // complaint is judged.
      final reported = <String>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (details) => reported.add(details.toString());
      addTearDown(() => FlutterError.onError = previous);
      final element = tester.element(find.byType(_NotifyDuringBuild));
      armed.value = true;
      element.markNeedsBuild();
      tester.binding.buildOwner!.buildScope(element);
      FlutterError.onError = previous;
      expect(reported.where((e) => e.contains('_StartupSessionHold')), isEmpty);

      await tester.pump();
      expect(find.byKey(holdKey), findsOneWidget);
      router.go('/');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Retry re-reads unreadable credentials, not only the '
        'bootstrap', (tester) async {
      _ScriptedServerConfig.builds = 0;
      _ScriptedServerConfig.failure = const CredentialReadException();
      final recovery = _FakePlaybackRecoveryService();
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        config: AsyncError(const CredentialReadException(), StackTrace.empty),
        recovery: recovery,
        scriptedServerConfig: true,
      );
      final container = containerOf(tester);
      container.listen(serverConfigProvider, (_, _) {});
      await tester.pump();
      expect(container.read(serverConfigProvider).hasError, isTrue);
      expect(_ScriptedServerConfig.builds, 1);

      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Restart Navis'));
      await tester.pump();
      await tester.pump();
      expect(recovery.restartCalls, 1);
      expect(_ScriptedServerConfig.builds, 2);
    });

    testWidgets('Retry leaves a merely slow credential read alone', (
      tester,
    ) async {
      _ScriptedServerConfig.builds = 0;
      _ScriptedServerConfig.failure = null;
      final recovery = _FakePlaybackRecoveryService();
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        config: const AsyncLoading(),
        recovery: recovery,
        scriptedServerConfig: true,
      );
      containerOf(tester).listen(serverConfigProvider, (_, _) {});
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Restart Navis'));
      await tester.pump();
      expect(recovery.restartCalls, 1);
      expect(_ScriptedServerConfig.builds, 1);
    });

    for (final reduce in [true, false]) {
      testWidgets('a running recovery action shows a spinner only without '
          'Reduce Motion (Reduce Motion: $reduce)', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduce);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final gate = Completer<void>();
        final recovery = _FakePlaybackRecoveryService()..restartGate = gate;
        await pumpStartup(
          tester,
          router: _probeRouter('/login'),
          phase: SessionRoutePhase.loading,
          config: const AsyncLoading(),
          recovery: recovery,
        );
        await tester.pump(const Duration(seconds: 5));
        await tester.tap(find.text('Restart Navis'));
        await tester.pump();
        expect(find.text('Restart Navis'), findsNothing);
        expect(
          find.byType(CircularProgressIndicator),
          reduce ? findsNothing : findsOneWidget,
        );
        expect(tester.hasRunningAnimations, !reduce);
        gate.complete();
        await tester.pump();
      });
    }

    testWidgets('shows recovery actions exactly five seconds after the hold '
        'appears', (tester) async {
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        config: AsyncError(const CredentialReadException(), StackTrace.empty),
      );
      expect(find.text('Continue to Sign In'), findsNothing);

      await tester.pump(const Duration(milliseconds: 4999));
      expect(find.text('Restart Navis'), findsNothing);
      expect(find.text('Copy Details'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Restart Navis'), findsOneWidget);
      expect(find.text('Copy Details'), findsOneWidget);
      expect(find.text('Navis Is Taking Longer Than Usual'), findsOneWidget);
      expect(find.text('Continue to Sign In'), findsNothing);
      expect(find.text('Reset Library Cache and Retry'), findsNothing);
    });

    testWidgets('recovery panel restarts and copies through its existing '
        'service', (tester) async {
      final recovery = _FakePlaybackRecoveryService();
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        config: const AsyncLoading(),
        recovery: recovery,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Restart Navis'));
      await tester.pump();
      expect(recovery.restartCalls, 1);
      // Buttons that just came back take no press at once.
      await tester.pump(const Duration(milliseconds: 800));
      await tester.tap(find.text('Copy Details'));
      await tester.pump();
      expect(recovery.copyCalls, 1);
      expect(find.text('Startup details copied'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final serverConfig in <AsyncValue<ServerConfigModel?>>[
      const AsyncLoading(),
      AsyncError(const CredentialReadException(), StackTrace.empty),
    ]) {
      testWidgets('a stuck session keeps its hold and offers sign out, not '
          'a cache reset: $serverConfig', (tester) async {
        await pumpStartup(
          tester,
          router: _probeRouter('/login'),
          phase: SessionRoutePhase.loading,
          config: serverConfig,
        );
        await tester.pump(const Duration(seconds: 5));

        expect(find.byKey(holdKey), findsOneWidget);
        expect(probe('login form'), findsNothing);
        expect(find.text('Continue to Sign In'), findsNothing);
        expect(find.text('Reset Library Cache and Retry'), findsNothing);
        expect(find.text('Reset Cache'), findsNothing);
        expect(find.text('Sign Out (Keep Local Data)'), findsOneWidget);
        expect(find.text('Sign Out and Clear Local Data'), findsOneWidget);
      });
    }

    testWidgets('shows signed-in startup recovery actions after five seconds', (
      tester,
    ) async {
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
      );
      await tester.pump(const Duration(seconds: 5));

      expect(find.text('Reset Library Cache and Retry'), findsNothing);
      expect(find.text('Sign Out (Keep Local Data)'), findsOneWidget);
      expect(find.text('Sign Out and Clear Local Data'), findsOneWidget);
    });

    testWidgets('wiping sign-out asks for confirmation first', (tester) async {
      final recovery = _FakePlaybackRecoveryService();
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        recovery: recovery,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Sign Out and Clear Local Data'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Clear Local Data'), findsOneWidget);
      expect(recovery.signOutWipeLocalData, isNull);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Clear Local Data'), findsNothing);
      expect(find.text('Sign Out and Clear Local Data'), findsOneWidget);

      await tester.tap(find.text('Sign Out and Clear Local Data'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Clear Local Data'));
      await tester.pump();
      expect(recovery.signOutWipeLocalData, isTrue);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('signing out from the panel lands on the login form', (
      tester,
    ) async {
      final recovery = _FakePlaybackRecoveryService();
      await pumpStartup(
        tester,
        router: _probeRouter('/login'),
        phase: SessionRoutePhase.loading,
        recovery: recovery,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(find.text('Sign Out (Keep Local Data)'));
      await tester.pump();
      expect(recovery.signOutWipeLocalData, isFalse);

      containerOf(tester)
          .read(_PhaseNotifier.provider.notifier)
          .set(SessionRoutePhase.unauthenticated);
      await tester.pump();
      expect(find.byKey(holdKey), findsNothing);
      expect(probe('login form'), findsOneWidget);
    });
  });

  testWidgets('the app root pushes haptics choices into NavisHaptics and '
      'keeps them through a stream error', (tester) async {
    addTearDown(NavisHaptics.resetForTest);
    NavisHaptics.resetForTest();
    final settings = StreamController<AppSettingsModel>();
    addTearDown(settings.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseDamageProvider.overrideWith(_NoDamage.new),
          databaseNewerProvider.overrideWith(_NotNewer.new),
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
      var ready = 0;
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
            onAppReady: () => ready++,
          ),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(ready, 1);
      final navigator = find.byType(Navigator).first;
      final before = tester.state(navigator);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );

      container.read(active.notifier).set(true);
      await tester.pump(const Duration(milliseconds: 100));
      container.read(active.notifier).set(false);
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.state(find.byType(Navigator).first), same(before));
      expect(ready, 1);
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
