import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/data/server_connection_service.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_connection_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/server_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_theme.dart';

class _FakeServerConnectionService extends ServerConnectionService {
  final result = const ServerConnectionProbeResult(
    apiVersion: '1.16.1',
    useLegacyAuth: false,
    capabilities: ServerCapabilities(),
  );
  int callCount = 0;

  /// Thrown by [probe] (the single-address test) when set.
  SubsonicException? probeError;
  Map<String, AddressProbeStatus> outcomes = {};
  final checks = <({String url, ServerFingerprint? expected})>[];
  final roles = <ServerAddressRole>[];

  /// What an ok address shows; the identifiable [_fingerprint] by default.
  ServerFingerprint shown = _fingerprint;

  /// Holds every address check until completed (null: answer at once).
  Completer<void>? gate;

  /// Shared with the notifier: order of address checks and fingerprint saves.
  final events = <String>[];

  @override
  Future<ServerConnectionProbeResult> probe({
    required String url,
    required String username,
    required String password,
  }) async {
    callCount++;
    if (probeError case final error?) throw error;
    return result;
  }

  @override
  Future<AddressProbeOutcome> checkAddress({
    required String url,
    required String username,
    required String password,
    required String apiVersion,
    required bool useLegacyAuth,
    required ServerAddressRole role,
    ServerFingerprint? expected,
  }) async {
    await gate?.future;
    checks.add((url: url, expected: expected));
    roles.add(role);
    events.add('check $url');
    final status = outcomes[url] ?? AddressProbeStatus.ok;
    return (
      status: status,
      fingerprint: status == AddressProbeStatus.ok ? shown : null,
    );
  }
}

const _fingerprint = (
  type: 'navidrome',
  serverVersion: '0.55.0',
  openSubsonic: true,
  version: null,
  error: null,
);

class _RedirectingConfigNotifier extends _TestServerConfigNotifier {
  new(super.initial, this._redirect);

  final void Function() _redirect;

  @override
  Future<void> refresh() async {
    state = const AsyncData(null);
    _redirect();
  }
}

class _FakeSignOutService implements SignOutService {
  new({this.onSignOut});

  final void Function()? onSignOut;

  @override
  Future<void> get pendingSignOut async {}

  int callCount = 0;
  bool? lastWipeLocalData;

  @override
  Future<void> signOut({required bool wipeLocalData}) async {
    callCount++;
    lastWipeLocalData = wipeLocalData;
    onSignOut?.call();
  }
}

class _GatedSignOutService implements SignOutService {
  @override
  Future<void> get pendingSignOut async {}

  final gate = Completer<void>();

  @override
  Future<void> signOut({required bool wipeLocalData}) => gate.future;
}

class _TestServerConfigNotifier extends ServerConfigNotifier {
  new(this._initial);

  ServerConfigModel? _initial;
  ServerConfigModel? _savedConfig;

  @override
  Future<ServerConfigModel?> build() async => _initial;

  @override
  Future<void> save(ServerConfigModel config) async {
    _savedConfig = config;
    _initial = config;
    state = AsyncData(config);
  }

  @override
  Future<void> refresh() async {
    state = AsyncData(_initial);
  }

  Future<void> clear() async {
    _initial = null;
    state = const AsyncData(null);
  }

  ServerConfigModel? savedConfigSnapshot() => _savedConfig;

  ServerFingerprint? savedFingerprint;
  int? savedServerId;
  List<String>? events;

  @override
  Future<void> saveServerFingerprint(
    int serverId,
    ServerFingerprint fingerprint,
  ) async {
    savedServerId = serverId;
    savedFingerprint = fingerprint;
    events?.add('save fingerprint');
  }

  /// The last second-address write: `(url, isInternal, fingerprint)`.
  ({String? url, bool isInternal, ServerFingerprint? fingerprint})? edit;

  @override
  Future<void> updateAlternateAddress(
    String? url, {
    required int serverId,
    required bool isInternal,
    ServerFingerprint? fingerprint,
  }) async {
    savedServerId = serverId;
    edit = (url: url, isInternal: isInternal, fingerprint: fingerprint);
    _initial = _initial?.copyWith(
      alternateUrl: url,
      alternateIsInternal: url != null && isInternal,
    );
    state = AsyncData(_initial);
  }
}

void main() {
  const initialConfig = ServerConfigModel(
    id: 1,
    name: 'example.com',
    url: 'https://example.com',
    username: 'alice',
    password: 'secret',
    apiVersion: '1.16.1',
  );

  group('HTTP reminder', () {
    const safe = 'HTTP. HTTPS is safer';
    const legacy = 'Switch the server to HTTPS';

    Future<void> pumpWith(
      WidgetTester tester,
      String url, {
      bool legacyAuth = false,
    }) async {
      await tester.pumpWidget(
        _buildTestApp(
          configNotifier: _TestServerConfigNotifier(
            initialConfig.copyWith(url: url, useLegacyAuth: legacyAuth),
          ),
          connectionService: _FakeServerConnectionService(),
          signOutService: _FakeSignOutService(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('hidden for https and loopback http', (tester) async {
      for (final url in <String>[
        'https://example.com',
        'http://localhost:4533',
        'http://127.0.0.1:4533',
      ]) {
        await pumpWith(tester, url, legacyAuth: true);
        expect(find.textContaining(safe), findsNothing);
        expect(find.textContaining(legacy), findsNothing);
      }
    });

    testWidgets('shown for http on a LAN host', (tester) async {
      await pumpWith(tester, 'http://192.168.1.10:4533');
      expect(find.textContaining(safe), findsOneWidget);
      expect(find.textContaining(legacy), findsNothing);
    });

    testWidgets('stronger text with legacy auth', (tester) async {
      await pumpWith(tester, 'http://192.168.1.10:4533', legacyAuth: true);
      expect(find.textContaining(legacy), findsOneWidget);
      expect(find.textContaining(safe), findsNothing);
    });
  });

  testWidgets('renders current server details', (tester) async {
    final fakeConnection = _FakeServerConnectionService();
    final fakeSignOut = _FakeSignOutService();

    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: fakeConnection,
        signOutService: fakeSignOut,
      ),
    );
    await tester.pumpAndSettle();

    // Hero card: the server's name; the URL is only the Addresses row.
    expect(find.text('Current Connection'), findsNothing);
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('https://example.com'), findsOneWidget);
    expect(find.text('Addresses'), findsOneWidget);
    expect(find.text('Account'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
    expect(find.text('Test Connection'), findsOneWidget);
    expect(find.text('Sign Out'), findsOneWidget);
  });

  testWidgets('a server without a name titles the page with its host', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(
          const ServerConfigModel(
            id: 1,
            url: 'https://example.com',
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
        ),
        connectionService: _FakeServerConnectionService(),
        signOutService: _FakeSignOutService(),
      ),
    );
    await tester.pumpAndSettle();
    // The hero titles the page with the host; the URL is only the address row.
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('https://example.com'), findsOneWidget);
    expect(find.text('Name'), findsNothing);
  });

  group('technical details', () {
    Future<void> pump(WidgetTester tester, ServerConfigModel config) async {
      await tester.pumpWidget(
        _buildTestApp(
          configNotifier: _TestServerConfigNotifier(config),
          connectionService: _FakeServerConnectionService(),
          signOutService: _FakeSignOutService(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('API version and auth mode start collapsed', (tester) async {
      await pump(tester, initialConfig);
      expect(find.text('Technical Details'), findsOneWidget);
      expect(find.text('API Version'), findsNothing);
      expect(find.text('Auth Mode'), findsNothing);
      await tester.ensureVisible(find.text('Technical Details'));
      await tester.tap(find.text('Technical Details'));
      await tester.pumpAndSettle();
      expect(find.text('API Version'), findsOneWidget);
      expect(find.text('1.16.1'), findsOneWidget);
      expect(find.text('Auth Mode'), findsOneWidget);
      expect(find.text('Token'), findsOneWidget);
    });

    testWidgets('shows the legacy password auth mode', (tester) async {
      await pump(tester, initialConfig.copyWith(useLegacyAuth: true));
      await tester.ensureVisible(find.text('Technical Details'));
      await tester.tap(find.text('Technical Details'));
      await tester.pumpAndSettle();
      expect(find.text('Legacy Password'), findsOneWidget);
    });
  });

  testWidgets('Sign Out is the last control, full width', (tester) async {
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: _FakeServerConnectionService(),
        signOutService: _FakeSignOutService(),
      ),
    );
    await tester.pumpAndSettle();
    final signOut = find.widgetWithText(OutlinedButton, 'Sign Out');
    await tester.ensureVisible(signOut);
    final test = find.widgetWithText(FilledButton, 'Test Connection');
    expect(
      tester.getTopLeft(signOut).dy,
      greaterThan(tester.getBottomLeft(test).dy),
    );
    expect(tester.getSize(signOut).width, greaterThan(300));
  });

  testWidgets('uses a continuous workspace and Settings return on desktop', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1280, 800));

    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: _FakeServerConnectionService(),
        signOutService: _FakeSignOutService(),
        desktopMode: true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Back'), findsOneWidget);
    // Flat rows on the page; the status hero is the only card.
    expect(find.byType(Card), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('server-hero')), findsOneWidget);
  });

  testWidgets('is titled Server Information and has no Integrations link', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: _FakeServerConnectionService(),
        signOutService: _FakeSignOutService(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Server Information'),
      ),
      findsOneWidget,
    );
    expect(find.text('Configuration'), findsNothing);
    // Integrations is its own Settings entry, not repeated here.
    expect(find.text('Integrations'), findsNothing);
    expect(find.text('Online Services'), findsNothing);
    expect(find.text('External Services'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Last.fm'), findsNothing);
    expect(find.text('ListenBrainz'), findsNothing);
  });

  testWidgets('does not render retired Listen Together configuration', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: _FakeServerConnectionService(),
        signOutService: _FakeSignOutService(),
        initialSettings: const AppSettingsModel.defaults(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Listen Together'), findsNothing);
    expect(find.textContaining('Voyage'), findsNothing);
  });

  testWidgets('test connection action shows a Reachable chip', (tester) async {
    final fakeConnection = _FakeServerConnectionService();
    final fakeSignOut = _FakeSignOutService();

    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: fakeConnection,
        signOutService: fakeSignOut,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Test Connection'));
    await tester.pumpAndSettle(const Duration(seconds: 7));

    expect(fakeConnection.callCount, 1);
    // The result is a check icon beside the address heading.
    expect(
      _statusIcon(tester, ServerAddressRole.internal),
      Icons.check_circle_outline,
    );
    expect(find.text('Reachable'), findsNothing);
  });

  testWidgets('a failed single-address test marks the address and says why', (
    tester,
  ) async {
    final fakeConnection = _FakeServerConnectionService()
      ..probeError = const SubsonicConnectionException('down');
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: fakeConnection,
        signOutService: _FakeSignOutService(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Connection'));
    await tester.pumpAndSettle(const Duration(seconds: 7));
    expect(
      _statusIcon(tester, ServerAddressRole.internal),
      Icons.error_outline,
    );
    expect(find.text('Not reachable from here'), findsOneWidget);
  });

  testWidgets('server details are read-only static text', (tester) async {
    final fakeConnection = _FakeServerConnectionService();
    final fakeSignOut = _FakeSignOutService();

    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: fakeConnection,
        signOutService: fakeSignOut,
      ),
    );
    await tester.pumpAndSettle();

    // Server details are displayed as static text, not editable form fields.
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Addresses'), findsOneWidget);
    expect(find.text('https://example.com'), findsOneWidget);
  });

  testWidgets('sign out shows the teardown phase next to the spinner', (
    tester,
  ) async {
    final signOut = _GatedSignOutService();
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: _FakeServerConnectionService(),
        signOutService: signOut,
      ),
    );
    await tester.pumpAndSettle();
    final phase = ProviderScope.containerOf(
      tester.element(find.byType(ServerSettingsScreen)),
    ).read(sessionTransitionProvider.notifier);

    await tester.ensureVisible(find.text('Sign Out'));
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out (Keep Local Data)'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    phase.setTransition(SessionTransition.stoppingSync);
    await tester.pump();
    expect(find.text('Stopping sync…'), findsOneWidget);

    phase.setTransition(SessionTransition.clearingData);
    await tester.pump();
    expect(find.text('Clearing data…'), findsOneWidget);

    phase.setTransition(SessionTransition.finishing);
    await tester.pump();
    expect(find.text('Signing out…'), findsOneWidget);

    signOut.gate.completeError(StateError('fixture'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Signing out…'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  // The login screen says that a wipe failed; see the router test.
  for (final (name, button, wipeFails, message) in [
    (
      'a failed wipe does not report success',
      'Sign Out and Clear Local Data',
      true,
      null,
    ),
    (
      'a keep-data sign-out reports no wipe failure',
      'Sign Out (Keep Local Data)',
      false,
      'Signed out. Local data was preserved.',
    ),
  ]) {
    testWidgets(name, (tester) async {
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const ServerSettingsScreen()),
          GoRoute(
            path: AppRoutes.login,
            builder: (_, _) => const Text('login'),
          ),
        ],
      );
      addTearDown(router.dispose);
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            serverConfigProvider.overrideWith(
              // The app redirects as soon as the session is gone.
              () => _RedirectingConfigNotifier(
                initialConfig,
                () => router.go(AppRoutes.login),
              ),
            ),
            signOutServiceProvider.overrideWith(
              (ref) => _FakeSignOutService(
                onSignOut: () => ref
                    .read(signOutWipeFailedProvider.notifier)
                    .setWipeFailed(wipeFails),
              ),
            ),
            appSettingsProvider.overrideWith(
              (_) => Stream.value(const AppSettingsModel.defaults()),
            ),
          ],
          child: MaterialApp.router(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (_, child) =>
                AppNoticeScope(notifier: notices, child: child!),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Sign Out'));
      await tester.tap(find.text('Sign Out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();

      expect(notices.notice?.message, message);
      expect(find.text('login'), findsOneWidget);
      // Let the notice dismiss itself: no timer may outlive the test.
      await tester.pump(const Duration(seconds: 30));
    });
  }

  group('second address', () {
    const twoAddresses = ServerConfigModel(
      id: 1,
      name: 'example.com',
      url: 'https://music.example.com',
      alternateUrl: 'http://192.168.1.20:4533',
      alternateIsInternal: true,
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    );

    Future<
      ({_TestServerConfigNotifier notifier, _FakeServerConnectionService svc})
    >
    pumpAddresses(
      WidgetTester tester,
      ServerConfigModel config, {
      Map<String, AddressProbeStatus> outcomes = const {},
      ServerFingerprint? shown,
    }) async {
      final notifier = _TestServerConfigNotifier(config);
      final service = _FakeServerConnectionService()..outcomes = outcomes;
      if (shown != null) service.shown = shown;
      await tester.pumpWidget(
        _buildTestApp(
          configNotifier: notifier,
          connectionService: service,
          signOutService: _FakeSignOutService(),
        ),
      );
      await tester.pumpAndSettle();
      return (notifier: notifier, svc: service);
    }

    setUp(() => debugDesktopRuntimeOverride = false);
    tearDown(() => debugDesktopRuntimeOverride = null);

    testWidgets('desktop keeps the edit form in a dialog', (tester) async {
      debugDesktopRuntimeOverride = true;
      await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('phones edit in a sheet with the role choice first', (
      tester,
    ) async {
      await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('This is my'), findsNothing);
      // Help under the title, then the chooser, field, and context.
      double top(Finder f) => tester.getTopLeft(f).dy;
      final order = [
        top(find.text('Second Address')),
        top(find.textContaining('Navis uses your home address')),
        top(find.byKey(const ValueKey<String>('secondAddressRoleHome'))),
        top(find.byKey(const ValueKey<String>('secondAddressField'))),
        top(find.text('Your Outside Address')),
      ];
      expect(order, [...order]..sort());
    });

    testWidgets('large text: no overflow, single 48 dp role targets', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await pumpAddresses(tester, twoAddresses);
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      for (final key in const [
        'secondAddressRoleHome',
        'secondAddressRoleOutside',
      ]) {
        final tile = find.byKey(ValueKey<String>(key));
        expect(tester.getSize(tile).height, greaterThanOrEqualTo(48));
        // One tap target: tapping the subtitle selects the option.
      }
      await tester.tap(find.text('Used everywhere else'));
      await tester.pump();
      expect(
        tester
            .widget<RadioGroup<bool>>(find.byType(RadioGroup<bool>))
            .groupValue,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows both addresses and marks the one in use', (
      tester,
    ) async {
      await pumpAddresses(tester, twoAddresses);
      expect(find.text('Home Network'), findsOneWidget);
      expect(find.text('Outside Address'), findsOneWidget);
      expect(find.text('http://192.168.1.20:4533'), findsOneWidget);
      expect(find.text('https://music.example.com'), findsOneWidget);
      expect(find.byTooltip('Edit Second Address'), findsOneWidget);
      expect(find.text('Addresses'), findsOneWidget);
      // The active address seeds to the identity (outside) address.
      expect(find.text('In Use'), findsOneWidget);
      final outside = find.byKey(
        const ValueKey<String>('server-address-external'),
      );
      expect(
        find.descendant(of: outside, matching: find.text('In Use')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: outside,
          matching: find.text('https://music.example.com'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('hero titles the page from the stored fingerprint', (
      tester,
    ) async {
      await pumpAddresses(
        tester,
        twoAddresses.copyWith(
          capabilitiesJson: '{"serverFingerprint":{"type":"navidrome","serverVersion":"0.55.0"}}',
        ),
      );
      expect(find.text('example.com'), findsOneWidget);
      expect(find.text('Navidrome 0.55.0'), findsOneWidget);
      // The active address seeds to the identity (outside) address.
      expect(find.text('Connected via Outside Address'), findsOneWidget);
    });

    testWidgets('hero shows the server kind only with type and version', (
      tester,
    ) async {
      await pumpAddresses(
        tester,
        twoAddresses.copyWith(
          capabilitiesJson: '{"serverFingerprint":{"type":"navidrome"}}',
        ),
      );
      expect(find.text('example.com'), findsOneWidget);
      expect(find.textContaining('Navidrome'), findsNothing);

      await pumpAddresses(
        tester,
        twoAddresses.copyWith(
          capabilitiesJson: '{"serverFingerprint":{"serverVersion":"0.55.0"}}',
        ),
      );
      expect(find.textContaining('0.55.0'), findsNothing);
    });

    testWidgets('hero falls back to the host without a fingerprint', (
      tester,
    ) async {
      await pumpAddresses(tester, twoAddresses);
      expect(find.text('example.com'), findsOneWidget);
      expect(find.textContaining('Navidrome'), findsNothing);
    });

    testWidgets('a test shows a spinner per address, then the results', (
      tester,
    ) async {
      final h = await pumpAddresses(tester, twoAddresses);
      final gate = h.svc.gate = Completer<void>();
      expect(_statusIcon(tester, ServerAddressRole.internal), isNull);
      await tester.ensureVisible(find.text('Test Connection'));
      await tester.tap(find.text('Test Connection'));
      await tester.pump();
      for (final role in ServerAddressRole.values) {
        final row = find.byKey(
          ValueKey<String>('server-address-status-${role.name}'),
        );
        expect(
          find.descendant(
            of: row,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
      }
      gate.complete();
      await tester.pumpAndSettle();
      expect(h.svc.checks, isNotEmpty);
      expect(
        _statusIcon(tester, ServerAddressRole.internal),
        Icons.check_circle_outline,
      );
    });

    testWidgets('the pencil follows the second address when it is outside', (
      tester,
    ) async {
      await pumpAddresses(
        tester,
        const ServerConfigModel(
          id: 1,
          name: 'example.com',
          url: 'http://192.168.1.20:4533',
          alternateUrl: 'https://music.example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
      );
      final home = find.byKey(
        const ValueKey<String>('server-address-internal'),
      );
      final outside = find.byKey(
        const ValueKey<String>('server-address-external'),
      );
      expect(
        find.descendant(
          of: outside,
          matching: find.byIcon(Icons.edit_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: home, matching: find.byIcon(Icons.edit_outlined)),
        findsNothing,
      );
    });

    testWidgets('only the second address has an edit pencil', (tester) async {
      await pumpAddresses(tester, twoAddresses);
      // Outside (identity) is the first address; Home is the second.
      final home = find.byKey(
        const ValueKey<String>('server-address-internal'),
      );
      final outside = find.byKey(
        const ValueKey<String>('server-address-external'),
      );
      expect(
        find.descendant(of: home, matching: find.byIcon(Icons.edit_outlined)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: outside,
          matching: find.byIcon(Icons.edit_outlined),
        ),
        findsNothing,
      );
      expect(find.byTooltip('Edit Second Address'), findsOneWidget);
    });

    testWidgets('a single address offers to add a second one', (tester) async {
      await pumpAddresses(tester, initialConfig);
      expect(find.text('In Use'), findsNothing);
      expect(find.text('Add a Home or Outside Address'), findsOneWidget);
      expect(find.byTooltip('Edit Second Address'), findsNothing);
    });

    testWidgets('test connection labels every address', (tester) async {
      await pumpAddresses(
        tester,
        twoAddresses,
        outcomes: {
          'http://192.168.1.20:4533': AddressProbeStatus.unreachable,
          'https://music.example.com': AddressProbeStatus.authFailed,
        },
      );
      await tester.ensureVisible(find.text('Test Connection'));
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();
      // The second address is not contacted without a primary fingerprint.
      expect(
        find.text('Could not confirm it is the same server'),
        findsOneWidget,
      );
      expect(find.text('Sign-in failed'), findsOneWidget);
      expect(
        _statusIcon(tester, ServerAddressRole.external),
        Icons.error_outline,
      );
      expect(
        _statusIcon(tester, ServerAddressRole.internal),
        Icons.error_outline,
      );
    });

    testWidgets('an unreachable second address reads Not reachable', (
      tester,
    ) async {
      await pumpAddresses(
        tester,
        twoAddresses,
        outcomes: {'http://192.168.1.20:4533': AddressProbeStatus.unreachable},
      );
      await tester.ensureVisible(find.text('Test Connection'));
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Not reachable from here'), findsOneWidget);
      expect(
        _statusIcon(tester, ServerAddressRole.internal),
        Icons.error_outline,
      );
      expect(
        _statusIcon(tester, ServerAddressRole.external),
        Icons.check_circle_outline,
      );
    });

    Future<void> testConnection(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Test Connection'));
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();
    }

    testWidgets('a weak-fingerprint primary still verifies the second', (
      tester,
    ) async {
      const weak = (
        type: null,
        serverVersion: null,
        openSubsonic: false,
        version: '1.16.1',
        error: '40:Missing authentication parameters',
      );
      final h = await pumpAddresses(tester, twoAddresses, shown: weak);
      await testConnection(tester);
      expect(h.svc.checks.last, (
        url: 'http://192.168.1.20:4533',
        expected: weak,
      ));
      expect(h.notifier.savedFingerprint, weak);
      expect(h.notifier.savedServerId, 1);
      expect(
        _statusIcon(tester, ServerAddressRole.internal),
        Icons.check_circle_outline,
      );
      expect(
        _statusIcon(tester, ServerAddressRole.external),
        Icons.check_circle_outline,
      );
    });

    testWidgets('an unidentifiable primary leaves the second unverified, not '
        'unreachable', (tester) async {
      const nothing = (
        type: null,
        serverVersion: null,
        openSubsonic: false,
        version: null,
        error: null,
      );
      final h = await pumpAddresses(tester, twoAddresses, shown: nothing);
      await testConnection(tester);
      expect(h.svc.checks.map((c) => c.url), ['https://music.example.com']);
      expect(
        find.text('Could not confirm it is the same server'),
        findsOneWidget,
      );
      expect(find.text('Not reachable from here'), findsNothing);
    });

    testWidgets('a different server says so, not unreachable', (tester) async {
      await pumpAddresses(
        tester,
        twoAddresses,
        outcomes: {
          'http://192.168.1.20:4533': AddressProbeStatus.differentServer,
        },
      );
      await testConnection(tester);
      expect(find.text('A different server answers here'), findsOneWidget);
      expect(find.text('Not reachable from here'), findsNothing);
    });

    testWidgets('adding verifies against the first address and saves', (
      tester,
    ) async {
      final h = await pumpAddresses(tester, initialConfig);
      await tester.ensureVisible(find.text('Add a Home or Outside Address'));
      await tester.tap(find.text('Add a Home or Outside Address'));
      await tester.pumpAndSettle();
      expect(
        find.text('To change this address, sign out and sign in again.'),
        findsOneWidget,
      );
      expect(find.byType(RadioListTile<bool>), findsNWidgets(2));
      expect(find.byType(SegmentedButton<bool>), findsNothing);
      expect(find.text('Your Outside Address'), findsOneWidget);
      expect(find.text('https://example.com'), findsWidgets);
      expect(find.byIcon(Icons.dns_outlined), findsNothing);
      expect(
        find.text('https://192.168.1.20:4533'),
        findsOneWidget,
        reason: 'home hint',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('secondAddressField')),
        'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      // First address identifies itself, the second must match it.
      expect(h.svc.checks.first.url, 'https://example.com');
      expect(h.svc.checks.last, (
        url: 'http://192.168.1.20:4533',
        expected: _fingerprint,
      ));
      // The first address is public, so the new one is the home network.
      expect(h.notifier.edit?.url, 'http://192.168.1.20:4533');
      expect(h.notifier.edit?.isInternal, isTrue);
      expect(h.notifier.edit?.fingerprint, _fingerprint);
      expect(h.notifier.savedServerId, 1);
      expect(find.byTooltip('Edit Second Address'), findsOneWidget);
    });

    testWidgets('an unreachable second address is saved silently', (
      tester,
    ) async {
      final h = await pumpAddresses(
        tester,
        initialConfig,
        outcomes: {'http://192.168.1.20:4533': AddressProbeStatus.unreachable},
      );
      await tester.ensureVisible(find.text('Add a Home or Outside Address'));
      await tester.tap(find.text('Add a Home or Outside Address'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('secondAddressField')),
        'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(h.notifier.edit?.url, 'http://192.168.1.20:4533');
    });

    testWidgets('a rejected second address stays in the dialog with an error', (
      tester,
    ) async {
      final h = await pumpAddresses(
        tester,
        initialConfig,
        outcomes: {'http://192.168.1.20:4533': AddressProbeStatus.authFailed},
      );
      await tester.ensureVisible(find.text('Add a Home or Outside Address'));
      await tester.tap(find.text('Add a Home or Outside Address'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('secondAddressField')),
        'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(h.notifier.edit, isNull);
      expect(
        find.text('This address did not accept your username and password.'),
        findsOneWidget,
      );
    });

    testWidgets('the dialog validates the second address', (tester) async {
      final h = await pumpAddresses(tester, initialConfig);
      await tester.ensureVisible(find.text('Add a Home or Outside Address'));
      await tester.tap(find.text('Add a Home or Outside Address'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey<String>('secondAddressField'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Server URL is required.'), findsOneWidget);
      await tester.enterText(field, 'https://example.com/');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('The second address must differ from the first.'),
        findsOneWidget,
      );
      expect(h.notifier.edit, isNull);
    });

    testWidgets('removing the second address asks first, Cancel keeps it', (
      tester,
    ) async {
      final h = await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Second Address?'), findsOneWidget);
      expect(h.notifier.edit, isNull, reason: 'nothing removed before confirm');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Remove Second Address?'), findsNothing);
      expect(h.notifier.edit, isNull);
      // The form is still open with its Remove button.
      expect(find.text('Remove'), findsOneWidget);
    });

    testWidgets('desktop: confirm stacks over the form dialog and removes', (
      tester,
    ) async {
      debugDesktopRuntimeOverride = true;
      final h = await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Second Address?'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNWidgets(2));
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(h.notifier.edit?.url, isNull);
      expect(h.notifier.edit, isNotNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Add a Home or Outside Address'), findsOneWidget);
    });

    testWidgets('removing the second address clears it once confirmed', (
      tester,
    ) async {
      final h = await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Remove'),
        ),
      );
      await tester.pumpAndSettle();
      expect(h.notifier.edit?.url, isNull);
      expect(h.notifier.edit, isNotNull);
      expect(find.text('Add a Home or Outside Address'), findsOneWidget);
      expect(find.text('In Use'), findsNothing);
    });

    testWidgets('an address row stacks the label above a full-width value', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const url = 'https://music.example.com/with/a/long/path/that/wraps/over';
      await pumpAddresses(tester, initialConfig.copyWith(url: url));
      // The row value, below the identity header's own URL line.
      final value = tester.getRect(find.text(url).last);
      final label = tester.getRect(find.text('URL'));
      expect(label.bottom, lessThanOrEqualTo(value.top));
      expect(label.left, value.left);
      expect(value.width, greaterThan(300));
    });

    testWidgets('the identity probe uses the outside window', (tester) async {
      final h = await pumpAddresses(tester, initialConfig);
      await tester.ensureVisible(find.text('Add a Home or Outside Address'));
      await tester.tap(find.text('Add a Home or Outside Address'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('secondAddressField')),
        'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(h.svc.checks.first.url, 'https://example.com');
      expect(h.svc.roles.first, ServerAddressRole.external);
      expect(h.svc.roles.last, ServerAddressRole.internal);
    });

    testWidgets('the dialog controls are accessible', (tester) async {
      await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      for (final key in const [
        'secondAddressRoleHome',
        'secondAddressRoleOutside',
      ]) {
        expect(
          tester.getSize(find.byKey(ValueKey<String>(key))).height,
          greaterThanOrEqualTo(48),
        );
      }
      expect(find.bySemanticsLabel('Remove Second Address'), findsOneWidget);
    });

    testWidgets('test connection refreshes the stored fingerprint first', (
      tester,
    ) async {
      final stale = withStoredServerFingerprint(null, (
        type: 'navidrome',
        serverVersion: '0.54.0',
        openSubsonic: true,
        version: null,
        error: null,
      ));
      final h = await pumpAddresses(
        tester,
        twoAddresses.copyWith(capabilitiesJson: stale),
      );
      h.notifier.events = h.svc.events;
      await tester.ensureVisible(find.text('Test Connection'));
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();
      expect(h.notifier.savedFingerprint, _fingerprint);
      expect(h.notifier.savedServerId, 1);
      expect(h.svc.events, [
        'check https://music.example.com',
        'save fingerprint',
        'check http://192.168.1.20:4533',
      ]);
      expect(
        _statusIcon(tester, ServerAddressRole.internal),
        Icons.check_circle_outline,
      );
      expect(
        _statusIcon(tester, ServerAddressRole.external),
        Icons.check_circle_outline,
      );
    });

    testWidgets('everything fits at 320 wide and 200% text, tested + HTTP', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await pumpAddresses(
        tester,
        twoAddresses.copyWith(
          url: 'http://music.example.com:4533',
          useLegacyAuth: true,
        ),
        outcomes: {'http://192.168.1.20:4533': AddressProbeStatus.unreachable},
      );
      await testConnection(tester);
      await tester.ensureVisible(find.text('Technical Details'));
      await tester.tap(find.text('Technical Details'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Sign Out'));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('readable form'), findsOneWidget);
    });

    testWidgets('the address rows fit at 200% text scale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.byTooltip('Edit Second Address'));
      await tester.tap(find.byTooltip('Edit Second Address'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('opens on its search target', (tester) async {
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: _FakeServerConnectionService(),
        signOutService: _FakeSignOutService(),
        focus: SettingsSearchItem.serverConnection,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is SettingsSearchTarget &&
            w.item == SettingsSearchItem.serverConnection,
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('sign out dialog presents both options on ${platform.name}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final fakeConnection = _FakeServerConnectionService();
      final fakeSignOut = _FakeSignOutService();

      await tester.pumpWidget(
        _buildTestApp(
          configNotifier: _TestServerConfigNotifier(initialConfig),
          connectionService: fakeConnection,
          signOutService: fakeSignOut,
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Sign Out'));
      await tester.tap(find.text('Sign Out'));
      await tester.pumpAndSettle();

      expect(find.text('Sign Out (Keep Local Data)'), findsOneWidget);
      expect(find.text('Sign Out and Clear Local Data'), findsOneWidget);
      expect(
        find.textContaining('Music you added to the Navis folder yourself'),
        platform == TargetPlatform.iOS ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('Files in a folder you chose'),
        platform == TargetPlatform.iOS ? findsNothing : findsOneWidget,
      );
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('the sign-out question fits a small phone at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      _buildTestApp(
        configNotifier: _TestServerConfigNotifier(initialConfig),
        connectionService: _FakeServerConnectionService(),
        signOutService: _FakeSignOutService(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Sign Out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();

    final box = tester.renderObject<RenderBox>(
      find.textContaining('How would you like to handle'),
    );
    expect(
      box.size.height,
      greaterThanOrEqualTo(box.getMaxIntrinsicHeight(box.size.width)),
    );
    expect(tester.takeException(), isNull);
  });
}

/// The glyph beside an address heading (null: no status shown yet).
IconData? _statusIcon(WidgetTester tester, ServerAddressRole role) {
  final holder = find.byKey(
    ValueKey<String>('server-address-status-${role.name}'),
  );
  if (holder.evaluate().isEmpty) return null;
  return tester
      .widget<Icon>(find.descendant(of: holder, matching: find.byType(Icon)))
      .icon;
}

Widget _buildTestApp({
  required ServerConfigNotifier configNotifier,
  required ServerConnectionService connectionService,
  required SignOutService signOutService,
  AppSettingsModel initialSettings = const AppSettingsModel.defaults(),
  bool desktopMode = false,
  SettingsSearchItem? focus,
}) {
  return ProviderScope(
    overrides: [
      serverConfigProvider.overrideWith(() => configNotifier),
      serverConnectionServiceProvider.overrideWithValue(connectionService),
      signOutServiceProvider.overrideWithValue(signOutService),
      appSettingsProvider.overrideWith((_) => Stream.value(initialSettings)),
    ],
    child: MaterialApp(
      theme: testTheme(),
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: desktopMode
          ? AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: true,
                viewportSize: const Size(1280, 800),
                safePadding: EdgeInsets.zero,
              ),
              child: ServerSettingsScreen(focus: focus),
            )
          : ServerSettingsScreen(focus: focus),
    ),
  );
}
