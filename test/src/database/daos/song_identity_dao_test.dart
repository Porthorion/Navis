import 'dart:io';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/library/data/entity_identity_reconciler.dart';
import 'package:navis/src/features/library/data/song_identity_reconciler.dart';

import '../../../helpers/damaged_database_fakes.dart';
import '../../../helpers/test_database.dart';

void main() {
  late NavisDatabase database;
  late Directory tempDirectory;

  setUp(() async {
    database = createTestDatabase();
    tempDirectory = await Directory.systemTemp.createTemp(
      'navis_song_identity_test_',
    );
    await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
      ArtistsTableCompanion.insert(id: 'artist', name: 'Artist'),
    ]);
    await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
      AlbumsTableCompanion.insert(
        id: 'album',
        name: 'Album',
        artistId: const Value('artist'),
      ),
    ]);
    await database.libraryDao.upsertProvisionalSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'remote-song',
        title: 'Track',
        albumId: const Value('album'),
        artistId: const Value('artist'),
        recordingMbid: const Value('recording-mbid'),
      ),
    ]);
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'server-song',
        title: 'Track',
        albumId: const Value('album'),
        artistId: const Value('artist'),
        recordingMbid: const Value('recording-mbid'),
      ),
    ]);
  });

  tearDown(() async {
    await database.close();
    await tempDirectory.delete(recursive: true);
  });

  test('bothDownloaded needs two finished permanent downloads', () async {
    Future<void> cache(
      String id, {
      CacheType type = CacheType.permanent,
      DownloadStatus status = DownloadStatus.complete,
    }) => database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: id,
        filePath: '${tempDirectory.path}/$id.mp3',
        fileSize: 1,
        format: 'mp3',
        cacheType: type,
        downloadStatus: status,
        lastAccessedAt: DateTime.utc(2026),
      ),
    );
    Future<bool> both() =>
        database.songIdentityDao.bothDownloaded('remote-song', 'server-song');

    await cache('remote-song');
    expect(await both(), isFalse);
    await cache('server-song', status: DownloadStatus.queued);
    expect(await both(), isFalse);
    await cache('server-song', type: CacheType.rolling);
    expect(await both(), isFalse);
    await cache('server-song');
    expect(await both(), isTrue);
  }, skip: !sqliteAvailable);

  test(
    'typed song readers select the newest alias before filtering by time',
    () async {
      await database.customStatement(
        'DROP INDEX idx_entity_identity_aliases_kind_old',
      );
      final earlier = DateTime.utc(2026, 1, 1);
      final later = DateTime.utc(2026, 1, 2);
      for (final (kind, target, time) in [
        ('song', 'earlier', later),
        ('album', 'album-target', later),
        ('song', 'server-song', earlier),
      ]) {
        await database
            .into(database.entityIdentityAliasTable)
            .insert(
              EntityIdentityAliasTableCompanion.insert(
                entityType: kind,
                oldId: 'remote-song',
                newId: target,
                matchReason: 'recordingMbid',
                matchedAt: time,
              ),
            );
      }
      expect(
        (await database.songIdentityDao.getAliases()).single.canonicalSongId,
        'server-song',
      );
      expect(
        await database.songIdentityDao.resolveCanonicalId('remote-song'),
        'server-song',
      );
      expect(
        await database.songIdentityDao.getAliasesMatchedSince(later),
        isEmpty,
      );
      expect(
        await database.songIdentityDao.getAliasesMatchedSince(earlier),
        hasLength(1),
      );
    },
    skip: !sqliteAvailable,
  );

  test('repeated missing-song remaps update one cross-profile alias', () async {
    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
    );
    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'metadata',
    );
    final aliases = await database
        .select(database.entityIdentityAliasTable)
        .get();
    expect(aliases, hasLength(1));
    expect(aliases.single.serverId, isNull);
    expect(aliases.single.matchReason, 'metadata');
    expect(
      await database.songIdentityDao.remapAlbumIdentity(
        oldAlbumId: 'gone',
        canonicalAlbumId: 'album',
        matchReason: 'releaseMbid',
      ),
      isFalse,
    );
    expect(
      await database.songIdentityDao.remapArtistIdentity(
        oldArtistId: 'gone',
        canonicalArtistId: 'artist',
        matchReason: 'artistMbid',
      ),
      isFalse,
    );
    expect(
      await database.select(database.entityIdentityAliasTable).get(),
      hasLength(1),
    );
  }, skip: !sqliteAvailable);

  test(
    'colliding history, lyrics and match references keep canonical values',
    () async {
      final playedAt = DateTime.utc(2026, 1, 1);
      for (final id in ['remote-song', 'server-song']) {
        await database
            .into(database.playHistoryTable)
            .insert(
              PlayHistoryTableCompanion.insert(songId: id, playedAt: playedAt),
            );
        await database
            .into(database.externalLyricsCacheTable)
            .insert(
              ExternalLyricsCacheTableCompanion.insert(
                songId: id,
                source: 'server',
                plainLyrics: Value(id),
                fetchedAt: playedAt,
              ),
            );
      }
      await database
          .into(database.matchFlowsTable)
          .insert(
            MatchFlowsTableCompanion.insert(
              id: 'flow',
              name: 'Flow',
              createdAt: playedAt,
              updatedAt: playedAt,
            ),
          );
      for (final (id, order) in [('server-song', 1), ('remote-song', 2)]) {
        await database
            .into(database.matchFlowSongsTable)
            .insert(
              MatchFlowSongsTableCompanion.insert(
                flowId: 'flow',
                songId: id,
                sortOrder: order,
                addedAt: playedAt,
              ),
            );
      }
      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'recordingMbid',
      );
      expect(
        await database.select(database.playHistoryTable).get(),
        hasLength(1),
      );
      expect(
        (await database.select(database.externalLyricsCacheTable).get())
            .single
            .plainLyrics,
        'server-song',
      );
      expect(
        (await database.select(database.matchFlowSongsTable).get())
            .single
            .sortOrder,
        1,
      );
    },
    skip: !sqliteAvailable,
  );

  test('remap preserves every permanent SAF download column', () async {
    await database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: 'remote-song',
        filePath: 'content://downloads/document/track',
        storageKind: const Value('androidSaf'),
        fileSize: 8192,
        format: 'flac',
        bitRate: const Value(900),
        lastAccessedAt: DateTime.utc(2026, 1, 2),
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
      ),
    );
    final original = await database.cacheDao.getCachedTrack('remote-song');
    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
    );
    expect(
      await database.cacheDao.getCachedTrack('server-song'),
      original!.copyWith(songId: 'server-song'),
    );
    expect(await database.cacheDao.getCachedTrack('remote-song'), isNull);
  }, skip: !sqliteAvailable);

  test('remap keeps the existing canonical download queue row', () async {
    final addedAt = DateTime.utc(2026);
    await database
        .into(database.downloadQueueTable)
        .insert(
          DownloadQueueTableCompanion.insert(
            songId: const Value('remote-song'),
            status: DownloadStatus.queued,
            addedAt: addedAt,
            priority: const Value(3),
            retryCount: const Value(2),
          ),
        );
    await database
        .into(database.downloadQueueTable)
        .insert(
          DownloadQueueTableCompanion.insert(
            songId: const Value('server-song'),
            status: DownloadStatus.downloading,
            addedAt: addedAt,
            progress: const Value(0.5),
            quality: const Value('lossless'),
          ),
        );
    final canonical =
        (await database.select(database.downloadQueueTable).get()).last;
    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
    );
    expect(await database.select(database.downloadQueueTable).get(), [
      canonical,
    ]);
  }, skip: !sqliteAvailable);

  for (final (name, oldAt, newAt, oldFirst, oldWins) in [
    ('the old one is later', 2, 1, true, true),
    ('the new one is later', 1, 2, false, false),
    ('equal times, the old one added last', 1, 1, false, true),
    ('equal times, the new one added last', 1, 1, true, false),
    ('only the old id has one', 1, null, true, true),
    ('only the new id has one', null, 1, true, false),
  ]) {
    test('remap of waiting ListenBrainz feedback: $name', () async {
      final queue = database.listenBrainzFeedbackQueueTable;
      for (final (id, at, score) in [
        if (oldFirst) ('remote-song', oldAt, 1),
        ('server-song', newAt, 0),
        if (!oldFirst) ('remote-song', oldAt, 1),
      ]) {
        if (at == null) continue;
        await database
            .into(queue)
            .insert(
              ListenBrainzFeedbackQueueTableCompanion.insert(
                songId: id,
                score: score,
                recordingMbid: Value('mbid-$id'),
                title: 'Title $id',
                artist: 'Artist $id',
                album: Value('Album $id'),
                attempts: Value(score + 2),
                queuedAt: DateTime.utc(2026, 1, at),
                nextAttemptAt: DateTime.utc(2026, 2, score + 1),
                lastError: Value('error $id'),
              ),
            );
      }
      final kept = (await database.select(queue).get()).singleWhere(
        (row) => row.songId == (oldWins ? 'remote-song' : 'server-song'),
      );
      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'manual',
      );
      expect(await database.select(queue).get(), [
        kept.copyWith(songId: 'server-song'),
      ]);
    }, skip: !sqliteAvailable);
  }

  const queued = DownloadStatus.queued;
  const running = DownloadStatus.downloading;
  const paused = DownloadStatus.paused;
  const failed = DownloadStatus.failed;
  for (final (oldStatus, newStatus, oldWins) in [
    (queued, failed, true),
    (running, failed, true),
    (paused, failed, true),
    (failed, queued, false),
    (queued, queued, false),
    (failed, failed, false),
    (queued, DownloadStatus.complete, false),
  ]) {
    test('remap of download queue rows: old ${oldStatus.name}, '
        'new ${newStatus.name}', () async {
      final queue = database.downloadQueueTable;
      for (final (id, status) in [
        ('remote-song', oldStatus),
        ('server-song', newStatus),
      ]) {
        await database
            .into(queue)
            .insert(
              DownloadQueueTableCompanion.insert(
                songId: Value(id),
                status: status,
                addedAt: DateTime.utc(2026),
                // A failed quality change (priority above 0) stays: see the
                // join group of the download queue test.
                priority: Value(
                  status == DownloadStatus.failed ? 0 : id.length,
                ),
                quality: Value(id),
              ),
            );
      }
      final kept = (await database.select(queue).get()).singleWhere(
        (row) => row.songId == (oldWins ? 'remote-song' : 'server-song'),
      );
      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'manual',
      );
      expect(await database.select(queue).get(), [
        kept.copyWith(songId: const Value('server-song')),
      ]);
    }, skip: !sqliteAvailable);
  }

  test('notifies playback before deleting a provisional identity', () async {
    var callbackObservedProvisionalRow = false;
    final canonical = await database.libraryDao.getSongById('server-song');

    final session =
        SongIdentityReconciler(
          database.songIdentityDao,
          onBeforeRemap: (aliases) async {
            expect(aliases, <String, String>{'remote-song': 'server-song'});
            callbackObservedProvisionalRow =
                await database.libraryDao.getSongById('remote-song') != null;
          },
          readActiveSongId: () => 'remote-song',
        ).startSession(
          provisionalSongs: await database.songIdentityDao.getProvisionalSongs(
            serverId: null,
          ),
        );
    await session.reconcile(<SongsTableData>[canonical!]);
    await session.finalize();
    final summary = session.summary;

    expect(callbackObservedProvisionalRow, isTrue);
    expect(summary.aliases, hasLength(1));
    expect(await database.libraryDao.getSongById('remote-song'), isNull);
  }, skip: !sqliteAvailable);

  test('aborts identity deletion when playback handoff fails', () async {
    final canonical = await database.libraryDao.getSongById('server-song');

    final session =
        SongIdentityReconciler(
          database.songIdentityDao,
          onBeforeRemap: (_) =>
              Future<void>.error(StateError('playback handoff failed')),
        ).startSession(
          provisionalSongs: await database.songIdentityDao.getProvisionalSongs(
            serverId: null,
          ),
        );
    await session.reconcile(<SongsTableData>[canonical!]);
    await expectLater(session.finalize(), throwsStateError);

    expect(await database.libraryDao.getSongById('remote-song'), isNotNull);
    expect(await database.songIdentityDao.getAliases(), isEmpty);
  }, skip: !sqliteAvailable);

  test(
    'playback is not left on remapped ids when the promotion rolls back',
    () async {
      // What the audio handler was told, as applySongIdentityAliases keeps it.
      final playerAliases = <String, String>{};
      final canonical = await database.libraryDao.getSongById('server-song');

      await expectLater(
        database.transaction(() async {
          final session =
              SongIdentityReconciler(
                database.songIdentityDao,
                onBeforeRemap: (aliases) async => playerAliases.addAll(aliases),
                readActiveSongId: () => 'remote-song',
              ).startSession(
                provisionalSongs: await database.songIdentityDao
                    .getProvisionalSongs(serverId: null),
              );
          await session.reconcile(<SongsTableData>[canonical!]);
          await session.finalize();
          // A later promotion step fails: the whole remap rolls back.
          throw StateError('promotion failed after the remap');
        }),
        throwsStateError,
      );

      expect(await database.libraryDao.getSongById('remote-song'), isNotNull);
      expect(await database.songIdentityDao.getAliases(), isEmpty);
      expect(
        playerAliases,
        isEmpty,
        reason: 'the player still maps remote-song to an id the rollback undid',
      );
    },
    skip: 'Proves #480e, fix pending',
  );

  test('transactionally remaps every persisted song reference', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await database.customStatement(
      "INSERT INTO playlists (id, name) VALUES ('playlist', 'Playlist');",
    );
    await database.customStatement('''
      INSERT INTO playlist_songs (playlist_id, song_id, sort_order)
      VALUES ('playlist', 'remote-song', 0);
      ''');
    await database.customStatement(
      '''
      INSERT INTO play_queue (
        id,
        current_index,
        shuffle_mode,
        repeat_mode,
        position_ms,
        updated_at
      ) VALUES (1, 0, 'off', 'off', 0, ?);
      ''',
      <Object?>[now],
    );
    await database.customStatement('''
      INSERT INTO play_queue_items (queue_id, song_id, sort_order)
      VALUES (1, 'remote-song', 0);
      ''');
    await database.customStatement(
      'INSERT INTO play_history (song_id, played_at) VALUES (?, ?);',
      <Object?>['remote-song', now],
    );
    await database.customStatement(
      '''
      INSERT INTO match_flows (id, name, enabled, created_at, updated_at)
      VALUES ('flow', 'Flow', 1, ?, ?);
      ''',
      <Object?>[now, now],
    );
    await database.customStatement(
      '''
      INSERT INTO match_flow_songs (flow_id, song_id, sort_order, added_at)
      VALUES ('flow', 'remote-song', 0, ?);
      ''',
      <Object?>[now],
    );
    await database.customStatement(
      '''
      INSERT INTO download_queue (
        song_id,
        status,
        progress,
        added_at,
        priority,
        retry_count
      ) VALUES ('remote-song', 'queued', 0, ?, 0, 0);
      ''',
      <Object?>[now],
    );
    await database.customStatement(
      '''
      INSERT INTO external_lyrics_cache (
        song_id,
        source,
        fetched_at,
        ttl_seconds,
        failure_count
      ) VALUES ('remote-song', 'lrclib', ?, 86400, 0);
      ''',
      <Object?>[now],
    );
    await database.customStatement(
      '''
      INSERT INTO scrobble_queue (
        song_id,
        provider,
        submission,
        created_at,
        next_attempt_at,
        attempts,
        expires_at,
        session_key
      ) VALUES (
        'remote-song',
        'subsonic',
        1,
        ?,
        ?,
        0,
        ?,
        'session'
      );
      ''',
      <Object?>[now, now, now + 3600],
    );
    await database.customStatement(
      '''
      INSERT INTO listenbrainz_feedback_queue (
        song_id,
        score,
        title,
        artist,
        attempts,
        queued_at,
        next_attempt_at
      ) VALUES ('remote-song', 1, 'Track', 'Artist', 0, ?, ?);
      ''',
      <Object?>[now, now],
    );
    await database.customStatement(
      '''
      INSERT INTO star_sync_queue (item_id, item_type, action, queued_at)
      VALUES ('remote-song', 'song', 'star', ?);
      ''',
      <Object?>[now],
    );

    final cacheFile = File('${tempDirectory.path}/remote.audio')
      ..writeAsBytesSync(<int>[1, 2, 3]);
    await database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: 'remote-song',
        filePath: cacheFile.path,
        fileSize: cacheFile.lengthSync(),
        format: 'mp3',
        lastAccessedAt: DateTime.now(),
        cacheType: CacheType.rolling,
        downloadStatus: DownloadStatus.complete,
      ),
    );

    final result = await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'exactMetadata',
    );

    expect(result.alias.oldSongId, 'remote-song');
    expect(await database.libraryDao.getSongById('remote-song'), isNull);
    expect(
      (await database.libraryDao.getSongById('server-song'))?.isProvisional,
      isFalse,
    );
    expect(
      (await database.cacheDao.getCachedTrack('server-song'))?.filePath,
      cacheFile.path,
    );
    expect(cacheFile.existsSync(), isTrue);

    for (final table in <String>[
      'download_queue',
      'play_queue_items',
      'play_history',
      'playlist_songs',
      'match_flow_songs',
      'external_lyrics_cache',
      'scrobble_queue',
      'listenbrainz_feedback_queue',
    ]) {
      expect(await _count(database, table, 'remote-song'), 0, reason: table);
      expect(await _count(database, table, 'server-song'), 1, reason: table);
    }
    final starRows = await database
        .customSelect(
          "SELECT item_id FROM star_sync_queue WHERE item_type = 'song';",
        )
        .get();
    expect(starRows.single.read<String>('item_id'), 'server-song');
    expect(
      await database.songIdentityDao.resolveCanonicalId('remote-song'),
      'server-song',
    );
  }, skip: !sqliteAvailable);

  Future<int?> maxSongCount(String id) async =>
      (await database
              .customSelect(
                'SELECT max_song_count AS n FROM albums WHERE id = ?',
                variables: [Variable<String>(id)],
              )
              .getSingle())
          .read<int?>('n');

  test('the largest song count of an album is never lost', () async {
    AlbumsTableCompanion sized(String id, int? count) => AlbumsTableCompanion(
      id: Value(id),
      name: const Value('A'),
      songCount: Value(count),
    );
    final dao = database.libraryDao;
    Future<void> provisional(int count) =>
        dao.upsertProvisionalAlbums([sized('p', count)]);
    Future<void> detail(int count) => dao.reconcileSongsForAlbumsChunk(
      {'m': const <SongsTableCompanion>[]},
      albumMetadata: [sized('m', count)],
    );
    for (final (write, id) in [
      ((int count) => dao.upsertAlbums([sized('u', count)]), 'u'),
      (provisional, 'p'),
      (detail, 'm'),
    ]) {
      await write(10);
      expect(await maxSongCount(id), 10, reason: id);
      await write(2);
      expect(await maxSongCount(id), 10, reason: id);
      await write(12);
      expect(await maxSongCount(id), 12, reason: id);
    }
    await dao.upsertAlbums([sized('u', null)]);
    expect(await maxSongCount('u'), 12);
  }, skip: !sqliteAvailable);

  test('every writer of the albums table keeps the largest count', () {
    // A new write to albums must be followed by raiseMaxSongCounts if it can
    // set song_count; then update the number here.
    final write = RegExp(
      r'\b(?:into|update)\(\s*(?:\w+\.)*albumsTable\b'
      r'|\bbatch\.(?:insert|update|replace)\w*\(\s*(?:\w+\.)*albumsTable\b'
      r'|\b(?:INSERT(?: OR \w+)? INTO|UPDATE(?: OR \w+)?) albums\b',
    );
    final found = <String, int>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File ||
          !file.path.endsWith('.dart') ||
          file.path.endsWith('.g.dart')) {
        continue;
      }
      final count = write.allMatches(file.readAsStringSync()).length;
      if (count > 0) found[file.uri.pathSegments.last] = count;
    }
    expect(found, <String, int>{
      'library_dao.dart': 14,
      'song_identity_dao.dart': 1,
      'navis_database.dart': 2,
      'library_sync_engine.dart': 1,
      // The claim at sign-in sets `server_id`, likes and ratings only.
      'server_dao.dart': 2,
    });
  });

  group('large libraries', () {
    /// `WITH RECURSIVE` prefix numbering rows 0 to [count] - 1.
    String numbers(int count) =>
        'WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL '
        'SELECT i + 1 FROM n WHERE i < ${count - 1}) ';

    test('removing 100k songs of liked albums records them quickly', () async {
      await database.customStatement(
        'INSERT INTO albums (id, name, starred, song_count) '
        '${numbers(1000)}'
        "SELECT 'big' || i, 'A', 1, 100 FROM n",
      );
      await database.customStatement(
        'INSERT INTO songs (id, title, album_id) ${numbers(100000)}'
        "SELECT 'bs' || i, 'T', 'big' || (i / 100) FROM n",
      );
      final songs = (await database.select(database.songsTable).get())
          .where((s) => s.id.startsWith('bs'))
          .toList();
      final watch = Stopwatch()..start();
      await database.transaction(
        () => database.libraryDao.retainOrRemoveServerSongs(songs),
      );
      // The measured time is reported in the run's output.
      // ignore: avoid_print
      print('100k removal: ${watch.elapsedMilliseconds} ms');
      expect(
        await database.select(database.parentMoveTable).get(),
        hasLength(100000),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 90)));
    }, skip: !sqliteAvailable);

    test('a relink run is not slowed by 50k sleeping rows', () async {
      // The owner of the old ids, the only server that may be asked.
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      await database.customStatement(
        'INSERT INTO albums (id, name, starred) ${numbers(500)}'
        "SELECT 'sleep' || i, 'S', 1 FROM n",
      );
      await database.customStatement(
        'INSERT INTO parent_moves '
        '(parent_type, old_id, song_id, target_id, settled) ${numbers(50000)}'
        "SELECT 'album', 'sleep' || (i / 100), 'gone' || i, '', 1 FROM n",
      );
      await database.customStatement(
        'INSERT INTO albums (id, name, starred, song_count, max_song_count) '
        '${numbers(20)}'
        "SELECT 'old' || i, 'N' || i, 1, 2, 2 FROM n",
      );
      await database.customStatement(
        'INSERT INTO albums (id, name) ${numbers(20)}'
        "SELECT 'new' || i, 'N' || i FROM n",
      );
      await database.customStatement(
        'INSERT INTO songs (id, title, album_id) ${numbers(40)}'
        "SELECT 'mv' || i, 'T', 'new' || (i / 2) FROM n",
      );
      await database.customStatement(
        'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
        '${numbers(40)}'
        "SELECT 'album', 'old' || (i / 2), 'mv' || i, 'new' || (i / 2) FROM n",
      );
      final watch = Stopwatch()..start();
      await EntityIdentityReconciler(database).relinkMovedParents(
        serverId: 1,
        canStart: (_) => true,
        ask: (type, id) async {
          final n = int.tryParse(id.replaceFirst('new', ''));
          return (
            found: !id.startsWith('old'),
            hasContent: true,
            songIds: {
              if (n != null) ...['mv${2 * n}', 'mv${2 * n + 1}'],
            },
            starredSongIds: const <String>{},
            starred: false,
          );
        },
      );
      // The measured time is reported in the run's output.
      // ignore: avoid_print
      print('relink over 50k sleeping rows: ${watch.elapsedMilliseconds} ms');
      final aliases = await database
          .select(database.entityIdentityAliasTable)
          .get();
      expect(aliases.where((a) => a.entityType == 'album'), hasLength(20));
      expect(
        await database.select(database.parentMoveTable).get(),
        hasLength(50000),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    }, skip: !sqliteAvailable);
  });

  test('cache collision keeps a valid permanent canonical entry', () async {
    final remoteFile = File('${tempDirectory.path}/remote.audio')
      ..writeAsBytesSync(<int>[1, 2, 3]);
    final permanentFile = File('${tempDirectory.path}/permanent.audio')
      ..writeAsBytesSync(<int>[4, 5, 6, 7]);
    await database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: 'remote-song',
        filePath: remoteFile.path,
        fileSize: remoteFile.lengthSync(),
        format: 'mp3',
        lastAccessedAt: DateTime.now(),
        cacheType: CacheType.rolling,
        downloadStatus: DownloadStatus.complete,
      ),
    );
    await database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: 'server-song',
        filePath: permanentFile.path,
        fileSize: permanentFile.lengthSync(),
        format: 'flac',
        lastAccessedAt: DateTime.now(),
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
      ),
    );

    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
    );

    final retained = await database.cacheDao.getCachedTrack('server-song');
    expect(retained?.cacheType, CacheType.permanent);
    expect(retained?.filePath, permanentFile.path);
    expect(permanentFile.existsSync(), isTrue);
    expect(remoteFile.existsSync(), isFalse);
  }, skip: !sqliteAvailable);

  test(
    'a temporarily unreadable permanent download never loses to a rolling copy',
    () async {
      final rollingFile = File('${tempDirectory.path}/rolling.audio')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      // The download's volume is unmounted: the row is complete, the file
      // cannot be seen right now.
      final unmountedPath = '${tempDirectory.path}/unmounted/permanent.flac';
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'remote-song',
          filePath: rollingFile.path,
          fileSize: rollingFile.lengthSync(),
          format: 'mp3',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
        ),
      );
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'server-song',
          filePath: unmountedPath,
          fileSize: 4096,
          format: 'flac',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
      );

      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'recordingMbid',
      );

      final retained = await database.cacheDao.getCachedTrack('server-song');
      expect(retained?.cacheType, CacheType.permanent);
      expect(retained?.filePath, unmountedPath);
    },
    skip: !sqliteAvailable,
  );

  Future<void> putCache(
    String songId,
    String path, {
    required CacheType type,
    DownloadStatus status = DownloadStatus.complete,
  }) => database.cacheDao.upsertCachedTrack(
    CachedTracksTableCompanion.insert(
      songId: songId,
      filePath: path,
      fileSize: 4,
      format: 'flac',
      lastAccessedAt: DateTime.now(),
      cacheType: type,
      downloadStatus: status,
    ),
  );
  Future<void> remap() => database.songIdentityDao.remapSongIdentity(
    oldSongId: 'remote-song',
    canonicalSongId: 'server-song',
    matchReason: 'recordingMbid',
  );
  File audio(String name) =>
      File('${tempDirectory.path}/$name')..writeAsBytesSync(<int>[1, 2, 3, 4]);

  test('an unreadable permanent download on the old id moves to the canonical '
      'id and the rolling copy is deleted', () async {
    final unmounted = '${tempDirectory.path}/unmounted/permanent.flac';
    final rolling = audio('rolling.audio');
    await putCache('remote-song', unmounted, type: CacheType.permanent);
    await putCache('server-song', rolling.path, type: CacheType.rolling);

    await remap();

    final retained = await database.cacheDao.getCachedTrack('server-song');
    expect(retained?.cacheType, CacheType.permanent);
    expect(retained?.filePath, unmounted);
    expect(await database.cacheDao.getCachedTrack('remote-song'), isNull);
    expect(rolling.existsSync(), isFalse);
  }, skip: !sqliteAvailable);

  test('between two permanent downloads the readable one wins', () async {
    final readable = audio('readable.audio');
    final unmounted = '${tempDirectory.path}/unmounted/permanent.flac';
    await putCache('remote-song', readable.path, type: CacheType.permanent);
    await putCache('server-song', unmounted, type: CacheType.permanent);

    await remap();

    final retained = await database.cacheDao.getCachedTrack('server-song');
    expect(retained?.filePath, readable.path);
    expect(readable.existsSync(), isTrue);
  }, skip: !sqliteAvailable);

  test('a stored rename of the id played does not hide it', () async {
    await database.customStatement(
      'INSERT INTO entity_identity_aliases (entity_type, old_id, new_id, '
      "match_reason, matched_at) VALUES ('song', 'server-song', 'zzz', 'x', 0)",
    );
    final played = audio('played.audio');
    await putCache('remote-song', played.path, type: CacheType.rolling);
    await putCache(
      'server-song',
      audio('d.audio').path,
      type: CacheType.permanent,
    );
    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
      playingSongId: 'server-song',
    );
    expect(played.existsSync(), isTrue);
  }, skip: !sqliteAvailable);

  test('the playing new id keeps no unfinished download', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => tempDirectory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    final managed = Directory('${tempDirectory.path}/audio')..createSync();
    final unfinished = File('${managed.path}/new.audio')..writeAsBytesSync([1]);
    await putCache(
      'remote-song',
      audio('old.audio').path,
      type: CacheType.permanent,
    );
    await putCache(
      'server-song',
      unfinished.path,
      type: CacheType.permanent,
      status: DownloadStatus.downloading,
    );

    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
      playingSongId: 'server-song',
    );

    // A download left without its row would never be removed.
    expect(unfinished.existsSync(), isFalse);
  }, skip: !sqliteAvailable);

  // The player moves its current item later: it can still name the old id.
  for (final (rename, from, to) in [
    ('another song onto the target', 'other-song', 'server-song'),
    ('the target onward', 'server-song', 'next-song'),
  ]) {
    test('$rename keeps the file a lagging player reads', () async {
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 'next-song', title: 'Next'),
      ]);
      final played = audio('played.audio');
      await putCache('remote-song', played.path, type: CacheType.rolling);
      await putCache(
        from == 'server-song' ? to : from,
        audio('download.audio').path,
        type: CacheType.permanent,
      );

      await database.transaction(() async {
        for (final (oldId, newId) in [
          ('remote-song', 'server-song'),
          (from, to),
        ]) {
          await database.songIdentityDao.remapSongIdentity(
            oldSongId: oldId,
            canonicalSongId: newId,
            matchReason: 'recordingMbid',
            playingSongId: 'remote-song',
          );
        }
      });

      expect(played.existsSync(), isTrue);
    }, skip: !sqliteAvailable);
  }

  test(
    'a sync run again after a rollback keeps the file the player reads',
    () async {
      final played = audio('played.audio');
      await putCache('remote-song', played.path, type: CacheType.rolling);
      await putCache(
        'server-song',
        audio('download.audio').path,
        type: CacheType.permanent,
      );
      var playing = 'remote-song';
      Future<void> sync({required bool fails}) async {
        final canonical = await database.libraryDao.getSongById('server-song');
        final deferred = <String>[];
        await database.transaction(() async {
          final session =
              SongIdentityReconciler(
                database.songIdentityDao,
                readActiveSongId: () => playing,
                onBeforeRemap: (aliases) async =>
                    playing = aliases[playing] ?? playing,
                deferredFileDeletions: deferred,
              ).startSession(
                provisionalSongs: await database.songIdentityDao
                    .getProvisionalSongs(serverId: null),
              );
          await session.reconcile(<SongsTableData>[canonical!]);
          await session.finalize();
          if (fails) throw StateError('a later step');
        });
        await database.libraryDao.cleanupRemovedCacheFiles(deferred);
      }

      await expectLater(sync(fails: true), throwsStateError);
      await sync(fails: false);

      expect(playing, 'server-song');
      expect(played.existsSync(), isTrue);
    },
    skip: !sqliteAvailable,
  );

  test('a permanent download still in progress does not beat a complete '
      'rolling copy', () async {
    final rolling = audio('rolling.audio');
    final partial = audio('partial.audio');
    await putCache(
      'remote-song',
      partial.path,
      type: CacheType.permanent,
      status: DownloadStatus.downloading,
    );
    await putCache('server-song', rolling.path, type: CacheType.rolling);

    await remap();

    final retained = await database.cacheDao.getCachedTrack('server-song');
    expect(retained?.cacheType, CacheType.rolling);
    expect(retained?.filePath, rolling.path);
  }, skip: !sqliteAvailable);

  test(
    'active provisional cache survives a canonical cache collision',
    () async {
      final remoteFile = File('${tempDirectory.path}/active-remote.audio')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final permanentFile = File('${tempDirectory.path}/active-permanent.audio')
        ..writeAsBytesSync(<int>[4, 5, 6, 7]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'remote-song',
          filePath: remoteFile.path,
          fileSize: remoteFile.lengthSync(),
          format: 'mp3',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
        ),
      );
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'server-song',
          filePath: permanentFile.path,
          fileSize: permanentFile.lengthSync(),
          format: 'flac',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
      );

      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'recordingMbid',
        playingSongId: 'remote-song',
      );

      expect(remoteFile.existsSync(), isTrue);
      expect(
        (await database.cacheDao.getCachedTrack('server-song'))?.filePath,
        permanentFile.path,
      );
    },
    skip: !sqliteAvailable,
  );

  test('carries a like forward and queues server restoration when the replacement lacks it', () async {
    final likedAt = DateTime.utc(2026, 8, 1, 12);
    await database.customStatement(
      'UPDATE songs SET starred = ? WHERE id = ?;',
      <Object?>[likedAt.millisecondsSinceEpoch ~/ 1000, 'remote-song'],
    );
    // A remote copy's like moves only while its star was never sent.
    await database.starSyncDao.queueStarAction(
      itemId: 'remote-song',
      itemType: 'song',
      action: 'star',
    );

    final result = await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
    );

    expect(result.restoredLike, isTrue);
    final merged = await database.libraryDao.getSongById('server-song');
    expect(merged!.starred!.isAtSameMomentAs(likedAt), isTrue);
    final starRows = await database
        .customSelect(
          "SELECT action FROM star_sync_queue WHERE item_type = 'song' "
          "AND item_id = 'server-song';",
        )
        .get();
    expect(starRows, hasLength(1));
    expect(starRows.single.read<String>('action'), 'star');
    expect(
      await database.songIdentityDao.resolveCanonicalId('remote-song'),
      'server-song',
    );
  }, skip: !sqliteAvailable);

  test(
    'keeps an explicit canonical like and does not queue a duplicate star',
    () async {
      final canonicalLikedAt = DateTime.utc(2026, 8, 15, 8);
      final oldLikedAt = DateTime.utc(2026, 8, 1, 12);
      await database.customStatement(
        'UPDATE songs SET starred = ? WHERE id = ?;',
        <Object?>[oldLikedAt.millisecondsSinceEpoch ~/ 1000, 'remote-song'],
      );
      await database.customStatement(
        'UPDATE songs SET starred = ? WHERE id = ?;',
        <Object?>[
          canonicalLikedAt.millisecondsSinceEpoch ~/ 1000,
          'server-song',
        ],
      );

      final result = await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'recordingMbid',
      );

      expect(result.restoredLike, isFalse);
      final merged = await database.libraryDao.getSongById('server-song');
      expect(merged!.starred!.isAtSameMomentAs(canonicalLikedAt), isTrue);
      final starRows = await database
          .customSelect(
            "SELECT action FROM star_sync_queue WHERE item_type = 'song' "
            "AND item_id = 'server-song';",
          )
          .get();
      expect(starRows, isEmpty);
    },
    skip: !sqliteAvailable,
  );

  test('merges an old rating into an unrated replacement', () async {
    await database.customStatement(
      'UPDATE songs SET user_rating = 4 WHERE id = ?;',
      <Object?>['remote-song'],
    );

    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'recordingMbid',
    );

    final merged = await database.libraryDao.getSongById('server-song');
    expect(merged!.userRating, 4);
  }, skip: !sqliteAvailable);

  test(
    'drops the old absence evidence and moves the mutation journal',
    () async {
      final now = DateTime.now();
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      await database
          .into(database.starredAbsenceCandidatesTable)
          .insert(
            StarredAbsenceCandidatesTableCompanion.insert(
              serverId: 1,
              entityType: 'song',
              entityId: 'remote-song',
              firstObservedAt: now,
              lastObservedAt: now,
            ),
          );
      await database
          .into(database.librarySyncLocalMutationsTable)
          .insert(
            LibrarySyncLocalMutationsTableCompanion.insert(
              entityType: 'song',
              entityId: 'remote-song',
              operation: 'rating',
              createdAt: now,
            ),
          );

      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'recordingMbid',
      );

      final absenceRows = await database
          .customSelect(
            'SELECT entity_id FROM starred_absence_candidates '
            "WHERE entity_type = 'song';",
          )
          .get();
      expect(absenceRows, isEmpty);
      final mutationRows = await database
          .customSelect(
            'SELECT entity_id FROM library_sync_local_mutations '
            "WHERE entity_type = 'song';",
          )
          .get();
      expect(mutationRows.single.read<String>('entity_id'), 'server-song');
      final typedAliases = await database
          .customSelect(
            'SELECT old_id, new_id FROM entity_identity_aliases '
            "WHERE entity_type = 'song';",
          )
          .get();
      expect(typedAliases, hasLength(1));
      expect(typedAliases.single.read<String>('old_id'), 'remote-song');
      expect(typedAliases.single.read<String>('new_id'), 'server-song');
    },
    skip: !sqliteAvailable,
  );

  test(
    'a library rebuild never loses the lyrics of permanent downloads',
    () async {
      // clearLibraryData removes a download's songs row until the rebuild
      // re-inserts it; the provisional GC that runs meanwhile must keep the
      // lyrics the download still needs, like the artwork prune does.
      await database.libraryDao.upsertExternalLyricsCache(
        songId: 'server-song',
        source: 'lrclibSynced',
        syncedLyrics: '[00:01.00]line',
      );
      await database.libraryDao.upsertExternalLyricsCache(
        songId: 'ghost-song',
        source: 'lrclibSynced',
        syncedLyrics: '[00:02.00]gone',
      );
      await database
          .into(database.cachedTracksTable)
          .insert(
            CachedTracksTableCompanion.insert(
              songId: 'server-song',
              filePath: '${tempDirectory.path}/download.mp3',
              fileSize: 3,
              format: 'mp3',
              lastAccessedAt: DateTime.now(),
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
            ),
          );
      await database.customStatement(
        "DELETE FROM songs WHERE id = 'server-song'",
      );

      await database.songIdentityDao
          .garbageCollectUnreferencedProvisionalMetadata();

      expect(await _count(database, 'external_lyrics_cache', 'server-song'), 1);
      expect(await _count(database, 'external_lyrics_cache', 'ghost-song'), 0);
    },
    skip: !sqliteAvailable,
  );

  test(
    'provisional collection keeps a songless album or artist the user liked',
    () async {
      await database.libraryDao.upsertProvisionalArtists([
        ArtistsTableCompanion.insert(
          id: 'artist-liked',
          name: 'Liked',
          starred: Value(DateTime.utc(2026, 9, 5)),
        ),
        ArtistsTableCompanion.insert(id: 'artist-plain', name: 'Plain'),
      ]);
      await database.libraryDao.upsertProvisionalAlbums([
        AlbumsTableCompanion.insert(
          id: 'album-liked',
          name: 'Liked',
          starred: Value(DateTime.utc(2026, 9, 5)),
        ),
        AlbumsTableCompanion.insert(
          id: 'album-rated',
          name: 'Rated',
          userRating: const Value(4),
        ),
        AlbumsTableCompanion.insert(id: 'album-plain', name: 'Plain'),
      ]);

      await database.songIdentityDao
          .garbageCollectUnreferencedProvisionalMetadata();

      expect(await database.libraryDao.getAlbumById('album-liked'), isNotNull);
      // Rated with no review row, so nothing holds it.
      expect(await database.libraryDao.getAlbumById('album-rated'), isNull);
      expect(await database.libraryDao.getAlbumById('album-plain'), isNull);
      expect(
        await database.libraryDao.getArtistById('artist-liked'),
        isNotNull,
      );
      expect(await database.libraryDao.getArtistById('artist-plain'), isNull);
    },
    skip: !sqliteAvailable,
  );

  test('provisional collection keeps a rated album only while it waits in Unavailable Items', () async {
    // Album id: (rating, external, review disposition or null for no row).
    const rows = <String, (int?, bool, String?)>{
      'pending': (4, false, 'pending'),
      'kept': (4, false, 'keptForLater'),
      'closed': (4, false, 'relinked'),
      'no-row': (4, false, null),
      'zero': (0, false, 'pending'),
      'unrated': (null, false, 'pending'),
      'external': (4, true, 'pending'),
    };
    await database.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://example.test',
        username: 'fixture',
        apiVersion: '1.16.1',
      ),
    );
    await database.libraryDao.upsertProvisionalAlbums([
      for (final MapEntry(key: id, value: (rating, external, _))
          in rows.entries)
        AlbumsTableCompanion.insert(
          id: id,
          name: id,
          userRating: Value(rating),
          isExternal: Value(external),
        ),
    ]);
    for (final MapEntry(key: id, value: (_, _, disposition)) in rows.entries) {
      if (disposition == null) continue;
      await database.customStatement(
        'INSERT INTO library_recovery_review (server_id, entity_type, old_id, '
        'reason, disposition, created_at, updated_at) '
        "VALUES (1, 'album', ?, 'missingFromCatalog', ?, 0, 0)",
        [id, disposition],
      );
    }

    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();

    expect(
      {
        for (final id in rows.keys)
          if (await database.libraryDao.getAlbumById(id) != null) id,
      },
      {'pending', 'kept'},
    );
  }, skip: !sqliteAvailable);

  test('provisional collection drops a liked and rated album once the like is removed', () async {
    await database.libraryDao.upsertProvisionalAlbums([
      AlbumsTableCompanion.insert(
        id: 'album-both',
        name: 'Both',
        starred: Value(DateTime.utc(2026, 9, 5)),
        userRating: const Value(5),
      ),
    ]);
    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();
    expect(await database.libraryDao.getAlbumById('album-both'), isNotNull);

    await database.libraryDao.setEntityStarred('album', 'album-both', null);
    await database.songIdentityDao
        .garbageCollectUnreferencedProvisionalMetadata();
    expect(await database.libraryDao.getAlbumById('album-both'), isNull);
  }, skip: !sqliteAvailable);

  test(
    'a like never sent for a remote copy is queued as a user write',
    () async {
      await database.libraryDao.setEntityStarred(
        'song',
        'remote-song',
        DateTime.utc(2026),
      );
      await database.starSyncDao.queueStarAction(
        itemId: 'remote-song',
        itemType: 'song',
        action: 'star',
      );

      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'remote-song',
        canonicalSongId: 'server-song',
        matchReason: 'test',
      );

      final queued = await database.starSyncDao.getPendingActions();
      expect(queued.single.itemId, 'server-song');
      expect(queued.single.id, isPositive);
    },
    skip: !sqliteAvailable,
  );

  group('parent moves', () {
    final liked = Value(DateTime.utc(2026));
    SongsTableCompanion song(String id, {String? album, String? artist}) =>
        SongsTableCompanion.insert(
          id: id,
          title: id,
          albumId: Value(album),
          artistId: Value(artist),
        );
    Future<void> album(
      String id, {
      bool like = false,
      int? rating,
      bool external = false,
    }) => database.libraryDao.upsertAlbums([
      AlbumsTableCompanion.insert(
        id: id,
        name: id,
        starred: like ? liked : const Value(null),
        userRating: Value(rating),
        isExternal: Value(external),
      ),
    ]);
    // Songs need their parent rows; a new one is bare (nothing to lose).
    Future<void> parents(List<SongsTableCompanion> songs) async {
      for (final song in songs) {
        for (final (table, id) in [
          ('albums', song.albumId.present ? song.albumId.value : null),
          ('artists', song.artistId.present ? song.artistId.value : null),
        ]) {
          if (id == null) continue;
          await database.customStatement(
            'INSERT OR IGNORE INTO $table (id, name) VALUES (?, ?)',
            [id, id],
          );
        }
      }
    }

    Future<void> write(List<SongsTableCompanion> songs) async {
      await parents(songs);
      await database.libraryDao.upsertSongs(songs);
    }

    Future<List<String>> moves() async => [
      for (final row in await database.select(database.parentMoveTable).get())
        '${row.parentType} ${row.oldId}/${row.songId}>${row.targetId}',
    ]..sort();

    test(
      'a song leaving in the batch that lists its album stays awake',
      () async {
        await album('old', like: true);
        await write([song('s1', album: 'old'), song('s2', album: 'old')]);
        await album('new');
        await database.libraryDao.reconcileSongsForAlbumsChunk({
          'old': [song('s2', album: 'old')],
          'new': [song('s1', album: 'new')],
        });
        final rows = await database.select(database.parentMoveTable).get();
        expect(
          [for (final r in rows) (r.songId, r.targetId, r.settled)],
          [('s1', 'new', false)],
        );
      },
    );

    test('records only parents with something to lose, once', () async {
      await album('A', like: true);
      await album('R', rating: 4);
      await album('P');
      await album('Q');
      await album('X', like: true, external: true);
      await database.starSyncDao.queueStarAction(
        itemId: 'Q',
        itemType: 'album',
        action: 'unstar',
      );
      await write([
        for (final id in ['A', 'R', 'P', 'Q', 'X']) song('s$id', album: id),
      ]);
      expect(await moves(), isEmpty);

      final next = [
        for (final id in ['A', 'R', 'P', 'Q', 'X']) song('s$id', album: 'B'),
      ];
      await write(next);
      await write(next);

      expect(await moves(), ['album A/sA>B', 'album Q/sQ>B', 'album R/sR>B']);
    }, skip: !sqliteAvailable);

    // 0 is how a server says "unrated": nothing to record or keep.
    test('records nothing about an album rated 0', () async {
      await album('Z', rating: 0);
      await write([song('s', album: 'Z'), song('t', album: 'Z')]);
      await write([song('s', album: 'B')]);
      await database.songIdentityDao.recordLeavingSongs(['t']);

      expect(await moves(), isEmpty);
    }, skip: !sqliteAvailable);

    test('pruning drops evidence about an album rated 0', () async {
      await album('Z', rating: 0);
      await album('R', rating: 4);
      await database.customStatement(
        'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
        "VALUES ('album', 'Z', 's', 'B'), ('album', 'R', 'r', 'B')",
      );

      await database.songIdentityDao.pruneParentMoves();

      expect(await moves(), ['album R/r>B']);
    }, skip: !sqliteAvailable);

    test('follows a later move and forgets a song that returns', () async {
      await album('A', like: true);
      await database.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(id: 'M', name: 'M', starred: liked),
      ]);
      await write([song('s', album: 'A', artist: 'M')]);
      await write([song('s', album: 'B', artist: 'N')]);
      // B and N are not liked: the record about A and M follows the song.
      await write([song('s', album: 'C', artist: 'O')]);
      expect(await moves(), ['album A/s>C', 'artist M/s>O']);

      // An absent parent id is not a move.
      await write([SongsTableCompanion.insert(id: 's', title: 's')]);
      expect(await moves(), ['album A/s>C', 'artist M/s>O']);

      await write([song('s', album: 'A', artist: 'M')]);
      expect(await moves(), isEmpty);
    }, skip: !sqliteAvailable);

    test('rolls back with the song write', () async {
      await album('A', like: true);
      await write([song('s', album: 'A')]);
      await expectLater(
        database.transaction(() async {
          await write([song('s', album: 'B')]);
          throw StateError('cancelled');
        }),
        throwsStateError,
      );
      expect(await moves(), isEmpty);
    }, skip: !sqliteAvailable);

    test('album reconcile records moves and settles listed albums', () async {
      await album('A', like: true);
      await album('B');
      await write([song('s', album: 'A'), song('t', album: 'A')]);

      // A and B in one chunk: the song A lost is still recorded.
      await database.libraryDao.reconcileSongsForAlbumsChunk({
        'A': [song('t', album: 'A')],
        'B': [song('s', album: 'B')],
      });
      expect(await moves(), ['album A/s>B']);

      // The server still lists songs for A, which may be half a retag: the
      // record stays, asleep.
      await database.libraryDao.reconcileSongsForAlbumsChunk({
        'A': [song('t', album: 'A')],
      });
      expect(await moves(), ['album A/s>B']);
      expect(await database.songIdentityDao.getMovedParents(), isEmpty);
    }, skip: !sqliteAvailable);

    test('a remap forgets the moves of the old id', () async {
      await album('A', like: true);
      await album('Z', like: true);
      await write([song('s', album: 'A'), song('z', album: 'Z')]);
      await write([song('s', album: 'B'), song('z', album: 'B')]);

      await database.songIdentityDao.remapAlbumIdentity(
        oldAlbumId: 'A',
        canonicalAlbumId: 'B',
        matchReason: 'test',
      );

      expect(await moves(), ['album Z/z>B']);
    }, skip: !sqliteAvailable);
  });

  // #1454: a remap must not override the user's latest like or rating.
  for (final kind in ['song', 'album', 'artist']) {
    group('$kind remap annotations', () {
      final table = '${kind}s';
      const oldId = 'old-item';
      const newId = 'new-item';
      final t1 = DateTime.utc(2026, 1, 1);
      final t2 = DateTime.utc(2026, 2, 1);
      final t3 = DateTime.utc(2026, 3, 1);
      final rated = kind != 'artist';

      Future<void> row(String id, {DateTime? starred, int? rating}) async {
        switch (kind) {
          case 'song':
            await database.libraryDao.upsertSongs([
              SongsTableCompanion.insert(
                id: id,
                title: id,
                starred: Value(starred),
                userRating: Value(rating),
              ),
            ]);
          case 'album':
            await database.libraryDao.upsertAlbums([
              AlbumsTableCompanion.insert(
                id: id,
                name: id,
                starred: Value(starred),
                userRating: Value(rating),
              ),
            ]);
          default:
            await database.libraryDao.upsertArtists([
              ArtistsTableCompanion.insert(
                id: id,
                name: id,
                starred: Value(starred),
              ),
            ]);
        }
      }

      Future<void> pending(String id, String action, DateTime at) => database
          .into(database.starSyncQueueTable)
          .insert(
            StarSyncQueueTableCompanion.insert(
              itemId: id,
              itemType: kind,
              action: action,
              operation: Value(
                int.tryParse(action) == null ? 'star' : 'rating',
              ),
              queuedAt: at,
            ),
          );

      Future<void> journal(String id, String operation, DateTime at) => database
          .into(database.librarySyncLocalMutationsTable)
          .insert(
            LibrarySyncLocalMutationsTableCompanion.insert(
              entityType: kind,
              entityId: id,
              operation: operation,
              createdAt: at,
            ),
          );

      Future<void> remap([String from = oldId, String to = newId]) async {
        switch (kind) {
          case 'song':
            await database.songIdentityDao.remapSongIdentity(
              oldSongId: from,
              canonicalSongId: to,
              matchReason: 'test',
            );
          case 'album':
            await database.songIdentityDao.remapAlbumIdentity(
              oldAlbumId: from,
              canonicalAlbumId: to,
              matchReason: 'test',
            );
          default:
            await database.songIdentityDao.remapArtistIdentity(
              oldArtistId: from,
              canonicalArtistId: to,
              matchReason: 'test',
            );
        }
      }

      Future<bool> liked() async =>
          (await database
                  .customSelect(
                    "SELECT starred FROM $table WHERE id = '$newId'",
                  )
                  .getSingle())
              .data['starred'] !=
          null;

      Future<Object?> rating() async =>
          (await database
                  .customSelect(
                    "SELECT user_rating FROM $table WHERE id = '$newId'",
                  )
                  .getSingle())
              .data['user_rating'];

      Future<List<String>> queue() async => [
        for (final action in await database.starSyncDao.getPendingActions())
          '${action.itemId} ${action.action}',
      ];

      test('a pending write on the new id wins', () async {
        await row(oldId, starred: t1);
        await row(newId);
        await pending(oldId, 'star', t1);
        await pending(newId, 'unstar', t2);

        await remap();

        expect(await liked(), isFalse);
        expect(await queue(), ['$newId unstar']);
      }, skip: !sqliteAvailable);

      test('of two pending writes the later one wins', () async {
        await row(oldId, starred: t2, rating: rated ? 5 : null);
        await row(newId, rating: rated ? 2 : null);
        await pending(newId, 'unstar', t1);
        await pending(oldId, 'star', t2);
        if (rated) {
          await pending(newId, '2', t1);
          await pending(oldId, '5', t2);
        }

        await remap();

        expect(await liked(), isTrue);
        if (rated) expect(await rating(), 5);
        expect(
          await queue(),
          unorderedEquals(['$newId star', if (rated) '$newId 5']),
        );
      }, skip: !sqliteAvailable);

      test('a newer journalled write on the new id wins', () async {
        await row(oldId, starred: t1);
        await row(newId);
        await journal(newId, 'star', t2);

        await remap();

        expect(await liked(), isFalse);
        expect(await queue(), isEmpty);
      }, skip: !sqliteAvailable);

      test('a newer journalled write drops the old queued one', () async {
        await row(oldId, starred: t1);
        await row(newId);
        await pending(oldId, 'star', t1);
        await journal(newId, 'star', t2);

        await remap();

        expect(await liked(), isFalse);
        expect(await queue(), isEmpty);
      }, skip: !sqliteAvailable);

      test(
        'a journalled write older than the old like keeps the like',
        () async {
          await row(oldId, starred: t2);
          await row(newId);
          await journal(newId, 'star', t1);

          await remap();

          expect(await liked(), isTrue);
          expect(await queue(), ['$newId star']);
        },
        skip: !sqliteAvailable,
      );

      test('a pending unlike on the old id clears the new row', () async {
        await row(oldId);
        await row(newId, starred: t1);
        await journal(newId, 'star', t1);
        await pending(oldId, 'unstar', t2);

        await remap();

        expect(await liked(), isFalse);
        expect(await queue(), ['$newId unstar']);
      }, skip: !sqliteAvailable);

      test('a delivered old unlike keeps its own time, not the like it '
          'undid', () async {
        await row(oldId);
        await row(newId, starred: t1);
        await journal(newId, 'star', t2);
        await journal(oldId, 'star', t3);
        await pending(oldId, 'unstar', t1);

        await remap();

        expect(await liked(), isFalse);
        expect(await queue(), ['$newId unstar']);
      }, skip: !sqliteAvailable);

      const other = 'other-item';
      final epoch = DateTime.fromMillisecondsSinceEpoch(0);

      Future<Map<String, DateTime>> queuedTimes() async => {
        for (final action in await database.starSyncDao.getPendingActions())
          '${action.itemId} ${action.action}': action.queuedAt.toUtc(),
      };

      // A carried value is not a new user write (#1454).
      for (final carriedFirst in [true, false]) {
        final order = carriedFirst ? 'carried first' : 'queued first';

        test('fan-in: a queued unlike beats a carried like, $order', () async {
          await row(oldId, starred: t1);
          await row(other);
          await row(newId);
          await pending(other, 'unstar', t2);

          for (final from in carriedFirst ? [oldId, other] : [other, oldId]) {
            await remap(from);
          }

          expect(await liked(), isFalse);
          expect(await queue(), ['$newId unstar']);
        }, skip: !sqliteAvailable);

        test('fan-in: on a same-second tie the queued unlike beats the '
            'carried like, $order', () async {
          await row(oldId, starred: t2);
          await row(other);
          await row(newId);
          await pending(other, 'unstar', t2);

          for (final from in carriedFirst ? [oldId, other] : [other, oldId]) {
            await remap(from);
          }

          expect(await liked(), isFalse);
          expect(await queue(), ['$newId unstar']);
        }, skip: !sqliteAvailable);
      }

      test('chain: a carried like does not beat a queued unlike in the same '
          'second', () async {
        await row(oldId, starred: t2);
        await row(other);
        await row(newId);
        await pending(newId, 'unstar', t2);

        await remap(oldId, other);
        await remap(other);

        expect(await liked(), isFalse);
        expect(await queue(), ['$newId unstar']);
      }, skip: !sqliteAvailable);

      test('a carried like is queued at its own time without a journal '
          'row', () async {
        await row(oldId, starred: t1);
        await row(newId);

        await remap();

        expect(await queuedTimes(), {'$newId star': t1});
        expect(
          await database.select(database.librarySyncLocalMutationsTable).get(),
          isEmpty,
        );
      }, skip: !sqliteAvailable);

      test('a moved row gets a new id, keeps its time and resets its '
          'backoff', () async {
        await row(oldId);
        await row(newId);
        await pending(oldId, 'unstar', t1);
        await database.customStatement(
          'UPDATE star_sync_queue SET attempt_count = 4, '
          "not_before = 9999999999, last_error_type = 'x'",
        );
        final before = (await database.starSyncDao.getPendingActions()).single;

        await remap();

        final moved = (await database.starSyncDao.getPendingActions()).single;
        expect(moved.id, isNot(before.id));
        expect(moved.itemId, newId);
        expect(moved.queuedAt, before.queuedAt);
        expect(moved.attemptCount, 0);
        expect(moved.notBefore, isNull);
        expect(moved.lastErrorType, isNull);
      }, skip: !sqliteAvailable);

      for (final oldFirst in [true, false]) {
        test('of two same-second queued writes the higher row id wins, '
            '${oldFirst ? 'new' : 'old'} id', () async {
          await row(oldId);
          await row(newId);
          final writes = [(oldId, 'star'), (newId, 'unstar')];
          for (final (id, action) in oldFirst ? writes : writes.reversed) {
            await pending(id, action, t2);
          }

          await remap();

          expect(await queue(), ['$newId ${oldFirst ? 'unstar' : 'star'}']);
        }, skip: !sqliteAvailable);
      }

      test('a journal tie does not protect the new id', () async {
        await row(oldId, starred: t2);
        await row(newId);
        await journal(newId, 'star', t2);

        await remap();

        expect(await liked(), isTrue);
      }, skip: !sqliteAvailable);

      test('a journal row of another entity type is ignored', () async {
        await row(oldId, starred: t1);
        await row(newId);
        await database
            .into(database.librarySyncLocalMutationsTable)
            .insert(
              LibrarySyncLocalMutationsTableCompanion.insert(
                entityType: kind == 'song' ? 'album' : 'song',
                entityId: newId,
                operation: 'star',
                createdAt: t2,
              ),
            );

        await remap();

        expect(await liked(), isTrue);
      }, skip: !sqliteAvailable);

      if (!rated) return;

      for (final carriedFirst in [true, false]) {
        test('fan-in: a queued rating beats a carried one, '
            '${carriedFirst ? 'carried' : 'queued'} first', () async {
          await row(oldId, rating: 3);
          await row(other);
          await row(newId);
          await pending(other, '5', t2);

          for (final from in carriedFirst ? [oldId, other] : [other, oldId]) {
            await remap(from);
          }

          expect(await rating(), 5);
          expect(await queue(), ['$newId 5']);
        }, skip: !sqliteAvailable);
      }

      test('chain: a carried rating does not beat a queued one', () async {
        await row(oldId, rating: 3);
        await row(other);
        await row(newId, rating: 5);
        await pending(newId, '5', t2);

        await remap(oldId, other);
        await remap(other);

        expect(await rating(), 5);
        expect(await queue(), ['$newId 5']);
      }, skip: !sqliteAvailable);

      test('chain: a carried rating does not beat a queued removal', () async {
        await row(oldId, rating: 3);
        await row(other);
        await row(newId);
        await pending(newId, '0', t2);

        await remap(oldId, other);
        await remap(other);

        expect(await rating(), isNull);
        expect(await queue(), ['$newId 0']);
      }, skip: !sqliteAvailable);

      test('chain: a carried rating does not replace a value already on the '
          'new row', () async {
        await row(oldId, rating: 3);
        await row(other);
        await row(newId, rating: 5);

        await remap(oldId, other);
        await remap(other);

        expect(await rating(), 5);
        expect(await queue(), isEmpty);
      }, skip: !sqliteAvailable);

      if (rated) {
        // A server that stores 0 for "unrated" (Navidrome albums) must not
        // block the carry, and an old 0 is no rating.
        test('a rating is carried onto a stored 0', () async {
          await row(oldId, rating: 4);
          await row(newId, rating: 0);

          await remap();

          expect(await rating(), 4);
          expect(await queue(), ['$newId 4']);
        }, skip: !sqliteAvailable);

        test('an old stored 0 is not queued', () async {
          await row(oldId, rating: 0);
          await row(newId);

          await remap();

          expect(await rating(), isNull);
          expect(await queue(), isEmpty);
        }, skip: !sqliteAvailable);

        test('a queued rating removal stays a removal', () async {
          await row(oldId);
          await row(newId, rating: 0);
          await pending(oldId, '0', t1);

          await remap();

          expect(await rating(), isNull);
          expect(await queue(), ['$newId 0']);
        }, skip: !sqliteAvailable);

        test('chain: a carried rating moves onto a stored 0', () async {
          await row(oldId, rating: 3);
          await row('hop');
          await row(newId, rating: 0);

          await remap(oldId, 'hop');
          await remap('hop');

          expect(await rating(), 3);
          expect(await queue(), ['$newId 3']);
        }, skip: !sqliteAvailable);
      }

      test('a pending like on the old id stays a user write', () async {
        await row(oldId, starred: t1);
        await row(newId);
        await pending(oldId, 'star', t1);

        await remap();

        final queued = await database.starSyncDao.getPendingActions();
        expect(queued.single.itemId, newId);
        expect(queued.single.id, isPositive);
      }, skip: !sqliteAvailable);

      if (rated) {
        test(
          'chain: a rating carried twice still yields to a rated row',
          () async {
            await row(oldId, rating: 3);
            await row('hop-1');
            await row('hop-2');
            await row(newId, rating: 5);

            await remap(oldId, 'hop-1');
            await remap('hop-1', 'hop-2');
            await remap('hop-2');

            expect(await rating(), 5);
            expect(await database.starSyncDao.getPendingActions(), isEmpty);
          },
          skip: !sqliteAvailable,
        );

        test('a journalled like does not date the old rating', () async {
          await row(oldId, rating: 3);
          await row(newId);
          await journal(oldId, 'star', t2);

          await remap();

          final queued = await database.starSyncDao.getPendingActions(
            operation: 'rating',
          );
          expect(
            queued.single.queuedAt,
            isA<DateTime>().having(
              (at) => at.millisecondsSinceEpoch,
              'epoch',
              0,
            ),
          );
        }, skip: !sqliteAvailable);

        test('a later journalled like does not outrank a rating removal on the '
            'new id', () async {
          await row(oldId, rating: 3);
          await row(newId);
          await journal(newId, 'rating', t2);
          await journal(oldId, 'star', t3);

          await remap();

          expect(await rating(), isNull);
        }, skip: !sqliteAvailable);
      }

      test('chain: a carried value still reaches the last id', () async {
        await row(oldId, starred: t1, rating: 3);
        await row(other);
        await row(newId);

        await remap(oldId, other);
        await remap(other);

        expect(await liked(), isTrue);
        expect(await rating(), 3);
        expect(await queuedTimes(), {
          '$newId star': t1,
          '$newId 3': epoch.toUtc(),
        });
      }, skip: !sqliteAvailable);

      test('a carried rating keeps its real write time', () async {
        await row(oldId, rating: 3);
        await row(newId);
        await journal(oldId, 'rating', t2);

        await remap();

        expect(await queuedTimes(), {'$newId 3': t2});
        expect(
          await database.select(database.librarySyncLocalMutationsTable).get(),
          hasLength(1),
        );
      }, skip: !sqliteAvailable);

      test('a star journal on the new id does not protect the '
          'rating', () async {
        await row(oldId, rating: 3);
        await row(newId);
        await journal(newId, 'star', t2);

        await remap();

        expect(await rating(), 3);
      }, skip: !sqliteAvailable);

      test('a pending rating on the old id replaces the new one', () async {
        await row(oldId, rating: 5);
        await row(newId, rating: 2);
        await pending(oldId, '5', t2);

        await remap();

        expect(await rating(), 5);
        expect(await queue(), ['$newId 5']);
      }, skip: !sqliteAvailable);

      test('a pending rating removal on the old id clears the new '
          'row', () async {
        await row(oldId);
        await row(newId, rating: 4);
        await pending(oldId, '0', t2);

        await remap();

        expect(await rating(), isNull);
        expect(await queue(), ['$newId 0']);
      }, skip: !sqliteAvailable);

      test('a carried rating is queued for the server', () async {
        await row(oldId, rating: 3);
        await row(newId);

        await remap();

        expect(await rating(), 3);
        expect(await queue(), ['$newId 3']);
      }, skip: !sqliteAvailable);

      test('a journalled rating removal on the new id beats an undated '
          'rating', () async {
        await row(oldId, rating: 3);
        await row(newId);
        await journal(newId, 'rating', t1);

        await remap();

        expect(await rating(), isNull);
        expect(await queue(), isEmpty);
      }, skip: !sqliteAvailable);

      test('a newer delivered rating beats an older journal on the new '
          'id', () async {
        await row(oldId, rating: 3);
        await row(newId);
        await journal(newId, 'rating', t1);
        await journal(oldId, 'rating', t2);

        await remap();

        expect(await rating(), 3);
        expect(await queue(), ['$newId 3']);
      }, skip: !sqliteAvailable);
    });
  }

  test('a pending star without an old song row keeps the new like', () async {
    await database.starSyncDao.setStarred(
      itemId: 'server-song',
      itemType: 'song',
      liked: true,
    );
    await database.customStatement('DELETE FROM library_sync_local_mutations');
    await database.customStatement(
      "UPDATE star_sync_queue SET item_id = 'gone-song'",
    );

    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'gone-song',
      canonicalSongId: 'server-song',
      matchReason: 'test',
    );

    expect(await database.libraryDao.getSongStarred('server-song'), isNotNull);
    final queued = await database.starSyncDao.getPendingActions();
    expect(queued.single.itemId, 'server-song');
    expect(queued.single.action, 'star');
  }, skip: !sqliteAvailable);

  test('a pending star without an old row likes the new one', () async {
    await database.starSyncDao.queueStarAction(
      itemId: 'gone-song',
      itemType: 'song',
      action: 'star',
    );
    final queuedAt =
        (await database.starSyncDao.getPendingActions()).single.queuedAt;

    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'gone-song',
      canonicalSongId: 'server-song',
      matchReason: 'test',
    );

    expect(await database.libraryDao.getSongStarred('server-song'), queuedAt);
  }, skip: !sqliteAvailable);

  test('a remote copy queue row never changes the library song', () async {
    await database.customStatement(
      "UPDATE songs SET user_rating = 4, starred = 1 WHERE id = 'server-song'",
    );
    for (final (operation, action) in [('rating', '0'), ('star', 'unstar')]) {
      await database
          .into(database.starSyncQueueTable)
          .insert(
            StarSyncQueueTableCompanion.insert(
              itemId: 'remote-song',
              itemType: 'song',
              operation: Value(operation),
              action: action,
              queuedAt: DateTime.now(),
            ),
          );
    }

    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'test',
    );

    final row = await database
        .customSelect("SELECT * FROM songs WHERE id = 'server-song'")
        .getSingle();
    expect(row.read<int>('user_rating'), 4);
    expect(row.data['starred'], isNotNull);
    expect(await database.starSyncDao.getPendingActions(), isEmpty);
  }, skip: !sqliteAvailable);

  test('a remote copy rating is carried without queueing it', () async {
    await database.customStatement(
      "UPDATE songs SET user_rating = 4 WHERE id = 'remote-song'",
    );

    await database.songIdentityDao.remapSongIdentity(
      oldSongId: 'remote-song',
      canonicalSongId: 'server-song',
      matchReason: 'test',
    );

    final rows = await database
        .customSelect("SELECT user_rating FROM songs WHERE id = 'server-song'")
        .getSingle();
    expect(rows.read<int>('user_rating'), 4);
    expect(await database.starSyncDao.getPendingActions(), isEmpty);
  }, skip: !sqliteAvailable);

  test(
    'getAliasesFor maps only the asked song ids to their library ids',
    () async {
      Future<void> alias(String kind, String old, String target) => database
          .into(database.entityIdentityAliasTable)
          .insert(
            EntityIdentityAliasTableCompanion.insert(
              entityType: kind,
              oldId: old,
              newId: target,
              matchReason: 'recordingMbid',
              matchedAt: DateTime.utc(2026, 1, 1),
            ),
          );
      await alias('song', 'remote-song', 'server-song');
      await alias('song', 'remote-other', 'server-other');
      // An album alias on the same old id must not leak into song results.
      await alias('album', 'remote-album', 'server-album');

      expect(
        await database.songIdentityDao.getAliasesFor([
          'remote-song',
          'remote-song',
          'remote-album',
          'unknown',
        ]),
        {'remote-song': 'server-song'},
      );
      expect(await database.songIdentityDao.getAliasesFor(const []), isEmpty);
    },
    skip: !sqliteAvailable,
  );

  group('alias cycles (#1850)', () {
    Future<void> song(String id, {bool gone = false}) async {
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: id, title: id),
      ]);
      // An upsert is a sighting on the server, so the mark goes on after it.
      if (gone) {
        await database.customStatement(
          'UPDATE songs SET server_deleted_at = 1 WHERE id = ?',
          [id],
        );
      }
    }

    Future<void> stored(String old, String target) => database
        .into(database.entityIdentityAliasTable)
        .insert(
          EntityIdentityAliasTableCompanion.insert(
            entityType: 'song',
            oldId: old,
            newId: target,
            matchReason: 'recordingMbid',
            matchedAt: DateTime.utc(2026),
          ),
        );
    Future<void> rename(String old, String target) =>
        database.songIdentityDao.remapSongIdentity(
          oldSongId: old,
          canonicalSongId: target,
          matchReason: 'manualReview',
        );
    Future<Map<String, String>> aliases() async => {
      for (final alias in await database.songIdentityDao.getAliases())
        alias.oldSongId: alias.canonicalSongId,
    };

    test('a rename back removes the reverse alias', () async {
      await song('a');
      await song('b');
      await rename('a', 'b');
      await song('a');
      await rename('b', 'a');
      expect(await aliases(), {'b': 'a'});
    }, skip: !sqliteAvailable);

    test('an id that comes back after two renames has no alias left', () async {
      await song('a');
      await song('b');
      await rename('a', 'b');
      await song('c');
      await rename('b', 'c');
      await song('a');
      await rename('c', 'a');
      expect(await aliases(), {'b': 'c', 'c': 'a'});
      expect(await database.songIdentityDao.resolveCanonicalId('b'), 'a');
    }, skip: !sqliteAvailable);

    // Stored by an earlier version: the row order must not decide.
    for (final reversed in [false, true]) {
      for (final (name, a, b, expected) in [
        ('a is live', false, null, {'b': 'a'}),
        ('b is live', null, false, {'a': 'b'}),
        ('a left the server', true, false, {'a': 'b'}),
        ('both are live', false, false, <String, String>{}),
        ('neither has a row', null, null, <String, String>{}),
      ]) {
        test('a stored cycle, $name${reversed ? ', reversed' : ''}', () async {
          if (a != null) await song('a', gone: a);
          if (b != null) await song('b', gone: b);
          final rows = [('a', 'b'), ('b', 'a')];
          for (final (old, target) in reversed ? rows.reversed : rows) {
            await stored(old, target);
          }
          expect(await aliases(), expected);
          for (final id in ['a', 'b']) {
            expect(
              await database.songIdentityDao.resolveCanonicalId(id),
              expected[id] ?? id,
            );
          }
          expect(
            await database.songIdentityDao.getAliasesFor(['a', 'b']),
            expected,
          );
        }, skip: !sqliteAvailable);
      }
    }

    Future<Map<String, String>> storedRows() async => {
      for (final row
          in await database.select(database.entityIdentityAliasTable).get())
        row.oldId: row.newId,
    };

    test('a rename back stores no reverse row', () async {
      await song('a');
      await song('b');
      await rename('a', 'b');
      await song('a');
      await rename('b', 'a');
      expect(await storedRows(), {'b': 'a'});
    }, skip: !sqliteAvailable);

    test('a plain rename back leaves older rows as they are', () async {
      await song('z');
      await song('a');
      await rename('z', 'a');
      await song('b');
      await rename('a', 'b');
      await song('a');
      await rename('b', 'a');
      expect(await storedRows(), {'z': 'a', 'b': 'a'});
    }, skip: !sqliteAvailable);

    test('an id given to another song leaves older renames of it', () async {
      await song('a');
      await song('b');
      await rename('a', 'b');
      await song('c');
      await rename('b', 'c');
      await song('b'); // Another song now has the id.
      await song('x');
      await rename('x', 'b');
      expect(await storedRows(), {'a': 'c', 'x': 'b'});
    }, skip: !sqliteAvailable);

    test('a rename back over two renames ends at the returned id', () async {
      await song('a');
      await song('b');
      await rename('a', 'b');
      await song('c');
      await rename('b', 'c');
      await song('b');
      await rename('c', 'b');
      expect(await aliases(), {'a': 'b', 'c': 'b'});
      expect(await database.songIdentityDao.resolveCanonicalId('a'), 'b');
    }, skip: !sqliteAvailable);

    test('stored cycles cost no query each', () async {
      Future<(int, int)> queries(int cycles) async {
        final counter = StatementCounter();
        final counted = createTestDatabase(interceptor: counter);
        addTearDown(counted.close);
        for (var i = 0; i < cycles; i++) {
          await counted.libraryDao.upsertSongs([
            SongsTableCompanion.insert(id: 'a$i', title: 'Song'),
          ]);
          for (final (old, target) in [('a$i', 'b$i'), ('b$i', 'a$i')]) {
            await counted
                .into(counted.entityIdentityAliasTable)
                .insert(
                  EntityIdentityAliasTableCompanion.insert(
                    entityType: 'song',
                    oldId: old,
                    newId: target,
                    matchReason: 'recordingMbid',
                    matchedAt: DateTime.utc(2026),
                  ),
                );
          }
        }
        counter.count = 0;
        final all = await counted.songIdentityDao.getAliases();
        final forAll = counter.count;
        counter.count = 0;
        final some = await counted.songIdentityDao.getAliasesFor([
          for (var i = 0; i < cycles; i++) 'b$i',
        ]);
        expect(all, hasLength(cycles));
        expect(some, {for (var i = 0; i < cycles; i++) 'b$i': 'a$i'});
        return (forAll, counter.count);
      }

      expect(await queries(30), await queries(3));
    }, skip: !sqliteAvailable);

    test('getAliasesFor follows a chain to its end', () async {
      await stored('a', 'b');
      await stored('b', 'c');
      expect(await database.songIdentityDao.getAliasesFor(['a']), {'a': 'c'});
    }, skip: !sqliteAvailable);
  });

  test('parent evidence outlives the like only while a write is queued, and '
      'reads where the songs are now', () async {
    await database.libraryDao.upsertAlbums([
      for (final id in ['queued', 'plain'])
        AlbumsTableCompanion.insert(
          id: id,
          name: id,
          starred: Value(DateTime.utc(2026)),
        ),
    ]);
    await database.libraryDao.upsertAlbums([
      for (final id in ['next-queued', 'next-plain', 'later'])
        AlbumsTableCompanion.insert(id: id, name: id),
    ]);
    await database.libraryDao.upsertSongs([
      for (final id in ['queued', 'plain'])
        SongsTableCompanion.insert(
          id: 'song-$id',
          title: id,
          albumId: Value(id),
        ),
    ]);
    await database.libraryDao.upsertSongs([
      for (final id in ['queued', 'plain'])
        SongsTableCompanion.insert(
          id: 'song-$id',
          title: id,
          albumId: Value('next-$id'),
        ),
    ]);
    await database.starSyncDao.setStarred(
      itemId: 'queued',
      itemType: 'album',
      liked: false,
    );
    await database.customStatement('UPDATE albums SET starred = NULL');
    await database.customStatement(
      "UPDATE songs SET album_id = 'later' WHERE id = 'song-queued'",
    );

    await database.songIdentityDao.pruneParentMoves();
    final parent = (await database.songIdentityDao.getMovedParents()).single;
    expect(parent.oldId, 'queued');
    expect(parent.recorded, {'next-queued'});
    expect(parent.current, {
      'later': {'song-queued'},
    });
  });

  test('settled parent evidence wakes only for a song that moves on', () async {
    await database.libraryDao.upsertAlbums([
      AlbumsTableCompanion.insert(
        id: 'old',
        name: 'old',
        starred: Value(DateTime.utc(2026)),
      ),
      for (final id in ['a', 'b', 'c'])
        AlbumsTableCompanion.insert(id: id, name: id),
    ]);
    Future<void> songOn(String album) => database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        id: 'song',
        title: 'song',
        albumId: Value(album),
      ),
    ]);
    Future<void> settle() =>
        database.customStatement('UPDATE parent_moves SET settled = 1');
    Future<Set<String>> active() async => {
      for (final parent in await database.songIdentityDao.getMovedParents())
        ...parent.recorded,
    };
    await songOn('old');
    await songOn('a');
    await settle();
    expect(await active(), isEmpty);

    // The target got a new id: a remap moved the row already.
    await database.customStatement("UPDATE songs SET album_id = 'b'");
    await songOn('b');
    expect(await active(), isEmpty);
    expect(
      (await database.select(database.parentMoveTable).get()).single.targetId,
      'b',
    );

    await songOn('c');
    expect(await active(), {'c'});

    // Back on the old parent and gone again: a new departure.
    await songOn('old');
    await songOn('c');
    await settle();
    await database.customStatement("UPDATE songs SET album_id = 'old'");
    await songOn('c');
    expect(await active(), {'c'});
  }, skip: !sqliteAvailable);
}

Future<int> _count(NavisDatabase database, String table, String songId) async {
  final row = await database
      .customSelect(
        'SELECT COUNT(*) AS count FROM $table WHERE song_id = ?;',
        variables: <Variable<Object>>[Variable<String>(songId)],
      )
      .getSingle();
  return row.read<int>('count');
}
