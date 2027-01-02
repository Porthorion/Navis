// #1596: after a library reset and rebuild, every server playlist has its
// songs on the device again. Real loopback HTTP server, API client, controller,
// coordinator, planner, engine and database.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'dart:ui' show AppLifecycleState;

import 'package:drift/drift.dart'
    show DatabaseConnection, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/api/sync_request_scope.dart';
import 'package:navis/src/database/daos/library_sync_dao.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/data/library_sync_execution_bootstrap.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/damaged_database_fakes.dart';
import '../../../../helpers/fake_playback_handler.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/reachability_fakes.dart';
import '../../../../helpers/test_database.dart';

const _songs = 20;

const _kept = 5;

List<String> _ids(int from, int to) => [for (var i = from; i < to; i++) 's$i'];

/// A playlist the server answers with more than the 64 MiB an unmetered load
/// may be: 65 MiB of blanks, so nothing that size is built.
const _overLimitSongs = 130000;
List<String> _overLimit() => List.filled(_overLimitSongs, 's0');

class _Fixture {
  new() : requests = [], loaded = [], writes = [];

  /// The same server and database; only the container differs.
  new _over(_Fixture other)
    : requests = other.requests,
      loaded = other.loaded,
      writes = other.writes {
    db = other.db;
    api = other.api;
    repository = other.repository;
  }

  final List<String> requests;
  final List<String> loaded;

  /// Playlist writes the server received, as raw queries.
  final List<Uri> writes;
  List<String> catalog = _ids(0, _songs);
  Map<String, List<String>> playlists = {'p': _ids(0, _songs)};
  bool sendsSongCount = true;

  /// Header values only getPlaylists sends, as some servers' two answers do.
  Map<String, Object?> listOnly = const {};

  /// The next getPlaylist answer waits for this.
  Completer<void>? hold;
  Completer<void> held = Completer<void>();

  /// Runs as each request is received.
  void Function(String endpoint)? onRequest;

  /// The server is already known to be unreachable when the app starts.
  bool serverOffline = false;
  _Player? player;

  /// Runs as each getPlaylist is received.
  void Function(String id)? onLoad;

  /// Playlists whose answer is a server error, or has no playlist in it.
  final broken = <String>{};
  final unreadable = <String>{};
  final names = <String, String>{};

  /// getPlaylist gets no answer at all.
  bool dead = false;

  /// Playlists whose getPlaylist alone gets no answer.
  final mute = <String>{};
  int interval = 60;
  bool? loadingAtReset;

  /// The 2.0 cache renewal: required, or still being decided (null).
  bool? renewal = false;
  final decision = Completer<bool>();
  late final SubsonicApiClient api;
  late ServerConfigRepository repository;
  late ProviderContainer container;
  late final NavisDatabase db;

  LibrarySyncController get controller =>
      container.read(librarySyncControllerProvider.notifier);

  Map<String, Object?> _song(String id) => {
    'id': id,
    'title': 'Song $id',
    'isDir': false,
    'album': 'Album',
    'albumId': 'al',
    'artist': 'Artist',
    'artistId': 'ar',
    'duration': 100,
    'track': int.parse(id.substring(1)) + 1,
  };

  Map<String, Object?> _header(String id) => {
    'id': id,
    'name': names[id] ?? 'List $id',
    'owner': 'fixture',
    if (sendsSongCount) 'songCount': playlists[id]!.length,
    'duration': 100 * playlists[id]!.length,
  };

  Map<String, Object?> get _album => {
    'id': 'al',
    'name': 'Album',
    'artist': 'Artist',
    'artistId': 'ar',
    'songCount': catalog.length,
    'duration': 100 * catalog.length,
    'created': '2026-01-01T00:00:00Z',
  };

  Map<String, Object?> get _artist => {
    'id': 'ar',
    'name': 'Artist',
    'albumCount': 1,
  };

  Map<String, Object?> answer(Uri uri) {
    final endpoint = uri.pathSegments.last.replaceAll('.view', '');
    final query = uri.queryParameters;
    requests.add(endpoint);
    onRequest?.call(endpoint);
    final first =
        (query['offset'] ?? query['songOffset'] ?? '0') == '0' &&
        (query['albumOffset'] ?? '0') == '0';
    Map<String, Object?> index(String key) => {
      key: {
        'lastModified': 1,
        'ignoredArticles': '',
        'index': [
          {
            'name': 'A',
            'artist': [_artist],
          },
        ],
      },
    };
    switch (endpoint) {
      case 'getIndexes':
        return index('indexes');
      case 'getArtists':
        return index('artists');
      case 'getArtist':
        return {
          'artist': {
            ..._artist,
            'album': [_album],
          },
        };
      case 'getAlbum':
        return {
          'album': {
            ..._album,
            'song': [for (final id in catalog) _song(id)],
          },
        };
      case 'getAlbumList2':
        return {
          'albumList2': {
            'album': [if (first) _album],
          },
        };
      case 'search3':
        return {
          'searchResult3': {
            'song': [
              if (first)
                for (final id in catalog) _song(id),
            ],
          },
        };
      case 'getStarred2':
        return {'starred2': <String, Object?>{}};
      case 'getPlaylists':
        return {
          'playlists': {
            'playlist': [
              for (final id in playlists.keys) {..._header(id), ...listOnly},
            ],
          },
        };
      case 'getPlaylist':
        final id = query['id']!;
        loaded.add(id);
        onLoad?.call(id);
        if (broken.contains(id)) {
          return {
            'status': 'failed',
            'error': {'code': 0, 'message': 'broken'},
          };
        }
        if (unreadable.contains(id)) return const {};
        return {
          'playlist': {
            ..._header(id),
            'entry': [for (final song in playlists[id]!) _song(song)],
          },
        };
      case 'createPlaylist':
        writes.add(uri);
        playlists[query['playlistId']!] = [
          ...uri.queryParametersAll['songId'] ?? const <String>[],
        ];
      case 'updatePlaylist':
        writes.add(uri);
        if (query['name'] != null) names[query['playlistId']!] = query['name']!;
        final list = playlists[query['playlistId']!]!;
        final remove = query['songIndexToRemove'];
        if (remove != null) list.removeAt(int.parse(remove));
        list.addAll(uri.queryParametersAll['songIdToAdd'] ?? const <String>[]);
    }
    return const {};
  }

  Future<List<String>> stored([String id = 'p']) async => [
    for (final song in await db.playlistDao.watchPlaylistSongs(id).first)
      song.id,
  ];

  Future<LibrarySyncWorkTableData?> work([String id = 'p']) =>
      db.librarySyncDao.getWork(
        serverId: 1,
        kind: LibrarySyncPlanKind.targetedHydration.name,
        entityId: librarySyncTargetWorkKey(LibrarySyncTarget.playlist(id)),
      );

  Future<void> openPlaylist([String id = 'p']) =>
      controller.requestTarget(LibrarySyncTarget.playlist(id));

  /// Waits for the playlists that load behind a sync.
  Future<void> drain() =>
      (container.read(librarySyncEngineProvider)!
              as AdaptiveLibrarySyncCoordinator)
          .playlistLoads;

  Future<void> repair() async {
    await controller.repairLibrary();
    await drain();
  }

  Future<void> sync() async {
    await controller.syncNow();
    await drain();
  }

  /// A second engine on the same database: what the app does after a kill,
  /// and, with [worker], the Android background worker.
  AdaptiveLibrarySyncCoordinator engine({
    bool Function()? playing,
    bool worker = false,
    ({NetworkType type, bool metered}) Function()? link,
    int? Function()? budget,
  }) => LibrarySyncExecutionBootstrap.createCoordinator(
    readClient: () => api,
    database: db,
    serverConfigRepository: repository,
    readSyncNetworkPolicy: () {
      final now = link?.call() ?? (type: NetworkType.wifi, metered: false);
      return resolveSyncNetworkPolicy(
        networkType: now.type,
        nativeMetered: now.metered,
        backgroundSyncUnmeteredOnly: true,
      );
    },
    readMeteredResponseBudgetBytes: budget,
    staleAfter: const Duration(hours: 1),
    initialNetworkType: NetworkType.wifi,
    readHasActivePlayback: playing ?? () => false,
    readIsForeground: () => !worker,
    executionOwnerKind: worker ? 'androidWorker' : 'foreground',
    isBackgroundExecution: worker,
  );

  /// Playlists p0, p1, ... queued and not loaded, as after a metered check.
  Future<void> queue(int count) async {
    playlists = {for (var i = 0; i < count; i++) 'p$i': _ids(0, 3)};
    final metered = await _open(metered: true, shared: this);
    await metered.controller.syncNow();
    await metered.drain();
    expect(loaded, isEmpty);
  }

  Future<void> age() => db.customStatement(
    'UPDATE library_sync_work SET updated_at = updated_at - 86400',
  );

  /// Clears what the reset clears (the app-update rebuild calls the same
  /// service) and rebuilds.
  Future<void> resetAndRebuild() async {
    await LibraryCacheResetService(database: db).reset();
    final result = await controller.resetCachesAndRebuildLibrary();
    expect(result.status, LibrarySyncStatus.succeeded);
    await drain();
  }

  /// The timer's check, once per elapsed interval.
  Future<void> automaticChecks(int count) async {
    for (var i = 0; i < count; i++) {
      final past = DateTime.now().toUtc().subtract(const Duration(hours: 2));
      await db.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: const Value(1),
          lastCheckedAt: Value(past),
          nextAutomaticCheckAt: Value(past),
        ),
      );
      await controller.syncIfStale();
      await drain();
    }
  }

  Future<void> queueFirstSongs() async {
    await db.customStatement(
      'INSERT OR REPLACE INTO play_queue (id, updated_at) VALUES (1, 0)',
    );
    for (var i = 0; i < _kept; i++) {
      await db.customStatement(
        'INSERT INTO play_queue_items (queue_id, song_id, sort_order) '
        "VALUES (1, 's$i', $i)",
      );
    }
  }
}

/// [shared] gives a second container, with its own network, on the same server
/// and database.
Future<_Fixture> _open({
  bool metered = false,
  _Fixture? shared,
  int interval = 60,
  _Player? player,
}) async {
  final f = shared == null ? _Fixture() : _Fixture._over(shared);
  f.interval = interval;
  f.player = player;
  if (shared != null) return _container(f, metered);
  final server = await HttpServer.bind('127.0.0.1', 0);
  addTearDown(() => server.close(force: true));
  server.listen((r) async {
    final node = f.answer(r.uri);
    if (r.uri.path.contains('getPlaylist.view') &&
        (f.dead || f.mute.contains(r.uri.queryParameters['id']))) {
      (await r.response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    final hold = f.hold;
    if (hold != null && r.uri.path.contains('getPlaylist.view')) {
      f.hold = null;
      f.held.complete();
      await hold.future;
    }
    r.response.headers.contentType = ContentType.json;
    if (r.uri.path.contains('getPlaylist.view') &&
        f.playlists[r.uri.queryParameters['id']]?.length == _overLimitSongs) {
      final blank = Uint8List(1024 * 1024)..fillRange(0, 1024 * 1024, 0x20);
      for (var i = 0; i < 65; i++) {
        r.response.add(blank);
      }
      r.response.close().ignore();
      return;
    }
    r.response.write(
      jsonEncode({
        'subsonic-response': {'status': 'ok', 'version': '1.16.1', ...node},
      }),
    );
    r.response.close().ignore();
  });
  final url = 'http://127.0.0.1:${server.port}';
  final api = SubsonicApiClient(
    idKey: '',
    baseUrl: url,
    authConfig: const SubsonicAuthConfig(
      username: 'fixture',
      password: 'fixture',
      apiVersion: '1.16.1',
    ),
  );
  addTearDown(api.close);
  f.api = api;
  // As createTestDatabase does: CI scans the log for drift's warning.
  final warned = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  f.db = _Database();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = warned;
  addTearDown(f.db.close);
  final repository = ServerConfigRepository(
    f.db,
    credentials: FakeSyncCredentialStore(),
  );
  await repository.save(
    ServerConfigModel(
      url: url,
      username: 'fixture',
      password: 'fixture',
      apiVersion: '1.16.1',
      lastSynced: DateTime.now(),
    ),
  );
  f.repository = repository;
  return _container(f, metered);
}

/// A real database that counts the looks for queued work, and can be marked
/// damaged while its queries still answer.
class _Database extends NavisDatabase {
  new()
    : super(
        DatabaseConnection(
          NativeDatabase.memory(setup: registerSearchFoldFunction),
          closeStreamsSynchronously: true,
        ),
      );

  final flag = ValueNotifier<DatabaseDamage?>(null);

  @override
  ValueListenable<DatabaseDamage?> get damage => flag;

  @override
  // The generated dao is a field; the spy replaces it.
  // ignore: overridden_fields
  late final _WorkDao librarySyncDao = _WorkDao(this);
}

class _WorkDao extends LibrarySyncDao {
  new(super.attachedDatabase);

  int looks = 0;

  @override
  Future<bool> hasWaitingPlaylistLoad(int serverId, {required DateTime now}) {
    looks++;
    return super.hasWaitingPlaylistLoad(serverId, now: now);
  }

  @override
  Future<List<LibrarySyncWorkTableData>> getRunnableWork({
    required int serverId,
    required DateTime now,
    int limit = 100,
  }) {
    looks++;
    return super.getRunnableWork(serverId: serverId, now: now, limit: limit);
  }
}

class _Reachability extends StaticReachabilityController {
  new(super._state);

  void to(ServerReachabilityStatus status) =>
      state = ServerReachabilityState(status: status);

  /// A rebuild erases only after the server has answered.
  @override
  Future<void> retryNow() async =>
      state = state.copyWith(lastOnlineAt: DateTime.now());
}

class _Player extends InertPlaybackHandler {
  final _changes = StreamController<PlaybackSnapshot>.broadcast();
  PlaybackSnapshot _now = const PlaybackSnapshot.idle();

  @override
  PlaybackSnapshot get snapshot => _now;

  @override
  Stream<PlaybackSnapshot> get snapshotStream => _changes.stream;

  void emit({required bool playing, int seconds = 0}) => _changes.add(
    _now = const PlaybackSnapshot.idle().copyWith(
      playing: playing,
      position: Duration(seconds: seconds),
    ),
  );
}

/// Answers with another active server once [switched], with no cancel and no
/// row of the first one removed.
class _SwitchingRepository extends ServerConfigRepository {
  new(super._database, this.first)
    : super(credentials: FakeSyncCredentialStore());

  final ServerConfigModel first;
  bool switched = false;

  @override
  Future<ServerConfigModel?> getActiveServer() async =>
      first.copyWith(id: switched ? 2 : 1);
}

/// Records whether playlists were still loading as the reset erased them.
class _ResetSpy extends LibraryCacheResetService {
  new({required super.database, required this.onReset});

  final void Function() onReset;

  @override
  Future<void> reset({int? renewalEpoch}) {
    onReset();
    return super.reset(renewalEpoch: renewalEpoch);
  }
}

Future<_Fixture> _container(_Fixture f, bool metered) async {
  final network = metered ? NetworkType.cellular : NetworkType.wifi;
  f.container = ProviderContainer(
    overrides: [
      ...withTestDatabase(f.db),
      // Without the artwork caches, which need the platform.
      libraryCacheResetServiceProvider.overrideWithValue(
        _ResetSpy(
          database: f.db,
          onReset: () => f.loadingAtReset = f.controller.isLoadingPlaylists,
        ),
      ),
      serverConfigRepositoryProvider.overrideWithValue(f.repository),
      subsonicApiProvider.overrideWithValue(f.api),
      syncIntervalMinutesProvider.overrideWithValue(f.interval),
      // Nor the 2.0 cache renewal, which holds the startup pass.
      cacheSystemUpgradeRequiredProvider.overrideWith((ref) => f.renewal),
      cacheSystemUpgradeNeededProvider.overrideWith((ref) => f.decision.future),
      // No sync-model repair of its own at startup.
      requiredLibrarySyncModelVersionProvider.overrideWithValue(null),
      networkTypeProvider.overrideWithValue(network),
      syncNetworkPolicyProvider.overrideWithValue(
        resolveSyncNetworkPolicy(
          networkType: network,
          nativeMetered: metered,
          backgroundSyncUnmeteredOnly: true,
        ),
      ),
      serverReachabilityControllerProvider.overrideWith(
        () => _Reachability(
          ServerReachabilityState(
            status: f.serverOffline
                ? ServerReachabilityStatus.offline
                : ServerReachabilityStatus.online,
          ),
        ),
      ),
      if (f.player != null) audioHandlerProvider.overrideWithValue(f.player),
    ],
  );
  addTearDown(f.container.dispose);
  // The controller's own startup pass ends before its container does.
  addTearDown(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  f.container.listen(serverConfigStateProvider, (_, _) {});
  while (f.container.read(serverConfigStateProvider).value == null) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return f;
}

/// A library with the whole playlist on the device, then the reset.
Future<_Fixture> _afterReset({bool sendsSongCount = true}) async {
  final f = await _open();
  f.sendsSongCount = sendsSongCount;
  await f.repair();
  await f.openPlaylist();
  expect(await f.stored(), _ids(0, _songs));
  await f.queueFirstSongs();
  f.loaded.clear();
  await f.resetAndRebuild();
  expect(
    await f.db.libraryDao.getSongsByIds(_ids(0, _songs)),
    hasLength(_songs),
    reason: 'the catalog itself is back',
  );
  return f;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('the rebuild or the next automatic checks fill the playlist', () async {
    final f = await _afterReset();
    final row = (await f.db.playlistDao.getServerPlaylists(serverId: 1)).single;
    expect(row.songCount, _songs);
    printOnFailure('after rebuild: ${await f.stored()} ${await f.work()}');
    await f.automaticChecks(3);
    printOnFailure('requests: ${f.requests}');
    printOnFailure('after checks: ${await f.work()}');
    expect(await f.stored(), _ids(0, _songs));
  });

  test('the same on a server that sends no song count', () async {
    final f = await _afterReset(sendsSongCount: false);
    printOnFailure('after rebuild: ${await f.stored()} ${await f.work()}');
    await f.automaticChecks(3);
    expect(await f.stored(), _ids(0, _songs));
  });

  test('songs added to a playlist on the server arrive', () async {
    final f = await _open();
    f.playlists['p'] = _ids(0, 10);
    await f.repair();
    await f.openPlaylist();
    expect(await f.stored(), _ids(0, 10));
    f.playlists['p'] = _ids(0, _songs);
    await f.sync();
    printOnFailure('${await f.work()}');
    await f.automaticChecks(3);
    expect(await f.stored(), _ids(0, _songs));
  });

  test('songs that left the server and came back are in it again', () async {
    final f = await _open();
    await f.repair();
    await f.openPlaylist();
    f
      ..catalog = _ids(0, 15)
      ..playlists['p'] = _ids(0, 15);
    await f.repair();
    printOnFailure('gone: ${await f.stored()}');
    f
      ..catalog = _ids(0, _songs)
      ..playlists['p'] = _ids(0, _songs);
    await f.repair();
    printOnFailure('back: ${await f.stored()}');
    await f.automaticChecks(3);
    expect(await f.stored(), _ids(0, _songs));
  });

  test('CONTROL Repair Library alone removes nothing', () async {
    final f = await _open();
    await f.repair();
    await f.openPlaylist();
    await f.repair();
    expect(await f.stored(), _ids(0, _songs));
  });

  group('edits of a partial playlist never shorten it on the server', () {
    Future<(_Fixture, PlaylistActions, PlaylistsTableData)> partial() async {
      final f = await _afterReset();
      await f.db.customStatement(
        'DELETE FROM playlist_songs WHERE sort_order >= $_kept',
      );
      expect(await f.stored(), _ids(0, _kept));
      f.writes.clear();
      return (
        f,
        f.container.read(playlistActionsProvider),
        (await f.db.playlistDao.getServerPlaylists(serverId: 1)).single,
      );
    }

    test('add', () async {
      final (f, actions, row) = await partial();
      f.catalog = _ids(0, _songs + 1);
      await actions.addSongs(row, ['s20']);
      expect(f.playlists['p'], _ids(0, _songs + 1));
    });

    test('remove', () async {
      final (f, actions, row) = await partial();
      await actions.removeAt(row, songId: 's2', occurrence: 0, copies: 1);
      expect(f.playlists['p'], _ids(0, _songs)..removeAt(2));
    });

    test('reorder is refused, nothing is written', () async {
      final (f, actions, row) = await partial();
      await expectLater(
        actions.reorder(row, await f.stored(), 0, 2),
        throwsA(isA<PlaylistChangedException>()),
      );
      expect(f.writes, isEmpty);
      expect(f.playlists['p'], _ids(0, _songs));
    });

    test('rename', () async {
      final (f, actions, row) = await partial();
      await actions.rename(row, 'New');
      expect(f.playlists['p'], _ids(0, _songs));
    });
  });

  test('metered: checks and Sync Library Now load no playlist songs', () async {
    final f = await _open(metered: true);
    f.playlists['q'] = _ids(0, 3);
    await f.sync();
    expect((await f.work())?.status, 'queued');
    await f.automaticChecks(3);
    await f.sync();
    expect(f.loaded, isEmpty);
    expect((await f.work())?.status, 'queued');
    expect((await f.work('q'))?.status, 'queued');
  });

  test('no song count, contents last stored by background work', () async {
    final f = await _open();
    f.sendsSongCount = false;
    await f.repair();
    // Never opened: the drain stored them.
    expect(await f.stored(), _ids(0, _songs));
    expect((await f.work())?.checkpointJson, contains('evidenceVersion'));
    await f.queueFirstSongs();
    f.loaded.clear();
    await f.resetAndRebuild();
    printOnFailure('after rebuild: ${await f.stored()} ${await f.work()}');
    await f.automaticChecks(3);
    expect(await f.stored(), _ids(0, _songs));
  });

  test('50 playlists: each is loaded once, none again', () async {
    final f = await _open();
    f.playlists = {for (var i = 0; i < 50; i++) 'p$i': _ids(0, 3 + i % 5)};
    final watch = Stopwatch()..start();
    await f.repair();
    printOnFailure('repair: ${watch.elapsedMilliseconds} ms ${f.loaded}');
    await f.automaticChecks(3);
    await f.sync();
    await f.sync();
    expect(f.loaded, unorderedEquals(f.playlists.keys));
  });

  test('emptied and deleted on the server', () async {
    final f = await _open();
    f.playlists['q'] = _ids(0, 3);
    await f.repair();
    await f.openPlaylist();
    await f.openPlaylist('q');
    f.playlists['p'] = [];
    f.playlists.remove('q');
    await f.repair();
    await f.automaticChecks(1);
    expect(await f.stored('q'), isEmpty);
    expect(await f.work('q'), isNull);
    expect(await f.stored(), isEmpty);
  });

  test('the rebuild is done before the playlists are', () async {
    final f = await _open();
    await f.repair();
    final hold = f.hold = Completer<void>();
    await LibraryCacheResetService(database: f.db).reset();
    final result = await f.controller.resetCachesAndRebuildLibrary();
    expect(result.status, LibrarySyncStatus.succeeded);
    await f.held.future;
    expect(await f.stored(), isEmpty);
    hold.complete();
    await f.drain();
    expect(await f.stored(), _ids(0, _songs));
  });

  test('metered with the one-time consent: the rebuild loads them', () async {
    final f = await _open(metered: true);
    await f.controller.resetCachesAndRebuildLibrary(
      allowMeteredBroadOverride: true,
    );
    await f.drain();
    expect(f.loaded, ['p']);
    expect(await f.stored(), _ids(0, _songs));
  });

  test('cancel midway: the rest load at the next sync', () async {
    final f = await _open();
    await f.queue(3);
    final hold = f.hold = Completer<void>();
    final first = f.engine();
    await first.requestSync(const LibrarySyncRequest.automatic());
    await f.held.future;
    await first.cancelAndWait();
    hold.complete();
    expect((await f.work(f.loaded.single))?.status, 'queued');
    f.loaded.clear();
    final next = f.engine();
    await next.requestSync(const LibrarySyncRequest.automatic());
    await next.playlistLoads;
    expect(f.loaded, unorderedEquals(f.playlists.keys));
  });

  test('playback stops the loads; only the rest follow it', () async {
    final f = await _open();
    await f.queue(3);
    var playing = false;
    f.onLoad = (_) => playing = true;
    final engine = f.engine(playing: () => playing);
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await engine.playlistLoads;
    expect(f.loaded, hasLength(1));
    final rest = f.playlists.keys.toSet()..removeAll(f.loaded);
    for (final id in rest) {
      expect((await f.work(id))?.status, 'queued');
    }
    f.onLoad = null;
    playing = false;
    f.loaded.clear();
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await engine.playlistLoads;
    expect(f.loaded, unorderedEquals(rest));
  });

  test('the Android worker leaves the playlists to the app', () async {
    final f = await _open();
    await f.queue(2);
    final worker = f.engine(worker: true);
    await worker.requestSync(
      const LibrarySyncRequest.automatic(origin: SyncRunOrigin.androidWorker),
    );
    await worker.playlistLoads;
    expect(f.loaded, isEmpty);
    expect((await f.work('p0'))?.status, 'queued');
  });

  test('broken playlists block neither the others nor the catalog', () async {
    final f = await _open();
    await f.queue(6);
    f.broken.addAll(['p0', 'p1', 'p2']);
    final engine = f.engine();
    final result = await engine.requestSync(
      const LibrarySyncRequest.automatic(),
    );
    expect(result.status, LibrarySyncStatus.succeeded);
    await engine.playlistLoads;
    printOnFailure('first pass: ${f.loaded}');
    // Three errors in a row may end the first pass; the next one begins with
    // those that never failed.
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await engine.playlistLoads;
    for (final id in ['p3', 'p4', 'p5']) {
      expect(await f.stored(id), _ids(0, 3), reason: id);
    }
    final work = await f.work('p0');
    expect(work?.status, 'failed');
    expect(work?.notBefore, isNotNull);
    expect(f.loaded.where((id) => id == 'p0'), hasLength(1));
  });

  test('a failed or unreadable answer empties no playlist', () async {
    final f = await _open();
    f.playlists['q'] = _ids(0, 3);
    await f.repair();
    f
      ..broken.add('p')
      ..unreadable.add('q')
      ..playlists['p'] = _ids(0, 2)
      ..playlists['q'] = _ids(0, 2);
    await f.sync();
    expect(await f.stored(), _ids(0, _songs));
    expect(await f.stored('q'), _ids(0, 3));
  });

  test('no changed date: nothing is loaded again for its age', () async {
    final f = await _open();
    await f.repair();
    f.loaded.clear();
    await f.age();
    await f.automaticChecks(2);
    expect(f.loaded, isEmpty);
  });

  test('an edit made while a playlist loads is not undone', () async {
    final f = await _open();
    await f.queue(1);
    final hold = f.hold = Completer<void>();
    await f.controller.syncNow();
    await f.held.future;
    final row = (await f.db.playlistDao.getServerPlaylists(serverId: 1)).single;
    await f.container.read(playlistActionsProvider).rename(row, 'New');
    // The list refresh the edit asks for runs after the load in flight.
    final headers = f.controller.requestTarget(
      const LibrarySyncTarget.playlistHeaders(),
      requireFresh: true,
    );
    hold.complete();
    await headers;
    await f.drain();
    await f.sync();
    expect(
      (await f.db.playlistDao.getServerPlaylists(serverId: 1)).single.name,
      'New',
    );
    expect(await f.stored('p0'), _ids(0, 3));
  });

  test('a device playlist is left alone', () async {
    final f = await _open();
    await f.repair();
    final id = await f.db.playlistDao.createLocalPlaylist('Mine', _ids(0, 2));
    await f.resetAndRebuild();
    expect(await f.stored(id), _ids(0, 2));
    expect(f.loaded, isNot(contains(id)));
  });

  for (final link in [
    (name: 'metered', type: NetworkType.cellular, metered: true),
    (name: 'offline', type: NetworkType.offline, metered: false),
  ]) {
    test('the link turns ${link.name} midway: the rest wait', () async {
      final f = await _open();
      await f.queue(3);
      var changed = false;
      f.onLoad = (_) => changed = true;
      final engine = f.engine(
        link: () => changed
            ? (type: link.type, metered: link.metered)
            : (type: NetworkType.wifi, metered: false),
      );
      await engine.requestSync(const LibrarySyncRequest.automatic());
      await engine.playlistLoads;
      expect(f.loaded, hasLength(1));
      for (final id in f.playlists.keys.where((id) => id != f.loaded.single)) {
        expect((await f.work(id))?.status, 'queued');
      }
    });
  }

  test('a playlist over the budget does not stop the others', () async {
    final f = await _open();
    await f.queue(3);
    // Far over the budget; every other answer is far under it.
    f.playlists['p0'] = [for (var i = 0; i < 10; i++) ..._ids(0, _songs)];
    final engine = f.engine(
      link: () => (type: NetworkType.cellular, metered: true),
      budget: () => 10000,
    );
    await engine.requestSync(
      LibrarySyncRequest.checkForUpdates(
        grant: SyncNetworkGrant.broadMeteredOnce,
      ),
    );
    await engine.playlistLoads;
    printOnFailure('${f.loaded} ${await f.work('p0')}');
    expect(await f.stored('p0'), isEmpty);
    expect(await f.stored('p1'), _ids(0, 3));
    expect(await f.stored('p2'), _ids(0, 3));
  });

  test('sign-out midway: nothing loads afterwards', () async {
    final f = await _open();
    await f.queue(3);
    final hold = f.hold = Completer<void>();
    await f.controller.syncNow();
    await f.held.future;
    await f.controller.cancelAndWait();
    hold.complete();
    await f.drain();
    expect(f.loaded, hasLength(1));
  });

  test('a reset while playlists load stops them first', () async {
    final f = await _open();
    await f.queue(2);
    final hold = f.hold = Completer<void>();
    await f.controller.syncNow();
    await f.held.future;
    expect(f.controller.isLoadingPlaylists, isTrue);
    final rebuild = requiredLibraryRebuildControllerProvider(
      RequiredLibraryRebuildReason.manualCacheReset,
    );
    f.container.listen(rebuild, (_, _) {});
    // The finished rebuild asks whether a renewal is still due.
    f.decision.complete(false);
    await f.container.read(rebuild.notifier).start();
    // The old pass has ended before anything is erased.
    expect(f.loadingAtReset, isFalse);
    hold.complete();
    await f.drain();
    for (final id in f.playlists.keys) {
      expect(await f.stored(id), _ids(0, 3));
    }
  });

  for (final counted in [true, false]) {
    test('a cancelled open is queued again, song count: $counted', () async {
      final f = await _open();
      f.sendsSongCount = counted;
      await f.repair();
      await f.openPlaylist();
      f.playlists['p'] = _ids(0, 10);
      final hold = f.hold = Completer<void>();
      final open = f.openPlaylist();
      await f.held.future;
      f.controller.cancelSync();
      await open;
      hold.complete();
      expect((await f.work())?.status, 'cancelled');
      await f.sync();
      expect(await f.stored(), _ids(0, 10));
    });
  }

  /// Queued playlists and no catalog check due: all an app start can act on.
  Future<_Fixture> startNotDue({int count = 3, bool metered = false}) async {
    final f = await _open(metered: metered);
    await f.queue(count);
    await f.db.librarySyncDao.setNextAutomaticCheckAt(
      serverId: 1,
      nextAutomaticCheckAt: DateTime.now().toUtc().add(
        const Duration(minutes: 30),
      ),
    );
    f.requests.clear();
    return f;
  }

  for (final killed in [false, true]) {
    test(
      'app start loads queued playlists, no check due, killed: $killed',
      () async {
        final f = await startNotDue(count: killed ? 1 : 3);
        if (killed) {
          await f.db.librarySyncDao.markRunning((await f.work('p0'))!.id);
        }
        await f.controller.syncIfStale();
        await f.drain();
        expect(f.loaded, unorderedEquals(f.playlists.keys));
        // No catalog request; the capability re-check is the startup pass's.
        expect(f.requests.toSet()..remove('getOpenSubsonicExtensions'), {
          'getPlaylist',
        });
      },
    );
  }

  test('app start on mobile data loads no queued playlist', () async {
    final f = await startNotDue(metered: true);
    await f.controller.syncIfStale();
    await f.drain();
    expect(f.loaded, isEmpty);
  });

  test(
    'over the mobile limit: not asked again until Wi-Fi, backoff or the user',
    () async {
      final f = await _open();
      await f.queue(2);
      f.playlists['p0'] = [for (var i = 0; i < 10; i++) ..._ids(0, _songs)];
      var metered = true;
      final engine = f.engine(
        link: () => metered
            ? (type: NetworkType.cellular, metered: true)
            : (type: NetworkType.wifi, metered: false),
        budget: () => 10000,
      );
      Future<int> pass() async {
        f.loaded.clear();
        await engine.requestSync(
          LibrarySyncRequest.checkForUpdates(
            grant: SyncNetworkGrant.broadMeteredOnce,
          ),
        );
        await engine.playlistLoads;
        return f.loaded.where((id) => id == 'p0').length;
      }

      expect(await pass(), 1);
      expect(await pass(), 0, reason: 'mobile data is not spent on it again');
      expect((await f.work('p0'))?.status, 'queued');
      await f.db.customStatement(
        'UPDATE library_sync_work SET checkpoint_json = '
        r"json_replace(checkpoint_json, '$.overBudgetUntil', 0)",
      );
      expect(await pass(), 1, reason: 'the backoff has run');
      expect(await pass(), 0);
      metered = false;
      expect(await pass(), 1, reason: 'Wi-Fi does not wait');
      expect(await f.stored('p0'), hasLength(200));
    },
  );

  test('over the mobile limit: the user opening it asks at once', () async {
    final f = await _open();
    await f.queue(1);
    f.playlists['p0'] = [for (var i = 0; i < 10; i++) ..._ids(0, _songs)];
    final engine = f.engine(
      link: () => (type: NetworkType.cellular, metered: true),
      budget: () => 10000,
    );
    await engine.requestSync(
      LibrarySyncRequest.checkForUpdates(
        grant: SyncNetworkGrant.broadMeteredOnce,
      ),
    );
    await engine.playlistLoads;
    f.loaded.clear();
    await engine.requestSync(
      const LibrarySyncRequest(
        intent: SyncRunIntent.manualCatalogCheck,
        target: LibrarySyncTarget.playlist('p0'),
        origin: SyncRunOrigin.interaction,
        grant: SyncNetworkGrant.boundedMeteredDiscovery,
      ),
    );
    expect(f.loaded, ['p0']);
  });

  test('another account signs in while playlists load', () async {
    final f = await _open();
    await f.queue(3);
    final hold = f.hold = Completer<void>();
    final engine = f.engine();
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await f.held.future;
    // As signing out does, before the other account can sign in.
    await engine.cancelAndWait();
    await f.repository.clear(emptyLibrary: true);
    await f.repository.save(
      ServerConfigModel(
        url: 'http://127.0.0.1:1',
        username: 'other',
        password: 'other',
        apiVersion: '1.16.1',
        lastSynced: DateTime.now(),
      ),
    );
    hold.complete();
    await engine.playlistLoads;
    expect(f.loaded, hasLength(1), reason: 'nothing more of A is requested');
    for (final id in f.playlists.keys) {
      expect(await f.stored(id), isEmpty, reason: 'nothing of A is written');
    }
  });

  for (final guard in ['playing', 'offline', 'worker']) {
    test('app start loads no queued playlist: $guard', () async {
      final f = await startNotDue();
      final engine = f.engine(
        playing: () => guard == 'playing',
        worker: guard == 'worker',
        link: () => (
          type: guard == 'offline' ? NetworkType.offline : NetworkType.wifi,
          metered: false,
        ),
      );
      await engine.resumePlaylistLoads();
      await engine.playlistLoads;
      expect(f.loaded, isEmpty);
    });
  }

  test('a run byte limit fails the request and throws nothing else', () async {
    final f = await _open();
    final scope = SyncRequestScope(
      allowedEndpoints: {'getPlaylist'},
      maxRequests: 5,
      maxNewestPages: 0,
      maxAlbumHydrations: 0,
      maxResponseBytes: 100,
      maxTotalBytes: 1000000,
      maxConcurrency: 1,
      maxDuration: const Duration(minutes: 1),
      now: DateTime.now,
      canRequest: () => true,
      onStop: () {},
    );
    await expectLater(
      scope.run(() => f.api.getPlaylist('p')),
      throwsA(isA<SubsonicSyncLimitException>()),
    );
  });

  Future<void> workerTakesTheLease(_Fixture f) async {
    expect(
      await f.db.librarySyncDao.acquireExecutionLease(
        serverId: 1,
        ownerToken: 'worker',
        ownerKind: 'androidWorker',
        now: DateTime.now(),
        ttl: const Duration(minutes: 10),
      ),
      isTrue,
    );
  }

  Future<String?> leaseOwner(_Fixture f) async =>
      (await f.db.librarySyncDao.getExecutionLease(1))?.ownerToken;

  Future<void> until(bool Function() done) async {
    final watch = Stopwatch()..start();
    while (!done() && watch.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('app start leaves a running worker its lease: nothing queued', () async {
    final f = await startNotDue(count: 0, metered: true);
    await workerTakesTheLease(f);
    await f.db.librarySyncDao.enqueueWork(
      serverId: 1,
      kind: LibrarySyncPlanKind.deltaReconcile.name,
      priority: 50,
    );
    await f.controller.syncIfStale();
    await f.drain();
    expect(await leaseOwner(f), 'worker');
  });

  test('app start loads after the running worker, not instead of it', () async {
    final f = await startNotDue(count: 2);
    await workerTakesTheLease(f);
    await f.controller.syncIfStale();
    await f.drain();
    expect(await leaseOwner(f), 'worker');
    expect(f.loaded, isEmpty);
    await f.db.librarySyncDao.releaseExecutionLease(
      serverId: 1,
      ownerToken: 'worker',
    );
    await until(() => f.loaded.length == 2);
    expect(f.loaded, unorderedEquals(['p0', 'p1']));
    await f.drain();
  });

  test("a dead worker's expired lease blocks no load", () async {
    final f = await startNotDue(count: 1);
    await f.db.librarySyncDao.acquireExecutionLease(
      serverId: 1,
      ownerToken: 'worker',
      ownerKind: 'androidWorker',
      now: DateTime.now().subtract(const Duration(hours: 1)),
      ttl: const Duration(minutes: 10),
    );
    await f.controller.syncIfStale();
    await f.drain();
    expect(f.loaded, ['p0']);
  });

  test('no answer three times in a row ends the pass', () async {
    final f = await _open();
    await f.queue(8);
    f.dead = true;
    final engine = f.engine();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(3));
    for (final id in f.playlists.keys.toSet().difference(f.loaded.toSet())) {
      final work = await f.work(id);
      expect(
        (work!.status, work.attemptCount, work.notBefore),
        ('queued', 0, null),
      );
    }
  });

  test('a week later nothing is loaded again', () async {
    final f = await _open();
    f.playlists = {'p': _ids(0, _songs), 'gone': _ids(0, 3)};
    await f.repair();
    await f.sync();
    expect(await f.work('gone'), isNotNull);
    await f.db.customStatement("DELETE FROM playlists WHERE id = 'gone'");
    f.playlists.remove('gone');
    await f.db.customStatement(
      'UPDATE library_sync_work SET updated_at = updated_at - 691200',
    );
    f.loaded.clear();
    await f.automaticChecks(3);
    expect(f.loaded, isEmpty);
    expect(await f.work(), isNotNull);
    expect(await f.work('gone'), isNull, reason: 'no row outlives its list');
  });

  test('playback ends the pass at once', () async {
    final f = await _open();
    await f.queue(12);
    var playing = false;
    f.onLoad = (_) => playing = true;
    final engine = f.engine(playing: () => playing);
    Future<int> runs() async =>
        (await f.db.select(f.db.librarySyncRunRequestTable).get()).length;
    final before = await runs();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded, hasLength(1));
    expect(await runs() - before, 1);
  });

  test(
    'over the limit on Wi-Fi: held with a backoff until asked for',
    () async {
      final f = await _open();
      await f.queue(2);
      f.playlists['p0'] = _overLimit();
      final engine = f.engine();
      for (var i = 0; i < 3; i++) {
        await engine.requestSync(const LibrarySyncRequest.automatic());
        await engine.playlistLoads;
      }
      expect(f.loaded.where((id) => id == 'p0'), hasLength(1));
      final held = (await f.work('p0'))!;
      expect((held.status, held.attemptCount), ('failed', 1));
      expect(held.notBefore!.isAfter(DateTime.now()), isTrue);
      f.playlists['p0'] = _ids(0, 3);
      await f.openPlaylist('p0');
      expect((await f.work('p0'))!.status, 'completed');
      expect(await f.stored('p0'), _ids(0, 3));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('hidden app: the loads go on when it returns, sync off', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    void lifecycle(List<AppLifecycleState> states) =>
        states.forEach(binding.handleAppLifecycleStateChanged);
    lifecycle([AppLifecycleState.resumed]);
    addTearDown(() => lifecycle([AppLifecycleState.resumed]));
    final f = await _open(interval: 0);
    await f.queue(3);
    f.onLoad = (_) {
      f.onLoad = null;
      lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    };
    await f.controller.syncIfStale();
    await f.drain();
    expect(f.loaded, hasLength(1));
    lifecycle([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await until(() => f.loaded.toSet().length == 3);
    await f.drain();
    expect(f.loaded.toSet(), hasLength(3));
  });

  test('a server whose two answers disagree is not loaded again', () async {
    final f = await _open();
    f.listOnly = {'songCount': _songs + 2, 'duration': 1, 'comment': 'list'};
    await f.sync();
    await f.sync();
    f.loaded.clear();
    await f.sync();
    await f.sync();
    expect(f.loaded, isEmpty);
    await f.db.customStatement("DELETE FROM playlist_songs WHERE song_id='s0'");
    await f.sync();
    expect(f.loaded, ['p']);
    expect(await f.stored(), _ids(0, _songs));
  });

  for (final metered in [false, true]) {
    test(
      'a pull on the Playlists page loads them, metered: $metered',
      () async {
        final f = await _open(metered: metered);
        await f.controller.requestTarget(
          const LibrarySyncTarget.playlistHeaders(),
          requireFresh: true,
        );
        await f.drain();
        expect(f.loaded, metered ? isEmpty : ['p']);
      },
    );
  }

  test('a new engine takes over the loads and marks nothing failed', () async {
    for (final consent in [false, true]) {
      final f = await _open(metered: consent);
      f.playlists = {for (var i = 0; i < 4; i++) 'p$i': _ids(0, 3)};
      f.onLoad = (_) {
        f.onLoad = null;
        f.container.invalidate(librarySyncEngineProvider);
      };
      await f.controller.resetCachesAndRebuildLibrary(
        allowMeteredBroadOverride: consent,
      );
      await until(() => f.loaded.toSet().length == 4);
      await f.drain();
      for (final id in f.playlists.keys) {
        expect(await f.stored(id), _ids(0, 3), reason: 'consent: $consent');
        expect((await f.work(id))!.status, 'completed');
        expect((await f.work(id))!.attemptCount, 0);
      }
    }
  });

  test(
    'a playlist that failed before goes after those that never did',
    () async {
      final f = await _open();
      await f.queue(2);
      await f.db.librarySyncDao.markFailed(
        (await f.work('p0'))!.id,
        errorType: 'sync',
        notBefore: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      final engine = f.engine();
      await engine.resumePlaylistLoads();
      await engine.playlistLoads;
      expect(f.loaded, ['p1', 'p0']);
    },
  );

  test('going offline ends the pass', () async {
    final f = await _open();
    await f.queue(3);
    var type = NetworkType.wifi;
    f.onLoad = (_) => type = NetworkType.offline;
    final engine = f.engine(link: () => (type: type, metered: false));
    Future<int> runs() async =>
        (await f.db.select(f.db.librarySyncRunRequestTable).get()).length;
    final before = await runs();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded, hasLength(1));
    expect(await runs() - before, 1);
  });

  test('another active server ends the pass', () async {
    final f = await _open();
    await f.queue(3);
    final repository = f.repository = _SwitchingRepository(
      f.db,
      (await f.repository.getActiveServer())!,
    );
    final first = await f.db.select(f.db.serverConfigTable).getSingle();
    await f.db
        .into(f.db.serverConfigTable)
        .insert(
          // Two rows may not share an identity.
          first.copyWith(
            id: 2,
            idKey: 'other',
            fingerprint: const Value('other'),
          ),
        );
    f.onLoad = (_) => repository.switched = true;
    final engine = f.engine();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded, hasLength(1));
    for (final id in f.playlists.keys) {
      expect(await f.work(id), isNotNull, reason: 'its rows are still there');
    }
    final checkpoint = (await f.work(f.loaded.single))!.checkpointJson!;
    expect(
      (jsonDecode(checkpoint) as Map)['loadedCount'],
      3,
      reason: 'counted on the row of the server that was asked',
    );
  });

  test('a user open over a limit holds the playlist too', () async {
    final f = await _open();
    await f.queue(1);
    f.playlists['p0'] = _overLimit();
    await f.openPlaylist('p0');
    final held = (await f.work('p0'))!;
    expect((held.status, held.attemptCount), ('failed', 1));
    final engine = f.engine();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded, hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a cancelled open of an unchanged playlist is queued again', () async {
    final f = await _open();
    await f.sync();
    final hold = f.hold = Completer<void>();
    final open = f.openPlaylist();
    await f.held.future;
    f.controller.cancelSync();
    await open;
    hold.complete();
    expect((await f.work())?.status, 'cancelled');
    f.loaded.clear();
    await f.sync();
    expect(f.loaded, ['p']);
  });

  /// Leaves the app and returns to it, the trigger a desktop or phone sends.
  Future<void> leaveAndReturn(_Fixture f) async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(binding.handleAppLifecycleStateChanged);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await f.drain();
  }

  void require(_Fixture f, bool? renewal) {
    f.renewal = renewal;
    f.container.invalidate(cacheSystemUpgradeRequiredProvider);
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 1500));

  Future<_Fixture> startedApp(
    int count, {
    _Player? player,
    bool dead = false,
    bool offline = false,
    bool renewal = false,
  }) async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    final f = await _open(interval: 0, player: player);
    await f.queue(count);
    f.dead = dead;
    if (offline) {
      f.serverOffline = true;
      f.container.invalidate(serverReachabilityControllerProvider);
    }
    if (renewal) require(f, true);
    f.container.listen(librarySyncControllerProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await f.drain();
    return f;
  }

  test('a dead server is not asked again at every return', () async {
    final f = await startedApp(8, dead: true);
    await f.controller.syncIfStale();
    await f.drain();
    for (var i = 0; i < 3; i++) {
      await leaveAndReturn(f);
    }
    // The client asks twice before it gives up on a request.
    expect(f.loaded.toSet(), hasLength(3));
  });

  test('triggers during a pass on a dead server ask for no more', () async {
    final f = await _open();
    await f.queue(12);
    f.dead = true;
    final engine = f.engine();
    for (var i = 0; i < 3; i++) {
      await engine.resumePlaylistLoads();
    }
    await engine.playlistLoads;
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(3));
    // A sync is a real change: it loads what was not asked for yet.
    f.dead = false;
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(12));
  });

  test('a server known to be offline is not asked', () async {
    final f = await startedApp(5, offline: true);
    await leaveAndReturn(f);
    expect(f.loaded, isEmpty);
  });

  // A short outage is never published as offline, only as checking.
  for (final (count, lost) in [
    (2, ServerReachabilityStatus.offline),
    (5, ServerReachabilityStatus.offline),
    (5, ServerReachabilityStatus.checking),
  ]) {
    test('back from ${lost.name}: $count playlists load at once', () async {
      final f = await startedApp(count, dead: true);
      final reach = f.container.read(
        serverReachabilityControllerProvider.notifier,
      ) as _Reachability;
      expect(f.loaded, isNotEmpty);
      reach.to(lost);
      f.dead = false;
      f.loaded.clear();
      reach.to(ServerReachabilityStatus.online);
      await until(() => f.loaded.length == count);
      expect(f.loaded.toSet(), hasLength(count));
      await f.drain();
      for (final id in f.playlists.keys) {
        expect((await f.work(id))!.status, 'completed', reason: id);
        expect(await f.stored(id), _ids(0, 3), reason: id);
      }
    });
  }

  test('playback stopping loads what is queued', () async {
    final player = _Player()..emit(playing: true);
    final f = await startedApp(2, player: player);
    final runs = f.db.select(f.db.librarySyncRunRequestTable);
    final before = (await runs.get()).length;
    for (var i = 1; i < 4; i++) {
      player.emit(playing: true, seconds: i);
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(f.loaded, isEmpty);
    expect((await runs.get()).length, before);
    player.emit(playing: false);
    await until(() => f.loaded.length == 2);
    expect(f.loaded, hasLength(2));
    await f.drain();
  });

  test('playback stopping in a hidden app loads nothing', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final player = _Player()..emit(playing: true);
    final f = await startedApp(2, player: player);
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    player.emit(playing: false);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(f.loaded, isEmpty);
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await until(() => f.loaded.length == 2);
    expect(f.loaded, hasLength(2));
    await f.drain();
  });

  test('an engine replaced during the header refresh hands on', () async {
    final f0 = await _open();
    await f0.sync();
    final past = DateTime.now().toUtc().subtract(const Duration(hours: 2));
    // A check is due, so the startup pass runs it and is done.
    await f0.db.librarySyncDao.writeState(
      LibrarySyncStateTableCompanion(
        serverId: const Value(1),
        lastCheckedAt: Value(past),
        nextAutomaticCheckAt: Value(past),
      ),
    );
    f0.container.dispose();
    final f = await _open(shared: f0);
    f.container.listen(librarySyncControllerProvider, (_, _) {});
    await Future<void>.delayed(const Duration(seconds: 2));
    f0.playlists.addAll({for (var i = 0; i < 3; i++) 'n$i': _ids(0, 3)});
    f.loaded.clear();
    f0.onRequest = (endpoint) {
      if (endpoint != 'getPlaylists') return;
      f0.onRequest = null;
      f.container.invalidate(librarySyncEngineProvider);
      f.container.read(librarySyncEngineProvider);
    };
    await f.controller.syncNow();
    await until(() => f.loaded.length == 3);
    await f.drain();
    expect(f.loaded.toSet(), {'n0', 'n1', 'n2'});
  });

  test('a pass meets a live worker: nothing is asked', () async {
    final f = await _open();
    await f.queue(3);
    final engine = f.engine();
    var told = 0;
    engine.onWorkerHoldsLease = () => told++;
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded, hasLength(3));
    await f.db.customStatement(
      "UPDATE library_sync_work SET status='queued' "
      "WHERE entity_id LIKE 'playlist:%'",
    );
    f.loaded.clear();
    await workerTakesTheLease(f);
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded, isEmpty);
    expect(await leaseOwner(f), 'worker');
    expect(told, 1);
  });

  test('a metered hold ends with a change on the server', () async {
    final f = await _open();
    await f.queue(1);
    f.playlists['p0'] = [for (var i = 0; i < 10; i++) ..._ids(0, _songs)];
    final engine = f.engine(
      link: () => (type: NetworkType.cellular, metered: true),
      budget: () => 5000,
    );
    Future<void> pull() async {
      await engine.requestSync(
        const LibrarySyncRequest(
          origin: SyncRunOrigin.libraryPullToRefresh,
          intent: SyncRunIntent.manualCatalogCheck,
          grant: SyncNetworkGrant.broadMeteredOnce,
        ),
      );
      await engine.playlistLoads;
    }

    await pull();
    await pull();
    expect(f.loaded, hasLength(1));
    f.playlists['p0'] = _ids(0, 2);
    await pull();
    expect(f.loaded, hasLength(2));
    expect(await f.stored('p0'), _ids(0, 2));
  });

  Future<void> endBackoff(_Fixture f) => f.db.customStatement(
    "UPDATE library_sync_work SET not_before = 1 WHERE status = 'failed'",
  );

  /// p0 got no answer in a pass, so the engine keeps its id.
  Future<(_Fixture, AdaptiveLibrarySyncCoordinator)> unanswered() async {
    final f = await _open();
    await f.queue(1);
    f.dead = true;
    final engine = f.engine();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect((await f.work('p0'))!.status, 'failed');
    f.dead = false;
    return (f, engine);
  }

  test('stale id: answered with an error since, keeps its backoff', () async {
    final (f, engine) = await unanswered();
    await endBackoff(f);
    f.broken.add('p0');
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    final failed = (await f.work('p0'))!;
    expect((failed.status, failed.attemptCount), ('failed', 2));
    await engine.releaseUnanswered();
    final after = (await f.work('p0'))!;
    expect((after.status, after.notBefore), ('failed', failed.notBefore));
  });

  for (final refresh in [false, true]) {
    test('a size hold outlives an outage, header refresh=$refresh', () async {
      final (f, engine) = await unanswered();
      f.playlists['p0'] = _overLimit();
      // Another path than the engine's own pass meets the limit.
      await f.openPlaylist('p0');
      Future<void> headers() async {
        await f.controller.requestTarget(
          const LibrarySyncTarget.playlistHeaders(),
        );
        await f.drain();
      }

      if (refresh) {
        // The first sees the grown playlist and asks once more, the second
        // finds nothing changed on the server.
        await headers();
        expect((await f.work('p0'))!.lastErrorType, 'responseBudget');
        await headers();
      }
      final held = (await f.work('p0'))!;
      expect(held.status, 'failed');
      expect(held.notBefore!.isAfter(DateTime.now()), isTrue);
      f.loaded.clear();
      await engine.releaseUnanswered();
      await engine.resumePlaylistLoads();
      await engine.playlistLoads;
      expect(f.loaded, isEmpty);
      expect((await f.work('p0'))!.notBefore, held.notBefore);
    }, timeout: const Timeout(Duration(minutes: 4)));
  }

  for (final cancel in [false, true]) {
    test('replaced during the refresh, cancelled=$cancel', () async {
      final f = await _open();
      await f.queue(1);
      f.playlists['p9'] = _ids(0, 3);
      final engine = f.engine();
      final handed = <int>[];
      engine.onLoadsAfterStop = (id, {required meteredAllowed}) =>
          handed.add(id);
      f.onRequest = (endpoint) {
        if (endpoint != 'getPlaylists') return;
        f.onRequest = null;
        engine.stopPlaylistLoads();
        if (cancel) engine.cancelSync();
      };
      await engine.requestSync(
        const LibrarySyncRequest(
          origin: SyncRunOrigin.libraryPullToRefresh,
          intent: SyncRunIntent.manualCatalogCheck,
        ),
      );
      await engine.playlistLoads;
      expect(f.onRequest, isNull);
      expect(handed, cancel ? isEmpty : [1]);
      expect(f.loaded, isEmpty);
    });
  }

  for (final back in [false, true]) {
    test('a cancel stays a cancel, server came back=$back', () async {
      final f = await startedApp(0);
      await f.queue(6);
      final reach = f.container.read(
        serverReachabilityControllerProvider.notifier,
      ) as _Reachability;
      f.dead = true;
      final gate = Completer<void>();
      f.onLoad = (id) {
        // p0 gets no answer (asked twice), the next one hangs.
        if (f.loaded.toSet().length == 2) {
          f.dead = false;
          f.hold ??= gate;
          f.onLoad = null;
        }
      };
      unawaited(f.controller.syncIfStale());
      await f.held.future;
      if (back) {
        reach.to(ServerReachabilityStatus.checking);
        reach.to(ServerReachabilityStatus.online);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      f.loaded.clear();
      f.controller.cancelSync();
      gate.complete();
      await Future<void>.delayed(const Duration(seconds: 2));
      await f.drain();
      expect(f.loaded, isEmpty);
    });
  }

  test('answered at another address: what was held loads', () async {
    final f = await startedApp(6, dead: true);
    expect(f.loaded.toSet(), hasLength(3));
    f.dead = false;
    f.loaded.clear();
    // The status stays online.
    f.container
        .read(activeServerAddressProvider.notifier)
        .use(
          f.container.read(activeServerAddressProvider) ==
                  ServerAddressRole.internal
              ? ServerAddressRole.external
              : ServerAddressRole.internal,
        );
    await until(() => f.loaded.toSet().length == 6);
    await f.drain();
    expect(f.loaded.toSet(), hasLength(6));
  });

  test('a sync that may ask nothing leaves the hold', () async {
    final f = await _open();
    await f.queue(9);
    f.dead = true;
    var playing = false;
    final engine = f.engine(playing: () => playing);
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(3));
    playing = true;
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(3));
    playing = false;
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(3));
  });

  test('a sync the server answered releases what was held', () async {
    final f = await _open();
    await f.queue(6);
    f.dead = true;
    final engine = f.engine();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(3));
    f.dead = false;
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await engine.playlistLoads;
    for (final id in f.playlists.keys) {
      expect((await f.work(id))!.status, 'completed', reason: id);
    }
  });

  test('one playlist that never answers keeps its backoff', () async {
    final f = await _open();
    await f.queue(2);
    f.mute.add('p0');
    final engine = f.engine();
    await engine.requestSync(const LibrarySyncRequest.automatic());
    await engine.playlistLoads;
    final failed = (await f.work('p0'))!;
    expect((await f.work('p1'))!.status, 'completed');
    f.loaded.clear();
    // The user's own check succeeds; no hold was ever set.
    final result = await engine.requestSync(
      const LibrarySyncRequest(
        origin: SyncRunOrigin.libraryPullToRefresh,
        intent: SyncRunIntent.manualCatalogCheck,
      ),
    );
    expect(result.status, LibrarySyncStatus.succeeded);
    await engine.playlistLoads;
    expect(f.loaded, isNot(contains('p0')));
    expect((await f.work('p0'))!.notBefore, failed.notBefore);
  });

  for (final way in [
    'playback stops',
    'the app returns',
    'the server is back',
  ]) {
    test('a cache renewal due: nothing loads when $way', () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      final back = way == 'the server is back';
      final player = _Player()..emit(playing: true);
      // For the server to come back, one pass has to meet it dead first.
      final f = await startedApp(2, player: back ? null : player, dead: back);
      require(f, true);
      f.dead = false;
      f.loaded.clear();
      switch (way) {
        case 'playback stops':
          player.emit(playing: false);
        case 'the app returns':
          binding
            ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
            ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          player.emit(playing: false);
          binding
            ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
            ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        default:
          (f.container.read(serverReachabilityControllerProvider.notifier)
                as _Reachability)
            ..to(ServerReachabilityStatus.offline)
            ..to(ServerReachabilityStatus.online);
      }
      await settle();
      await f.drain();
      expect(f.loaded, isEmpty);
    });
  }

  test('a playlist resume keeps the pass a cache renewal held', () async {
    final player = _Player()..emit(playing: true);
    final f = await startedApp(2, player: player, renewal: true);
    require(f, false);
    // Not yet resumed by the renewal, another trigger asks.
    player.emit(playing: false);
    await until(() => f.loaded.length == 2);
    await f.drain();
    f.requests.clear();
    f.controller.resumeAfterCacheRenewal();
    await until(() => f.requests.isNotEmpty);
    expect(f.requests, isNotEmpty, reason: 'the held startup pass runs');
    await settle();
    await f.drain();
  });

  for (final account in ['signed out', 'changed']) {
    test('the account $account as the renewal is decided: no load', () async {
      final player = _Player()..emit(playing: true);
      final f = await startedApp(2, player: player);
      require(f, null);
      player.emit(playing: false);
      await settle();
      expect(f.loaded, isEmpty);
      Future<void>? signedOut;
      if (account == 'changed') {
        // Offline, so the new session's own startup pass asks nothing.
        (f.container.read(
          serverReachabilityControllerProvider.notifier,
        ) as _Reachability).to(ServerReachabilityStatus.offline);
        // The rows stay, so only the change of session stops the resume.
        await f.db
            .update(f.db.serverConfigTable)
            .write(const ServerConfigTableCompanion(username: Value('other')));
        f.container.invalidate(serverConfigStateProvider);
        await until(
          () =>
              f.container.read(serverConfigStateProvider).value?.username ==
              'other',
        );
      } else {
        signedOut = f.controller.cancelAndWait();
      }
      require(f, false);
      f.decision.complete(false);
      await signedOut;
      await settle();
      await f.drain();
      expect(f.loaded, isEmpty);
    });
  }

  test('first setup pending: a trigger loads nothing', () async {
    final player = _Player()..emit(playing: true);
    final f = await startedApp(2, player: player);
    await f.db
        .update(f.db.serverConfigTable)
        .write(const ServerConfigTableCompanion(lastSynced: Value(null)));
    await f.db.delete(f.db.librarySyncStateTable).go();
    f.container.invalidate(serverConfigStateProvider);
    await until(
      () =>
          f.container.read(serverConfigStateProvider).value?.lastSynced == null,
    );
    await settle();
    f.loaded.clear();
    player.emit(playing: false);
    await settle();
    await f.drain();
    expect(f.loaded, isEmpty);
  });

  test('damaged: a trigger does not look for queued playlists', () async {
    final player = _Player()..emit(playing: true);
    final f = await startedApp(2, player: player);
    final db = f.db as _Database;
    db.flag.value = DamagedDatabaseFake.testDamage();
    final looks = db.librarySyncDao.looks;
    player.emit(playing: false);
    await settle();
    expect(db.librarySyncDao.looks, looks);
  });

  test('damage during a load: the pass does not look again', () async {
    final f = await _open();
    await f.queue(3);
    final db = f.db as _Database;
    var looks = 0;
    f.onLoad = (_) {
      db.flag.value = DamagedDatabaseFake.testDamage();
      looks = db.librarySyncDao.looks;
    };
    final engine = f.engine();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded, hasLength(1));
    expect(db.librarySyncDao.looks, looks);
  });

  test('damaged: a returned server releases no held playlist', () async {
    final (f, engine) = await unanswered();
    final held = (await f.work('p0'))!;
    (f.db as _Database).flag.value = DamagedDatabaseFake.testDamage();
    expect(await engine.releaseUnanswered(), isFalse);
    final after = (await f.work('p0'))!;
    expect((after.status, after.notBefore), ('failed', held.notBefore));
  });

  test('an answer between two silences starts the count again', () async {
    final f = await _open();
    await f.queue(5);
    f.mute.addAll({'p0', 'p1', 'p3', 'p4'});
    final engine = f.engine();
    await engine.resumePlaylistLoads();
    await engine.playlistLoads;
    expect(f.loaded.toSet(), hasLength(5));
  });
}
