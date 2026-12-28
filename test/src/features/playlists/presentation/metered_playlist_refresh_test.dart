// #1610: on a metered link a playlist list the user asks for arrives, and the
// permission for it ends with that request. Real loopback HTTP server, API
// client, controller, coordinator, planner, engine and database; only the
// link's cost is set.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/reachability_fakes.dart';
import '../../../../helpers/test_database.dart';

class _Repository extends ServerConfigRepository {
  new(super._database) : super(credentials: FakeSyncCredentialStore());

  Future<void> Function()? beforeRead;

  @override
  Future<ServerConfigModel?> getActiveServer() async {
    await beforeRead?.call();
    return await super.getActiveServer();
  }
}

class _Fixture {
  final requests = <String>[];

  /// Ids of the getPlaylist requests.
  final loaded = <String>[];
  Map<String, String> playlists = {'old': 'Old'};
  int songCount = 0;

  /// Endpoints the server answers with an error.
  final failing = <String>{};

  /// Endpoints whose answer waits for the completer.
  final held = <String, Completer<void>>{};
  late ProviderContainer container;
  late final NavisDatabase db;
  late final _Repository repository;
  late final SubsonicApiClient api;

  int count(String endpoint) => requests.where((r) => r == endpoint).length;

  Map<String, int> get counts => {
    for (final endpoint in requests.toSet().toList()..sort())
      endpoint: count(endpoint),
  };

  LibrarySyncController get controller =>
      container.read(librarySyncControllerProvider.notifier);

  LibrarySyncEngine get engine => container.read(librarySyncEngineProvider)!;

  /// A new app process over the same database and server, on this link.
  void start({
    bool metered = true,
    bool backgroundUnmeteredOnly = true,
    bool offline = false,
  }) {
    final network = offline
        ? NetworkType.offline
        : metered
        ? NetworkType.cellular
        : NetworkType.wifi;
    final next = ProviderContainer(
      retry: navisProviderRetry,
      overrides: [
        ...withTestDatabase(db),
        serverConfigRepositoryProvider.overrideWithValue(repository),
        subsonicApiProvider.overrideWithValue(api),
        syncIntervalMinutesProvider.overrideWithValue(0),
        networkTypeProvider.overrideWithValue(network),
        syncNetworkPolicyProvider.overrideWithValue(
          resolveSyncNetworkPolicy(
            networkType: network,
            nativeMetered: metered,
            backgroundSyncUnmeteredOnly: backgroundUnmeteredOnly,
          ),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
      ],
    );
    addTearDown(next.dispose);
    container = next;
  }

  void restart({bool metered = true, bool backgroundUnmeteredOnly = true}) {
    container.dispose();
    start(metered: metered, backgroundUnmeteredOnly: backgroundUnmeteredOnly);
    requests.clear();
    loaded.clear();
  }

  Future<Set<String>> storedNames() async => {
    for (final row in await db.playlistDao.getServerPlaylists(serverId: 1))
      row.name,
  };

  /// What opening Library > Playlists does.
  Future<void> openPage() async {
    container.listen(playlistSyncProvider, (_, _) {});
    await container.read(playlistSyncProvider.future);
  }

  /// The two lines of the tab's onRefresh (library_tabs.dart).
  Future<void> pull() async {
    container.invalidate(playlistSyncProvider);
    await container.read(playlistSyncProvider.future);
  }

  /// The next read of the saved password fails, as a busy keystore does.
  void failNextRead() => repository.beforeRead = () async {
    repository.beforeRead = null;
    throw const CredentialReadException();
  };

  Future<void> automatic({int passes = 3}) async {
    for (var i = 0; i < passes; i++) {
      await engine.requestSync(const LibrarySyncRequest.automatic());
    }
  }

  Future<void> openPlaylist(String id) =>
      controller.requestTarget(LibrarySyncTarget.playlist(id));

  Future<LibrarySyncWorkTableData?> work(LibrarySyncTarget target) =>
      db.librarySyncDao.getWork(
        serverId: 1,
        kind: LibrarySyncPlanKind.targetedHydration.name,
        entityId: librarySyncTargetWorkKey(target),
      );

  Future<LibrarySyncWorkTableData?> headersWork() =>
      work(const LibrarySyncTarget.playlistHeaders());

  Future<void> setWork(LibrarySyncTarget target, String assignment) async {
    final row = (await work(target))!;
    await db.customStatement(
      'UPDATE library_sync_work SET $assignment WHERE id = ${row.id}',
    );
  }

  /// Waits for requests nobody awaits.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue, reason: '$requests');
  }

  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 500));
}

Future<_Fixture> _open({
  bool metered = true,
  bool backgroundUnmeteredOnly = true,
}) async {
  final f = _Fixture();
  final server = await HttpServer.bind('127.0.0.1', 0);
  addTearDown(() => server.close(force: true));
  server.listen((r) async {
    final endpoint = r.uri.pathSegments.last.replaceAll('.view', '');
    final query = r.uri.queryParameters;
    // The capability check after sign-in is not part of any sync.
    if (endpoint != 'getOpenSubsonicExtensions') f.requests.add(endpoint);
    if (endpoint == 'getPlaylist') f.loaded.add(query['id']!);
    await f.held[endpoint]?.future;
    final id = query['playlistId'];
    final name = query['name'];
    if (endpoint == 'updatePlaylist' && id != null && name != null) {
      f.playlists[id] = name;
    }
    if (endpoint == 'createPlaylist') f.playlists['created'] = name!;
    if (endpoint == 'deletePlaylist') f.playlists.remove(query['id']);
    Map<String, Object?> header(String id) => {
      'id': id,
      'name': f.playlists[id],
      'songCount': f.songCount,
      'duration': 0,
    };
    final node = switch (endpoint) {
      'getIndexes' => {
        'indexes': {
          'lastModified': 1,
          'ignoredArticles': '',
          'index': <Object>[],
        },
      },
      'getAlbumList2' => {
        'albumList2': {'album': <Object>[]},
      },
      'getStarred2' => {'starred2': <String, Object?>{}},
      'getPlaylists' => {
        'playlists': {
          'playlist': [for (final id in f.playlists.keys) header(id)],
        },
      },
      'createPlaylist' => {'playlist': header('created')},
      'getPlaylist' => {
        'playlist': {
          ...header(query['id']!),
          'entry': [
            for (var i = 0; i < f.songCount; i++)
              {'id': 's$i', 'title': 'S$i', 'isDir': false},
          ],
        },
      },
      _ => <String, Object?>{},
    };
    r.response.headers.contentType = ContentType.json;
    r.response.write(
      jsonEncode({
        'subsonic-response': f.failing.contains(endpoint)
            ? {
                'status': 'failed',
                'version': '1.16.1',
                'error': {'code': 0, 'message': 'fixture error'},
              }
            : {'status': 'ok', 'version': '1.16.1', ...node},
      }),
    );
    r.response.close().ignore();
  });
  final url = 'http://127.0.0.1:${server.port}';
  f.api = SubsonicApiClient(
    idKey: '',
    baseUrl: url,
    authConfig: const SubsonicAuthConfig(
      username: 'fixture',
      password: 'fixture',
      apiVersion: '1.16.1',
    ),
  );
  addTearDown(f.api.close);
  f.db = createTestDatabase();
  addTearDown(f.db.close);
  f.repository = _Repository(f.db);
  await f.repository.save(
    ServerConfigModel(
      url: url,
      username: 'fixture',
      password: 'fixture',
      apiVersion: '1.16.1',
      lastSynced: DateTime.now(),
    ),
  );
  f.start(metered: metered, backgroundUnmeteredOnly: backgroundUnmeteredOnly);
  return f;
}

void main() {
  // The controller needs a binding; its fake HTTP client would answer 400.
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('metered, explicit refresh', () {
    test('pull to refresh on Playlists asks for the list', () async {
      final f = await _open();
      await f.openPage();
      f.requests.clear();
      f.playlists['new'] = 'Made on the server';

      await f.pull();

      expect(f.requests, ['getPlaylists']);
      expect(await f.storedNames(), {'Old', 'Made on the server'});
    });

    test('Sync Library Now asks for the list and nothing heavy', () async {
      final f = await _open();

      final result = await f.container
          .read(librarySyncControllerProvider.notifier)
          .syncNow();

      expect(result.status, LibrarySyncStatus.succeeded);
      expect(f.count('getStarred2'), 0);
      expect(f.count('getPlaylists'), 1, reason: '${f.requests}');
      expect(await f.storedNames(), {'Old'});
    });

    // Ctrl/Cmd+R runs syncNow (#1693).
    for (final metered in [false, true]) {
      test('Refresh Library takes up a rename made on the server, '
          'metered: $metered', () async {
        final f = await _open(metered: metered);
        await f.openPage();
        await f.pull();
        expect(await f.storedNames(), {'Old'});
        f.playlists['old'] = 'Renamed';

        await f.container
            .read(librarySyncControllerProvider.notifier)
            .syncNow();

        expect(await f.storedNames(), {'Renamed'});
      });
    }

    test('a rename in Navis shows on the open Playlists page', () async {
      final f = await _open();
      await f.container
          .read(librarySyncControllerProvider.notifier)
          .syncNow(allowMeteredBroadOverride: true);
      expect(await f.storedNames(), {'Old'});
      await f.openPage();

      await f.container
          .read(playlistActionsProvider)
          .rename(
            (await f.db.playlistDao.getServerPlaylists(serverId: 1)).single,
            'New',
          );
      await f.container.read(playlistSyncProvider.future);

      expect(f.playlists, {'old': 'New'}, reason: 'the server took it');
      expect(await f.storedNames(), {'New'});
    });
  });

  group('must hold before and after the fix', () {
    for (final (name, metered, unmeteredOnly) in [
      ('Wi-Fi', false, true),
      ('metered, background sync allowed on metered links', true, false),
    ]) {
      test('$name: both paths ask for the playlists', () async {
        final f = await _open(
          metered: metered,
          backgroundUnmeteredOnly: unmeteredOnly,
        );
        await f.openPage();
        await f.pull();
        expect(f.requests, ['getPlaylists', 'getPlaylists']);
        f.requests.clear();

        await f.container
            .read(librarySyncControllerProvider.notifier)
            .syncNow();

        expect(f.count('getPlaylists'), 1);
        expect(f.count('getStarred2'), 1);
        expect(
          f.container.read(librarySyncControllerProvider).updatesAvailable,
          isFalse,
        );
      });
    }

    test('metered: Sync Using Mobile Data takes everything', () async {
      final f = await _open();
      await f.container
          .read(librarySyncControllerProvider.notifier)
          .syncUsingMobileData();
      expect(f.count('getPlaylists'), 1);
      expect(f.count('getStarred2'), 1);
      expect(
        f.container.read(librarySyncControllerProvider).updatesAvailable,
        isFalse,
      );
    });

    test('metered: only opening the page asks for nothing', () async {
      final f = await _open();
      await f.openPage();
      expect(f.requests, isEmpty);
    });

    for (final (name, metered) in [('metered', true), ('Wi-Fi', false)]) {
      test('$name: opening the page is no pull when the saved password could '
          'not be read at first', () async {
        final f = await _open(metered: metered);
        // The controller's own startup is over.
        f.controller;
        await f.quiet();
        f.requests.clear();
        f.failNextRead();

        await f.openPage();

        expect(f.repository.beforeRead, isNull);
        if (metered) expect(f.requests, isEmpty);
        // The page asked again by itself; on Wi-Fi that brings the list.
        expect(await f.storedNames(), metered ? isEmpty : {'Old'});
        f.playlists['new'] = 'New';
        f.failNextRead();
        await f.pull();
        expect(f.repository.beforeRead, isNull);
        expect(await f.storedNames(), {'Old', 'New'});
        await f.quiet();
      });
    }

    test('metered: automatic sync asks for no playlists, also after a page '
        'open left its request queued', () async {
      final f = await _open();
      final engine = f.container.read(librarySyncEngineProvider)!;
      const automatic = LibrarySyncRequest.automatic();
      await engine.requestSync(automatic);
      await f.openPage();
      final queued = await f.db.librarySyncDao.getWork(
        serverId: 1,
        kind: LibrarySyncPlanKind.targetedHydration.name,
        entityId: librarySyncTargetWorkKey(
          const LibrarySyncTarget.playlistHeaders(),
        ),
      );
      expect(queued?.status, 'queued');
      await engine.requestSync(automatic);
      await engine.requestSync(automatic);

      expect(f.requests, isNotEmpty);
      expect(f.requests.toSet(), {'getIndexes'});
    });

    for (final opened in [false, true]) {
      test('metered: automatic sync loads no contents of playlists that a '
          'refresh found changed (${opened ? 'opened before' : 'never opened'})', () async {
        final f = await _open();
        f.songCount = 2;
        final engine = f.container.read(librarySyncEngineProvider)!;
        const automatic = LibrarySyncRequest.automatic();
        await engine.requestSync(automatic);
        await f.openPage();
        if (opened) {
          f.container.listen(playlistDetailSyncProvider('old'), (_, _) {});
          await f.container.read(playlistDetailSyncProvider('old').future);
          expect(f.count('getPlaylist'), 1);
        }
        f.playlists['old'] = 'Changed on the server';
        await f.pull();
        await f.container
            .read(librarySyncControllerProvider.notifier)
            .syncNow();
        final rows = await f.db.librarySyncDao.getRunnableWork(
          serverId: 1,
          now: DateTime.now(),
          limit: 20,
        );
        printOnFailure(
          'queued: ${[for (final row in rows) '${row.entityId} ${row.workClass}']}',
        );
        f.requests.clear();

        for (var i = 0; i < 3; i++) {
          await engine.requestSync(automatic);
        }

        expect(f.requests.toSet().difference({'getIndexes'}), isEmpty);
      });
    }
  });

  group('50 changed playlists on a metered link', () {
    for (final opened in [false, true]) {
      test('${opened ? 'opened before' : 'never opened'}: the list is one '
          'request and no songs follow', () async {
        final f = await _open(metered: false);
        final ids = [for (var i = 0; i < 50; i++) 'p$i'];
        f.playlists = {for (final id in ids) id: id};
        f.songCount = 2;
        await f.controller.syncNow();
        // On Wi-Fi the sync loads the new playlists by itself (#1596).
        await (f.container.read(librarySyncEngineProvider)!
                as AdaptiveLibrarySyncCoordinator)
            .playlistLoads;
        f.requests.clear();
        if (opened) {
          for (final id in ids) {
            await f.openPlaylist(id);
          }
          expect(f.count('getPlaylist'), 50);
        }
        f.playlists = {for (final id in ids) id: 'Changed $id'};
        f.restart();
        await f.openPage();

        // Before #1610: nothing for the pull, getIndexes and getAlbumList2
        // for Sync Library Now, one getIndexes per automatic pass.
        await f.pull();
        expect(f.counts, {'getPlaylists': 1});
        f.requests.clear();
        await f.controller.syncNow();
        expect(f.counts, {
          'getAlbumList2': 1,
          'getIndexes': 1,
          'getPlaylists': 1,
        });
        // The changed playlists wait in the queue, without the priority or
        // class of an earlier visit: they would fill the window of 8 rows
        // every pass looks at and hide other waiting work.
        final queued = await f.db.librarySyncDao.getRunnableWork(
          serverId: 1,
          now: DateTime.now(),
          limit: 100,
        );
        final songs = queued.where((r) => r.entityId.startsWith('playlist:'));
        expect(songs, hasLength(50));
        expect(
          {for (final r in songs) (r.workClass, r.priority)},
          {('background', 30)},
        );
        f.requests.clear();
        await f.automatic(passes: 10);
        expect(f.counts, {'getIndexes': 10});
      });
    }
  });

  group('the permission ends with the request that had it', () {
    const headers = LibrarySyncTarget.playlistHeaders();

    test('refused while offline, then a restart on a metered link', () async {
      final f = await _open();
      f.container.dispose();
      f.start(offline: true);
      await f.openPage();
      await f.pull();
      expect(f.requests, isEmpty);
      expect((await f.headersWork())!.status, 'queued');

      f.restart();
      await f.automatic();

      expect(f.requests.toSet(), {'getIndexes'});
      expect((await f.headersWork())!.status, 'queued');
    });

    test('failed, then a restart on a metered link', () async {
      final f = await _open();
      f.failing.add('getPlaylists');
      await f.openPage();
      f.container.invalidate(playlistSyncProvider);
      await expectLater(
        f.container.read(playlistSyncProvider.future),
        throwsStateError,
      );
      expect((await f.headersWork())!.status, 'queued');
      f.failing.clear();

      f.restart();
      await f.automatic();

      expect(f.requests.toSet(), {'getIndexes'});
      expect((await f.headersWork())!.status, 'queued');
    });

    // The automatic request that waited for Wi-Fi is still waiting for it.
    for (final (name, end) in [
      (
        'failed',
        (_Fixture f) async {
          f.failing.add('getPlaylists');
          for (var i = 0; i < 5; i++) {
            await expectLater(f.pull(), throwsStateError);
          }
          f.failing.clear();
        },
      ),
      (
        'was cancelled while running',
        (_Fixture f) async {
          f.held['getPlaylists'] = Completer<void>();
          final pull = f.pull();
          await f.until(() => f.requests.contains('getPlaylists'));
          f.controller.cancelSync();
          f.held.remove('getPlaylists')!.complete();
          await pull;
        },
      ),
      (
        'was cancelled while it waited for an automatic pass',
        (_Fixture f) async {
          f.held['getIndexes'] = Completer<void>();
          final automatic = f.automatic(passes: 1);
          await f.until(() => f.requests.contains('getIndexes'));
          final pull = f.pull();
          await f.quiet();
          f.controller.cancelSync();
          f.held.remove('getIndexes')!.complete();
          await Future.wait([automatic, pull]);
          expect(f.count('getPlaylists'), 0);
        },
      ),
      (
        'was cancelled in Sync Library Now',
        (_Fixture f) async {
          f.held['getPlaylists'] = Completer<void>();
          final sync = f.controller.syncNow();
          await f.until(() => f.requests.contains('getPlaylists'));
          f.controller.cancelSync();
          f.held.remove('getPlaylists')!.complete();
          await sync;
        },
      ),
    ]) {
      test('a request that $name on a metered link leaves the automatic one '
          'waiting for Wi-Fi', () async {
        final f = await _open();
        await f.automatic();
        await f.openPage();
        expect((await f.headersWork())!.status, 'queued');
        f.requests.clear();

        await end(f);

        final work = (await f.headersWork())!;
        expect(
          (work.status, work.attemptCount, work.notBefore),
          ('queued', 0, null),
        );
        f.restart();
        await f.automatic();
        expect(f.count('getPlaylists'), 0);
        f.restart(metered: false);
        await f.automatic();
        expect(f.count('getPlaylists'), 1, reason: '${f.requests}');
      });
    }

    test('on Wi-Fi a cancelled request stays cancelled and a failed one waits '
        'before it is tried again', () async {
      final f = await _open(metered: false);
      await f.openPage();
      f.failing.add('getPlaylists');
      await expectLater(f.pull(), throwsStateError);
      final failed = (await f.headersWork())!;
      expect((failed.status, failed.attemptCount), ('failed', 1));
      expect(failed.notBefore, isNotNull);
      f.failing.clear();

      f.held['getPlaylists'] = Completer<void>();
      f.requests.clear();
      final pull = f.pull();
      await f.until(() => f.requests.contains('getPlaylists'));
      f.controller.cancelSync();
      f.held.remove('getPlaylists')!.complete();
      await pull;
      expect((await f.headersWork())!.status, 'cancelled');
      await f.quiet();
    });

    test('killed while running, then a restart on a metered link', () async {
      final f = await _open();
      await f.openPage();
      f.held['getPlaylists'] = Completer<void>();
      f.container.invalidate(playlistSyncProvider);
      final pull = f.container.read(playlistSyncProvider.future);
      await f.until(() => f.requests.contains('getPlaylists'));
      expect((await f.headersWork())!.status, 'running');
      f.held.remove('getPlaylists')!.complete();
      await pull;
      // As a killed process leaves it.
      await f.setWork(headers, "status = 'running'");

      f.restart();
      await f.automatic();

      expect(f.requests.toSet(), {'getIndexes'});
      expect((await f.headersWork())!.status, 'queued');
    });

    for (final status in ['queued', 'running', 'failed', 'completed']) {
      test('a $status request of an automatic pass: the pull asks once, the '
          'next automatic passes do not', () async {
        final f = await _open();
        await f.automatic();
        await f.openPage();
        await f.setWork(headers, "status = '$status'");
        f.requests.clear();

        await f.pull();
        expect(f.requests, ['getPlaylists']);
        f.requests.clear();
        await f.automatic();

        expect(f.requests.toSet(), {'getIndexes'});
      });

      test('a $status request of a pull: automatic passes ask for no '
          'playlists', () async {
        final f = await _open();
        await f.openPage();
        await f.pull();
        await f.setWork(headers, "status = '$status'");

        f.restart();
        await f.automatic();

        expect(f.requests.toSet(), {'getIndexes'});
      });
    }

    test('a pull while an automatic pass is running keeps its own', () async {
      final f = await _open();
      await f.openPage();
      f.held['getIndexes'] = Completer<void>();
      final automatic = f.automatic(passes: 1);
      await f.until(() => f.requests.contains('getIndexes'));
      final pull = f.pull();
      await f.quiet();
      f.held.remove('getIndexes')!.complete();
      await Future.wait([automatic, pull]);

      expect(f.counts, {'getIndexes': 1, 'getPlaylists': 1});
    });

    test('an automatic pass while a pull is running gets nothing from it, and '
        'still runs', () async {
      final f = await _open();
      await f.openPage();
      f.held['getPlaylists'] = Completer<void>();
      final pull = f.pull();
      await f.until(() => f.requests.contains('getPlaylists'));
      final automatic = f.automatic(passes: 1);
      await f.quiet();
      f.held.remove('getPlaylists')!.complete();
      await Future.wait([pull, automatic]);
      await f.automatic();

      expect(f.count('getPlaylists'), 1);
      expect(f.count('getIndexes'), greaterThan(0));
      expect(f.requests.toSet(), {'getPlaylists', 'getIndexes'});
    });

    test('Sync Library Now during an automatic pass runs after it with its own '
        'permission', () async {
      final f = await _open();
      f.held['getIndexes'] = Completer<void>();
      final automatic = f.controller.syncIfStale();
      final sync = f.controller.syncNow();
      await f.quiet();
      f.held.remove('getIndexes')!.complete();
      await Future.wait([automatic, sync]);

      expect(f.count('getPlaylists'), 1, reason: '${f.requests}');
      expect(f.count('getStarred2'), 0);
      f.requests.clear();
      await f.automatic();
      expect(f.requests.toSet().difference({'getIndexes'}), isEmpty);
    });

    test('a check for updates does not settle for the companion refresh of '
        'an automatic pass', () async {
      final f = await _open(metered: false);
      // The engine alone: the controller's startup runs would interleave.
      await f.engine.requestSync(const LibrarySyncRequest.checkForUpdates());
      // The liked songs are due, the playlist list is not.
      await f.setWork(const LibrarySyncTarget.starred(), 'updated_at = 0');
      await f.db.customStatement(
        'UPDATE library_sync_state SET last_checked_at = 0',
      );
      f.requests.clear();
      // Asked for as the automatic catalog check ends, before its companion
      // refresh has reached the network.
      // Hold the companion refresh at its own second session read, after the
      // automatic catalog check, and ask while it is held.
      var ended = false;
      var reads = 0;
      final reached = Completer<void>();
      final release = Completer<void>();
      f.repository.beforeRead = () async {
        if (!ended || ++reads != 2) return;
        reached.complete();
        await release.future;
      };
      final automatic = f.engine.requestSync(
        const LibrarySyncRequest.automatic(),
        onProgress: (progress) => ended |= !progress.isRunning,
      );
      await reached.future;
      final manual = f.engine.requestSync(
        const LibrarySyncRequest.checkForUpdates(),
      );
      await f.quiet();
      release.complete();
      await Future.wait([automatic, manual]);

      expect(f.count('getStarred2'), greaterThan(0));
      expect(f.count('getPlaylists'), 1, reason: '${f.requests}');
    });

    test('an automatic pass joining the companion refresh of Sync Library Now '
        'adds nothing', () async {
      final f = await _open();
      f.held['getPlaylists'] = Completer<void>();
      final manual = f.engine.requestSync(
        const LibrarySyncRequest.checkForUpdates(),
      );
      await f.until(() => f.requests.contains('getPlaylists'));
      final automatic = f.engine.requestSync(
        const LibrarySyncRequest.automatic(),
      );
      await f.quiet();
      f.held.remove('getPlaylists')!.complete();
      await Future.wait([manual, automatic]);
      await f.automatic();

      expect(f.count('getPlaylists'), 1);
      expect(f.count('getStarred2'), 0);
    });

    test('rows an earlier version left as interactive', () async {
      final f = await _open(metered: false);
      f.playlists = {'done': 'done', 'waiting': 'waiting', 'broken': 'broken'};
      f.songCount = 2;
      await f.controller.syncNow();
      await (f.container.read(librarySyncEngineProvider)!
              as AdaptiveLibrarySyncCoordinator)
          .playlistLoads;
      for (final id in f.playlists.keys.toList()) {
        await f.openPlaylist(id);
      }
      await f.setWork(
        const LibrarySyncTarget.playlist('waiting'),
        "status = 'queued'",
      );
      await f.setWork(
        const LibrarySyncTarget.playlist('broken'),
        "status = 'failed', not_before = 4102444800",
      );
      f.playlists = {for (final id in f.playlists.keys) id: 'Changed $id'};
      f.restart();
      await f.openPage();

      await f.pull();
      await f.automatic(passes: 10);

      // Unfinished rows were loaded on a metered link before #1610 too, the
      // failed one after its backoff; the changed list ends that backoff. A
      // finished one is not loaded.
      expect(f.loaded..sort(), ['broken', 'waiting']);
    });
  });

  group("the user's own edits, with the Playlists page never opened", () {
    for (final (name, edit, stored) in [
      (
        'create',
        (PlaylistActions a, PlaylistsTableData _) =>
            a.create('Mine', const [], onServer: true),
        {'Old', 'Mine'},
      ),
      (
        'rename',
        (PlaylistActions a, PlaylistsTableData p) => a.rename(p, 'Renamed'),
        {'Renamed'},
      ),
      (
        'delete',
        (PlaylistActions a, PlaylistsTableData p) => a.delete(p),
        <String>{},
      ),
    ]) {
      test('$name brings the list on a metered link', () async {
        final f = await _open();
        await f.controller.syncNow();
        expect(await f.storedNames(), {'Old'});
        f.requests.clear();

        await edit(
          f.container.read(playlistActionsProvider),
          (await f.db.playlistDao.getServerPlaylists(serverId: 1)).single,
        );
        await f.until(() => f.requests.contains('getPlaylists'));
        await f.quiet();

        expect(f.count('getPlaylists'), 1);
        expect(await f.storedNames(), stored);
      });
    }

    test(
      'an edit while the page is covered asks once it shows again',
      () async {
        final f = await _open();
        await f.controller.syncNow();
        final page = f.container.listen(playlistSyncProvider, (_, _) {});
        await f.container.read(playlistSyncProvider.future);
        page.pause();
        f.requests.clear();

        await f.container
            .read(playlistActionsProvider)
            .rename(
              (await f.db.playlistDao.getServerPlaylists(serverId: 1)).single,
              'New',
            );
        page.resume();
        await f.container.read(playlistSyncProvider.future);
        await f.quiet();

        expect(f.count('getPlaylists'), 1, reason: '${f.requests}');
        expect(await f.storedNames(), {'New'});
      },
    );
  });

  group('after signing in again', () {
    for (final failing in [false, true]) {
      test('the check asks for the playlists once'
          '${failing ? ', also when the catalog check fails' : ''}', () async {
        final f = await _open();
        if (failing) f.failing.add('getIndexes');
        f.container.listen(serverConfigStateProvider, (_, _) {});
        await f.quiet();
        f.requests.clear();

        f.controller.catchUpAfterSignIn();
        await f.until(() => f.requests.contains('getPlaylists'));
        await f.controller.waitForActiveCatalogSync();
        await f.quiet();
        await f.controller.syncIfStale();
        await f.automatic();

        expect(f.count('getPlaylists'), 1, reason: '${f.requests}');
        expect(f.count('getStarred2'), 0);
        expect(f.count('getPlaylist'), 0);
      });
    }
  });

  test('a server without scan status or extensions', () async {
    final f = await _open();
    f.failing.addAll(['getScanStatus', 'getOpenSubsonicExtensions']);
    await f.openPage();
    f.playlists['new'] = 'Made on the server';

    await f.pull();
    expect(await f.storedNames(), {'Old', 'Made on the server'});
    f.requests.clear();
    await f.controller.syncNow();

    expect(f.count('getPlaylists'), 1, reason: '${f.requests}');
  });
}
