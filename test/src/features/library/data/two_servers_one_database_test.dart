import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import '../../../../helpers/second_server.dart' show secondKey;
import '../../../../support/subsonic_answers.dart';

/// A server's catalog. Both use the same raw ids for different music.
class _Catalog {
  new(this.name, this.albums, this.playlists, this.starred, this.rating) {
    // Enough albums that one gone is removed without asking the user.
    for (var i = 0; i < 8; i++) {
      albums['al-f$i'] = ('ar-1', ['so-f$i']);
    }
  }

  final String name;

  /// Album id to (artist id, song ids).
  final Map<String, (String, List<String>)> albums;
  final Map<String, List<String>> playlists;
  final Set<String> starred;
  final int rating;

  Set<String> get artists => {for (final a in albums.values) a.$1, 'ar-2'};
  Set<String> get songs => {for (final a in albums.values) ...a.$2};

  Map<String, Object?> _starred(String id) => {
    if (starred.contains(id)) 'starred': '2026-01-01T00:00:00Z',
  };

  // No raw id inside a title, so every raw id in a row is an id.
  String title(String id) => '$name ${id.replaceAll('-', ' ')}';

  Map<String, Object?> _ref(String id) => {'id': id, 'name': title(id)};

  Map<String, Object?> artist(String id) => {
    ..._ref(id),
    'coverArt': 'cv-$id',
    'albumCount': albums.values.where((a) => a.$1 == id).length,
    ..._starred(id),
  };

  Map<String, Object?> album(String id) {
    final (artist, songs) = albums[id]!;
    return {
      'id': id,
      'name': title(id),
      'artist': title(artist),
      'artistId': artist,
      'artists': [_ref(artist), _ref('ar-2')],
      'coverArt': 'cv-$id',
      'songCount': songs.length,
      'duration': songs.length * 100,
      'created': '2025-01-01T00:00:00Z',
      ..._starred(id),
    };
  }

  Map<String, Object?> song(String id) {
    final albumId = albums.keys.firstWhere((a) => albums[a]!.$2.contains(id));
    final artist = albums[albumId]!.$1;
    return {
      'id': id,
      'parent': albumId,
      'title': title(id),
      'album': title(albumId),
      'albumId': albumId,
      'artist': title(artist),
      'artistId': artist,
      'artists': [_ref(artist), _ref('ar-2')],
      'albumArtists': [_ref(artist), _ref('ar-2')],
      'contributors': [
        {'role': 'composer', 'artist': _ref('ar-2')},
      ],
      'coverArt': 'cv-$albumId',
      'duration': 100,
      'genres': [
        {'name': 'Jazz'},
      ],
      if (id == 'so-1') 'userRating': rating,
      ..._starred(id),
    };
  }

  Map<String, Object?> playlist(String id) => {
    'id': id,
    'name': title(id),
    'songCount': playlists[id]!.length,
    'duration': playlists[id]!.length * 100,
    'coverArt': 'cv-$id',
  };

  (int, String) answer(RequestOptions request) {
    final query = request.queryParameters;
    final id = query['id'] as String?;
    List<String> page(Iterable<String> ids, String size, String offset) => ids
        .skip(int.parse('${query[offset] ?? 0}'))
        .take(int.parse('${query[size] ?? 20}'))
        .toList();
    Map<String, Object?>? body;
    switch (request.path.split('/').last) {
      case 'ping.view':
        body = {};
      case 'getScanStatus.view':
        body = {
          'scanStatus': {
            'scanning': false,
            'count': songs.length,
            'lastScan': '2026-01-01T00:00:00Z',
          },
        };
      case 'getArtists.view':
        body = {
          'artists': {
            'index': [
              {'name': 'A', 'artist': artists.map(artist).toList()},
            ],
          },
        };
      case 'getArtist.view' when artists.contains(id):
        body = {
          'artist': {
            ...artist(id!),
            'album': [
              for (final a in albums.keys)
                if (albums[a]!.$1 == id) album(a),
            ],
          },
        };
      case 'getAlbum.view' when albums.containsKey(id):
        body = {
          'album': {...album(id!), 'song': albums[id]!.$2.map(song).toList()},
        };
      case 'getSong.view' when songs.contains(id):
        body = {'song': song(id!)};
      case 'getAlbumList2.view':
        body = {
          'albumList2': {
            'album': page(albums.keys, 'size', 'offset').map(album).toList(),
          },
        };
      case 'search3.view':
        body = {
          'searchResult3': {
            'artist': page(
              artists,
              'artistCount',
              'artistOffset',
            ).map(artist).toList(),
            'album': page(
              albums.keys,
              'albumCount',
              'albumOffset',
            ).map(album).toList(),
            'song': page(songs, 'songCount', 'songOffset').map(song).toList(),
          },
        };
      case 'getStarred2.view':
        body = {
          'starred2': {
            'artist': artists.where(starred.contains).map(artist).toList(),
            'album': albums.keys.where(starred.contains).map(album).toList(),
            'song': songs.where(starred.contains).map(song).toList(),
          },
        };
      case 'getPlaylists.view':
        body = {
          'playlists': {'playlist': playlists.keys.map(playlist).toList()},
        };
      case 'getPlaylist.view' when playlists.containsKey(id):
        body = {
          'playlist': {
            ...playlist(id!),
            'entry': playlists[id]!.map(song).toList(),
          },
        };
    }
    if (body == null) return (200, failed(70));
    return (
      200,
      jsonEncode({
        'subsonic-response': {'status': 'ok', 'version': '1.16.1', ...body},
      }),
    );
  }
}

_Catalog _catalogA() => _Catalog(
  'Ada',
  {
    'al-1': ('ar-1', ['so-1', 'so-2', 'so-3~v2']),
    'al-2': ('ar-2', ['so-4']),
    'al-gone': ('ar-1', ['so-5']),
  },
  {
    'pl-1': ['so-1', 'so-2', 'so-1'],
  },
  {'so-1', 'al-1', 'ar-1'},
  4,
);

_Catalog _catalogB() => _Catalog(
  'Bo',
  {
    'al-1': ('ar-1', ['so-1', 'so-2']),
    'al-2': ('ar-2', ['so-3~v2', 'so-4', 'so-6']),
    'al-gone': ('ar-1', ['so-5']),
    'al-3': ('ar-3', ['so-7']),
  },
  {
    'pl-1': ['so-4', 'so-3~v2', 'so-4', 'so-6'],
    'pl-2~v2': ['so-7'],
  },
  {'so-2', 'so-3~v2', 'al-2', 'ar-2'},
  2,
);

/// What a sync writes again on its own rows when nothing changed: the time of
/// this run, its generation number and how long it took. The local playlist
/// changes it records are replaced by new ones.
const _restamped = {
  'albums.songs_verified_at',
  'library_scan_observation.reconciled_at',
  'library_sync_local_mutations.id',
  'library_sync_local_mutations.created_at',
  'library_sync_state.current_generation',
  'library_sync_state.last_apply_duration_ms',
  'library_sync_state.last_promotion_diagnostics_json',
  'library_sync_work.updated_at',
  'server_config.capabilities',
  'server_config.last_synced',
  'server_config.last_full_synced',
};

/// History: each run adds rows and leaves the earlier ones.
const _appended = ['library_sync_work ', 'library_sync_operation_ledger '];

typedef _Connection = (SubsonicApiClient, List<RequestOptions>);

_Connection _connect(_Catalog catalog, String idKey) => clientFor(
  const [],
  respond: catalog.answer,
  idKey: idKey,
  knownIdKeys: {secondKey},
);

/// Id columns (and JSON ones) that no row of B fills here.
const _neverFilled = {
  // The key itself.
  'server_config.id_key',
  // MusicBrainz ids mean the same on every server and never take a key.
  'artists.artist_mbid',
  'albums.release_mbid',
  'songs.recording_mbid',
  'songs.album_mbid',
  'songs.artist_mbid',
  // The user's own settings, looks, equalizer, radio and cast devices.
  'app_settings.auto_light_look_id',
  'app_settings.auto_dark_look_id',
  'app_settings.selected_appearance_look_id',
  'app_settings.audio_muse_api_key',
  'app_settings.selected_playback_preset_id',
  'app_settings.cover_art_shape',
  'app_settings.last_fm_api_key',
  'eq_presets.id',
  'eq_presets.preset_json',
  'eq_state.configuration_json',
  'eq_state.selected_preset_id',
  'eq_state.origin_preset_id',
  'eq_state.workspaces_json',
  'local_radio_stations.id',
  'cast_devices.id',
  // Written by playing, downloading and matching, not by a sync.
  'cached_tracks.song_id',
  'download_queue.song_id',
  'download_queue.album_id',
  'download_queue.playlist_id',
  'play_history.song_id',
  'play_queue_items.song_id',
  'match_flows.id',
  'match_flow_songs.flow_id',
  'match_flow_songs.song_id',
  'scrobble_queue.song_id',
  'scrobble_queue.session_key',
  'listenbrainz_feedback_queue.song_id',
  'listenbrainz_feedback_queue.recording_mbid',
  'listenbrainz_weekly_cache.recommendations_json',
  // Filled when a page or a search asks.
  'album_info_cache.album_id',
  'album_info_cache.music_brainz_id',
  'external_lyrics_cache.song_id',
  // A genre's folded name, not an id.
  'song_genre_index.genre_key',
  // Counts, hashes and platform job ids, no music ids.
  'library_sync_state.endpoint_failure_json',
  'library_sync_state.last_promotion_diagnostics_json',
  'library_sync_state.android_work_id',
  'library_sync_work.checkpoint_json',
  'library_sync_operation_ledger.details_json',
  // Emptied when the run promotes its candidate.
  'library_sync_candidate_artists.id',
  'library_sync_candidate_artists.cover_art',
  'library_sync_candidate_artists.artist_mbid',
  'library_sync_candidate_albums.id',
  'library_sync_candidate_albums.artist_id',
  'library_sync_candidate_albums.artists',
  'library_sync_candidate_albums.cover_art',
  'library_sync_candidate_albums.release_mbid',
  'library_sync_candidate_songs.id',
  'library_sync_candidate_songs.album_id',
  'library_sync_candidate_songs.artist_id',
  'library_sync_candidate_songs.artists',
  'library_sync_candidate_songs.cover_art',
  'library_sync_candidate_songs.recording_mbid',
  // Written by the coordinator, which this test does not run.
  'library_sync_run_request.target_key',
  'library_sync_run_request.coalescing_key',
  'library_sync_run_attempt.telemetry_json',
  // Only when a server renames something or a like goes missing.
  'starred_absence_candidates.entity_id',
  'library_recovery_review.old_id',
  'library_recovery_review.candidate_json',
  'entity_identity_aliases.old_id',
  'entity_identity_aliases.new_id',
  'parent_moves.old_id',
  'parent_moves.song_id',
  'parent_moves.target_id',
};

typedef _Row = ({String table, Map<String, Object?> cells});

void main() {
  late NavisDatabase db;
  late DriftLibrarySyncEngine engine;
  late int a;
  late int b;
  late _Catalog catalogA;
  late _Catalog catalogB;
  final clients = <int, _Connection>{};
  late _Connection current;

  setUp(() async {
    db = NavisDatabase(
      NativeDatabase.memory(setup: registerSearchFoldFunction),
    );
    addTearDown(db.close);
    final repository = await seedSyncSession(db);
    a = (await repository.getActiveServer())!.id!;
    b = await db
        .into(db.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://second.example.com',
            username: 'bob',
            apiVersion: '1.16.1',
            idKey: const Value(secondKey),
            isAuthenticated: const Value(false),
          ),
        );
    catalogA = _catalogA();
    catalogB = _catalogB();
    clients[a] = _connect(catalogA, '');
    clients[b] = _connect(catalogB, secondKey);
    engine = serialDriftEngine(
      api: SubsonicLibrarySyncApi(() => current.$1),
      database: db,
      repository: repository,
    );
  });

  /// The one signed-in profile. Only one can be today, so the test switches it
  /// in the database.
  Future<void> signIn(int server) async {
    await db.customStatement(
      'UPDATE server_config SET is_authenticated = (id = ?)',
      [server],
    );
    current = clients[server]!;
  }

  /// Library, one album and artist, starred, playlist headers and entries.
  Future<List<LibrarySyncState>> run(int server) async {
    await signIn(server);
    final catalog = server == a ? catalogA : catalogB;
    final states = [
      await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      ),
      await engine.hydrateAlbum(current.$1.fullId('al-1')),
      await engine.hydrateArtist(current.$1.fullId('ar-1')),
      await engine.syncStarredContent(),
      await engine.syncPlaylistHeaders(),
      for (final id in catalog.playlists.keys)
        await engine.hydratePlaylist(current.$1.fullId(id)),
    ];
    // The local indexes the app fills from the synced rows.
    await db.libraryDao.refreshSongSearchIndex();
    await db.libraryDao.refreshAlbumArtistIndex();
    await db.libraryDao.refreshSongGenreIndex();
    return states;
  }

  Future<void> sync(int server) async {
    for (final state in await run(server)) {
      expect(
        state.status,
        LibrarySyncStatus.succeeded,
        reason: '${state.failureCategory} ${state.errorMessage}',
      );
    }
  }

  /// Every table but SQLite's own and the search index, which triggers build
  /// from the rows checked here and which mixes both servers' words.
  Future<List<String>> tables() async => [
    for (final row
        in await db
            .customSelect(
              "SELECT name FROM sqlite_master WHERE type = 'table' "
              "AND name NOT LIKE 'sqlite%' AND name NOT LIKE '%fts%'",
            )
            .get())
      row.read<String>('name'),
  ];

  bool isB(_Row row) =>
      row.cells['server_id'] == b ||
      (row.table == 'server_config' && row.cells['id'] == b) ||
      row.cells.values.any((v) => '$v'.contains('~$secondKey'));

  /// Every row of one server: B's by owner or by any of its ids, A's the rest,
  /// so a row that leaks without a suffix or an owner counts as A's.
  Future<List<_Row>> rowsOf(int server) async => [
    for (final table in await tables())
      for (final row in await db.customSelect('SELECT * FROM "$table"').get())
        if (isB((table: table, cells: row.data)) == (server == b))
          (table: table, cells: row.data),
  ];

  Future<List<String>> dump(
    int server, {
    Set<String> without = const {},
  }) async => [
    for (final row in await rowsOf(server))
      '${row.table} ${{for (final cell in row.cells.entries)
        if (cell.key != 'is_authenticated' && !without.contains('${row.table}.${cell.key}')) cell.key: cell.value}}',
  ]..sort();

  /// Sets every time on [server]'s rows far back, so a write of another sync in
  /// the same second still shows.
  Future<void> age(int server) async {
    for (final table in await tables()) {
      final times = [
        for (final column
            in await db.customSelect('PRAGMA table_info("$table")').get())
          // Not the server's own dates, which a sync would only put back.
          if (RegExp(r'(_at|_synced)$').hasMatch(column.read('name')) &&
              column.read<String>('name') != 'server_created_at')
            column.read<String>('name'),
      ];
      if (times.isEmpty) continue;
      for (final row
          in await db
              .customSelect('SELECT rowid AS r, * FROM "$table"')
              .get()) {
        final cells = {...row.data}..remove('r');
        if (isB((table: table, cells: cells)) != (server == b)) continue;
        for (final column in times) {
          if (cells[column] == null) continue;
          await db.customStatement(
            'UPDATE "$table" SET "$column" = 1000000 WHERE rowid = ?',
            [row.data['r']],
          );
        }
      }
    }
  }

  Future<int> count(String table, int server) async =>
      (await rowsOf(server)).where((row) => row.table == table).length;

  Future<void> expectCounts(int server, _Catalog catalog) async {
    expect(await count('artists', server), catalog.artists.length);
    expect(await count('albums', server), catalog.albums.length);
    expect(await count('songs', server), catalog.songs.length);
    expect(await count('playlists', server), catalog.playlists.length);
    expect(
      await count('playlist_songs', server),
      catalog.playlists.values.expand((songs) => songs).length,
    );
    final rows = await rowsOf(server);
    for (final (table, ids) in [
      ('artists', catalog.artists),
      ('albums', catalog.albums.keys),
      ('songs', catalog.songs),
    ]) {
      expect(
        rows
            .where((r) => r.table == table && r.cells['starred'] != null)
            .length,
        ids.where(catalog.starred.contains).length,
        reason: 'starred $table of ${catalog.name}',
      );
    }
    expect(
      rows
          .singleWhere(
            (r) => r.table == 'songs' && '${r.cells['id']}'.startsWith('so-1'),
          )
          .cells['user_rating'],
      catalog.rating,
    );
    // The titles say whose music a row holds.
    final other = server == a ? 'Bo ' : 'Ada ';
    expect(rows.where((r) => '${r.cells}'.contains(other)), isEmpty);
  }

  /// Every raw id in [server]'s rows, JSON included, carries its key once.
  Future<void> expectIds(int server) async {
    final rawId = RegExp(r'\b(ar|al|so|pl|cv)-[a-z0-9-]+(~v2)?');
    var seen = 0;
    for (final row in await rowsOf(server)) {
      for (final cell in row.cells.entries) {
        final value = '${cell.value}';
        for (final match in rawId.allMatches(value)) {
          seen++;
          final rest = value.substring(match.end);
          final where = '${row.table}.${cell.key} = $value';
          if (server == b) {
            expect(rest, startsWith('~$secondKey'), reason: where);
            expect(
              rest.substring(secondKey.length + 1),
              isNot(startsWith('~')),
              reason: where,
            );
          } else {
            expect(rest, isNot(startsWith('~')), reason: where);
          }
        }
        if (cell.key == 'server_id') {
          expect(cell.value, server, reason: '${row.table} ${row.cells}');
        }
      }
    }
    expect(seen, greaterThan(30));
  }

  /// `table.column` of every id column in the schema that no row of B fills.
  Future<Set<String>> unfilledIdColumns() async {
    final rows = await rowsOf(b);
    final idColumn = RegExp(
      r'(^|_)(id|ids|mbid|key)$|cover_art|_json$|artists$',
    );
    return {
      for (final table in await tables())
        for (final column
            in await db.customSelect('PRAGMA table_info("$table")').get())
          if (column.read<String>('type') == 'TEXT' &&
              idColumn.hasMatch(column.read<String>('name')) &&
              !rows.any(
                (r) =>
                    r.table == table &&
                    '${r.cells[column.read<String>('name')]}'.contains(
                      '~$secondKey',
                    ),
              ))
            '$table.${column.read<String>('name')}',
    };
  }

  /// Runs [sync] and expects no change at all to [other]'s rows.
  Future<void> untouched(int other, Future<void> Function() sync) async {
    await age(other);
    final before = await dump(other);
    await sync();
    expect(await dump(other), before, reason: 'rows of the other server');
  }

  /// A repeated sync of [server] adds only history rows.
  Future<void> expectSame(int server, List<String> before) async {
    final now = await dump(server, without: _restamped);
    expect(now, containsAll(before));
    expect(
      now
          .toSet()
          .difference(before.toSet())
          .where((row) => !_appended.any(row.startsWith)),
      isEmpty,
    );
  }

  test('two servers with the same ids share one database', () async {
    // A like still waiting to be sent, one on each server.
    Future<void> like(int server) => db.starSyncDao.queueStarAction(
      itemId: clients[server]!.$1.fullId('so-f0'),
      itemType: 'song',
      action: 'star',
    );

    await sync(a);
    await like(a);
    await untouched(a, () => sync(b));
    await like(b);
    await age(b);
    final firstA = await dump(a, without: _restamped);
    final firstB = await dump(b, without: _restamped);
    await untouched(b, () => sync(a));
    await expectSame(a, firstA);
    await untouched(a, () => sync(b));
    await expectSame(b, firstB);

    await expectCounts(a, catalogA);
    await expectCounts(b, catalogB);
    await expectIds(a);
    await expectIds(b);
    expect(await unfilledIdColumns(), _neverFilled);
    // The walk misses no table the app declares.
    expect(
      await tables(),
      containsAll([for (final table in db.allTables) table.actualTableName]),
    );

    // Gone on A only.
    catalogA.albums.remove('al-gone');
    await untouched(b, () => sync(a));
    Future<List<String>> gone(int server) async => [
      for (final row in await rowsOf(server))
        if (row.table == 'albums' && '${row.cells['id']}'.startsWith('al-gone'))
          '${row.cells['server_deleted_at']} ${row.cells['catalog_availability']}',
    ];
    expect(await gone(a), isEmpty);
    expect(await gone(b), hasLength(1));

    // B's server saw only its own raw ids.
    final sent = [
      for (final request in clients[b]!.$2) '${request.uri} ${request.data}',
    ];
    expect(sent.where((line) => line.contains(secondKey)), isEmpty);
    expect(
      clients[b]!.$2.map((request) => request.queryParameters['id']),
      containsAll(['al-1', 'ar-1', 'pl-1', 'pl-2~v2']),
    );
  });

  test("control: without B's key the claims break", () async {
    await sync(a);
    clients[b] = _connect(catalogB, '');

    // The sync's own key check stops the run before it writes.
    await age(a);
    final everything = [...await dump(a), ...await dump(b)];
    for (final state in await run(b)) {
      expect(state.failureCategory, 'staleClient');
    }
    expect([...await dump(a), ...await dump(b)], everything);

    // With the check out of the way B's answers land on A's rows.
    // Two profiles cannot both have no key, so the test drops that index.
    await db.customStatement('DROP INDEX idx_server_config_id_key');
    await db.customStatement(
      "UPDATE server_config SET id_key = '' WHERE id = ?",
      [b],
    );
    await expectLater(untouched(a, () => run(b)), throwsA(isA<TestFailure>()));
    await expectLater(expectCounts(a, catalogA), throwsA(isA<TestFailure>()));
    expect((await db.libraryDao.getAlbumById('al-1'))!.name, 'Bo al 1');
  });
}
