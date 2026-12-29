import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service/audio_service.dart' show AudioServiceShuffleMode;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import '../../../../helpers/test_database.dart';
import 'navis_audio_handler_navigation_harness.dart';

/// A saved queue or the play history may hold a song the server lost: its row
/// stays for its like and history, it can never play, and the rest must.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)> open(
    int count, {
    required List<String> gone,
    int savedQueueIndex = 0,
    Future<void> Function(NavisDatabase db)? seed,
  }) async {
    final dir = await Directory.systemTemp.createTemp('navis-gone-');
    final (handler, player, db) = await createHandler(
      dir,
      count,
      savedQueueIndex: savedQueueIndex,
      seed: (db) async {
        for (final id in gone) {
          await db.customStatement(
            'DELETE FROM cached_tracks WHERE song_id = ?',
            [id],
          );
          await db.customStatement(
            'UPDATE songs SET starred = 1, server_deleted_at = 1, '
            "catalog_availability = 'confirmedMissing' WHERE id = ?",
            [id],
          );
        }
        await seed?.call(db);
      },
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    return (handler, player, db);
  }

  Future<List<String>> starred(NavisDatabase db) async =>
      (await db.libraryDao.getStarredIds('song', serverId: null)).toList();

  for (final (name, count, index, gone, current) in [
    ('the next song', 3, 0, ['song-1'], 'song-0'),
    ('a song before the current one', 4, 2, ['song-0'], 'song-2'),
    ('the current song', 3, 1, ['song-1'], 'song-2'),
    ('the last, current song', 3, 2, ['song-2'], 'song-1'),
    ('the current song of a long queue', 70, 40, ['song-40'], 'song-41'),
  ]) {
    test('Play keeps the saved queue when $name left the server', () async {
      final (handler, player, db) = await open(
        count,
        gone: gone,
        savedQueueIndex: index,
      );
      await pumpEventQueue(times: 200);
      final left = [
        for (var i = 0; i < count; i++)
          if (!gone.contains('song-$i')) 'song-$i',
      ];
      expect(handler.snapshot.currentSongId, current);
      expect(handler.snapshot.queueSongIds, left);

      await handler.play();
      await until(() => player.isPlaying, reason: 'plays');
      expect(handler.snapshot.currentSongId, current);
      expect(handler.snapshot.queueSongIds, left);
      expect(await starred(db), gone);
    }, skip: !sqliteAvailable);
  }

  test('the shorter queue is saved together with its index', () async {
    final (handler, player, db) = await open(
      4,
      gone: ['song-0'],
      savedQueueIndex: 2,
    );
    await pumpEventQueue(times: 200);
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    await handler.pause();
    await handler.debugFlushQueuePersistence();
    final items = await db.playQueueDao.getQueueItems();
    final state = await db.playQueueDao.getQueueState();
    expect(items.map((song) => song.id), ['song-1', 'song-2', 'song-3']);
    expect(items[state!.currentIndex!].id, 'song-2');
  }, skip: !sqliteAvailable);

  test('Play without a queue skips a recent song the server lost', () async {
    final (handler, player, db) = await open(
      2,
      gone: ['song-1'],
      savedQueueIndex: -1,
      seed: (db) => db.customStatement(
        "INSERT INTO play_history (song_id, played_at) VALUES ('song-0', 1), "
        "('song-1', 2)",
      ),
    );
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-0']);
    expect(await starred(db), ['song-1']);
    expect(await db.select(db.playHistoryTable).get(), hasLength(2));
  }, skip: !sqliteAvailable);

  test('an edit of the restored queue hits the row the user sees', () async {
    final (handler, _, _) = await open(5, gone: ['song-0'], savedQueueIndex: 1);
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds[2], 'song-3');
    await handler.removeAt(2);
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-2', 'song-4']);
  }, skip: !sqliteAvailable);

  test('adding to an empty queue starts at the first song left', () async {
    final (handler, player, db) = await open(
      3,
      gone: ['song-0'],
      savedQueueIndex: -1,
    );
    await handler.addToQueue(['song-0', 'song-1', 'song-2']);
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-2']);
    expect(await starred(db), ['song-0']);
  }, skip: !sqliteAvailable);

  test('Android Auto plays a playlist whose first song left', () async {
    final (handler, player, db) = await open(
      3,
      gone: ['song-0'],
      savedQueueIndex: -1,
      seed: (db) async {
        await db.customStatement(
          "INSERT INTO playlists (id, name) VALUES ('p', 'Mix')",
        );
        for (var i = 0; i < 3; i++) {
          await db.customStatement(
            'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
            "VALUES ('p', 'song-$i', $i)",
          );
        }
      },
    );
    await handler.playFromMediaId(AutoMediaId.playlist('p'));
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-2']);
    expect(await starred(db), ['song-0']);
  }, skip: !sqliteAvailable);

  test('downloads this iOS launch cannot find stay in the queue', () async {
    final (handler, _, db) = await open(
      3,
      gone: [],
      seed: (db) async {
        await db.customStatement(
          "UPDATE songs SET server_deleted_at = 1 WHERE id = 'song-1'",
        );
        await db.customStatement(
          "UPDATE cached_tracks SET file_path = '/stale/1.mp3' "
          "WHERE song_id = 'song-1'",
        );
        db.containerRebaseFailed = true;
      },
    );
    await pumpEventQueue(times: 200);
    try {
      await handler.play();
    } on Object {
      // Not playable in this launch.
    }
    await handler.debugFlushQueuePersistence();
    expect(
      [for (final song in await db.playQueueDao.getQueueItems()) song.id],
      ['song-0', 'song-1', 'song-2'],
    );
  }, skip: !sqliteAvailable);

  Future<void> hide(
    NavisDatabase db,
    String id, {
    bool download = false,
  }) async {
    await db.customStatement(
      'UPDATE songs SET starred = 1, server_deleted_at = 1 WHERE id = ?',
      [id],
    );
    if (!download) {
      await db.customStatement('DELETE FROM cached_tracks WHERE song_id = ?', [
        id,
      ]);
    }
  }

  /// The saved rows, current index and position.
  Future<List<Object?>> saved(NavisDatabase db) async {
    final state = await db.playQueueDao.getQueueState();
    return [
      await db.playQueueDao.getQueueSongIds(),
      state?.currentIndex,
      state?.positionMs,
    ];
  }

  Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)> custom(
    int count, {
    required Future<void> Function(NavisDatabase db) seed,
    bool? desktop,
    RollingCacheManager Function(CacheDao)? cache,
    PlayQueueDao Function(NavisDatabase)? queueDao,
    bool waitForReady = true,
    SubsonicApiClient Function()? readApiClient,
  }) async {
    final dir = await Directory.systemTemp.createTemp('navis-gone-');
    final (handler, player, db) = await createHandler(
      dir,
      count,
      desktopRuntimeOverride: desktop,
      rollingCache: cache,
      createPlayQueueDao: queueDao,
      seed: seed,
      waitForReady: waitForReady,
      readApiClient: readApiClient,
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    return (handler, player, db);
  }

  Future<void> Function(NavisDatabase) queueOf(
    List<String> ids, {
    required int index,
    int positionMs = 5000,
    List<String> gone = const [],
  }) => (db) async {
    await db.playQueueDao.saveQueue(
      songIds: ids,
      currentIndex: index,
      positionMs: positionMs,
    );
    for (final id in gone) {
      await hide(db, id);
    }
  };

  const four = ['song-0', 'song-1', 'song-2', 'song-3'];

  /// A download of [id] the server lost, its file not at [path].
  Future<void> lostDownload(NavisDatabase db, String id, String path) async {
    await hide(db, id, download: true);
    await db.customStatement(
      'UPDATE cached_tracks SET file_path = ? WHERE song_id = ?',
      [path, id],
    );
  }

  /// A download folder that is not mounted: outside app storage.
  Future<Directory> drive() async {
    final dir = await Directory.systemTemp.createTemp('navis-drive-');
    addTearDown(() => dir.delete(recursive: true));
    return dir;
  }

  /// A cache manager whose app storage is [support], so a file missing under
  /// `support/audio` is really gone.
  RollingCacheManager Function(CacheDao) inside(Directory support) =>
      (dao) => RollingCacheManager(
        cacheDao: dao,
        readSupportDirectory: () async => support,
      );

  Future<File> stored(Directory support, String name) =>
      File('${support.path}/audio/$name')
          .create(recursive: true)
          .then((file) => file.writeAsBytes([1, 2, 3]));

  Future<void> mix(NavisDatabase db, int count) async {
    await db.customStatement(
      "INSERT INTO playlists (id, name) VALUES ('p', 'Mix')",
    );
    for (var i = 0; i < count; i++) {
      await db.customStatement(
        'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
        "VALUES ('p', 'song-$i', $i)",
      );
    }
  }

  Future<void> attempt(Future<void> Function() command) async {
    try {
      await command();
    } on Object {
      // Not playable while the drive is away.
    }
    await pumpEventQueue(times: 200);
  }

  test('a download whose file vanished is skipped by Play too', () async {
    final support = await drive();
    final vanishing = await stored(support, '1.mp3');
    final (handler, player, db) = await custom(
      3,
      cache: inside(support),
      seed: (db) async {
        await queueOf(['song-0', 'song-1', 'song-2'], index: 0)(db);
        await lostDownload(db, 'song-1', vanishing.path);
      },
    );
    // Startup only lists: the files are not judged yet.
    await pumpEventQueue(times: 200);
    await vanishing.delete();
    const all = ['song-0', 'song-1', 'song-2'];
    expect(handler.snapshot.queueSongIds, all);
    expect(await db.playQueueDao.getQueueSongIds(), all);
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-0', 'song-2']);
    expect(await starred(db), ['song-1']);
    expect(await db.cacheDao.getCachedTrack('song-1'), isNull);
  }, skip: !sqliteAvailable);

  for (final (name, count, index, away, resume) in [
    ('the current song', 3, 1, 1, false),
    ('another song', 3, 0, 1, false),
    ('the current of 70 songs', 70, 40, 40, false),
    ('a song resumed from Android Auto', 3, 1, 1, true),
  ]) {
    test('a download on a drive that is away stays saved: $name', () async {
      final dir = await drive();
      final file = File('${dir.path}/lost.mp3');
      final ids = [for (var i = 0; i < count; i++) 'song-$i'];
      final (handler, _, db) = await custom(
        count,
        seed: (db) async {
          await queueOf(ids, index: index)(db);
          await lostDownload(db, 'song-$away', file.path);
        },
      );
      await pumpEventQueue(times: 200);
      await attempt(
        () => resume
            ? handler.playFromMediaId(AutoMediaRoot.resumeQueue)
            : handler.play(),
      );
      // Release 1.5 kept the saved place too. Dev does so only while the away
      // song is not the current one: Play moves on from one that cannot be
      // reached, as for an offline song, and the next save keeps the new row.
      final place = index == away ? [ids, index + 1, 0] : [ids, index, 5000];
      Future<void> expectKept(List<Object?> rows) async {
        expect(await saved(db), rows);
        expect(handler.snapshot.queueSongIds, ids);
        expect(await db.cacheDao.getCachedTrack('song-$away'), isNotNull);
        expect(await db.libraryDao.getSongsByIds(['song-$away']), hasLength(1));
      }

      await expectKept([ids, index, 5000]);
      await attempt(handler.pause);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await handler.debugFlushQueuePersistence();
      await expectKept(place);

      // The drive is back: the next start plays the song again.
      await handler.disposeHandler();
      await file.writeAsBytes([1, 2, 3]);
      final dir2 = await drive();
      final (second, player, _) = await createHandler(
        dir2,
        0,
        sharedDatabase: db,
      );
      addTearDown(second.disposeHandler);
      await pumpEventQueue(times: 200);
      expect(second.snapshot.queueSongIds, ids);
      if (index == away) {
        await second.playFromIndex(away);
      } else {
        await second.play();
      }
      await until(() => player.isPlaying, reason: 'plays');
      expect(
        second.snapshot.currentSongId,
        'song-${index == away ? away : index}',
      );
      if (index != away) {
        expect(player.position, const Duration(seconds: 5));
      }
      expect(second.snapshot.queueSongIds, ids);
    }, skip: !sqliteAvailable);
  }

  for (final resume in [false, true]) {
    final name = resume ? 'Resume Queue prepared' : 'prepare';
    test('$name keeps the place of a song that cannot play for now', () async {
      final dir = await drive();
      final file = File('${dir.path}/lost.mp3');
      final (handler, player, db) = await custom(
        4,
        seed: (db) async {
          await queueOf(four, index: 1)(db);
          await lostDownload(db, 'song-1', file.path);
        },
      );
      await pumpEventQueue(times: 200);
      await attempt(
        () => resume
            ? handler.prepareFromMediaId(AutoMediaRoot.resumeQueue)
            : handler.prepare(),
      );
      await handler.debugFlushQueuePersistence();
      expect(await saved(db), [four, 1, 5000]);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.isPlaying, isFalse);

      await file.writeAsBytes([1, 2, 3]);
      await handler.play();
      await until(() => player.isPlaying, reason: 'plays');
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.position, const Duration(seconds: 5));
    }, skip: !sqliteAvailable);
  }

  for (final path in ['Android Auto playlist', 'add to an empty queue']) {
    test('a vanished download does not stop the list: $path', () async {
      final support = await drive();
      final vanishing = await stored(support, '0.mp3');
      final (handler, player, db) = await custom(
        3,
        cache: inside(support),
        seed: (db) async {
          await mix(db, 3);
          await lostDownload(db, 'song-0', vanishing.path);
        },
      );
      await pumpEventQueue(times: 200);
      await vanishing.delete();
      if (path == 'Android Auto playlist') {
        await handler.playFromMediaId(AutoMediaId.playlist('p'));
      } else {
        await handler.addToQueue(['song-0', 'song-1', 'song-2']);
      }
      await until(() => player.isPlaying, reason: 'plays');
      expect(handler.snapshot.queueSongIds, ['song-1', 'song-2']);
      expect(await starred(db), ['song-0']);
      expect(await db.cacheDao.getCachedTrack('song-0'), isNull);
    }, skip: !sqliteAvailable);

    test('a newer queue wins over a slow lookup: $path', () async {
      late _GatedCache cache;
      final (handler, _, db) = await custom(
        4,
        cache: (dao) => cache = _GatedCache(dao),
        seed: (db) async {
          await mix(db, 3);
          // Downloaded, so nothing is left out and the older list could load:
          // the lookups are still awaited.
          await hide(db, 'song-0', download: true);
        },
      );
      await pumpEventQueue(times: 200);
      final older = attempt(
        () => path == 'Android Auto playlist'
            ? handler.playFromMediaId(AutoMediaId.playlist('p'))
            : handler.addToQueue(['song-0', 'song-1']),
      );
      await cache.entered.future;
      handler.notePlaybackReplacement();
      final newer = handler.replaceQueue(['song-3', 'song-2']);
      await pumpEventQueue(times: 200);
      cache.release.complete();
      await newer;
      await older;
      await handler.debugFlushQueuePersistence();
      expect(handler.snapshot.queueSongIds, ['song-3', 'song-2']);
      expect(await db.playQueueDao.getQueueSongIds(), ['song-3', 'song-2']);
    }, skip: !sqliteAvailable);
  }

  // The newest Android Auto command wins, however long an older lookup takes.
  Future<void> twoLists(NavisDatabase db) async {
    await queueOf(['song-5'], index: 0)(db);
    await mix(db, 2);
    await db.customStatement(
      "INSERT INTO playlists (id, name) VALUES ('q', 'Other')",
    );
    for (final i in [3, 4]) {
      await db.customStatement(
        'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
        "VALUES ('q', 'song-$i', $i)",
      );
    }
    await db.customStatement(
      "INSERT OR IGNORE INTO albums (id, name) VALUES ('al', 'Album')",
    );
    await db.customStatement(
      "UPDATE songs SET album_id = 'al' WHERE id IN ('song-0', 'song-1')",
    );
  }

  Future<void> command(
    NavisAudioHandler handler,
    String what,
  ) => switch (what) {
    'play p' => handler.playFromMediaId(AutoMediaId.playlist('p')),
    'prepare p' => handler.prepareFromMediaId(AutoMediaId.playlist('p')),
    'play q' => handler.playFromMediaId(AutoMediaId.playlist('q')),
    'play song' => handler.playFromMediaId(AutoMediaId.song('song-2')),
    'play album' => handler.playFromMediaId(AutoMediaId.album('al')),
    'dead playlist' => handler.playFromMediaId(AutoMediaId.playlist('no')),
    'spoken Mix' || 'spoken Other' => handler.playFromSearch(
      what.substring(7),
      {
        'android.intent.extra.focus': 'vnd.android.cursor.item/playlist',
        'android.intent.extra.playlist': what.substring(7),
      },
    ),
    'play resume' => handler.playFromMediaId(AutoMediaRoot.resumeQueue),
    'prepare resume' => handler.prepareFromMediaId(AutoMediaRoot.resumeQueue),
    // As the app's queue provider replaces a queue.
    'app tap' => (handler..notePlaybackReplacement()).replaceQueue([
      'song-3',
      'song-4',
    ]),
    'prepare dead playlist' => handler.prepareFromMediaId(
      AutoMediaId.playlist('no'),
    ),
    'prepare unknown id' => handler.prepareFromMediaId('nonsense'),
    'prepare no match' => handler.prepareFromSearch('zzzznomatch'),
    'prepare radio' => handler.prepareFromMediaId(AutoMediaRoot.instantRadio),
    'Next' => handler.skipToNext(),
    'Stop' => handler.stop(),
    'Play' => handler.play(),
    _ => handler.pause(),
  };

  const p = ['song-0', 'song-1'];
  const q = ['song-3', 'song-4'];
  const old = ['song-5'];
  for (final (first, second, queue, playing) in [
    ('play p', 'play q', q, true),
    ('prepare p', 'play p', p, true),
    ('play song', 'play q', q, true),
    ('spoken Mix', 'spoken Other', q, true),
    ('play album', 'app tap', q, true),
    ('play song', 'app tap', q, true),
    ('play album', 'Pause', old, false),
    ('play song', 'Stop', old, false),
    // A command that loads nothing cancels nothing.
    ('play p', 'dead playlist', p, true),
    ('play p', 'prepare dead playlist', p, true),
    ('play p', 'prepare unknown id', p, true),
    ('play p', 'prepare no match', p, true),
    ('play p', 'prepare radio', p, true),
    ('play resume', 'prepare dead playlist', old, true),
    ('play p', 'play resume', old, true),
    // Next selects nothing that would outrank a pick still being looked up.
    ('play p', 'Next', p, true),
    ('play resume', 'play q', q, true),
    ('play p', 'prepare resume', p, true),
    // A plain Play is no selection: the pick still loads.
    ('play song', 'Play', ['song-2'], true),
    ('play album', 'Play', p, true),
    ('prepare p', 'Play', p, false),
  ]) {
    test('$first, then $second at once: the newer one wins', () async {
      final (handler, player, _) = await custom(6, seed: twoLists);
      await pumpEventQueue(times: 200);
      final a = attempt(() => command(handler, first));
      final b = attempt(() => command(handler, second));
      await a;
      await b;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(handler.snapshot.queueSongIds, queue);
      expect(player.isPlaying, playing);
    }, skip: !sqliteAvailable);
  }

  for (final (label, car, queue) in [
    ('playlist', AutoMediaId.playlist('q'), q),
    ('song', AutoMediaId.song('song-2'), ['song-2']),
  ]) {
    test('a car $label picked after an app tap beats the tap', () async {
      final (handler, player, db) = await custom(6, seed: twoLists);
      await pumpEventQueue(times: 200);
      final rows = await db.libraryDao.getSongsByIds(['song-5']);
      handler.beginPlaybackSelection(
        'song-5',
        isExternal: true,
        song: rows.single,
      );
      final picked = attempt(() => handler.playFromMediaId(car));
      // The tap is queued once its song is saved: it is not a second tap.
      final tapped = attempt(() => handler.replaceQueueWithData(rows));
      await picked;
      await tapped;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(handler.snapshot.queueSongIds, queue);
      expect(player.isPlaying, isTrue);
    }, skip: !sqliteAvailable);
  }

  test('a station landing for the car does not take a newer pick back', () async {
    final dir = await Directory.systemTemp.createTemp('navis-gone-');
    late NavisAudioHandler handler;
    late List<SongsTableData> station;
    Future<void>? picked;
    final opened = await createHandler(
      dir,
      6,
      seed: twoLists,
      startPersonalRadio: ({required autoPlay, isCurrent}) async {
        // Picked while the station is fetched, and still looked up as it lands.
        picked = attempt(
          () => handler.playFromMediaId(AutoMediaId.playlist('q')),
        );
        if (!(isCurrent?.call() ?? true)) return false;
        // As the app queues a station: the tap, then the songs.
        handler.beginPlaybackSelection(
          'song-5',
          isExternal: false,
          song: station.single,
        );
        await handler.replaceQueueWithData(station);
        return true;
      },
    );
    handler = opened.$1;
    final db = opened.$3;
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    station = await db.libraryDao.getSongsByIds(['song-5']);
    await pumpEventQueue(times: 200);
    await attempt(() => handler.playFromMediaId(AutoMediaRoot.instantRadio));
    await picked;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(handler.snapshot.queueSongIds, q);
  }, skip: !sqliteAvailable);

  test('a Resume during startup is not lost to a dead prepare', () async {
    final (handler, player, _) = await custom(
      6,
      seed: twoLists,
      waitForReady: false,
    );
    final resumed = attempt(
      () => handler.playFromMediaId(AutoMediaRoot.resumeQueue),
    );
    final dead = attempt(
      () => handler.prepareFromMediaId(AutoMediaId.playlist('no')),
    );
    await resumed;
    await dead;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(player.isPlaying, isTrue);
  }, skip: !sqliteAvailable);

  test('Pause during the lookup of a station or a mix takes it back', () async {
    final dir = await Directory.systemTemp.createTemp('navis-gone-');
    bool Function()? station;
    var mixes = 0;
    final (handler, _, db) = await createHandler(
      dir,
      2,
      startPersonalRadio: ({required autoPlay, isCurrent}) async {
        station = isCurrent;
        return true;
      },
      startPreferredMix: (_) async => mixes++,
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    await handler.playFromMediaId(AutoMediaRoot.instantRadio);
    expect(station!(), isTrue);
    await handler.pause();
    expect(station!(), isFalse);
    final mixing = handler.playFromMediaId(AutoMediaRoot.instantMix);
    await handler.pause();
    await mixing;
    expect(mixes, 0);
  }, skip: !sqliteAvailable);

  for (final stop in [false, true]) {
    final name = stop ? 'Stop' : 'Pause';
    for (final tapped in [false, true]) {
      final what = tapped ? 'a playlist song' : 'a playlist';
      test('$name during the lookup of $what wins', () async {
        late _GatedCache cache;
        final (handler, player, db) = await custom(
          4,
          cache: (dao) => cache = _GatedCache(dao),
          seed: (db) async {
            await queueOf(['song-3', 'song-2'], index: 1)(db);
            await mix(db, 3);
            await hide(db, 'song-0', download: true);
          },
        );
        await pumpEventQueue(times: 200);
        final tap = attempt(
          () => handler.playFromMediaId(
            tapped
                ? AutoMediaId.song(
                    'song-1',
                    contextType: AutoMediaContextType.playlist,
                    contextId: 'p',
                  )
                : AutoMediaId.playlist('p'),
          ),
        );
        await cache.entered.future;
        await (stop ? handler.stop() : handler.pause());
        cache.release.complete();
        await tap;
        expect(player.isPlaying, isFalse);
        expect(handler.snapshot.queueSongIds, ['song-3', 'song-2']);
        await handler.debugFlushQueuePersistence();
        expect(await db.playQueueDao.getQueueSongIds(), ['song-3', 'song-2']);
      }, skip: !sqliteAvailable);
    }
  }

  for (final stop in [false, true]) {
    final name = stop ? 'Stop' : 'Pause';
    test('$name during the name lookup of a spoken playlist wins', () async {
      final (handler, player, db) = await custom(
        4,
        seed: (db) async {
          await queueOf(['song-3', 'song-2'], index: 1)(db);
          await mix(db, 3);
        },
      );
      await pumpEventQueue(times: 200);
      // The playlist names are still being read when this is pressed.
      final spoken = handler.playFromSearch('Mix', {
        'android.intent.extra.focus': 'vnd.android.cursor.item/playlist',
        'android.intent.extra.playlist': 'Mix',
      });
      await (stop ? handler.stop() : handler.pause());
      await spoken;
      await pumpEventQueue(times: 200);
      expect(player.isPlaying, isFalse);
      expect(handler.snapshot.queueSongIds, ['song-3', 'song-2']);
      await handler.debugFlushQueuePersistence();
      expect(await db.playQueueDao.getQueueSongIds(), ['song-3', 'song-2']);
    }, skip: !sqliteAvailable);
  }

  test('a tap during the startup restore plays the playlist', () async {
    late _GatedCache cache;
    final (handler, _, db) = await custom(
      4,
      waitForReady: false,
      cache: (dao) => cache = _GatedCache(dao),
      seed: (db) async {
        await queueOf(['song-3', 'song-2'], index: 1)(db);
        await mix(db, 3);
        await hide(db, 'song-0', download: true);
        await hide(db, 'song-3', download: true);
      },
    );
    await cache.entered.future;
    final tap = handler.playFromMediaId(AutoMediaId.playlist('p'));
    await pumpEventQueue(times: 200);
    cache.release.complete();
    await tap;
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds, ['song-0', 'song-1', 'song-2']);
  }, skip: !sqliteAvailable);

  for (final (tapped, next) in [('song-0', 'song-2'), ('song-2', 'song-3')]) {
    test('Android Auto plays on from $tapped in a playlist with a lost '
        'song', () async {
      final (handler, player, db) = await custom(
        4,
        seed: (db) async {
          await mix(db, 4);
          await hide(db, 'song-1');
        },
      );
      await handler.playFromMediaId(
        AutoMediaId.song(
          tapped,
          contextType: AutoMediaContextType.playlist,
          contextId: 'p',
        ),
      );
      await until(() => player.isPlaying, reason: 'plays');
      expect(handler.snapshot.currentSongId, tapped);
      expect(handler.snapshot.queueSongIds, ['song-0', 'song-2', 'song-3']);
      await handler.skipToNext();
      await pumpEventQueue(times: 300);
      expect(handler.snapshot.currentSongId, next);
    }, skip: !sqliteAvailable);
  }

  for (final desktop in [false, true]) {
    test('a position save after a shortened restore opens the same song '
        'next time (${desktop ? 'desktop' : 'phone'})', () async {
      final dir = await Directory.systemTemp.createTemp('navis-gone-');
      final (handler, player, db) = await createHandler(
        dir,
        4,
        desktopRuntimeOverride: desktop,
        seed: queueOf(four, index: 2, gone: ['song-0']),
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      await pumpEventQueue(times: 200);
      // The restore writes nothing: the saved place still names its song.
      expect(await saved(db), [four, 2, 5000]);

      await handler.play();
      await until(() => player.isPlaying, reason: 'plays');
      await handler.pause();
      await handler.seek(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await handler.disposeHandler();
      final [ids as List<String>, index as int, position as int] = await saved(
        db,
      );
      expect(ids[index], 'song-2');
      expect(position, 1000);

      final (second, _, _) = await createHandler(
        dir,
        0,
        desktopRuntimeOverride: desktop,
        sharedDatabase: db,
      );
      addTearDown(second.disposeHandler);
      await pumpEventQueue(times: 200);
      expect(second.snapshot.currentSongId, 'song-2');
      expect(second.snapshot.queueSongIds, ['song-1', 'song-2', 'song-3']);
    }, skip: !sqliteAvailable);
  }

  test('a lost current song restores the next one from its start', () async {
    final (handler, player, db) = await custom(
      4,
      seed: queueOf(four, index: 1, gone: ['song-1']),
    );
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds, ['song-0', 'song-2', 'song-3']);
    expect(handler.snapshot.currentSongId, 'song-2');
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(player.position, Duration.zero);
    await handler.pause();
    await handler.debugFlushQueuePersistence();
    final [ids as List<String>, index as int, _] = await saved(db);
    expect(ids[index], 'song-2');
  }, skip: !sqliteAvailable);

  test('unshuffle restores the original order without the lost song', () async {
    // Unshuffled: 0, 1, 2, 3, 2.
    final (handler, _, db) = await custom(
      4,
      seed: (db) async {
        await db.playQueueDao.saveQueue(
          songIds: ['song-3', 'song-0', 'song-2', 'song-1', 'song-2'],
          originalOrder: [3, 0, 2, 1, 4],
          currentIndex: 2,
          shuffleMode: ShuffleMode.all,
        );
        await hide(db, 'song-0');
      },
    );
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds, [
      'song-3',
      'song-2',
      'song-1',
      'song-2',
    ]);
    await handler.play();
    await handler.pause();
    await handler.debugFlushQueuePersistence();
    expect(
      (await db.playQueueDao.getQueueEntries()).map((e) => e.originalOrder),
      [2, 1, 0, 3],
    );
    await handler.setShuffleMode(AudioServiceShuffleMode.none);
    expect(handler.snapshot.queueSongIds, [
      'song-1',
      'song-2',
      'song-3',
      'song-2',
    ]);
    expect(handler.snapshot.currentSongId, 'song-2');
  }, skip: !sqliteAvailable);

  test('a queue with nothing left keeps its saved rows', () async {
    const all = ['song-0', 'song-1', 'song-2'];
    final (handler, _, db) = await custom(
      3,
      seed: queueOf(all, index: 1, gone: all),
    );
    await pumpEventQueue(times: 200);
    try {
      await handler.play();
    } on Object {
      // Nothing can play.
    }
    await pumpEventQueue(times: 200);
    expect(await saved(db), [all, 1, 5000]);
  }, skip: !sqliteAvailable);

  test('a downloaded song the server lost stays and plays', () async {
    final (handler, player, db) = await custom(
      4,
      seed: (db) async {
        await queueOf(four, index: 1, gone: ['song-0'])(db);
        await hide(db, 'song-1', download: true);
      },
    );
    await pumpEventQueue(times: 200);
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.currentSongId, 'song-1');
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-2', 'song-3']);
    await handler.pause();
    await handler.debugFlushQueuePersistence();
    final [ids, index, _] = await saved(db);
    expect(ids, ['song-1', 'song-2', 'song-3']);
    expect(index, 0);
  }, skip: !sqliteAvailable);

  for (final startup in [true, false]) {
    test('a new queue issued during the restore wins '
        '(${startup ? 'startup' : 'Play'})', () async {
      late _GatedCache cache;
      final (handler, _, db) = await custom(
        4,
        // The startup restore is what the gate holds.
        waitForReady: !startup,
        cache: (dao) => cache = _GatedCache(dao),
        seed: startup
            ? queueOf(four, index: 1, gone: ['song-0'])
            : (db) => hide(db, 'song-0'),
      );
      Future<void>? play;
      if (!startup) {
        await pumpEventQueue(times: 200);
        await db.playQueueDao.saveQueue(songIds: four, currentIndex: 1);
        play = handler.play();
      }
      await cache.entered.future;
      final replace = handler.replaceQueue(['song-3', 'song-2']);
      await pumpEventQueue(times: 200);
      cache.release.complete();
      await replace;
      await play;
      await pumpEventQueue(times: 200);
      await handler.debugFlushQueuePersistence();
      expect(await db.playQueueDao.getQueueSongIds(), ['song-3', 'song-2']);
      expect(handler.snapshot.queueSongIds, ['song-3', 'song-2']);
    }, skip: !sqliteAvailable);
  }

  test('a failed write keeps the saved queue and its rows', () async {
    late _ReadOnlyQueueDao dao;
    final (handler, player, db) = await custom(
      4,
      queueDao: (db) => dao = _ReadOnlyQueueDao(db),
      seed: queueOf(four, index: 2, gone: ['song-0']),
    );
    await pumpEventQueue(times: 200);
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    await handler.pause();
    await handler.debugFlushQueuePersistence();
    expect(dao.refused, isPositive);
    // The long list stays saved, so the index still names the same song.
    expect(await saved(db), [four, 2, 5000]);
  }, skip: !sqliteAvailable);

  test('a new queue leaves out a lost song and one of another server, and '
      'starts on the first song left', () async {
    const theirs = 'x~other234';
    final support = await drive();
    final lost = await stored(support, '1.mp3');
    final kept = await stored(support, 'theirs.mp3');
    final (handler, player, db) = await custom(
      4,
      cache: inside(support),
      readApiClient: _otherServerKnown,
      seed: (db) async {
        await db.libraryDao.upsertSongs([
          SongsTableCompanion.insert(id: theirs, title: 'Theirs'),
        ]);
        await db.customStatement('UPDATE songs SET starred = 1 WHERE id = ?', [
          theirs,
        ]);
        await db.customStatement(
          'INSERT INTO play_history (song_id, played_at) VALUES (?, 1)',
          [theirs],
        );
        await lostDownload(db, 'song-1', lost.path);
        // Cached, not downloaded: still nothing to play it from here.
        await db.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: theirs,
            filePath: kept.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.rolling,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
      },
    );
    // Startup is over before the files go, so only this load can judge them.
    await pumpEventQueue(times: 200);
    expect(await db.cacheDao.getCachedTrack('song-1'), isNotNull);
    expect(await db.cacheDao.getCachedTrack(theirs), isNotNull);
    await lost.delete();
    await kept.delete();

    // Both ahead of the start: either one kept would be what is loaded.
    await handler.addToQueue([
      'song-1',
      theirs,
      'song-2',
      'song-3',
    ], expandMatchFlows: false);
    await until(() => player.isPlaying, reason: 'plays');

    expect(handler.snapshot.currentSongId, 'song-2');
    expect(handler.snapshot.queueSongIds, ['song-2', 'song-3']);
    // The lost one was repaired; the unreachable one was not judged.
    expect(await db.cacheDao.getCachedTrack('song-1'), isNull);
    expect(await db.cacheDao.getCachedTrack(theirs), isNotNull);
    expect(await starred(db), ['song-1', theirs]);
    final row = (await db.libraryDao.getSongsByIds([theirs])).single;
    expect(row.serverDeletedAt, isNull);
    expect(await db.select(db.playHistoryTable).get(), hasLength(1));
  }, skip: !sqliteAvailable);

  test('a failed download lookup leaves no song out of a new queue', () async {
    const theirs = 'x~other234';
    final (handler, _, _) = await custom(
      3,
      cache: _BrokenCache.new,
      readApiClient: _otherServerKnown,
      seed: (db) => db.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: theirs, title: 'Theirs'),
      ]),
    );

    // Nothing is left out, so the other server's row is what fails the load,
    // not the lookup.
    await expectLater(
      handler.addToQueue(['song-0', theirs, 'song-2'], expandMatchFlows: false),
      throwsA(isA<PlaybackSourceUnavailableException>()),
    );
  }, skip: !sqliteAvailable);

  test('a failed download lookup keeps the saved queue', () async {
    final (handler, _, db) = await custom(
      4,
      cache: _BrokenCache.new,
      seed: queueOf(four, index: 2, gone: ['song-0']),
    );
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds, four);
    expect(await db.playQueueDao.getQueueSongIds(), four);
  }, skip: !sqliteAvailable);
}

SubsonicApiClient _otherServerKnown() => SubsonicApiClient(
  idKey: '',
  readKnownIdKeys: () => {'other234'},
  baseUrl: 'https://example.com',
  authConfig: const SubsonicAuthConfig(
    username: 'alice',
    password: 'secret',
    apiVersion: '1.16.1',
  ),
  enableLogging: false,
);

class _GatedCache extends RollingCacheManager {
  _GatedCache(CacheDao dao) : super(cacheDao: dao);
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Set<String>> getPermanentlyCachedSongIds() async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return super.getPermanentlyCachedSongIds();
  }
}

class _BrokenCache extends RollingCacheManager {
  _BrokenCache(CacheDao dao) : super(cacheDao: dao);

  @override
  Future<Set<String>> getPermanentlyCachedSongIds() async =>
      throw StateError('database is locked');
}

class _ReadOnlyQueueDao extends PlayQueueDao {
  _ReadOnlyQueueDao(super.attachedDatabase);
  int refused = 0;

  @override
  Future<bool> saveQueue({
    int? currentIndex,
    required List<String> songIds,
    ShuffleMode shuffleMode = ShuffleMode.off,
    RepeatMode repeatMode = RepeatMode.off,
    int positionMs = 0,
    List<int>? originalOrder,
    bool Function()? stillWanted,
  }) async {
    refused++;
    throw StateError('disk full');
  }
}
