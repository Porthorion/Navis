import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/stub_library_sync_engine.dart';
import '../../../../helpers/test_database.dart';

// #872: a manual "Sync now" while on the outside address, on Wi-Fi, with a
// home address configured looks for home first (bounded), then syncs on
// whatever is active. Automatic syncs never wait for it.

class _Reachability extends ServerReachabilityController {
  _Reachability(this.log, this.onRecheck);
  final List<String> log;
  final Future<void> Function() onRecheck;
  final dwells = <Duration?>[];

  @override
  ServerReachabilityState build() =>
      const ServerReachabilityState(status: ServerReachabilityStatus.online);

  @override
  Future<void> recheckHome({Duration? dwell}) async {
    dwells.add(dwell);
    log.add('recheck');
    await onRecheck();
  }
}

final _succeeded = LibrarySyncState(
  status: LibrarySyncStatus.succeeded,
  stage: LibrarySyncStage.completed,
  completedAt: DateTime.utc(2026, 8, 4),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> log;
  late _Reachability reachability;

  Future<ProviderContainer> build_({
    NetworkType network = NetworkType.wifi,
    bool withHome = true,
    Future<void> Function()? onRecheck,
    Duration cap = const Duration(milliseconds: 100),
    Duration cooldown = const Duration(seconds: 30),
  }) async {
    log = [];
    final database = createTestDatabase();
    addTearDown(database.close);
    await database.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://music.example.com',
        username: 'alice',
        apiVersion: '1.16.1',
        isAuthenticated: const Value(true),
        lastSynced: Value(DateTime.now().subtract(const Duration(days: 1))),
      ),
    );
    final saved = (await database.serverDao.getActiveServer())!;
    final config = ServerConfigModel(
      id: saved.id,
      url: saved.url,
      alternateUrl: withHome ? 'http://192.168.1.20:4533' : null,
      alternateIsInternal: true,
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
      lastSynced: saved.lastSynced,
    );
    reachability = _Reachability(log, onRecheck ?? () async {});
    final container = ProviderContainer(
      overrides: [
        syncIntervalMinutesProvider.overrideWithValue(0),
        navisDatabaseProvider.overrideWithValue(database),
        serverConfigStateProvider.overrideWithValue(AsyncData(config)),
        networkTypeProvider.overrideWithValue(network),
        librarySyncHomeCheckCapProvider.overrideWithValue(cap),
        librarySyncHomeCheckCooldownProvider.overrideWithValue(cooldown),
        serverReachabilityControllerProvider.overrideWith(() => reachability),
        librarySyncEngineProvider.overrideWithValue(
          StubLibrarySyncEngine((request, {onProgress}) async {
            log.add('sync');
            return _succeeded;
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(activeServerAddressProvider, (_, _) {});
    container.listen(serverReachabilityControllerProvider, (_, _) {});
    return container;
  }

  Future<void> syncNow(ProviderContainer container) async {
    await container.read(librarySyncControllerProvider.notifier).syncNow();
    await pumpEventQueue();
  }

  test('outside on Wi-Fi: home is checked first (dwell 0), then the sync '
      'runs', () async {
    final container = await build_(
      onRecheck: () async {
        // The check finds home and the active address moves before the sync.
        container_
            .read(activeServerAddressProvider.notifier)
            .use(ServerAddressRole.internal);
      },
    );
    container_ = container;
    await syncNow(container);
    expect(log.take(2), ['recheck', 'sync']);
    expect(reachability.dwells, [Duration.zero]);
    expect(
      container.read(activeServerAddressProvider),
      ServerAddressRole.internal,
    );
  });

  test('home unreachable and slow: the sync starts within the cap', () async {
    final container = await build_(
      onRecheck: () => Completer<void>().future,
      cap: const Duration(milliseconds: 100),
    );
    final watch = Stopwatch()..start();
    await syncNow(container);
    expect(log.take(2), ['recheck', 'sync']);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('a failing home check never fails the sync', () async {
    final container = await build_(
      onRecheck: () async => throw StateError('x'),
    );
    await syncNow(container);
    expect(log.take(2), ['recheck', 'sync']);
  });

  int rechecks() => log.where((entry) => entry == 'recheck').length;

  test('a home check that stayed outside is not repeated within the '
      'cooldown', () async {
    final container = await build_();
    await syncNow(container);
    await syncNow(container);
    expect(rechecks(), 1);
    expect(log, contains('sync'));
  });

  test('after the cooldown the home check runs again', () async {
    final container = await build_(cooldown: const Duration(milliseconds: 50));
    await syncNow(container);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await syncNow(container);
    expect(rechecks(), 2);
  });

  test('concurrent manual syncs share one home check', () async {
    final release = Completer<void>();
    final container = await build_(
      onRecheck: () => release.future,
      cap: const Duration(seconds: 5),
    );
    final notifier = container.read(librarySyncControllerProvider.notifier);
    final first = notifier.syncNow();
    final second = notifier.syncNow();
    await pumpEventQueue();
    release.complete();
    await Future.wait([first, second]);
    expect(rechecks(), 1);
  });

  test('disposal while waiting for the home check reports cancelled, not '
      'idle', () async {
    final homeCheck = Completer<void>();
    final container = await build_(
      onRecheck: () => homeCheck.future,
      // Long, so it cannot run out before the disposal on a busy PC.
      cap: const Duration(seconds: 30),
    );
    final pending = container
        .read(librarySyncControllerProvider.notifier)
        .syncNow();
    await pumpEventQueue();
    container.dispose();
    homeCheck.complete();
    expect((await pending).status, LibrarySyncStatus.cancelled);
  });

  test('cellular: home is not probed', () async {
    final container = await build_(network: NetworkType.cellular);
    await syncNow(container);
    expect(log, isNot(contains('recheck')));
    expect(log, isNotEmpty);
  });

  test('already at home: no home check', () async {
    final container = await build_();
    container
        .read(activeServerAddressProvider.notifier)
        .use(ServerAddressRole.internal);
    await syncNow(container);
    expect(log, isNot(contains('recheck')));
    expect(log, isNotEmpty);
  });

  test('no second address: no home check', () async {
    final container = await build_(withHome: false);
    await syncNow(container);
    expect(log, isNot(contains('recheck')));
    expect(log, isNotEmpty);
  });
}

late ProviderContainer container_;
