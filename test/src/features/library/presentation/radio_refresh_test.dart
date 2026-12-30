import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/album.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/common_widgets/error_state.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/radio_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/test_theme.dart';

class _MockApi extends Mock implements SubsonicApiClient;

class _SyncController extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  void emit(LibrarySyncStatus status) =>
      state = LibrarySyncState(status: status, stage: LibrarySyncStage.idle);
}

class _Reachability extends ServerReachabilityController {
  @override
  ServerReachabilityState build() =>
      const ServerReachabilityState(status: ServerReachabilityStatus.online);

  void set(ServerReachabilityStatus status) =>
      state = state.copyWith(status: status);

  /// Another good ping: a new state with the same status.
  void ping() => state = state.copyWith(lastOnlineAt: DateTime.now());
}

/// The server-fed lists that load once per client. [answer] is what each
/// request does; [requests] counts them.
class _Server {
  new() {
    when(
      () => api.getAlbumList2(
        type: any(named: 'type'),
        size: any(named: 'size'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) async {
      requests++;
      await answer();
      return const <Album>[];
    });
    when(() => api.getInternetRadioStations()).thenAnswer((_) async {
      requests++;
      await answer();
      return const [_old];
    });
    container = ProviderContainer(
      retry: navisProviderRetry,
      overrides: [
        subsonicApiProvider.overrideWithValue(api),
        librarySyncControllerProvider.overrideWith(_SyncController.new),
        serverReachabilityControllerProvider.overrideWith(_Reachability.new),
      ],
    );
    addTearDown(container.dispose);
    // The app shell keeps reachability listened while a tab is hidden.
    container.listen(serverReachabilityControllerProvider, (_, _) {});
  }

  final api = _MockApi();
  var requests = 0;
  Future<void> Function() answer = () async {};
  late final ProviderContainer container;

  _Reachability get reachability =>
      container.read(serverReachabilityControllerProvider.notifier)
          as _Reachability;

  void goAway() {
    reachability.set(ServerReachabilityStatus.offline);
    answer = () async => throw const SubsonicConnectionException('away');
  }

  void comeBack() {
    answer = () async {};
    reachability.set(ServerReachabilityStatus.online);
  }
}

final _serverLists = <FutureProvider<List<Object>>>[
  homeRecentlyAddedProvider,
  homeRandomAlbumListProvider,
  homeRandomAlbumsProvider,
  homeFrequentAlbumsProvider,
  radioStationsProvider,
];

const ServerFingerprint _fingerprint = (
  type: 'navidrome',
  serverVersion: '0.53.3',
  openSubsonic: true,
  version: null,
  error: null,
);

/// The real reachability controller for a server with one address, or with a
/// home address too. [down] is what the ping and every list request fail with,
/// and no address answers then; [listError] fails only the lists.
class _RealServer {
  new({bool twoAddresses = false}) {
    Future<T> answer<T>(T value) async {
      requests++;
      await hold?.future;
      if ((down ?? listError) case final error?) throw error;
      return value;
    }

    when(
      () => api.getAlbumList2(
        type: any(named: 'type'),
        size: any(named: 'size'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) => answer(const <Album>[]));
    when(() => api.getInternetRadioStations())
        .thenAnswer((_) => answer(const [_old]));
    container = ProviderContainer(
      retry: navisProviderRetry,
      overrides: [
        subsonicApiProvider.overrideWithValue(api),
        librarySyncControllerProvider.overrideWith(_SyncController.new),
        serverConfigStateProvider.overrideWithValue(
          AsyncData(
            ServerConfigModel(
              url: 'https://music.example',
              alternateUrl: twoAddresses ? 'http://192.168.1.2:4533' : null,
              alternateIsInternal: twoAddresses,
              username: 'u',
              password: 'p',
              apiVersion: '1.16.1',
              useLegacyAuth: false,
              capabilitiesJson: withStoredServerFingerprint(null, _fingerprint),
            ),
          ),
        ),
        networkTypeProvider.overrideWithValue(NetworkType.wifi),
        serverAddressProbeProvider.overrideWithValue((
          url,
          auth, {
          required connect,
          required receive,
          expected,
        }) async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return down == null ? _fingerprint : null;
        }),
        connectivityProvider.overrideWith(
          (_) => const Stream<List<ConnectivityResult>>.empty(),
        ),
        pingServerProvider.overrideWithValue(() async {
          pings++;
          // A real ping takes longer than the gap between two lists failing.
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await holdPing?.future;
          if (down case final error?) throw error;
          return 'ok';
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(serverReachabilityControllerProvider, (_, _) {});
  }

  final api = _MockApi();
  Object? down;
  Object? listError;
  Completer<void>? hold;
  Completer<void>? holdPing;
  var requests = 0;
  var pings = 0;
  late final ProviderContainer container;

  ServerReachabilityStatus get status =>
      container.read(serverReachabilityControllerProvider).status;
}

/// Past every retry of [navisProviderRetry].
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

const _old = InternetRadioStation(
  id: 'r1',
  name: 'Old Name',
  streamUrl: 'https://radio.example/stream',
);
const _renamed = InternetRadioStation(
  id: 'r1',
  name: 'New Name',
  streamUrl: 'https://radio.example/stream',
);

ProviderContainer _container(List<Override> overrides) {
  final container = ProviderContainer(
    overrides: [
      localRadioStationsProvider.overrideWith(
        (ref) => Stream.value(const <InternetRadioStation>[]),
      ),
      serverUserIsAdminProvider.overrideWith((ref) async => false),
      currentRadioStationIdProvider.overrideWithValue(null),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _pump(WidgetTester tester, ProviderContainer container) {
  return tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: RadioTabContent()),
      ),
    ),
  );
}

void main() {
  group('with one address', () {
    for (final (name, error) in <(String, Object)>[
      ('a connection error', const SubsonicConnectionException('away')),
      ('a 502', const SubsonicGenericException(message: 'bad', code: 502)),
    ]) {
      testWidgets('an outage only a list noticed ends in a reload: $name', (
        tester,
      ) async {
        final server = _RealServer();
        await _settle(tester);
        expect(server.status, ServerReachabilityStatus.online);
        server.down = error;
        for (final list in _serverLists) {
          server.container.listen(list, (_, _) {});
        }
        await _settle(tester);
        expect(server.status, ServerReachabilityStatus.offline);

        server
          ..down = null
          ..requests = 0;
        await tester.pump(const Duration(seconds: 31));
        await _settle(tester);

        expect(server.status, ServerReachabilityStatus.online);
        for (final list in _serverLists) {
          final value = server.container.read(list);
          expect(value.hasError, isFalse);
          expect(value.hasValue, isTrue);
        }
        expect(server.requests, _serverLists.length);
        server.container.dispose();
      });
    }

    testWidgets('a list the server keeps failing gives no loop', (
      tester,
    ) async {
      final server = _RealServer();
      await _settle(tester);
      server
        ..pings = 0
        ..listError = const SubsonicGenericException(message: 'bad', code: 502);
      for (final list in _serverLists) {
        server.container.listen(list, (_, _) {});
      }
      await tester.pump(const Duration(minutes: 5));
      await tester.pump(const Duration(minutes: 5));

      // The first try and three retries; one shared check for each round.
      expect(server.requests, _serverLists.length * 4);
      expect(server.pings, 4);
      expect(server.status, ServerReachabilityStatus.online);
      server.container.dispose();
    });

    testWidgets('lists failing together share one running check', (
      tester,
    ) async {
      final server = _RealServer();
      await _settle(tester);
      server
        ..pings = 0
        ..holdPing = Completer<void>()
        ..listError = const SubsonicConnectionException('away');
      for (final list in _serverLists) {
        server.container.listen(list, (_, _) {});
      }
      await _settle(tester);

      expect(server.pings, 1);
      server.holdPing!.complete();
      await _settle(tester);
      server.container.dispose();
    });

    testWidgets('a list disposed before it fails asks for no check', (
      tester,
    ) async {
      final server = _RealServer();
      await _settle(tester);
      server
        ..pings = 0
        ..hold = Completer<void>()
        ..listError = const SubsonicConnectionException('away');
      for (final list in _serverLists) {
        server.container.listen(list, (_, _) {});
      }
      await tester.pump();
      server.container.dispose();
      server.hold!.complete();
      await _settle(tester);

      expect(server.pings, 0);
    });
  });

  group('with two addresses', () {
    for (final (name, outage, goesOffline) in <(String, Duration, bool)>[
      ('a two second blip never shows as offline', Duration(seconds: 2), false),
      (
        'an outage goes offline and ends in a reload',
        Duration(minutes: 1),
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final server = _RealServer(twoAddresses: true);
        await _settle(tester);
        expect(server.status, ServerReachabilityStatus.online);
        final statuses = <ServerReachabilityStatus>[];
        server.container.listen(
          serverReachabilityControllerProvider.select((state) => state.status),
          (_, status) => statuses.add(status),
        );
        server.down = const SubsonicConnectionException('away');
        for (final list in _serverLists) {
          server.container.listen(list, (_, _) {});
        }
        await tester.pump();
        await tester.pump(outage);
        server.down = null;
        await tester.pump(const Duration(seconds: 31));
        await _settle(tester);

        expect(
          statuses.contains(ServerReachabilityStatus.offline),
          goesOffline,
          reason: '$statuses',
        );
        expect(server.status, ServerReachabilityStatus.online);
        for (final list in _serverLists) {
          final value = server.container.read(list);
          expect(value.hasError, isFalse);
          expect(value.hasValue, isTrue);
        }
        server.container.dispose();
      });
    }
  });

  group('a list that failed while the server was away', () {
    List<ProviderSubscription<Object?>> listen(_Server server) => [
      for (final list in _serverLists) server.container.listen(list, (_, _) {}),
    ];
    bool failed(_Server server) =>
        _serverLists.every((list) => server.container.read(list).hasError);
    bool loaded(_Server server) => _serverLists.every((list) {
      final value = server.container.read(list);
      return value.hasValue && !value.hasError;
    });

    testWidgets('loads again, once, when the server is back', (tester) async {
      final server = _Server()..goAway();
      listen(server);
      await _settle(tester);
      expect(failed(server), isTrue);
      server.requests = 0;

      server.comeBack();
      await _settle(tester);
      server.reachability.ping();
      await _settle(tester);

      expect(loaded(server), isTrue);
      expect(server.requests, _serverLists.length);
    });

    testWidgets('that loaded stays as it is after an outage', (tester) async {
      final server = _Server();
      listen(server);
      await _settle(tester);
      server.requests = 0;

      server.goAway();
      await _settle(tester);
      server.comeBack();
      await _settle(tester);

      expect(server.requests, 0);
    });

    testWidgets('keeps an error the server gave', (tester) async {
      final server = _Server()
        ..answer = () async =>
            throw const SubsonicGenericException(message: 'no', code: 70);
      server.reachability.set(ServerReachabilityStatus.offline);
      listen(server);
      await _settle(tester);
      server.requests = 0;

      server.reachability.set(ServerReachabilityStatus.online);
      await _settle(tester);

      expect(server.requests, 0);
    });

    testWidgets('loads again when it fails after the server is back', (
      tester,
    ) async {
      final server = _Server()..goAway();
      final late = Completer<void>();
      // The first try and two retries fail at once; the last one hangs.
      var tries = 0;
      server.answer = () => ++tries <= _serverLists.length * 3
          ? Future.error(const SubsonicConnectionException('away'))
          : late.future;
      listen(server);
      await _settle(tester);
      expect(server.requests, _serverLists.length * 4);
      server.requests = 0;

      server.comeBack();
      await _settle(tester);
      expect(server.requests, 0, reason: 'the running request is kept');
      late.completeError(const SubsonicConnectionException('timed out'));
      await _settle(tester);

      expect(loaded(server), isTrue);
      expect(server.requests, _serverLists.length);
    });

    testWidgets('tries once for each return while the server flaps', (
      tester,
    ) async {
      final server = _Server()..goAway();
      listen(server);
      await _settle(tester);

      for (var i = 0; i < 3; i++) {
        server.requests = 0;
        server.reachability.set(ServerReachabilityStatus.online);
        await _settle(tester);
        expect(server.requests, _serverLists.length);
        server.reachability.set(ServerReachabilityStatus.offline);
        await _settle(tester);
        expect(server.requests, _serverLists.length);
      }
    });

    testWidgets('hidden during the return loads when shown again', (
      tester,
    ) async {
      final server = _Server()..goAway();
      final sections = listen(server);
      await _settle(tester);
      for (final section in sections) {
        section.pause();
      }
      server.requests = 0;

      server.comeBack();
      server.reachability.ping();
      await _settle(tester);
      for (final section in sections) {
        section.resume();
      }
      await _settle(tester);

      expect(loaded(server), isTrue);
      expect(server.requests, _serverLists.length);
    });

    testWidgets('before the outage was noticed, hidden, loads when shown', (
      tester,
    ) async {
      final server = _Server()
        ..answer = () async => throw const SubsonicConnectionException('away');
      final sections = listen(server);
      await _settle(tester);
      for (final section in sections) {
        section.pause();
      }
      server.requests = 0;

      server.reachability.set(ServerReachabilityStatus.offline);
      await _settle(tester);
      server.comeBack();
      await _settle(tester);
      for (final section in sections) {
        section.resume();
      }
      await _settle(tester);

      expect(loaded(server), isTrue);
      expect(server.requests, _serverLists.length);
    });
  });

  test('server stations refetch when a sync run completes', () async {
    final api = _MockApi();
    var reads = 0;
    when(
      () => api.getInternetRadioStations(),
    ).thenAnswer((_) async => ++reads == 1 ? const [_old] : const [_renamed]);
    final container = ProviderContainer(
      overrides: [
        subsonicApiProvider.overrideWithValue(api),
        librarySyncControllerProvider.overrideWith(_SyncController.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(radioStationsProvider, (_, _) {});
    expect(await container.read(radioStationsProvider.future), [_old]);

    final sync = container.read(
      librarySyncControllerProvider.notifier,
    ) as _SyncController;
    sync.emit(LibrarySyncStatus.running);
    await Future<void>.delayed(Duration.zero);
    expect(reads, 1, reason: 'a starting sync is not a completion');
    sync.emit(LibrarySyncStatus.failed);
    await Future<void>.delayed(Duration.zero);
    expect(reads, 1, reason: 'a failed sync is not a success');

    sync.emit(LibrarySyncStatus.running);
    sync.emit(LibrarySyncStatus.succeeded);
    expect(await container.read(radioStationsProvider.future), [_renamed]);
    expect(reads, 2);
  });

  testWidgets('opening the Radio tab refetches server stations', (
    tester,
  ) async {
    var reads = 0;
    final container = _container([
      radioStationsProvider.overrideWith(
        (ref) async => ++reads == 1 ? const [_old] : const [_renamed],
      ),
    ]);
    await _pump(tester, container);
    await tester.pumpAndSettle();
    expect(reads, 1, reason: 'a cold open fetches once, not twice');
    expect(find.text('Old Name'), findsOneWidget);

    // Leave and reopen the tab: the provider already holds a value.
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, container);
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('New Name'), findsOneWidget);
  });

  testWidgets('previous stations stay visible while refetching and on error', (
    tester,
  ) async {
    var reads = 0;
    final second = Completer<List<InternetRadioStation>>();
    final container = _container([
      radioStationsProvider.overrideWith((ref) async {
        return ++reads == 1 ? const [_old] : await second.future;
      }),
    ]);
    await _pump(tester, container);
    await tester.pumpAndSettle();
    expect(find.text('Old Name'), findsOneWidget);

    container.invalidate(radioStationsProvider);
    await tester.pump();
    expect(container.read(radioStationsProvider).isLoading, isTrue);
    expect(find.text('Old Name'), findsOneWidget);
    expect(find.byType(ShimmerListPage), findsNothing);

    second.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(container.read(radioStationsProvider).hasError, isTrue);
    expect(find.text('Old Name'), findsOneWidget);
    expect(find.byType(ErrorState), findsNothing);
  });
}
