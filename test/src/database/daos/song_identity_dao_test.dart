import 'dart:io';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/library/data/song_identity_reconciler.dart';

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

  test('notifies playback before deleting a provisional identity', () async {
    var callbackObservedProvisionalRow = false;
    final canonical = await database.libraryDao.getSongById('server-song');

    final session = await SongIdentityReconciler(
      database.songIdentityDao,
      onBeforeRemap: (aliases) async {
        expect(aliases, <String, String>{'remote-song': 'server-song'});
        callbackObservedProvisionalRow =
            await database.libraryDao.getSongById('remote-song') != null;
      },
      readActiveSongId: () => 'remote-song',
    ).startSession();
    await session.reconcile(<SongsTableData>[canonical!]);
    await session.finalize();
    final summary = session.summary;

    expect(callbackObservedProvisionalRow, isTrue);
    expect(summary.aliases, hasLength(1));
    expect(await database.libraryDao.getSongById('remote-song'), isNull);
  }, skip: !sqliteAvailable);

  test('aborts identity deletion when playback handoff fails', () async {
    final canonical = await database.libraryDao.getSongById('server-song');

    final session = await SongIdentityReconciler(
      database.songIdentityDao,
      onBeforeRemap: (_) =>
          Future<void>.error(StateError('playback handoff failed')),
    ).startSession();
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
          final session = await SongIdentityReconciler(
            database.songIdentityDao,
            onBeforeRemap: (aliases) async => playerAliases.addAll(aliases),
            readActiveSongId: () => 'remote-song',
          ).startSession();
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
        retainOldCacheFile: true,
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

  test('transfers absence evidence and mutation journal to the replacement identity', () async {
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
    expect(absenceRows.single.read<String>('entity_id'), 'server-song');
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
  }, skip: !sqliteAvailable);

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

  test('provisional collection keeps a songless album or artist the user liked, not one only rated', () async {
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
    // Rated-only rows are not preserved by #716, so nothing holds them.
    expect(await database.libraryDao.getAlbumById('album-rated'), isNull);
    expect(await database.libraryDao.getAlbumById('album-plain'), isNull);
    expect(await database.libraryDao.getArtistById('artist-liked'), isNotNull);
    expect(await database.libraryDao.getArtistById('artist-plain'), isNull);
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

      Future<void> remap() async {
        switch (kind) {
          case 'song':
            await database.songIdentityDao.remapSongIdentity(
              oldSongId: oldId,
              canonicalSongId: newId,
              matchReason: 'test',
            );
          case 'album':
            await database.songIdentityDao.remapAlbumIdentity(
              oldAlbumId: oldId,
              canonicalAlbumId: newId,
              matchReason: 'test',
            );
          default:
            await database.songIdentityDao.remapArtistIdentity(
              oldArtistId: oldId,
              canonicalArtistId: newId,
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

      if (!rated) return;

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
