import 'dart:async';

import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/data/server_connection_service.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/presentation/login_screen.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_connection_provider.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_screen.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';
import '../../../../helpers/reachability_fakes.dart';

const _homeFingerprint = (
  type: 'navidrome',
  serverVersion: '0.55.0',
  openSubsonic: true,
  version: null,
  error: null,
);

class _FakeServerConnectionService extends ServerConnectionService {
  new({
    ServerConnectionProbeResult? result,
    this.error,
    this.completer,
    this.errorsByUrl = const {},
    this.outcomes = const {},
  }) : _result =
           result ??
           const ServerConnectionProbeResult(
             apiVersion: '1.16.1',
             useLegacyAuth: false,
             capabilities: ServerCapabilities(),
           );

  final ServerConnectionProbeResult _result;
  final Exception? error;
  final Completer<ServerConnectionProbeResult>? completer;
  final Map<String, Exception> errorsByUrl;

  /// Per-url answer of [checkAddress]; an unlisted url answers ok with
  /// [_homeFingerprint].
  final Map<String, AddressProbeStatus> outcomes;

  /// What an ok address shows; [_homeFingerprint] by default.
  ServerFingerprint shown = _homeFingerprint;

  int callCount = 0;
  final probedUrls = <String>[];
  final checks = <({String url, ServerFingerprint? expected})>[];

  @override
  Future<ServerConnectionProbeResult> probe({
    required String url,
    required String username,
    required String password,
  }) async {
    callCount++;
    probedUrls.add(url);
    if (errorsByUrl[url] case final failure?) throw failure;
    if (error != null) {
      throw error!;
    }
    if (completer != null) {
      return await completer!.future;
    }
    return _result;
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
    final status = outcomes[url] ?? AddressProbeStatus.ok;
    return (
      status: status,
      fingerprint: status == AddressProbeStatus.ok ? shown : null,
    );
  }
}

class _TestServerConfigNotifier extends ServerConfigNotifier {
  ServerConfigModel? _savedConfig;

  @override
  Future<ServerConfigModel?> build() async => null;

  Exception? saveError;

  @override
  Future<void> save(ServerConfigModel config) async {
    if (saveError case final error?) throw error;
    _savedConfig = config;
    state = AsyncData(config);
  }

  @override
  Future<void> refresh() async {}

  ServerConfigModel? savedConfigSnapshot() => _savedConfig;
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

class _StaticScrobbleDispatchController extends ScrobbleDispatchController {
  @override
  int build() => 0;
}

/// A sign-out whose wipe failed: the retained profile stays.
class _FailedWipeSignOutService implements SignOutService {
  new(this._report);

  final void Function() _report;

  @override
  Future<void> get pendingSignOut async {}

  @override
  Future<void> signOut({required bool wipeLocalData}) async => _report();
}

const _wipeFailedText =
    'Signed out, but some local data is still on this device. To remove it, '
    'sign in again, then choose Sign Out and Clear Local Data.';

Widget _buildTestApp({
  required NavisDatabase database,
  required List<Object> overrides,
}) {
  return ProviderScope(
    overrides: [
      externalScrobbleCredentialStoreProvider.overrideWithValue(
        CloneDiagnosticsExternalScrobbleCredentialStore(),
      ),

      navisDatabaseProvider.overrideWithValue(database),
      scrobbleDispatchControllerProvider.overrideWith(
        _StaticScrobbleDispatchController.new,
      ),
      initialSyncRequiredProvider.overrideWithValue(const AsyncData(false)),
      packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'Navis',
          packageName: 'navis',
          version: '1.5.0',
          buildNumber: '10500',
        ),
      ),
      ...overrides.cast(),
    ],
    child: testNavisApp,
  );
}

/// Real Inter metrics: the default test font says nothing about line breaks.
Future<void> _loadAppFont() => (FontLoader(
  navisFontFamily,
)..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load();

Future<void> _disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Drift stream disposal can schedule microtask/zero-delay timers; flush them.
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 1));
}

void main() {
  late NavisDatabase database;

  setUp(() async {
    database = createTestDatabase();
    await database.cacheSystemStateDao.markVersion(1005);
  });

  tearDown(() async {
    await database.close();
  });

  testWidgets('renders login form fields and actions', (tester) async {
    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Navis'), findsOneWidget);
    expect(find.text('Server URL'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Test Connection'), findsNothing);
    expect(find.text('Connect'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('checkForUpdates')),
      findsOneWidget,
    );
    await _disposeApp(tester);
  });

  testWidgets('Check for Updates shows the up-to-date notice', (tester) async {
    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
          updateProvider.overrideWith((ref) async => null),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('checkForUpdates')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Navis is up to date.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await _disposeApp(tester);
  });

  testWidgets('uses centered constrained layout on wide displays', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Card), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets('shows validation errors when required fields are empty', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Server URL is required.'), findsOneWidget);
    expect(find.text('Username is required.'), findsOneWidget);
    expect(find.text('Password is required.'), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets('shows loading state while connecting', (tester) async {
    final completer = Completer<ServerConnectionProbeResult>();
    final fakeService = _FakeServerConnectionService(completer: completer);

    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          serverConnectionServiceProvider.overrideWithValue(fakeService),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'https://x.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'alice');
    await tester.enterText(find.byType(TextFormField).at(2), 'secret');

    await tester.tap(find.text('Connect'));
    await tester.pump();

    expect(find.text('Connecting...'), findsOneWidget);
    expect(fakeService.callCount, 1);

    completer.complete(
      const ServerConnectionProbeResult(
        apiVersion: '1.16.1',
        useLegacyAuth: false,
        capabilities: ServerCapabilities(),
      ),
    );
    await tester.pumpAndSettle();

    await _disposeApp(tester);
  });

  testWidgets('submits connect when done is pressed on password field', (
    tester,
  ) async {
    final fakeService = _FakeServerConnectionService();

    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          serverConnectionServiceProvider.overrideWithValue(fakeService),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'https://x.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'alice');
    await tester.enterText(find.byType(TextFormField).at(2), 'secret');
    await tester.tap(find.byType(TextFormField).at(2));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(fakeService.callCount, 1);
    await _disposeApp(tester);
  });

  testWidgets('successful connect saves config and opens onboarding', (
    tester,
  ) async {
    late _TestServerConfigNotifier notifier;
    final fakeService = _FakeServerConnectionService();

    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConnectionServiceProvider.overrideWithValue(fakeService),
          serverConfigProvider.overrideWith(
            () => notifier = _TestServerConfigNotifier(),
          ),
          serverReachabilityControllerProvider.overrideWith(
            () => StaticReachabilityController(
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
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'https://x.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'alice');
    await tester.enterText(find.byType(TextFormField).at(2), 'secret');

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingScreen), findsOneWidget);
    final savedConfig = notifier.savedConfigSnapshot();
    expect(savedConfig, isNotNull);
    expect(savedConfig?.url, 'https://x.test');
    expect(savedConfig?.username, 'alice');
    expect(savedConfig?.password, 'secret');
    await _disposeApp(tester);
  });

  testWidgets('offers the retained server address and username', (
    tester,
  ) async {
    await database.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://music.example.test',
        username: 'alice',
        apiVersion: '1.16.1',
        isAuthenticated: const Value(false),
      ),
    );
    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('https://music.example.test'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
    final password = tester.widget<TextFormField>(
      find.byType(TextFormField).at(2),
    );
    expect(password.controller?.text, isEmpty);
    await _disposeApp(tester);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('different retained profile requires destructive confirmation '
        'on ${platform.name}', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://x.test',
          username: 'alice',
          apiVersion: '1.16.1',
          isAuthenticated: const Value(false),
        ),
      );
      late _TestServerConfigNotifier notifier;
      final fakeService = _FakeServerConnectionService();
      await tester.pumpWidget(
        _buildTestApp(
          database: database,
          overrides: [
            serverConnectionServiceProvider.overrideWithValue(fakeService),
            serverConfigProvider.overrideWith(
              () => notifier = _TestServerConfigNotifier(),
            ),
            librarySyncControllerProvider.overrideWith(
              _StaticLibrarySyncController.new,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'https://x.test',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'bob');
      await tester.enterText(find.byType(TextFormField).at(2), 'secret');

      await tester.tap(find.text('Connect'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Replace Local Server Data?'), findsOneWidget);
      expect(find.text('Replace Local Data'), findsOneWidget);
      expect(
        find.textContaining('Music you added to the Navis folder yourself'),
        platform == TargetPlatform.iOS ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('Files in a folder you chose'),
        platform == TargetPlatform.iOS ? findsNothing : findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(notifier.savedConfigSnapshot(), isNull);
      expect(find.text('bob'), findsOneWidget);
      expect(find.text('secret'), findsOneWidget);
      await _disposeApp(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a failed Replace says so once, in two lines at 360 px', (
    tester,
  ) async {
    await _loadAppFont();
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await database.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://x.test',
        username: 'alice',
        apiVersion: '1.16.1',
        isAuthenticated: const Value(false),
      ),
    );
    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConnectionServiceProvider.overrideWithValue(
            _FakeServerConnectionService(),
          ),
          signOutServiceProvider.overrideWith(
            (ref) => _FailedWipeSignOutService(
              () => ref
                  .read(signOutWipeFailedProvider.notifier)
                  .setWipeFailed(true),
            ),
          ),
          // The repository refuses the new account while the old one is there.
          serverConfigProvider.overrideWith(
            () =>
                _TestServerConfigNotifier()
                  ..saveError = const RetainedServerMismatchException(),
          ),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'https://x.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'bob');
    await tester.enterText(find.byType(TextFormField).at(2), 'secret');
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Replace Local Data'));
    await tester.pumpAndSettle();

    final notice = find.text(
      "Navis couldn't remove the previous server's data. Try again.",
    );
    expect(notice, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(notice).didExceedMaxLines,
      isFalse,
    );
    expect(find.text(_wipeFailedText), findsNothing);
    await _disposeApp(tester);
  });

  for (final (name, size, scale) in [
    ('360 px', const Size(360, 800), 1.0),
    ('360 px at 2x text', const Size(360, 800), 2.0),
    ('a short wide window', const Size(800, 400), 1.0),
  ]) {
    testWidgets('a failed wipe is said in full above the form, $name', (
      tester,
    ) async {
      await _loadAppFont();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _buildTestApp(
          database: database,
          overrides: [
            serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_wipeFailedText), findsNothing);

      // The screen is already there when the sign-out ends.
      ProviderScope.containerOf(tester.element(find.byType(LoginScreen)))
          .read(signOutWipeFailedProvider.notifier)
          .setWipeFailed(true);
      await tester.pumpAndSettle();

      final text = find.text(_wipeFailedText);
      expect(text, findsOneWidget);
      final widget = tester.widget<Text>(text);
      expect(widget.maxLines, isNull);
      expect(
        widget.style?.color,
        Theme.of(tester.element(text)).colorScheme.error,
      );
      final rect = tester.getRect(text);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(size.width));
      expect(
        rect.bottom,
        lessThan(tester.getRect(find.byType(TextFormField).first).top),
      );
      expect(
        tester.getSemantics(text),
        matchesSemantics(label: _wipeFailedText, isLiveRegion: true),
      );
      // No timer takes it away.
      await tester.pump(const Duration(minutes: 1));
      expect(text, findsOneWidget);
      semantics.dispose();
      await _disposeApp(tester);
    });
  }

  testWidgets('connection errors are shown as user-safe message', (
    tester,
  ) async {
    final fakeService = _FakeServerConnectionService(
      error: const SubsonicConnectionException('socket timeout'),
    );

    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          serverConnectionServiceProvider.overrideWithValue(fakeService),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'https://x.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'alice');
    await tester.enterText(find.byType(TextFormField).at(2), 'secret');
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not reach server. Check URL and network.'),
      findsOneWidget,
    );
    await _disposeApp(tester);
  });

  testWidgets('a failed secure password save asks the user to try again', (
    tester,
  ) async {
    final fakeService = _FakeServerConnectionService(
      error: const CredentialWriteException(),
    );

    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          serverConnectionServiceProvider.overrideWithValue(fakeService),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'https://x.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'alice');
    await tester.enterText(find.byType(TextFormField).at(2), 'secret');
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        "Navis couldn't save your password securely on this device. Try again.",
      ),
      findsOneWidget,
    );
    await _disposeApp(tester);
  });

  testWidgets('allows HTTP server URL and shows insecure transport warning', (
    tester,
  ) async {
    late _TestServerConfigNotifier notifier;
    final fakeService = _FakeServerConnectionService();

    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConnectionServiceProvider.overrideWithValue(fakeService),
          serverConfigProvider.overrideWith(
            () => notifier = _TestServerConfigNotifier(),
          ),
          serverReachabilityControllerProvider.overrideWith(
            () => StaticReachabilityController(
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
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'http://x.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'alice');
    await tester.enterText(find.byType(TextFormField).at(2), 'secret');
    expect(find.textContaining('HTTP does not encrypt'), findsOneWidget);
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    expect(notifier.savedConfigSnapshot()?.url, 'http://x.test');
    await _disposeApp(tester);
  });

  testWidgets('password visibility control has an explicit stateful label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _buildTestApp(
        database: database,
        overrides: [
          serverConfigProvider.overrideWith(_TestServerConfigNotifier.new),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Show Password'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pump();

    expect(find.byTooltip('Hide Password'), findsOneWidget);
    await _disposeApp(tester);
  });

  group('second address', () {
    const hint =
        'Also reachable from outside your home? Add an outside address';
    const hintHome = 'Have a faster address at home? Add a home address';
    final secondField = find.byKey(
      const ValueKey<String>('secondAddressField'),
    );

    Future<_TestServerConfigNotifier> pumpLogin(
      WidgetTester tester, {
      _FakeServerConnectionService? service,
      Size size = const Size(800, 1600),
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      late _TestServerConfigNotifier notifier;
      await tester.pumpWidget(
        _buildTestApp(
          database: database,
          overrides: [
            if (service != null)
              serverConnectionServiceProvider.overrideWithValue(service),
            serverConfigProvider.overrideWith(
              () => notifier = _TestServerConfigNotifier(),
            ),
            librarySyncControllerProvider.overrideWith(
              _StaticLibrarySyncController.new,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      return notifier;
    }

    Future<void> fill(
      WidgetTester tester, {
      required String first,
      String? second,
    }) async {
      await tester.enterText(find.byType(TextFormField).at(0), first);
      await tester.pump();
      if (second != null) {
        await tester.ensureVisible(find.textContaining('Add a'));
        await tester.tap(find.textContaining('Add a'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(secondField);
        await tester.enterText(secondField, second);
      }
      final fields = find.byType(TextFormField);
      final count = fields.evaluate().length;
      await tester.ensureVisible(fields.at(count - 2));
      await tester.enterText(fields.at(count - 2), 'alice');
      await tester.ensureVisible(fields.at(count - 1));
      await tester.enterText(fields.at(count - 1), 'secret');
      await tester.pump();
    }

    testWidgets('the hint appears only once the url is valid', (tester) async {
      await pumpLogin(tester);
      expect(find.text(hint), findsNothing);
      expect(find.text(hintHome), findsNothing);

      await tester.enterText(find.byType(TextFormField).at(0), 'not a url');
      await tester.pump();
      expect(find.text(hint), findsNothing);

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'http://192.168.1.20:4533',
      );
      await tester.pump();
      expect(find.text(hint), findsOneWidget);

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'https://music.example.com',
      );
      await tester.pump();
      expect(find.text(hintHome), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('the hint is a labelled button of at least 48 dp', (
      tester,
    ) async {
      await pumpLogin(tester);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'https://music.example.com',
      );
      await tester.pump();
      final button = find.widgetWithText(TextButton, hintHome);
      expect(button, findsOneWidget);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(button),
        matchesSemantics(
          label: hintHome,
          isButton: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
          hasEnabledState: true,
        ),
      );
      await _disposeApp(tester);
    });

    testWidgets('the role defaults from the first address and can flip', (
      tester,
    ) async {
      await pumpLogin(tester);
      Future<void> typeFirst(String url) async {
        await tester.enterText(find.byType(TextFormField).at(0), url);
        await tester.pump();
      }

      // true = the second address is the home network.
      bool? selectedHome() => tester
          .widget<RadioGroup<bool>>(find.byType(RadioGroup<bool>))
          .groupValue;

      await typeFirst('http://192.168.1.20:4533');
      await tester.tap(find.text(hint));
      await tester.pumpAndSettle();
      expect(find.text('Home Network'), findsOneWidget);
      expect(find.text('Outside Address'), findsOneWidget);
      expect(selectedHome(), isFalse);

      await typeFirst('https://music.example.com');
      await tester.pump();
      expect(selectedHome(), isTrue);

      await tester.tap(find.text('Outside Address'));
      await tester.pump();
      expect(selectedHome(), isFalse);
      await typeFirst('https://other.example.com');
      await tester.pump();
      expect(selectedHome(), isFalse, reason: 'a user pick is kept');
      await _disposeApp(tester);
    });

    testWidgets('the second-address controls are accessible', (tester) async {
      await pumpLogin(tester);
      await fill(
        tester,
        first: 'https://music.example.com',
        second: 'http://192.168.1.20:4533',
      );
      for (final key in const [
        'secondAddressRoleHome',
        'secondAddressRoleOutside',
      ]) {
        final tile = find.byKey(ValueKey<String>(key));
        await tester.ensureVisible(tile);
        expect(tester.getSize(tile).height, greaterThanOrEqualTo(48));
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('secondAddressField')),
          matching: find.byIcon(Icons.dns_outlined),
        ),
        findsNothing,
      );
      final remove = find.widgetWithText(TextButton, 'Remove');
      expect(tester.getSize(remove).height, greaterThanOrEqualTo(48));
      expect(find.bySemanticsLabel('Remove Second Address'), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('credentials in the home address are refused before a probe', (
      tester,
    ) async {
      final service = _FakeServerConnectionService();
      final notifier = await pumpLogin(tester, service: service);
      // Typed first, the swap turns it into the home (second) address.
      await fill(
        tester,
        first: 'http://bob:pw@192.168.1.20:4533',
        second: 'https://music.example.com',
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(service.probedUrls, isEmpty);
      expect(service.checks, isEmpty);
      expect(notifier.savedConfigSnapshot(), isNull);
      expect(
        find.text('The second address cannot contain a username or password.'),
        findsOneWidget,
      );
      expect(find.text('Unexpected error while connecting.'), findsNothing);
      await _disposeApp(tester);
    });

    testWidgets('the second field validates like the first', (tester) async {
      await pumpLogin(tester);
      await fill(tester, first: 'https://music.example.com', second: 'nope');
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid server URL.'), findsOneWidget);

      await tester.enterText(secondField, 'https://music.example.com/');
      await tester.pump();
      expect(
        find.text('The second address must differ from the first.'),
        findsOneWidget,
      );

      await tester.enterText(secondField, 'http://bob:pw@192.168.1.20');
      await tester.pump();
      expect(
        find.text('The second address cannot contain a username or password.'),
        findsOneWidget,
      );
      await _disposeApp(tester);
    });

    testWidgets('saves the outside address as identity with the home one', (
      tester,
    ) async {
      final service = _FakeServerConnectionService();
      final notifier = await pumpLogin(tester, service: service);
      // Typed the other way round: home first, outside second.
      await fill(
        tester,
        first: 'http://192.168.1.20:4533',
        second: 'https://music.example.com',
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      final saved = notifier.savedConfigSnapshot()!;
      expect(saved.url, 'https://music.example.com');
      expect(saved.alternateUrl, 'http://192.168.1.20:4533');
      expect(saved.alternateIsInternal, isTrue);
      expect(storedServerFingerprint(saved.capabilitiesJson), _homeFingerprint);
      // The home address only gets the credentials after matching the identity.
      expect(service.checks.last, (
        url: 'http://192.168.1.20:4533',
        expected: _homeFingerprint,
      ));
      await _disposeApp(tester);
    });

    testWidgets('a server that names nothing still stores its weak '
        'fingerprint', (tester) async {
      const weak = (
        type: null,
        serverVersion: null,
        openSubsonic: false,
        version: '1.16.1',
        error: '40:Missing authentication parameters',
      );
      final service = _FakeServerConnectionService()..shown = weak;
      final notifier = await pumpLogin(tester, service: service);
      await fill(
        tester,
        first: 'https://music.example.com',
        second: 'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      final saved = notifier.savedConfigSnapshot()!;
      expect(saved.alternateUrl, 'http://192.168.1.20:4533');
      expect(storedServerFingerprint(saved.capabilitiesJson), weak);
      expect(service.checks.last, (
        url: 'http://192.168.1.20:4533',
        expected: weak,
      ));
      await _disposeApp(tester);
    });

    testWidgets('an unreachable second address still signs in', (tester) async {
      final service = _FakeServerConnectionService(
        outcomes: {'http://192.168.1.20:4533': AddressProbeStatus.unreachable},
      );
      final notifier = await pumpLogin(tester, service: service);
      await fill(
        tester,
        first: 'https://music.example.com',
        second: 'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(notifier.savedConfigSnapshot()?.alternateUrl, isNotNull);
      await _disposeApp(tester);
    });

    testWidgets('a rejected second address blocks with a field error', (
      tester,
    ) async {
      for (final (status, message) in [
        (
          AddressProbeStatus.authFailed,
          'This address did not accept your username and password.',
        ),
        (
          AddressProbeStatus.insecureLegacy,
          'Check your password. If it is correct, this server needs an HTTPS address to sign in safely.',
        ),
        (
          AddressProbeStatus.differentServer,
          'This address answers as a different server.',
        ),
      ]) {
        final service = _FakeServerConnectionService(
          outcomes: {'http://192.168.1.20:4533': status},
        );
        final notifier = await pumpLogin(tester, service: service);
        await fill(
          tester,
          first: 'https://music.example.com',
          second: 'http://192.168.1.20:4533',
        );
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();
        expect(notifier.savedConfigSnapshot(), isNull, reason: '$status');
        expect(
          find.descendant(of: secondField, matching: find.text(message)),
          findsOneWidget,
          reason: '$status',
        );
        await _disposeApp(tester);
      }
    });

    testWidgets('an unreachable first address signs in through the second', (
      tester,
    ) async {
      final service = _FakeServerConnectionService(
        errorsByUrl: {
          'https://music.example.com': const SubsonicConnectionException(
            'down',
          ),
        },
      );
      final notifier = await pumpLogin(tester, service: service);
      await fill(
        tester,
        first: 'https://music.example.com',
        second: 'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      final saved = notifier.savedConfigSnapshot()!;
      expect(saved.url, 'https://music.example.com');
      expect(saved.alternateUrl, 'http://192.168.1.20:4533');
      expect(service.probedUrls, [
        'https://music.example.com',
        'http://192.168.1.20:4533',
      ]);
      await _disposeApp(tester);
    });

    testWidgets('a first-address auth failure is not bypassed', (tester) async {
      final service = _FakeServerConnectionService(
        errorsByUrl: {
          'https://music.example.com': const SubsonicAuthException(
            message: 'bad',
          ),
        },
      );
      final notifier = await pumpLogin(tester, service: service);
      await fill(
        tester,
        first: 'https://music.example.com',
        second: 'http://192.168.1.20:4533',
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(notifier.savedConfigSnapshot(), isNull);
      expect(
        find.text('Authentication failed. Check your credentials.'),
        findsOneWidget,
      );
      await _disposeApp(tester);
    });

    testWidgets('a single address signs in and stores the fingerprint', (
      tester,
    ) async {
      final notifier = await pumpLogin(
        tester,
        service: _FakeServerConnectionService(),
      );
      await fill(tester, first: 'https://music.example.com');
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      final saved = notifier.savedConfigSnapshot()!;
      expect(saved.alternateUrl, isNull);
      expect(storedServerFingerprint(saved.capabilitiesJson), _homeFingerprint);
      await _disposeApp(tester);
    });

    testWidgets('removing the second address hides its field again', (
      tester,
    ) async {
      await pumpLogin(tester);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'https://music.example.com',
      );
      await tester.pump();
      await tester.tap(find.text(hintHome));
      await tester.pumpAndSettle();
      expect(secondField, findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(secondField, findsNothing);
      expect(find.text(hintHome), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('fits at 200% text scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpLogin(tester, size: const Size(400, 800));
      await fill(
        tester,
        first: 'http://192.168.1.20:4533',
        second: 'https://music.example.com',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _disposeApp(tester);
    });
  });
}
