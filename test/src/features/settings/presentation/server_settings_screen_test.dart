import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart';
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
import 'package:navis/src/providers/app_providers.dart';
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
  Map<String, AddressProbeStatus> outcomes = {};
  final checks = <({String url, ServerFingerprint? expected})>[];
  final roles = <ServerAddressRole>[];

  /// What an ok address shows; the identifiable [_fingerprint] by default.
  ServerFingerprint shown = _fingerprint;

  /// Shared with the notifier: order of address checks and fingerprint saves.
  final events = <String>[];

  @override
  Future<ServerConnectionProbeResult> probe({
    required String url,
    required String username,
    required String password,
  }) async {
    callCount++;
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

class _FakeSignOutService implements SignOutService {
  @override
  Future<void> get pendingSignOut async {}

  int callCount = 0;
  bool? lastWipeLocalData;

  @override
  Future<void> signOut({required bool wipeLocalData}) async {
    callCount++;
    lastWipeLocalData = wipeLocalData;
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
  List<String>? events;

  @override
  Future<void> saveServerFingerprint(ServerFingerprint fingerprint) async {
    savedFingerprint = fingerprint;
    events?.add('save fingerprint');
  }

  /// The last second-address write: `(url, isInternal, fingerprint)`.
  ({String? url, bool isInternal, ServerFingerprint? fingerprint})? edit;

  /// Holds a second-address write until completed.
  Completer<void>? writeGate;

  @override
  Future<void> updateAlternateAddress(
    String? url, {
    required bool isInternal,
    ServerFingerprint? fingerprint,
  }) async {
    await writeGate?.future;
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

    expect(find.text('Current Connection'), findsOneWidget);
    expect(find.textContaining('example.com'), findsWidgets);
    expect(find.text('https://example.com'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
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
    final cardContext = tester.element(find.byType(Card).first);
    expect(Theme.of(cardContext).cardTheme.color, Colors.transparent);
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

  testWidgets('test connection action shows success', (tester) async {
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
    await tester.pump();

    expect(fakeConnection.callCount, 1);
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
    expect(find.text('Current Connection'), findsOneWidget);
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

  group('second address', () {
    const twoAddresses = ServerConfigModel(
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
      await tester.ensureVisible(find.text('Edit second address'));
      await tester.tap(find.text('Edit second address'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('phones edit in a sheet with the role choice first', (
      tester,
    ) async {
      await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.text('Edit second address'));
      await tester.tap(find.text('Edit second address'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('This is my'), findsNothing);
      // Help under the title, then the chooser, field, and context.
      double top(Finder f) => tester.getTopLeft(f).dy;
      final order = [
        top(find.text('Second address')),
        top(find.textContaining('Navis uses your home address')),
        top(find.byKey(const ValueKey<String>('secondAddressRoleHome'))),
        top(find.byKey(const ValueKey<String>('secondAddressField'))),
        top(find.text('Your outside address')),
      ];
      expect(order, [...order]..sort());
    });

    for (final button in const ['Save', 'Remove']) {
      testWidgets('$button ends while the sheet is dragged away: the page '
          'stays', (tester) async {
        final fakes = await pumpAddresses(tester, twoAddresses);
        final gate = fakes.notifier.writeGate = Completer<void>();
        await tester.ensureVisible(find.text('Edit second address'));
        await tester.tap(find.text('Edit second address'));
        await tester.pumpAndSettle();
        final target = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(button),
        );
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pump();
        await tester.fling(
          find.byType(BottomSheet),
          const Offset(0, 600),
          3000,
        );
        gate.complete();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(fakes.notifier.edit, isNotNull);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(ServerSettingsScreen), findsOneWidget);
      });
    }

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
      await tester.ensureVisible(find.text('Edit second address'));
      await tester.tap(find.text('Edit second address'));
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
      expect(find.textContaining('Home network'), findsOneWidget);
      expect(find.textContaining('Outside address'), findsOneWidget);
      expect(find.text('http://192.168.1.20:4533'), findsOneWidget);
      expect(find.text('https://music.example.com'), findsOneWidget);
      expect(find.text('Edit second address'), findsOneWidget);
      // The active address seeds to the identity (outside) address.
      expect(find.text('In use'), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('In use'),
            matching: find.byType(Column),
          ),
          matching: find.text('https://music.example.com'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a single address offers to add a second one', (tester) async {
      await pumpAddresses(tester, initialConfig);
      expect(find.text('In use'), findsNothing);
      expect(find.text('Add a home or outside address'), findsOneWidget);
      expect(find.text('Edit second address'), findsNothing);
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
      expect(find.text('Reachable'), findsNothing);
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
      expect(find.text('Reachable'), findsOneWidget);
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
      expect(find.text('Reachable'), findsNWidgets(2));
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
      await tester.ensureVisible(find.text('Add a home or outside address'));
      await tester.tap(find.text('Add a home or outside address'));
      await tester.pumpAndSettle();
      expect(
        find.text('To change this address, sign out and sign in again.'),
        findsOneWidget,
      );
      expect(find.byType(RadioListTile<bool>), findsNWidgets(2));
      expect(find.byType(SegmentedButton<bool>), findsNothing);
      expect(find.text('Your outside address'), findsOneWidget);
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
      expect(find.text('Edit second address'), findsOneWidget);
    });

    testWidgets('an unreachable second address is saved silently', (
      tester,
    ) async {
      final h = await pumpAddresses(
        tester,
        initialConfig,
        outcomes: {'http://192.168.1.20:4533': AddressProbeStatus.unreachable},
      );
      await tester.ensureVisible(find.text('Add a home or outside address'));
      await tester.tap(find.text('Add a home or outside address'));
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
      await tester.ensureVisible(find.text('Add a home or outside address'));
      await tester.tap(find.text('Add a home or outside address'));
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
      await tester.ensureVisible(find.text('Add a home or outside address'));
      await tester.tap(find.text('Add a home or outside address'));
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

    testWidgets('removing the second address clears it', (tester) async {
      final h = await pumpAddresses(tester, twoAddresses);
      await tester.ensureVisible(find.text('Edit second address'));
      await tester.tap(find.text('Edit second address'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(h.notifier.edit?.url, isNull);
      expect(find.text('Add a home or outside address'), findsOneWidget);
      expect(find.text('In use'), findsNothing);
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
      final value = tester.getRect(find.text(url));
      final label = tester.getRect(find.text('URL'));
      expect(label.bottom, lessThanOrEqualTo(value.top));
      expect(label.left, value.left);
      expect(value.width, greaterThan(300));
    });

    testWidgets('the identity probe uses the outside window', (tester) async {
      final h = await pumpAddresses(tester, initialConfig);
      await tester.ensureVisible(find.text('Add a home or outside address'));
      await tester.tap(find.text('Add a home or outside address'));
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
      await tester.ensureVisible(find.text('Edit second address'));
      await tester.tap(find.text('Edit second address'));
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
      expect(find.bySemanticsLabel('Remove second address'), findsOneWidget);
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
      expect(h.svc.events, [
        'check https://music.example.com',
        'save fingerprint',
        'check http://192.168.1.20:4533',
      ]);
      expect(find.text('Reachable'), findsNWidgets(2));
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
      await tester.ensureVisible(find.text('Edit second address'));
      await tester.tap(find.text('Edit second address'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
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

Widget _buildTestApp({
  required ServerConfigNotifier configNotifier,
  required ServerConnectionService connectionService,
  required SignOutService signOutService,
  AppSettingsModel initialSettings = const AppSettingsModel.defaults(),
  bool desktopMode = false,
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
              child: const ServerSettingsScreen(),
            )
          : const ServerSettingsScreen(),
    ),
  );
}
