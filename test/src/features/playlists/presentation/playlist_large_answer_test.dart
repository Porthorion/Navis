// getPlaylist and getStarred2 are one unpaged answer: 14,000 ordinarily tagged
// songs make about 19 MiB. It loads on Wi-Fi; where it may not, the page must
// not call the playlist empty.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/reachability_fakes.dart';
import '../../../../helpers/test_database.dart';

Map<String, Object?> _song(int i) => {
  'id': 'song$i',
  'parent': '47CcAwv7IhQRffspEl3pzD',
  'isDir': false,
  'title': 'T$i',
  'starred': '2026-01-01T00:00:00Z',
  // Padding to the ~1.4 KB of an ordinarily tagged Navidrome entry (a bare
  // one from 0.65.0 without any tags is already 843 bytes).
  'path': 'x' * 1240,
};

Future<(ProviderContainer, NavisDatabase)> _open(
  int count, {
  bool metered = false,
  bool gone = false,
  List<String>? asked,
}) async {
  List<int> answer(Map<String, Object?> node) => gzip.encode(
    utf8.encode(
      jsonEncode({
        'subsonic-response': {'status': 'ok', 'version': '1.16.1', ...node},
      }),
    ),
  );
  final songs = [for (var i = 0; i < count; i++) _song(i)];
  final playlist = answer({
    if (gone) ...{
      'status': 'failed',
      'error': {'code': 70, 'message': 'not found'},
    } else
      'playlist': {
        'id': 'p',
        'name': 'All',
        'songCount': count,
        'entry': songs,
      },
  });
  final starred = answer({
    'starred2': {'song': songs},
  });
  final server = await HttpServer.bind('127.0.0.1', 0);
  addTearDown(() => server.close(force: true));
  server.listen((r) {
    final path = r.uri.path;
    asked?.add(path);
    r.response.headers.contentType = ContentType.json;
    r.response.headers.set('content-encoding', 'gzip');
    r.response.add(
      path.contains('getPlaylist.')
          ? playlist
          : path.contains('getStarred2')
          ? starred
          : answer({}),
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
  final db = createTestDatabase();
  addTearDown(db.close);
  final repository = ServerConfigRepository(
    db,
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
  final network = metered ? NetworkType.cellular : NetworkType.wifi;
  final container = ProviderContainer(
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
          backgroundSyncUnmeteredOnly: true,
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
  addTearDown(container.dispose);
  return (container, db);
}

Future<Object?> _openPage(ProviderContainer container) async {
  container.listen(playlistDetailSyncProvider('p'), (_, _) {});
  try {
    await container.read(playlistDetailSyncProvider('p').future);
    return null;
  } on Object catch (error) {
    return error;
  }
}

void main() {
  test('a playlist the server no longer has is reported as gone', () async {
    final (container, _) = await _open(0, gone: true);

    expect(await _openPage(container), isA<PlaylistGoneException>());
  }, skip: !sqliteAvailable);

  const count = 14000;

  test('a playlist answer over 16 MiB loads on Wi-Fi', () async {
    final (container, db) = await _open(count);
    expect(await _openPage(container), isNull);
    expect(
      await db.playlistDao.watchPlaylistSongs('p').first,
      hasLength(count),
    );
  }, skip: !sqliteAvailable);

  test('likes over 16 MiB load on Wi-Fi', () async {
    final (container, db) = await _open(count);
    final result = await container
        .read(librarySyncControllerProvider.notifier)
        .requestTarget(const LibrarySyncTarget.starred());
    expect(
      await db.libraryDao.getStarredIds('song', serverId: 1),
      hasLength(count),
      reason: '${result.status} ${result.failureCategory}',
    );
  }, skip: !sqliteAvailable);

  test(
    'over the metered limit the page reports it, never "No Tracks"',
    () async {
      final asked = <String>[];
      final (container, db) = await _open(count, metered: true, asked: asked);
      expect(await _openPage(container), isStateError);
      expect(await db.playlistDao.watchPlaylistSongs('p').first, isEmpty);
      // A stop at a byte limit is not a failed request: the "is it gone?"
      // probe must not fetch the whole list again.
      expect(
        asked.where((path) => path.contains('getPlaylist.')),
        hasLength(1),
      );
    },
    skip: !sqliteAvailable,
  );

  test('over the metered limit stored songs stay without an error', () async {
    final (container, db) = await _open(count, metered: true);
    await db.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 'song0', title: 'T0'),
    ]);
    await db.playlistDao.replaceHydratedPlaylist(
      PlaylistsTableCompanion.insert(id: 'p', name: 'All'),
      const [],
      [
        PlaylistSongsTableCompanion.insert(
          playlistId: 'p',
          songId: 'song0',
          sortOrder: 0,
        ),
      ],
      snapshotStartedAt: DateTime.now(),
    );
    expect(await _openPage(container), isNull);
    expect(await db.playlistDao.watchPlaylistSongs('p').first, hasLength(1));
  }, skip: !sqliteAvailable);
}
