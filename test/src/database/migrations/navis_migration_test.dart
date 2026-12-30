import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/equalizer/data/eq_repository.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';

import 'dart:io';

import 'package:drift/drift.dart' show Migrator, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/cache/data/cache_system_upgrade_service.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../helpers/test_database.dart';

void main() {
  test(
    'the genre step adds song genres and the genre index, keeping every row',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis_v108_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 'song-1', title: 'One'),
        SongsTableCompanion.insert(id: 'song-2', title: 'Two'),
      ]);
      await seed.appSettingsDao.setLastFullSyncAppBuild('58');
      await seed.cacheSystemStateDao.markVersion(1005);
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('DROP TABLE song_genre_index');
        raw.execute('ALTER TABLE songs DROP COLUMN genres');
        raw.execute(
          'ALTER TABLE library_sync_candidate_songs DROP COLUMN genres',
        );
        raw.execute('PRAGMA user_version = 107');
      } finally {
        raw.close();
      }

      final upgraded = createTestDatabase(file: file);
      addTearDown(upgraded.close);
      Future<Set<String>> columns(String table) async =>
          (await upgraded.customSelect('PRAGMA table_info($table)').get())
              .map((row) => row.read<String>('name'))
              .toSet();
      expect(await columns('songs'), contains('genres'));
      expect(await columns('library_sync_candidate_songs'), contains('genres'));
      expect(
        await columns('song_genre_index'),
        containsAll(<String>['song_id', 'genre_key', 'name']),
      );
      final songs = await upgraded.select(upgraded.songsTable).get();
      expect(
        songs.map((song) => song.id),
        unorderedEquals(['song-1', 'song-2']),
      );
      expect(songs.map((song) => song.genres), everyElement(isNull));
      // The upgrade neither resets the cache nor stamps the sync model: the
      // startup repair gate sees the old model and runs one full sync.
      expect(await upgraded.appSettingsDao.getLastFullSyncAppBuild(), '58');
      expect(await upgraded.cacheSystemStateDao.getVersion(), 1005);
      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    '107 to 108 adds genres and the Genres page setting, keeping real rows',
    () async {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(108));
      final directory = await Directory.systemTemp.createTemp('navis_v107_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(id: 'artist-1', name: 'Artist'),
      ]);
      await seed.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'album-1',
          name: 'Album',
          artistId: const Value('artist-1'),
        ),
      ]);
      await seed.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'One',
          albumId: const Value('album-1'),
        ),
        SongsTableCompanion.insert(
          id: 'song-2',
          title: 'Two',
          albumId: const Value('album-1'),
        ),
      ]);
      await seed.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: '/music/song-1.mp3',
          fileSize: 1,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      await seed.appSettingsDao.setLastFullSyncAppBuild('58');
      await seed.cacheSystemStateDao.markVersion(1005);
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('DROP TABLE song_genre_index');
        raw.execute('ALTER TABLE songs DROP COLUMN genres');
        raw.execute(
          'ALTER TABLE library_sync_candidate_songs DROP COLUMN genres',
        );
        raw.execute('ALTER TABLE app_settings DROP COLUMN show_genres_page');
        raw.execute('PRAGMA user_version = 107');
      } finally {
        raw.close();
      }

      final upgraded = createTestDatabase(file: file);
      addTearDown(upgraded.close);

      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
      final songs = await upgraded.select(upgraded.songsTable).get();
      expect(
        songs.map((song) => (song.id, song.albumId, song.genres)),
        unorderedEquals([
          ('song-1', 'album-1', null),
          ('song-2', 'album-1', null),
        ]),
      );
      expect(await upgraded.libraryDao.getAlbumById('album-1'), isNotNull);
      expect(await upgraded.appSettingsDao.getLastFullSyncAppBuild(), '58');
      expect(await upgraded.cacheSystemStateDao.getVersion(), 1005);
      // The existing settings row gains the Genres page switch, on.
      expect(
        (await upgraded.appSettingsDao.getSettings())?.showGenresPage,
        isTrue,
      );
      // Untagged rows list nothing; once a sync tags them they are indexed.
      expect(await upgraded.libraryDao.getGenres(), isEmpty);
      await upgraded.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'One',
          albumId: const Value('album-1'),
          genres: const Value(['Rock']),
        ),
        SongsTableCompanion.insert(
          id: 'song-2',
          title: 'Two',
          albumId: const Value('album-1'),
          genres: const Value(['Rock', 'Jazz']),
        ),
      ]);
      final genres = await upgraded.libraryDao.getGenres();
      expect(genres.map((g) => (g.key, g.songCount, g.albumCount)), [
        ('rock', 2, 1),
        ('jazz', 1, 1),
      ]);
      expect(
        (await upgraded.libraryDao.getGenres(downloadedOnly: true))
            .map((g) => (g.key, g.songCount)),
        [('rock', 1)],
      );
    },
    skip: !sqliteAvailable,
  );

  test('106 to 107 adds prefetch next on mobile data, default true', () async {
    final directory = await Directory.systemTemp.createTemp('navis_v107_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(p.join(directory.path, 'fixture.sqlite'));
    final seed = createTestDatabase(file: file);
    await seed.appSettingsDao.updateSetupListeningPreferences(
      gaplessEnabled: const Value(false),
    );
    await seed.close();
    final raw = sqlite3.open(file.path);
    try {
      raw.execute(
        'ALTER TABLE app_settings DROP COLUMN prefetch_next_on_mobile_data',
      );
      raw.execute('PRAGMA user_version = 106');
    } finally {
      raw.close();
    }
    final upgraded = createTestDatabase(file: file);
    addTearDown(upgraded.close);
    final settings = (await upgraded.appSettingsDao.getSettings())!;
    expect(settings.prefetchNextOnMobileData, isTrue);
    expect(settings.gaplessEnabled, isFalse);
    expect(
      (await upgraded.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );
    await upgraded.from106To107(Migrator(upgraded));
  }, skip: !sqliteAvailable);

  test(
    '108 to 109 moves comfortable sidebars to the new default once',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis_v109_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      expect(
        (await seed.appSettingsDao.getSettings())!.desktopNavbarStyle,
        'compact',
        reason: 'new profiles default to the narrow sidebar',
      );
      await seed.appSettingsDao.updateDesktopNavbarStyle('comfortable');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('PRAGMA user_version = 108');
      } finally {
        raw.close();
      }
      final upgraded = createTestDatabase(file: file);
      addTearDown(upgraded.close);
      expect(
        (await upgraded.appSettingsDao.getSettings())!.desktopNavbarStyle,
        'compact',
      );
      // A later choice of Large survives: the schema version marks completion.
      await upgraded.appSettingsDao.updateDesktopNavbarStyle('comfortable');
      await upgraded.close();
      final reopened = createTestDatabase(file: file);
      addTearDown(reopened.close);
      expect(
        (await reopened.appSettingsDao.getSettings())!.desktopNavbarStyle,
        'comfortable',
      );
    },
    skip: !sqliteAvailable,
  );

  group('118 to 119 ReplayGain loudness preset', () {
    Future<File> fixture118(
      double preamp,
      String mode, {
      bool noRow = false,
    }) async {
      final directory = await Directory.systemTemp.createTemp('navis_v119_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement(
        'UPDATE app_settings SET replay_gain_preamp = $preamp, '
        "replay_gain_mode = '$mode'",
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'ALTER TABLE app_settings DROP COLUMN replay_gain_loudness',
        );
        if (noRow) raw.execute('DELETE FROM app_settings');
        raw.execute('PRAGMA user_version = 118');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 119', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(119));
    });

    test('fresh profiles start on Normal', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.replayGainLoudness, 'normal');
      expect(settings.replayGainPreamp, 0);
    });

    for (final (preamp, mode) in [
      (-2.5, 'off'),
      (0.0, 'album'),
      (5.0, 'smart'),
    ]) {
      test('moves a pre-amp of $preamp (mode $mode) to Normal', () async {
        final db = createTestDatabase(file: await fixture118(preamp, mode));
        addTearDown(db.close);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.replayGainLoudness, 'normal');
        expect(settings.replayGainPreamp, preamp);
        expect(settings.replayGainMode, mode);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again keeps a later user choice.
        await db.customStatement(
          "UPDATE app_settings SET replay_gain_loudness = 'loud'",
        );
        await db.from118To119(Migrator(db));
        expect(
          (await db.appSettingsDao.getSettings())!.replayGainLoudness,
          'loud',
        );
      });
    }

    test('a settings row created after the upgrade starts on Normal', () async {
      final file = await fixture118(0, 'smart', noRow: true);
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.replayGainLoudness,
        'normal',
      );
    });
  }, skip: !sqliteAvailable);

  group('117 to 118 queue end', () {
    Future<File> fixture117() async {
      final directory = await Directory.systemTemp.createTemp('navis_v118_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'ALTER TABLE app_settings DROP COLUMN queue_end_start_again',
        );
        raw.execute('PRAGMA user_version = 117');
        expect(
          raw
              .select('PRAGMA table_info(app_settings)')
              .where((row) => row['name'] == 'queue_end_start_again'),
          isEmpty,
        );
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles start the queue again', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.queueEndStartAgain,
        isTrue,
      );
    });

    test(
      'adds the column on, keeps other values, and re-runs safely',
      () async {
        final file = await fixture117();
        final db = createTestDatabase(file: file);
        addTearDown(db.close);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.queueEndStartAgain, isTrue);
        expect(settings.hapticsEnabled, isFalse);
        final raw = await db
            .customSelect('SELECT queue_end_start_again AS v FROM app_settings')
            .getSingle();
        expect(raw.read<int>('v'), 1);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again keeps a later user change.
        await db.customStatement(
          'UPDATE app_settings SET queue_end_start_again = 0',
        );
        await db.from117To118(Migrator(db));
        expect(
          (await db.appSettingsDao.getSettings())!.queueEndStartAgain,
          isFalse,
        );
      },
    );
  }, skip: !sqliteAvailable);

  group('116 to 117 medium sidebar', () {
    Future<File> fixture116() async {
      final directory = await Directory.systemTemp.createTemp('navis_v117_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.customStatement(
        "UPDATE app_settings SET desktop_navbar_style = 'icons', "
        'desktop_navbar_autohide = 1',
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'ALTER TABLE app_settings DROP COLUMN tablet_medium_sidebar',
        );
        raw.execute('PRAGMA user_version = 116');
        expect(
          raw
              .select('PRAGMA table_info(app_settings)')
              .where((row) => row['name'] == 'tablet_medium_sidebar'),
          isEmpty,
        );
      } finally {
        raw.close();
      }
      return file;
    }

    // The column is retired in 1.6 (S1a): nothing in the app reads it, so the
    // migration is checked with raw SQL.
    Future<int> readSidebar(NavisDatabase db) async =>
        (await db
                .customSelect(
                  'SELECT tablet_medium_sidebar AS v FROM app_settings',
                )
                .getSingle())
            .read<int>('v');

    test('fresh profiles keep the bottom tabs', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(await readSidebar(db), 0);
    });

    test(
      'adds the column off, keeps other values, and re-runs safely',
      () async {
        final file = await fixture116();
        final db = createTestDatabase(file: file);
        addTearDown(db.close);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.hapticsEnabled, isFalse);
        expect(settings.desktopNavbarStyle, 'icons');
        expect(settings.desktopNavbarAutohide, isTrue);
        expect(await readSidebar(db), 0);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again keeps a later user change.
        await db.customStatement(
          'UPDATE app_settings SET tablet_medium_sidebar = 1',
        );
        await db.from116To117(Migrator(db));
        expect(await readSidebar(db), 1);
        final again = (await db.appSettingsDao.getSettings())!;
        expect(again.desktopNavbarStyle, 'icons');
      },
    );

    test('reopening an upgraded database is a no-op', () async {
      final file = await fixture116();
      final first = createTestDatabase(file: file);
      await first.customStatement(
        'UPDATE app_settings SET tablet_medium_sidebar = 1',
      );
      await first.close();
      final second = createTestDatabase(file: file);
      addTearDown(second.close);
      expect(await readSidebar(second), 1);
    });
  }, skip: !sqliteAvailable);

  group('115 to 116 queue and menus', () {
    const newColumns = <String>[
      'customize_queue_menus',
      'queue_background',
      'menu_background',
    ];

    Future<File> fixture115(String sheetStyle, {String? extraSql}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v116_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement(
        "UPDATE app_settings SET sheet_style = '$sheetStyle'",
      );
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        for (final column in newColumns) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
        }
        raw.execute('PRAGMA user_version = 115');
        if (extraSql != null) raw.execute(extraSql);
      } finally {
        raw.close();
      }
      return file;
    }

    Future<NavisDatabase> upgraded115(String sheetStyle) async {
      final db = createTestDatabase(file: await fixture115(sheetStyle));
      addTearDown(db.close);
      return db;
    }

    test('an interrupted upgrade leaves no half-added columns', () async {
      // onUpgrade runs in one transaction (navis_database.dart onUpgrade), so
      // a failing mapping UPDATE rolls the ADD COLUMNs and user_version back
      // and the next open maps again.
      final file = await fixture115(
        'theme',
        extraSql:
            'CREATE TRIGGER boom BEFORE UPDATE ON app_settings '
            "BEGIN SELECT RAISE(ABORT, 'boom'); END",
      );
      final failing = createTestDatabase(file: file);
      await expectLater(
        failing.appSettingsDao.getSettings(),
        throwsA(anything),
      );
      await failing.close().catchError((Object _) {});
      var raw = sqlite3.open(file.path);
      try {
        final columns = raw
            .select('PRAGMA table_info(app_settings)')
            .map((row) => row['name'])
            .toSet();
        expect(columns.intersection(newColumns.toSet()), isEmpty);
        expect(raw.userVersion, 115);
        raw.execute('DROP TRIGGER boom');
      } finally {
        raw.close();
      }
      final retried = createTestDatabase(file: file);
      addTearDown(retried.close);
      final settings = (await retried.appSettingsDao.getSettings())!;
      expect(settings.customizeQueueMenus, isTrue);
      expect(settings.queueBackground, 'plain');
      raw = sqlite3.open(file.path);
      try {
        expect(raw.userVersion, NavisDatabase.currentSchemaVersion);
      } finally {
        raw.close();
      }
    });

    test('fresh profiles follow Now Playing with Tinted picks', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.customizeQueueMenus, isFalse);
      expect(settings.queueBackground, 'tinted');
      expect(settings.menuBackground, 'tinted');
    });

    for (final (legacy, on, queue, menu) in <(String, bool, String, String)>[
      ('match_now_playing', false, 'tinted', 'tinted'),
      ('unknown_value', false, 'tinted', 'tinted'),
      ('album_color', true, 'tinted', 'tinted'),
      ('theme', true, 'plain', 'plain'),
    ]) {
      test('maps sheet style $legacy and keeps other values', () async {
        final db = await upgraded115(legacy);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.customizeQueueMenus, on);
        expect(settings.queueBackground, queue);
        expect(settings.menuBackground, menu);
        expect(settings.hapticsEnabled, isFalse);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
      });
    }

    test('re-running never overwrites a later user change', () async {
      final db = await upgraded115('theme');
      // The columns have no DAO writer since G4.
      await db.customStatement(
        'UPDATE app_settings SET customize_queue_menus = 0, '
        "queue_background = 'artwork'",
      );
      await db.from115To116(Migrator(db));
      final again = (await db.appSettingsDao.getSettings())!;
      expect(again.customizeQueueMenus, isFalse);
      expect(again.queueBackground, 'artwork');
      expect(again.menuBackground, 'plain');
    });
  }, skip: !sqliteAvailable);

  group('114 to 115 keep song versions visible', () {
    Future<NavisDatabase> upgraded114() async {
      final directory = await Directory.systemTemp.createTemp('navis_v115_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement(
        "UPDATE app_settings SET sheet_style = 'theme'",
      );
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'ALTER TABLE app_settings DROP COLUMN keep_title_version_visible',
        );
        raw.execute('PRAGMA user_version = 114');
        expect(
          raw
              .select('PRAGMA table_info(app_settings)')
              .where((row) => row['name'] == 'keep_title_version_visible'),
          isEmpty,
        );
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      return db;
    }

    test('fresh profiles keep versions visible', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.keepTitleVersionVisible,
        isTrue,
      );
    });

    test(
      'adds the column on, keeps other values, and re-runs safely',
      () async {
        final db = await upgraded114();
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.keepTitleVersionVisible, isTrue);
        expect(settings.sheetStyle, 'theme');
        expect(settings.hapticsEnabled, isFalse);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again changes nothing.
        await db.appSettingsDao.updateKeepTitleVersionVisible(enabled: false);
        await db.from114To115(Migrator(db));
        final again = (await db.appSettingsDao.getSettings())!;
        expect(again.keepTitleVersionVisible, isFalse);
        expect(again.sheetStyle, 'theme');
      },
    );
  }, skip: !sqliteAvailable);

  group('113 to 114 sheet style', () {
    Future<NavisDatabase> upgraded113() async {
      final directory = await Directory.systemTemp.createTemp('navis_v114_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.updateNowPlayingBackground('artwork');
      await seed.appSettingsDao.updateAutoTheme(source: 'schedule');
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('ALTER TABLE app_settings DROP COLUMN sheet_style');
        raw.execute('PRAGMA user_version = 113');
        expect(
          raw
              .select('PRAGMA table_info(app_settings)')
              .where((row) => row['name'] == 'sheet_style'),
          isEmpty,
        );
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      return db;
    }

    test('fresh profiles default to match_now_playing', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.sheetStyle,
        'match_now_playing',
      );
    });

    test('adds the column with the default and keeps other values', () async {
      final db = await upgraded113();
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.sheetStyle, 'match_now_playing');
      expect(settings.nowPlayingBackground, 'artwork');
      expect(settings.autoThemeSource, 'schedule');
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again changes nothing.
      await db.customStatement("UPDATE app_settings SET sheet_style = 'theme'");
      await db.from113To114(Migrator(db));
      final again = (await db.appSettingsDao.getSettings())!;
      expect(again.sheetStyle, 'theme');
      expect(again.nowPlayingBackground, 'artwork');
    });
  }, skip: !sqliteAvailable);

  group('112 to 113 scheduled Auto theme', () {
    const columns = <String>[
      'auto_theme_source',
      'auto_dark_start_minutes',
      'auto_dark_end_minutes',
      'auto_looks_enabled',
      'auto_light_look_id',
      'auto_dark_look_id',
      'auto_looks_applied_mode',
    ];

    // Rebuilds app_settings the way a real 112 profile has it: none of the
    // seven Auto columns, and non-default values elsewhere.
    void makeSchema112(Database raw) {
      var create =
          raw
                  .select(
                    "SELECT sql FROM sqlite_master "
                    "WHERE type = 'table' AND name = 'app_settings'",
                  )
                  .single['sql']
              as String;
      create = create.replaceFirst('app_settings', 'app_settings_112');
      for (final column in columns) {
        final stripped = create.replaceFirst(
          RegExp(
            '\\s*,\\s*"$column"\\s+'
            r'(?:[^,()]|\((?:[^()]|\([^()]*\))*\))*',
          ),
          '',
        );
        expect(stripped, isNot(create), reason: column);
        create = stripped;
      }
      for (final column in columns) {
        expect(create, isNot(contains('"$column"')));
      }
      final kept = raw
          .select('PRAGMA table_info(app_settings)')
          .map((row) => row['name'] as String)
          .where((name) => !columns.contains(name))
          .join(', ');
      raw.execute(create);
      raw.execute(
        'INSERT INTO app_settings_112 ($kept) SELECT $kept FROM app_settings',
      );
      raw.execute('DROP TABLE app_settings');
      raw.execute('ALTER TABLE app_settings_112 RENAME TO app_settings');
      raw.execute("UPDATE app_settings SET theme_mode = 'system'");
      raw.execute('PRAGMA user_version = 112');
    }

    Future<NavisDatabase> upgraded112() async {
      final directory = await Directory.systemTemp.createTemp('navis_v113_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        makeSchema112(raw);
        expect(
          raw
              .select('PRAGMA table_info(app_settings)')
              .where((row) => columns.contains(row['name'])),
          isEmpty,
        );
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      return db;
    }

    test('the schema version is at least 118', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(118));
    });

    test('fresh profiles seed the Auto defaults', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.autoThemeSource, 'device');
      expect(settings.autoDarkStartMinutes, 1200);
      expect(settings.autoDarkEndMinutes, 420);
      expect(settings.autoLooksEnabled, isFalse);
      expect(settings.autoLightLookId, isNull);
      expect(settings.autoDarkLookId, isNull);
      expect(settings.autoLooksAppliedMode, isNull);
    });

    test(
      'adds all seven columns with defaults and keeps other values',
      () async {
        final db = await upgraded112();
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.autoThemeSource, 'device');
        expect(settings.autoDarkStartMinutes, 1200);
        expect(settings.autoDarkEndMinutes, 420);
        expect(settings.autoLooksEnabled, isFalse);
        expect(settings.autoLightLookId, isNull);
        expect(settings.autoDarkLookId, isNull);
        expect(settings.autoLooksAppliedMode, isNull);
        expect(settings.themeMode, 'system');
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again changes nothing.
        await db.appSettingsDao.updateAutoTheme(source: 'schedule');
        await db.from112To113(Migrator(db));
        final again = (await db.appSettingsDao.getSettings())!;
        expect(again.autoThemeSource, 'schedule');
        expect(again.themeMode, 'system');
      },
    );
  }, skip: !sqliteAvailable);

  group('111 to 112 haptics', () {
    // Rebuilds app_settings the way a real 111 profile has it: neither
    // haptics column, and non-default values elsewhere.
    void makeSchema111(Database raw) {
      final create =
          raw
                  .select(
                    "SELECT sql FROM sqlite_master "
                    "WHERE type = 'table' AND name = 'app_settings'",
                  )
                  .single['sql']
              as String;
      final legacy = create
          .replaceFirst('app_settings', 'app_settings_111')
          .replaceFirst(
            RegExp(
              r',\s*"haptics_enabled"\s+INTEGER NOT NULL DEFAULT 1 '
              r'CHECK \("haptics_enabled" IN \(0, 1\)\)',
            ),
            '',
          )
          .replaceFirst(
            RegExp(r',\s*"haptics_disabled"\s+INTEGER NOT NULL DEFAULT 0'),
            '',
          );
      expect(legacy, isNot(create));
      expect(legacy, isNot(contains('haptics_')));
      final columns = raw
          .select('PRAGMA table_info(app_settings)')
          .map((row) => row['name'] as String)
          .where((name) => !name.startsWith('haptics_'))
          .join(', ');
      raw.execute(legacy);
      raw.execute(
        'INSERT INTO app_settings_111 ($columns) '
        'SELECT $columns FROM app_settings',
      );
      raw.execute('DROP TABLE app_settings');
      raw.execute('ALTER TABLE app_settings_111 RENAME TO app_settings');
      raw.execute("UPDATE app_settings SET theme_mode = 'dark'");
      raw.execute('PRAGMA user_version = 111');
    }

    Future<NavisDatabase> upgraded111() async {
      final directory = await Directory.systemTemp.createTemp('navis_v112_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        makeSchema111(raw);
        expect(
          raw
              .select('PRAGMA table_info(app_settings)')
              .where((row) => (row['name'] as String).startsWith('haptics_')),
          isEmpty,
        );
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      return db;
    }

    test('the schema version is at least 112', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(112));
    });

    test(
      'adds both columns with everything on and keeps other values',
      () async {
        final db = await upgraded111();
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.hapticsEnabled, isTrue);
        expect(settings.hapticsDisabled, 0);
        expect(settings.themeMode, 'dark');
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again changes nothing.
        await db.appSettingsDao.setHapticsEnabled(enabled: false);
        await db.from111To112(Migrator(db));
        final again = (await db.appSettingsDao.getSettings())!;
        expect(again.hapticsEnabled, isFalse);
        expect(again.themeMode, 'dark');
      },
    );
  }, skip: !sqliteAvailable);

  group('110 to 111 ReplayGain untagged level', () {
    // Rebuilds app_settings the way a real 110 profile has it: no untagged
    // column, and the SQL default for the mode still 'off' (an upgraded
    // profile keeps the default it was created with).
    void makeSchema110(Database raw, {required String? mode}) {
      final create =
          raw
                  .select(
                    "SELECT sql FROM sqlite_master "
                    "WHERE type = 'table' AND name = 'app_settings'",
                  )
                  .single['sql']
              as String;
      final legacy = create
          .replaceFirst('app_settings', 'app_settings_110')
          .replaceFirst(
            RegExp(r',\s*"?replay_gain_untagged_db"?\s+REAL[^,)]*'),
            '',
          )
          .replaceFirstMapped(
            RegExp(
              r'("?replay_gain_mode"?\s+TEXT\s+NOT NULL\s+DEFAULT\s+)'
              r"'track'",
            ),
            (match) => "${match[1]}'off'",
          );
      expect(legacy, isNot(create));
      expect(legacy, isNot(contains('replay_gain_untagged_db')));
      expect(legacy, contains("DEFAULT 'off'"));
      final columns = raw
          .select('PRAGMA table_info(app_settings)')
          .map((row) => row['name'] as String)
          .where((name) => name != 'replay_gain_untagged_db')
          .join(', ');
      raw.execute(legacy);
      raw.execute(
        'INSERT INTO app_settings_110 ($columns) '
        'SELECT $columns FROM app_settings',
      );
      raw.execute('DROP TABLE app_settings');
      raw.execute('ALTER TABLE app_settings_110 RENAME TO app_settings');
      if (mode == null) {
        raw.execute('DELETE FROM app_settings');
      } else {
        raw.execute('UPDATE app_settings SET replay_gain_mode = ?', [mode]);
      }
      raw.execute('PRAGMA user_version = 110');
    }

    // Opens a 110 profile holding [mode] (null: no settings row), upgrades it.
    Future<NavisDatabase> upgraded110(String? mode) async {
      final directory = await Directory.systemTemp.createTemp('navis_v111_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        makeSchema110(raw, mode: mode);
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      return db;
    }

    test('the schema version is at least 111', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(111));
    });

    for (final mode in ['off', 'track', 'album', 'smart']) {
      test('adds the column as Automatic and keeps mode $mode', () async {
        final db = await upgraded110(mode);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.replayGainUntaggedDb, isNull);
        expect(settings.replayGainMode, mode);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again changes nothing.
        await db.from110To111(Migrator(db));
        expect((await db.appSettingsDao.getSettings())!.replayGainMode, mode);
      });
    }

    test('a settings row created after the upgrade starts on smart', () async {
      final db = await upgraded110(null);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.replayGainMode, 'smart');
      expect(settings.replayGainUntaggedDb, isNull);
    });

    test('a new profile starts on smart mode', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.replayGainMode, 'smart');
      expect(settings.replayGainUntaggedDb, isNull);
    });
  });

  group('109 to 110 search ranking switch', () {
    // Opens a 109 profile holding [disabled] and [master], upgrades it and
    // returns the stored disabled-integrations JSON.
    Future<String> upgraded109({
      String disabled = '[]',
      bool master = true,
    }) async {
      final directory = await Directory.systemTemp.createTemp('navis_v110_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'UPDATE app_settings SET disabled_integrations = ?, '
          'external_integrations_enabled = ?',
          [disabled, if (master) 1 else 0],
        );
        raw.execute('PRAGMA user_version = 109');
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again changes nothing.
      await db.from109To110(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.disabledIntegrations,
        settings.disabledIntegrations,
      );
      return settings.disabledIntegrations;
    }

    test('a profile with Deezer switched off starts with it off', () async {
      expect(
        await upgraded109(disabled: '["deezer","lastfm"]'),
        '["deezer","deezer.searchRanking","lastfm"]',
      );
    });

    test('a profile with Online services off starts with it off', () async {
      expect(
        await upgraded109(disabled: '["deezer.trending"]', master: false),
        '["deezer.searchRanking","deezer.trending"]',
      );
    });

    test('a profile using Deezer keeps it on', () async {
      expect(await upgraded109(disabled: '["lastfm"]'), '["lastfm"]');
    });

    test('damaged JSON is left untouched', () async {
      expect(await upgraded109(disabled: 'not json'), 'not json');
    });

    test('only the settings row (id 1) is read and rewritten', () async {
      final directory = await Directory.systemTemp.createTemp('navis_v110_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('CREATE TEMP TABLE copy AS SELECT * FROM app_settings');
        raw.execute("UPDATE copy SET id = 2, disabled_integrations = '[]'");
        raw.execute('INSERT INTO app_settings SELECT * FROM copy');
        raw.execute(
          "UPDATE app_settings SET disabled_integrations = '[\"deezer\"]' "
          'WHERE id = 1',
        );
        raw.execute('PRAGMA user_version = 109');
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      await db.appSettingsDao.getSettings();
      final rows = await db
          .customSelect('SELECT id, disabled_integrations FROM app_settings')
          .get();
      expect(
        {
          for (final row in rows)
            row.read<int>('id'): row.read<String>('disabled_integrations'),
        },
        <int, String>{1: '["deezer","deezer.searchRanking"]', 2: '[]'},
      );
    });

    test('a fresh profile has the switch on', () async {
      if (!sqliteAvailable) return;
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.disabledIntegrations,
        '[]',
      );
    });
  }, skip: !sqliteAvailable);

  test(
    '105 to 106 adds fast seeking with default true and preserves settings',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis_v106_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.updateSetupListeningPreferences(
        gaplessEnabled: const Value(false),
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (raw
            .select('PRAGMA table_info(app_settings)')
            .any((row) => row['name'] == 'fast_seeking_enabled')) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN fast_seeking_enabled',
          );
        }
        raw.execute('PRAGMA user_version = 105');
      } finally {
        raw.close();
      }
      final upgraded = createTestDatabase(file: file);
      addTearDown(upgraded.close);
      final settings = (await upgraded.appSettingsDao.getSettings())!;
      expect(settings.fastSeekingEnabled, isTrue);
      expect(settings.gaplessEnabled, isFalse);
      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
      await upgraded.from105To106(Migrator(upgraded));
      expect(
        (await upgraded.appSettingsDao.getSettings())!.fastSeekingEnabled,
        isTrue,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    '104 to 105 preserves lyrics and misses and defaults instrumental false',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis_v105_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.libraryDao.upsertExternalLyricsCache(
        songId: 'plain',
        source: 'serverPlain',
        plainLyrics: 'kept',
        ttlSeconds: 123,
      );
      final failedAt = DateTime.utc(2026, 10, 18);
      await seed.libraryDao.upsertExternalLyricsCache(
        songId: 'miss',
        source: 'lrclibPlain',
        failureCount: 3,
        lastFailedAt: failedAt,
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        final columns = raw.select('PRAGMA table_info(external_lyrics_cache)');
        if (columns.any((row) => row['name'] == 'instrumental')) {
          raw.execute(
            'ALTER TABLE external_lyrics_cache DROP COLUMN instrumental',
          );
        }
        raw.execute('PRAGMA user_version = 104');
      } finally {
        raw.close();
      }
      final upgraded = createTestDatabase(file: file);
      addTearDown(upgraded.close);
      final plain = (await upgraded.libraryDao.getExternalLyricsCache(
        'plain',
      ))!;
      expect(plain.plainLyrics, 'kept');
      expect(plain.ttlSeconds, 123);
      final miss = (await upgraded.libraryDao.getExternalLyricsCache('miss'))!;
      expect(miss.failureCount, 3);
      expect(miss.lastFailedAt?.toUtc(), failedAt);
      final rows = await upgraded
          .customSelect('SELECT instrumental FROM external_lyrics_cache')
          .get();
      expect(
        rows.map((row) => row.read<bool>('instrumental')),
        everyElement(isFalse),
      );
      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
    },
  );

  test(
    'v105 migration can be rerun without changing lyrics or markers',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.libraryDao.upsertExternalLyricsCache(
        songId: 'instrumental',
        source: 'lrclibPlain',
        instrumental: true,
      );
      await database.libraryDao.upsertExternalLyricsCache(
        songId: 'plain',
        source: 'serverPlain',
        plainLyrics: 'kept',
        failureCount: 2,
        lastFailedAt: DateTime.utc(2026, 10, 18),
      );
      final before = await database
          .customSelect('SELECT * FROM external_lyrics_cache ORDER BY song_id')
          .get();
      for (var run = 0; run < 2; run++) {
        await database.from104To105(Migrator(database));
        final after = await database
            .customSelect(
              'SELECT * FROM external_lyrics_cache ORDER BY song_id',
            )
            .get();
        expect(after.map((row) => row.data), before.map((row) => row.data));
      }
    },
    skip: !sqliteAvailable,
  );

  for (final partialColumns in [false, true]) {
    for (final existingTable in [false, true]) {
      test(
        '103 to 104 preserves device data, columns=$partialColumns table=$existingTable',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'navis_v104_',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File(p.join(directory.path, 'fixture.sqlite'));
          final seed = createTestDatabase(file: file);
          await seed.appSettingsDao.getSettings();
          await seed
              .into(seed.playlistsTable)
              .insert(
                PlaylistsTableCompanion.insert(
                  id: 'server',
                  name: 'Server list',
                ),
              );
          await seed
              .into(seed.songsTable)
              .insert(
                SongsTableCompanion.insert(id: 'song', title: 'Kept song'),
              );
          await seed
              .into(seed.playlistSongsTable)
              .insert(
                PlaylistSongsTableCompanion.insert(
                  playlistId: 'server',
                  songId: 'song',
                  sortOrder: 0,
                ),
              );
          await seed.close();
          final raw = sqlite3.open(file.path);
          try {
            for (final (table, column) in [
              ('playlists', 'is_local'),
              ('playlists', 'read_only'),
              ('app_settings', 'playlist_create_on_server'),
            ]) {
              final exists = raw
                  .select('PRAGMA table_info($table)')
                  .any((row) => row['name'] == column);
              if (exists) raw.execute('ALTER TABLE $table DROP COLUMN $column');
            }
            raw.execute('DROP TABLE IF EXISTS local_radio_stations');
            if (partialColumns) {
              raw.execute(
                'ALTER TABLE playlists ADD COLUMN is_local INTEGER NOT NULL DEFAULT 0',
              );
              raw.execute(
                'ALTER TABLE app_settings ADD COLUMN playlist_create_on_server INTEGER NOT NULL DEFAULT 1',
              );
              raw.execute(
                'UPDATE app_settings SET playlist_create_on_server = 0',
              );
              raw.execute(
                "INSERT INTO playlists (id, name, is_local) VALUES ('local:kept', 'Device list', 1)",
              );
            }
            if (existingTable) {
              raw.execute(
                'CREATE TABLE local_radio_stations (id TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, stream_url TEXT NOT NULL, home_page_url TEXT)',
              );
              raw.execute(
                "INSERT INTO local_radio_stations VALUES ('local:radio', 'Radio', 'https://example.test/live', NULL)",
              );
            }
            // A key from the retired AudioMuse client must not outlive 104.
            raw.execute(
              "UPDATE app_settings SET audio_muse_server_url = 'https://am.test', "
              "audio_muse_api_key = 'stale-key', audio_muse_enabled = 1",
            );
            raw.execute('PRAGMA user_version = 103');
          } finally {
            raw.close();
          }
          final upgraded = createTestDatabase(file: file);
          addTearDown(upgraded.close);
          final server = await upgraded
              .customSelect("SELECT * FROM playlists WHERE id = 'server'")
              .getSingle();
          expect(
            (await upgraded.playlistDao.watchPlaylistSongs('server').first)
                .single
                .id,
            'song',
          );
          expect(server.read<int>('is_local'), 0);
          final audioMuse = await upgraded
              .customSelect(
                'SELECT audio_muse_server_url, audio_muse_api_key, '
                'audio_muse_enabled FROM app_settings',
              )
              .getSingle();
          expect(
            audioMuse.readNullable<String>('audio_muse_server_url'),
            isNull,
          );
          expect(audioMuse.readNullable<String>('audio_muse_api_key'), isNull);
          expect(audioMuse.read<int>('audio_muse_enabled'), 0);
          expect(server.readNullable<bool>('read_only'), isNull);
          expect(
            (await upgraded
                    .customSelect(
                      'SELECT playlist_create_on_server FROM app_settings',
                    )
                    .getSingle())
                .read<int>('playlist_create_on_server'),
            partialColumns ? 0 : 1,
          );
          expect(
            await upgraded
                .customSelect('SELECT * FROM local_radio_stations')
                .get(),
            hasLength(existingTable ? 1 : 0),
          );
          if (partialColumns) {
            expect(
              (await upgraded
                      .customSelect(
                        "SELECT is_local FROM playlists WHERE id = 'local:kept'",
                      )
                      .getSingle())
                  .read<int>('is_local'),
              1,
            );
          }
          await upgraded.customStatement(
            "UPDATE playlists SET read_only = 1 WHERE id = 'server'",
          );
          await upgraded.from103To104(Migrator(upgraded));
          expect(
            (await upgraded.select(upgraded.playlistsTable).get())
                .firstWhere((p) => p.id == 'server')
                .readOnly,
            isTrue,
          );
          expect(
            (await upgraded.customSelect('PRAGMA user_version').getSingle())
                .read<int>('user_version'),
            NavisDatabase.currentSchemaVersion,
          );
        },
        skip: !sqliteAvailable,
      );
    }
  }

  for (final partial in [false, true]) {
    test(
      '102 to 103 preserves queue intent and tolerates partial columns, partial=$partial',
      () async {
        final directory = await Directory.systemTemp.createTemp('navis_v103_');
        addTearDown(() => directory.delete(recursive: true));
        final file = File(p.join(directory.path, 'fixture.sqlite'));
        final seed = createTestDatabase(file: file);
        await seed.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('kept'),
            quality: const Value('192'),
            format: const Value('mp3'),
            status: DownloadStatus.failed,
            addedAt: DateTime(2026),
            retryCount: const Value(3),
            failureReason: const Value(DownloadFailureReason.timeout),
            failureDetail: const Value('receiveTimeout'),
          ),
        );
        await seed.close();
        final raw = sqlite3.open(file.path);
        try {
          for (final column in [
            'failure_reason',
            'failure_detail',
            'finish_journal',
          ]) {
            if (partial && column != 'finish_journal') continue;
            raw.execute('ALTER TABLE download_queue DROP COLUMN $column');
          }
          raw.execute('PRAGMA user_version = 102');
        } finally {
          raw.close();
        }
        final upgraded = createTestDatabase(file: file);
        try {
          final item =
              (await upgraded.downloadQueueDao.watchQueue().first).single;
          expect(item.songId, 'kept');
          expect(item.quality, '192');
          expect(item.retryCount, 3);
          expect(item.status, DownloadStatus.failed);
          expect(
            item.failureReason,
            partial ? DownloadFailureReason.timeout : null,
          );
          expect(item.failureDetail, partial ? 'receiveTimeout' : null);
          expect(item.finishJournal, isNull);
          await upgraded.downloadQueueDao.writeFinishJournal(
            item.id,
            'verified-intent',
          );
          await upgraded.from102To103(Migrator(upgraded));
          expect(
            (await upgraded.downloadQueueDao.watchQueue().first)
                .single
                .finishJournal,
            'verified-intent',
          );
          expect(
            (await upgraded.customSelect('PRAGMA user_version').getSingle())
                .read<int>('user_version'),
            NavisDatabase.currentSchemaVersion,
          );
        } finally {
          await upgraded.close();
        }
      },
      skip: !sqliteAvailable,
    );
  }

  for (final partial in [false, true]) {
    test('v100 to v101 adds color tuning, partial=$partial', () async {
      final directory = await Directory.systemTemp.createTemp('navis_v101_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.appSettingsDao.updateColorStyle('night');
      await seed.appSettingsDao.updateAlbumArtShade(enabled: true);
      await seed.appSettingsDao.updateColorTuning(
        const ColorTuning(
          vividness: 3,
          lightDepth: -2,
          lightTint: 4,
          darkTint: 2,
          controls: NavisControlColor.white,
        ),
      );
      final other = (await seed.appSettingsDao.getSettings())!.copyWith(id: 2);
      await seed.into(seed.appSettingsTable).insert(other);
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (!partial) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN color_vividness');
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN surface_tint_light',
          );
          raw.execute('ALTER TABLE app_settings DROP COLUMN control_color');
        }
        for (final column in [
          'surface_depth_light',
          'surface_depth_dark',
          'surface_tint_dark',
          'appearance_looks',
          'selected_appearance_look_id',
        ]) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
        }
        raw.execute('PRAGMA user_version = 100');
      } finally {
        raw.close();
      }
      final upgraded = createTestDatabase(file: file);
      try {
        final rows = await upgraded.select(upgraded.appSettingsTable).get();
        expect(rows, hasLength(2));
        for (final row in rows) {
          expect(row.colorVividness, partial ? 3 : 0);
          expect(row.surfaceDepthLight, 0);
          expect(row.surfaceDepthDark, 0);
          expect(row.surfaceTintLight, partial ? 4 : 0);
          expect(row.surfaceTintDark, 0);
          expect(row.controlColor, 'white');
          expect(row.appearanceLooks, '[]');
          expect(row.selectedAppearanceLookId, isNull);
          expect(row.colorStyle, 'night');
          expect(row.albumArtShade, isTrue);
        }
        expect(
          (await upgraded.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          NavisDatabase.currentSchemaVersion,
        );
        await upgraded.appSettingsDao.updateColorTuning(
          const ColorTuning(
            vividness: -4,
            lightDepth: 5,
            darkDepth: -3,
            lightTint: 3,
            darkTint: 5,
            controls: NavisControlColor.white,
          ),
        );
        await upgraded.appSettingsDao.updateAppearanceLooks(
          selectedLookId: 'look-id',
          looksJson: '[{"id":"look-id"}]',
        );
        await upgraded.from100To101(Migrator(upgraded));
        final columns = await upgraded
            .customSelect('PRAGMA table_info(app_settings)')
            .get();
        expect(
          columns.map((column) => column.read<String>('name')),
          isNot(
            anyOf(
              contains('surface_depth'),
              contains('color_tuning_presets'),
              contains('selected_color_tuning_preset_id'),
            ),
          ),
        );
        final row = (await upgraded.appSettingsDao.getSettings())!;
        expect(row.colorVividness, -4);
        expect(row.surfaceDepthLight, 5);
        expect(row.surfaceDepthDark, -3);
        expect(row.surfaceTintLight, 3);
        expect(row.surfaceTintDark, 5);
        expect(row.controlColor, 'white');
        expect(row.appearanceLooks, '[{"id":"look-id"}]');
        expect(row.selectedAppearanceLookId, 'look-id');
      } finally {
        await upgraded.close();
      }
    }, skip: !sqliteAvailable);
  }

  test('a 101 install without Tint and Controls upgrades to 102', () async {
    final directory = await Directory.systemTemp.createTemp('navis_v102_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(p.join(directory.path, 'fixture.sqlite'));
    final seed = createTestDatabase(file: file);
    await seed.appSettingsDao.getSettings();
    await seed.appSettingsDao.updateColorStyle('pastel');
    await seed.appSettingsDao.updateColorTuning(
      const ColorTuning(vividness: 2, lightDepth: 3, darkDepth: -1),
    );
    await seed.appSettingsDao.updateAppearanceLooks(
      selectedLookId: 'look-id',
      looksJson: '[{"id":"look-id"}]',
    );
    await seed.close();
    // The shape published by the 1.5.0 dev build before Tint and Controls:
    // schema 101 with the tuning and Looks columns but not the new three.
    final raw = sqlite3.open(file.path);
    try {
      for (final column in [
        'surface_tint_light',
        'surface_tint_dark',
        'control_color',
      ]) {
        raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
      }
      raw.execute('PRAGMA user_version = 101');
    } finally {
      raw.close();
    }
    final upgraded = createTestDatabase(file: file);
    try {
      final row = (await upgraded.appSettingsDao.getSettings())!;
      expect(row.colorStyle, 'pastel');
      expect(row.colorVividness, 2);
      expect(row.surfaceDepthLight, 3);
      expect(row.surfaceDepthDark, -1);
      expect(row.surfaceTintLight, 0);
      expect(row.surfaceTintDark, 0);
      expect(row.controlColor, 'white');
      expect(row.appearanceLooks, '[{"id":"look-id"}]');
      expect(row.selectedAppearanceLookId, 'look-id');
      expect(
        (await upgraded.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
    } finally {
      await upgraded.close();
    }
  }, skip: !sqliteAvailable);

  for (final colored in [false, true]) {
    test('v99 to v100 preserves cover colour=$colored', () async {
      final directory = await Directory.systemTemp.createTemp('navis_v100_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.appSettingsDao.updateAlbumArtColoredShade(enabled: colored);
      await seed.appSettingsDao.updateColorStyle('immersive');
      final other = (await seed.appSettingsDao.getSettings())!.copyWith(
        id: 2,
        albumArtColoredShade: !colored,
      );
      await seed.into(seed.appSettingsTable).insert(other);
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('ALTER TABLE app_settings DROP COLUMN album_art_shade');
        raw.execute('PRAGMA user_version = 99');
      } finally {
        raw.close();
      }
      final upgraded = createTestDatabase(file: file);
      try {
        final settings = (await upgraded.appSettingsDao.getSettings())!;
        expect(settings.albumArtShade, colored);
        expect(settings.albumArtColoredShade, colored);
        expect(settings.colorStyle, 'immersive');
        final other = await (upgraded.select(
          upgraded.appSettingsTable,
        )..where((row) => row.id.equals(2))).getSingle();
        expect(other.albumArtShade, !colored);
        expect(other.albumArtColoredShade, !colored);
        expect(
          (await upgraded.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          NavisDatabase.currentSchemaVersion,
        );
        await upgraded.appSettingsDao.updateAlbumArtShade(enabled: false);
        await upgraded.from99To100(Migrator(upgraded));
        expect(
          (await upgraded.appSettingsDao.getSettings())!.albumArtShade,
          isFalse,
        );
      } finally {
        await upgraded.close();
      }
      final reopened = createTestDatabase(file: file);
      addTearDown(reopened.close);
      final settings = (await reopened.appSettingsDao.getSettings())!;
      expect(settings.albumArtShade, isFalse);
      expect(settings.albumArtColoredShade, colored);
    }, skip: !sqliteAvailable);
  }

  for (final partial in [false, true]) {
    test('v98 to v99 adds Flat areas and shade, partial=$partial', () async {
      final directory = await Directory.systemTemp.createTemp('navis_v99_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.appSettingsDao.updateFlatSurfaces(enabled: true);
      await seed.appSettingsDao.updateColorStyle('immersive');
      await seed.appSettingsDao.updateFlatAreas(2);
      await seed.appSettingsDao.updateAlbumArtColoredShade(enabled: true);
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('ALTER TABLE app_settings DROP COLUMN album_art_shade');
        if (!partial) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN flat_areas');
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN album_art_colored_shade',
          );
        }
        raw.execute('PRAGMA user_version = 98');
      } finally {
        raw.close();
      }
      final upgraded = createTestDatabase(file: file);
      try {
        for (var run = 0; run < 2; run++) {
          await upgraded.from98To99(Migrator(upgraded));
        }
        final settings = (await upgraded.appSettingsDao.getSettings())!;
        expect(settings.flatAreas, partial ? 2 : 7);
        expect(settings.albumArtColoredShade, partial);
        expect(settings.albumArtShade, partial);
        expect(settings.flatSurfaces, isTrue);
        expect(settings.colorStyle, 'immersive');
        expect(
          (await upgraded.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          NavisDatabase.currentSchemaVersion,
        );
        await upgraded.appSettingsDao.updateFlatAreas(4);
        await upgraded.appSettingsDao.updateAlbumArtColoredShade(enabled: true);
      } finally {
        await upgraded.close();
      }
      final reopened = createTestDatabase(file: file);
      addTearDown(reopened.close);
      final settings = (await reopened.appSettingsDao.getSettings())!;
      expect(settings.flatAreas, 4);
      expect(settings.albumArtColoredShade, isTrue);
    }, skip: !sqliteAvailable);
  }

  for (final (scenario, profile) in [
    ('legacy-only', null),
    ('conflicting NULL-profile duplicates', null),
    ('conflicting other-profile alias', 2),
  ]) {
    test('v94 preserves $scenario song aliases', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_alias_upgrade_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customSelect('PRAGMA user_version').getSingle();
      await seed.close();
      final raw = sqlite3.open(file.path);
      raw.execute('DROP INDEX idx_entity_identity_aliases_kind_old');
      raw.execute(
        'CREATE TABLE song_identity_aliases ( '
        'old_song_id TEXT PRIMARY KEY, canonical_song_id TEXT, match_reason TEXT, matched_at INTEGER)',
      );
      raw.execute(
        "INSERT INTO song_identity_aliases VALUES ('old', 'legacy', 'sameId', 1)",
      );
      raw.execute(
        'INSERT INTO server_config (id, url, username, api_version) '
        "VALUES (2, 'https://example.invalid', 'test', '1.16.1')",
      );
      for (final (kind, target) in [
        if (scenario != 'legacy-only') ...[
          ('song', 'earlier'),
          ('song', 'newest'),
        ],
        ('album', 'album-earlier'),
        ('album', 'album-newest'),
        ('artist', 'artist-newest'),
      ]) {
        final serverId = target.endsWith('earlier') ? null : profile;
        raw.execute(
          'INSERT INTO entity_identity_aliases '
          '(entity_type, old_id, new_id, match_reason, matched_at, server_id) VALUES (?, ?, ?, ?, ?, ?)',
          [kind, 'old', target, 'recordingMbid', 2, serverId],
        );
      }
      raw.execute('PRAGMA user_version = 93');
      raw.close();
      final upgraded = createTestDatabase(file: file);
      addTearDown(upgraded.close);
      final aliases = await upgraded
          .select(upgraded.entityIdentityAliasTable)
          .get();
      expect(
        aliases.map((row) => row.newId),
        unorderedEquals(['legacy', 'album-newest', 'artist-newest']),
      );
      final songAlias = aliases.singleWhere((row) => row.entityType == 'song');
      expect(songAlias.serverId, isNull);
      expect(songAlias.matchReason, 'sameId');
      expect(songAlias.matchedAt, DateTime.fromMillisecondsSinceEpoch(1000));
      expect(
        aliases
            .where((row) => row.entityType != 'song')
            .map((row) => row.serverId),
        everyElement(profile),
      );
      expect(
        await upgraded.songIdentityDao.resolveCanonicalId('old'),
        'legacy',
      );
      expect(
        (await upgraded.songIdentityDao.getAliases()).single.canonicalSongId,
        'legacy',
      );
      expect(
        await upgraded
            .customSelect(
              "SELECT name FROM sqlite_master WHERE name = 'song_identity_aliases'",
            )
            .get(),
        isEmpty,
      );
      await expectLater(
        upgraded
            .into(upgraded.entityIdentityAliasTable)
            .insert(
              EntityIdentityAliasTableCompanion.insert(
                entityType: 'song',
                oldId: 'old',
                newId: 'duplicate',
                matchReason: 'sameId',
                matchedAt: DateTime.now(),
              ),
            ),
        throwsA(isA<SqliteException>()),
      );
    }, skip: !sqliteAvailable);
  }

  test('v94 normalizes typed songs without a legacy table', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final profile = await database
        .into(database.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://example.invalid',
            username: 'test',
            apiVersion: '1.16.1',
          ),
        );
    await database.customStatement(
      'DROP INDEX idx_entity_identity_aliases_kind_old',
    );
    for (final (target, serverId) in [('earlier', null), ('newest', profile)]) {
      await database
          .into(database.entityIdentityAliasTable)
          .insert(
            EntityIdentityAliasTableCompanion.insert(
              serverId: Value(serverId),
              entityType: 'song',
              oldId: 'old',
              newId: target,
              matchReason: 'sameId',
              matchedAt: DateTime.fromMillisecondsSinceEpoch(1000),
            ),
          );
    }
    await database.from93To94(Migrator(database));
    final alias = await database
        .select(database.entityIdentityAliasTable)
        .getSingle();
    expect(alias.newId, 'newest');
    expect(alias.serverId, isNull);
    await (database.delete(
      database.serverConfigTable,
    )..where((row) => row.id.equals(profile))).go();
    expect(await database.songIdentityDao.resolveCanonicalId('old'), 'newest');
  }, skip: !sqliteAvailable);
  for (final from in [92, 93, 94, 95, 96, 97]) {
    for (final partial in [false, true]) {
      test(
        'guarded $from to 98 ${partial ? 'partial' : 'complete'} upgrade',
        () async {
          final directory = Directory.systemTemp.createTempSync('navis_92_98_');
          final file = File(p.join(directory.path, 'fixture.sqlite'));
          addTearDown(() => directory.deleteSync(recursive: true));
          final seed = createTestDatabase(file: file);
          await seed.appSettingsDao.getSettings();
          await seed.appSettingsDao.updateColorStyle('pastel');
          await seed.appSettingsDao.updateOledForAuto(enabled: true);
          await seed.appSettingsDao.updateFlatSurfaces(enabled: true);
          await seed.appSettingsDao.updateNightSchedule(
            enabled: true,
            startMinutes: 1000,
            endMinutes: 300,
          );
          await seed.appSettingsDao.updateSetupHighlightsSeenRelease('1.5.0');
          await seed.appSettingsDao.updateSetupCardDismissedRelease('1.5.0');
          await seed.appSettingsDao.markSetupHighlightSeen('colorStyle');
          await seed.appSettingsDao.updateNowPlayingBackground('artwork');
          await seed.appSettingsDao.updateCornerStyle('soft');
          await seed.appSettingsDao.updateDesktopPlaybackVolume(
            volume: 0.4,
            lastAudibleVolume: 0.4,
          );
          await seed.close();
          const introduced = <String, int>{
            'color_style': 93,
            'oled_for_auto': 94,
            'night_schedule_enabled': 94,
            'night_schedule_start_minutes': 94,
            'night_schedule_end_minutes': 94,
            'flat_surfaces': 94,
            'setup_highlights_seen_release': 95,
            'setup_card_dismissed_release': 95,
            'now_playing_background': 96,
            'corner_style': 97,
            'setup_highlights_seen': 97,
          };
          final removed = <String>{};
          final raw = sqlite3.open(file.path);
          try {
            var index = 0;
            for (final entry in introduced.entries) {
              if (entry.value > from && (!partial || index.isEven)) {
                raw.execute(
                  'ALTER TABLE app_settings DROP COLUMN ${entry.key}',
                );
                removed.add(entry.key);
              }
              index++;
            }
            raw.execute('PRAGMA user_version = $from');
          } finally {
            raw.close();
          }
          final upgraded = createTestDatabase(file: file);
          final defaults = <String, Object?>{
            'color_style': 'neutral',
            'oled_for_auto': 0,
            'night_schedule_enabled': 0,
            'night_schedule_start_minutes': 1320,
            'night_schedule_end_minutes': 420,
            'flat_surfaces': 0,
            'setup_highlights_seen_release': null,
            'setup_card_dismissed_release': null,
            'now_playing_background': 'tinted',
            'corner_style': 'rounded',
            'setup_highlights_seen': null,
          };
          final saved = <String, Object?>{
            'color_style': 'pastel',
            'oled_for_auto': 1,
            'night_schedule_enabled': 1,
            'night_schedule_start_minutes': 1000,
            'night_schedule_end_minutes': 300,
            'flat_surfaces': 1,
            'setup_highlights_seen_release': '1.5.0',
            'setup_card_dismissed_release': '1.5.0',
            'now_playing_background': 'artwork',
            'corner_style': 'soft',
            'setup_highlights_seen': '["colorStyle"]',
          };
          try {
            await upgraded.appSettingsDao.getSettings();
            final row = await upgraded
                .customSelect('SELECT * FROM app_settings WHERE id = 1')
                .getSingle();
            for (final key in introduced.keys) {
              expect(
                row.data[key],
                removed.contains(key) ? defaults[key] : saved[key],
                reason: key,
              );
            }
            expect(row.read<double>('desktop_playback_volume'), 0.4);
            await upgraded.from97To98(Migrator(upgraded));
            final rerun = await upgraded
                .customSelect('SELECT * FROM app_settings WHERE id = 1')
                .getSingle();
            expect(rerun.data, row.data);
          } finally {
            await upgraded.close();
          }
          final reopened = createTestDatabase(file: file);
          try {
            final row = (await reopened.appSettingsDao.getSettings())!;
            expect(row.desktopPlaybackVolume, 0.4);
            expect(
              (await reopened.customSelect('PRAGMA user_version').getSingle())
                  .read<int>('user_version'),
              NavisDatabase.currentSchemaVersion,
            );
          } finally {
            await reopened.close();
          }
        },
        skip: !sqliteAvailable,
      );
    }
  }

  for (final partial in [false, true]) {
    test(
      'v96 to v98 ${partial ? 'preserves an existing column' : 'defaults existing rows to rounded'} and survives reopen',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis_corner_style_upgrade_',
        );
        final file = File(p.join(directory.path, 'fixture.sqlite'));
        addTearDown(() => directory.delete(recursive: true));
        final seed = createTestDatabase(file: file);
        await seed.appSettingsDao.getSettings();
        await seed.appSettingsDao.updateThemeMode('oled');
        await seed.appSettingsDao.updateNowPlayingBackground('artwork');
        await seed.appSettingsDao.updateCornerStyle('soft');
        await seed
            .into(seed.appSettingsTable)
            .insert(
              AppSettingsTableCompanion.insert(
                id: const Value(2),
                cornerStyle: const Value('square'),
                updatedAt: DateTime.now(),
              ),
            );
        await seed.close();
        final raw = sqlite3.open(file.path);
        try {
          if (!partial) {
            raw.execute('ALTER TABLE app_settings DROP COLUMN corner_style');
          }
          raw.execute('PRAGMA user_version = 96');
        } finally {
          raw.close();
        }
        final upgraded = createTestDatabase(file: file);
        try {
          final row = (await upgraded.appSettingsDao.getSettings())!;
          expect(upgraded.schemaVersion, NavisDatabase.currentSchemaVersion);
          expect(row.cornerStyle, partial ? 'soft' : 'rounded');
          expect(row.themeMode, 'oled');
          expect(row.nowPlayingBackground, 'artwork');
          final secondary = await (upgraded.select(
            upgraded.appSettingsTable,
          )..where((t) => t.id.equals(2))).getSingle();
          expect(secondary.cornerStyle, partial ? 'square' : 'rounded');
          expect(
            (await upgraded.customSelect('PRAGMA user_version').getSingle())
                .read<int>('user_version'),
            NavisDatabase.currentSchemaVersion,
          );
          await upgraded
              .into(upgraded.appSettingsTable)
              .insert(
                AppSettingsTableCompanion.insert(
                  id: const Value(3),
                  updatedAt: DateTime.now(),
                ),
              );
          final fresh = await (upgraded.select(
            upgraded.appSettingsTable,
          )..where((t) => t.id.equals(3))).getSingle();
          expect(fresh.cornerStyle, 'rounded');
          await upgraded.appSettingsDao.updateCornerStyle('square');
          for (var run = 0; run < 2; run++) {
            await upgraded.from97To98(Migrator(upgraded));
          }
          expect(
            (await upgraded.appSettingsDao.getSettings())!.cornerStyle,
            'square',
          );
        } finally {
          await upgraded.close();
        }
        final reopened = createTestDatabase(file: file);
        try {
          final row = (await reopened.appSettingsDao.getSettings())!;
          expect(row.cornerStyle, 'square');
          expect(row.themeMode, 'oled');
          expect(row.nowPlayingBackground, 'artwork');
        } finally {
          await reopened.close();
        }
      },
      skip: !sqliteAvailable,
    );
  }

  for (final tinted in [true, false]) {
    test('v95 to v98 maps legacy tint $tinted and survives reopen', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_background_upgrade_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      addTearDown(() => directory.delete(recursive: true));
      final seed = createTestDatabase(file: file);
      await seed.customStatement(
        'UPDATE app_settings SET art_tinted_now_playing = ?',
        [if (tinted) 1 else 0],
      );
      await seed.appSettingsDao.updateDensity(NavisDensity.compact);
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'ALTER TABLE app_settings DROP COLUMN now_playing_background',
        );
        raw.execute('PRAGMA user_version = 95');
      } finally {
        raw.close();
      }
      final upgraded = createTestDatabase(file: file);
      try {
        final row = (await upgraded.appSettingsDao.getSettings())!;
        expect(upgraded.schemaVersion, NavisDatabase.currentSchemaVersion);
        expect(row.nowPlayingBackground, tinted ? 'tinted' : 'plain');
        expect(row.artTintedNowPlaying, tinted);
        expect(row.homeDensity, 'compact');
        expect(
          (await upgraded.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          NavisDatabase.currentSchemaVersion,
        );
        // New rows use the SQL default even in an upgraded database.
        await upgraded
            .into(upgraded.appSettingsTable)
            .insert(
              AppSettingsTableCompanion.insert(
                id: const Value(2),
                updatedAt: DateTime.now(),
              ),
            );
        final fresh = await (upgraded.select(
          upgraded.appSettingsTable,
        )..where((t) => t.id.equals(2))).getSingle();
        expect(fresh.nowPlayingBackground, 'artwork');
        await upgraded.appSettingsDao.updateNowPlayingBackground('artwork');
        for (var run = 0; run < 2; run++) {
          await upgraded.from97To98(Migrator(upgraded));
        }
      } finally {
        await upgraded.close();
      }
      final reopened = createTestDatabase(file: file);
      try {
        final row = (await reopened.appSettingsDao.getSettings())!;
        expect(row.nowPlayingBackground, 'artwork');
        expect(row.artTintedNowPlaying, tinted);
        expect(row.homeDensity, 'compact');
      } finally {
        await reopened.close();
      }
    }, skip: !sqliteAvailable);
  }

  test(
    'v95 partial migration preserves an existing background column',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.appSettingsDao.updateNowPlayingBackground('artwork');
      await database.customStatement('PRAGMA user_version = 95');
      await database.from97To98(Migrator(database));
      expect(
        (await database.appSettingsDao.getSettings())!.nowPlayingBackground,
        'artwork',
      );
    },
    skip: !sqliteAvailable,
  );

  for (final partial in [false, true]) {
    test(
      'migrates v94 to v98 with ${partial ? 'one' : 'no'} setup columns',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis_setup_upgrade_',
        );
        final file = File(p.join(directory.path, 'fixture.sqlite'));
        addTearDown(() => directory.delete(recursive: true));
        final seed = createTestDatabase(file: file);
        await seed.appSettingsDao.getSettings();
        await seed.appSettingsDao.completeOnboarding(1);
        await seed.appSettingsDao.updateColorStyle('pastel');
        await seed.appSettingsDao.updateSetupHighlightsSeenRelease('1.5.0');
        await seed.close();
        final raw = sqlite3.open(file.path);
        try {
          if (!partial) {
            raw.execute(
              'ALTER TABLE app_settings DROP COLUMN setup_highlights_seen_release',
            );
          }
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN setup_card_dismissed_release',
          );
          raw.execute('PRAGMA user_version = 94');
        } finally {
          raw.close();
        }
        final upgraded = createTestDatabase(file: file);
        try {
          final settings = (await upgraded.appSettingsDao.getSettings())!;
          expect(upgraded.schemaVersion, NavisDatabase.currentSchemaVersion);
          expect(settings.setupHighlightsSeenRelease, partial ? '1.5.0' : null);
          expect(settings.setupCardDismissedRelease, isNull);
          expect(settings.onboardingVersion, 1);
          expect(settings.colorStyle, 'pastel');
          final version = await upgraded
              .customSelect('PRAGMA user_version')
              .getSingle();
          expect(
            version.read<int>('user_version'),
            NavisDatabase.currentSchemaVersion,
          );
          await upgraded.appSettingsDao.updateSetupHighlightsSeenRelease(
            '1.5.0',
          );
          await upgraded.appSettingsDao.updateSetupCardDismissedRelease(
            '1.5.0',
          );
          // Guarded migration reruns preserve both existing markers.
          for (var run = 0; run < 2; run++) {
            await upgraded.from97To98(Migrator(upgraded));
          }
        } finally {
          await upgraded.close();
        }
        final reopened = createTestDatabase(file: file);
        try {
          final settings = (await reopened.appSettingsDao.getSettings())!;
          expect(settings.setupHighlightsSeenRelease, '1.5.0');
          expect(settings.setupCardDismissedRelease, '1.5.0');
          expect(settings.onboardingVersion, 1);
          expect(settings.colorStyle, 'pastel');
        } finally {
          await reopened.close();
        }
      },
      skip: !sqliteAvailable,
    );
  }

  for (final partial in [false, true]) {
    test(
      'migrates v93 to v98 with ${partial ? 'some' : 'no'} appearance columns',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis_appearance_upgrade_',
        );
        final file = File(p.join(directory.path, 'fixture.sqlite'));
        addTearDown(() => directory.delete(recursive: true));
        final seed = createTestDatabase(file: file);
        try {
          await seed.appSettingsDao.getSettings();
          await seed.appSettingsDao.updateThemeMode('system');
          await seed.appSettingsDao.updateColorStyle('pastel');
          await seed.appSettingsDao.updateOledForAuto(enabled: true);
          await seed.appSettingsDao.updateNightSchedule(startMinutes: 1200);
        } finally {
          await seed.close();
        }

        final raw = sqlite3.open(file.path);
        try {
          for (final column in [
            if (!partial) 'oled_for_auto',
            'night_schedule_enabled',
            if (!partial) 'night_schedule_start_minutes',
            'night_schedule_end_minutes',
            'flat_surfaces',
          ]) {
            raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
          }
          raw.execute('PRAGMA user_version = 93');
        } finally {
          raw.close();
        }

        final upgraded = createTestDatabase(file: file);
        try {
          final settings = (await upgraded.appSettingsDao.getSettings())!;
          expect(upgraded.schemaVersion, NavisDatabase.currentSchemaVersion);
          expect(settings.oledForAuto, partial);
          expect(settings.nightScheduleEnabled, isFalse);
          expect(settings.nightScheduleStartMinutes, partial ? 1200 : 1320);
          expect(settings.nightScheduleEndMinutes, 420);
          expect(settings.flatSurfaces, isFalse);
          expect(settings.themeMode, 'system');
          expect(settings.colorStyle, 'pastel');
          final pragmaRow = await upgraded
              .customSelect('PRAGMA user_version;')
              .getSingle();
          expect(
            pragmaRow.read<int>('user_version'),
            NavisDatabase.currentSchemaVersion,
          );
          await upgraded.appSettingsDao.updateOledForAuto(enabled: true);
          await upgraded.appSettingsDao.updateNightSchedule(
            enabled: true,
            startMinutes: 1230,
            endMinutes: 450,
          );
          await upgraded.appSettingsDao.updateFlatSurfaces(enabled: true);
        } finally {
          await upgraded.close();
        }

        final reopened = createTestDatabase(file: file);
        try {
          final settings = (await reopened.appSettingsDao.getSettings())!;
          expect(settings.oledForAuto, isTrue);
          expect(settings.nightScheduleEnabled, isTrue);
          expect(settings.nightScheduleStartMinutes, 1230);
          expect(settings.nightScheduleEndMinutes, 450);
          expect(settings.flatSurfaces, isTrue);
          expect(settings.colorStyle, 'pastel');
          expect(settings.themeMode, 'system');
        } finally {
          await reopened.close();
        }
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'v94 migration preserves existing appearance columns on rerun',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.appSettingsDao.getSettings();
      await database.appSettingsDao.updateOledForAuto(enabled: true);
      await database.appSettingsDao.updateNightSchedule(
        enabled: true,
        startMinutes: 1200,
        endMinutes: 480,
      );
      await database.appSettingsDao.updateFlatSurfaces(enabled: true);
      for (var run = 0; run < 2; run++) {
        await database.from97To98(Migrator(database));
      }
      final settings = (await database.appSettingsDao.getSettings())!;
      expect(settings.oledForAuto, isTrue);
      expect(settings.nightScheduleEnabled, isTrue);
      expect(settings.nightScheduleStartMinutes, 1200);
      expect(settings.nightScheduleEndMinutes, 480);
      expect(settings.flatSurfaces, isTrue);
    },
    skip: !sqliteAvailable,
  );

  test(
    'migrates v92 to v98 with neutral colour style for an existing row',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_color_style_upgrade_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      addTearDown(() => directory.delete(recursive: true));
      final seed = createTestDatabase(file: file);
      try {
        await seed.appSettingsDao.getSettings();
        await seed.appSettingsDao.updateThemeMode('oled');
      } finally {
        await seed.close();
      }

      final raw = sqlite3.open(file.path);
      try {
        raw.execute('ALTER TABLE app_settings DROP COLUMN color_style');
        raw.execute('PRAGMA user_version = 92');
      } finally {
        raw.close();
      }

      final upgraded = createTestDatabase(file: file);
      try {
        final settings = (await upgraded.appSettingsDao.getSettings())!;
        expect(upgraded.schemaVersion, NavisDatabase.currentSchemaVersion);
        expect(settings.colorStyle, 'neutral');
        expect(settings.themeMode, 'oled');
        final pragmaRow = await upgraded
            .customSelect('PRAGMA user_version;')
            .getSingle();
        expect(
          pragmaRow.read<int>('user_version'),
          NavisDatabase.currentSchemaVersion,
        );
        await upgraded.appSettingsDao.updateColorStyle('pastel');
      } finally {
        await upgraded.close();
      }

      final reopened = createTestDatabase(file: file);
      try {
        final settings = (await reopened.appSettingsDao.getSettings())!;
        expect(settings.colorStyle, 'pastel');
        expect(settings.themeMode, 'oled');
      } finally {
        await reopened.close();
      }
    },
    skip: !sqliteAvailable,
  );

  test(
    'v93 migration can be rerun without changing the saved colour style',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.appSettingsDao.getSettings();
      await database.appSettingsDao.updateColorStyle('night');
      for (var run = 0; run < 2; run++) {
        await database.from97To98(Migrator(database));
      }
      expect(
        (await database.appSettingsDao.getSettings())!.colorStyle,
        'night',
      );
    },
    skip: !sqliteAvailable,
  );

  test('v91 migration can be rerun with existing columns', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await database.appSettingsDao.getSettings();
    await database.appSettingsDao.updateIntegrationPolicy(
      master: false,
      disabledJson: '["deezer"]',
    );
    await database.appSettingsDao.updateIntegrationsNoticeDismissed(
      dismissed: true,
    );
    for (var run = 0; run < 2; run++) {
      await database.from90To91(Migrator(database));
    }
    final settings = (await database.appSettingsDao.getSettings())!;
    expect(settings.externalIntegrationsEnabled, isFalse);
    expect(settings.disabledIntegrations, '["deezer"]');
    expect(settings.integrationsNoticeDismissed, isTrue);
  }, skip: !sqliteAvailable);

  test('v91 lyrics purge removes only LRCLIB rows and runs once', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navis_lrclib_upgrade_',
    );
    final file = File(p.join(directory.path, 'fixture.sqlite'));
    addTearDown(() => directory.delete(recursive: true));
    final seed = createTestDatabase(file: file);
    for (final (id, source) in [
      ('old-synced', 'lrclibSynced'),
      ('old-plain', 'lrclibPlain'),
      ('old-snake-synced', 'lrclib_synced'),
      ('old-snake-plain', 'lrclib_plain'),
      ('server', 'serverSynced'),
    ]) {
      await seed.libraryDao.upsertExternalLyricsCache(
        songId: id,
        source: source,
        syncedLyrics: '[00:01.00]Wonder',
        plainLyrics: 'Wonder',
        ttlSeconds: 86400,
      );
    }
    await seed.close();
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA user_version = 91');
    raw.close();
    final upgraded = createTestDatabase(file: file);
    try {
      final rows = await upgraded
          .select(upgraded.externalLyricsCacheTable)
          .get();
      expect(rows.map((row) => row.songId), ['server']);
      await upgraded.libraryDao.upsertExternalLyricsCache(
        songId: 'new-jp',
        source: 'lrclibSynced',
        syncedLyrics: '[00:01.00]Wonder (Japanese Version)',
        ttlSeconds: 86400,
      );
    } finally {
      await upgraded.close();
    }
    final reopened = createTestDatabase(file: file);
    try {
      expect(
        (await reopened.libraryDao.getExternalLyricsCache('new-jp'))
            ?.syncedLyrics,
        contains('Japanese Version'),
      );
      expect(
        await reopened.libraryDao.getExternalLyricsCache('server'),
        isNotNull,
      );
    } finally {
      await reopened.close();
    }
  }, skip: !sqliteAvailable);

  test(
    'a branch-built v87 database without the v87 and v88 changes is repaired',
    () async {
      // The genre removal was briefly schema 87 on a development branch, so a
      // database from that branch reports 87 but lacks the track-matching
      // keys, the album artist index and the saved shuffle order.
      final directory = await Directory.systemTemp.createTemp(
        'navis_branch_v87_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customSelect('PRAGMA user_version').getSingle();
      await seed.close();

      final raw = sqlite3.open(file.path);
      raw.execute('DROP INDEX IF EXISTS idx_song_search_text_match_title;');
      raw.execute('DROP INDEX IF EXISTS idx_song_search_text_match_artist;');
      for (final column in ['match_title', 'match_artist', 'match_album']) {
        raw.execute('ALTER TABLE song_search_text DROP COLUMN $column;');
      }
      raw.execute('DROP TABLE album_artist_index;');
      raw.execute('ALTER TABLE play_queue_items DROP COLUMN original_order;');
      raw.execute('PRAGMA user_version = 87');
      raw.close();

      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      Future<Set<String>> columns(String table) async =>
          (await migrated.customSelect('PRAGMA table_info($table)').get())
              .map((row) => row.read<String>('name'))
              .toSet();
      expect(
        await columns('song_search_text'),
        containsAll(<String>['match_title', 'match_artist', 'match_album']),
      );
      expect(await columns('album_artist_index'), isNotEmpty);
      expect(await columns('play_queue_items'), contains('original_order'));
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'v88 to v89 drops genre storage and purges retired genre sync work',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_genre_removal_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://music.example.test',
          username: 'listener',
          apiVersion: '1.16.1',
        ),
      );
      final serverId = (await seed.serverDao.getActiveServer())!.id;
      await seed.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'kept',
          name: 'Kept',
          year: const Value(2020),
          songsHydrated: const Value(true),
        ),
      ]);
      await seed.librarySyncDao.getOrCreateState(serverId);
      await seed.close();

      final raw = sqlite3.open(file.path);
      raw.execute(
        'CREATE TABLE genres (name TEXT NOT NULL PRIMARY KEY, '
        'song_count INTEGER NULL, album_count INTEGER NULL)',
      );
      raw.execute("INSERT INTO genres (name, song_count) VALUES ('Rock', 1)");
      raw.execute('ALTER TABLE albums ADD COLUMN genre TEXT NULL');
      raw.execute("UPDATE albums SET genre = 'Rock' WHERE id = 'kept'");
      raw.execute(
        'ALTER TABLE library_sync_candidate_albums ADD COLUMN genre TEXT NULL',
      );
      raw.execute(
        'ALTER TABLE library_sync_state '
        'ADD COLUMN last_genres_synced_at INTEGER NULL',
      );
      raw.execute('UPDATE library_sync_state SET last_genres_synced_at = 1');
      for (final entityId in ['@genres', '@starred']) {
        raw.execute(
          'INSERT INTO library_sync_work '
          '(server_id, kind, entity_id, status, created_at, updated_at) '
          "VALUES (?, 'targetedHydration', ?, 'queued', 0, 0)",
          [serverId, entityId],
        );
      }
      // 6 was the retired genres target index; 5 is the starred target.
      for (final (id, targetKind) in [(1, 6), (2, 5)]) {
        raw.execute(
          'INSERT INTO library_sync_run_request (id, server_id, '
          'contract_version, origin, intent, target_kind, network_grant, '
          'plan_kind, priority, coalescing_key, created_at, updated_at) '
          "VALUES (?, ?, 1, 0, 0, ?, 0, 0, 0, 'fixture', 0, 0)",
          [id, serverId, targetKind],
        );
        raw.execute(
          'INSERT INTO library_sync_run_attempt (id, request_id, started_at) '
          'VALUES (?, ?, 0)',
          [id, id],
        );
        raw.execute(
          'INSERT INTO library_sync_run_outcome (request_id, attempt_id, '
          'outcome_kind, safe_reason, completed_at) VALUES (?, ?, 0, 0, 0)',
          [id, id],
        );
      }
      raw.execute('PRAGMA user_version = 88');
      raw.close();

      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
      Future<Set<String>> columns(String table) async =>
          (await migrated.customSelect('PRAGMA table_info($table)').get())
              .map((row) => row.read<String>('name'))
              .toSet();
      Future<int> count(String sql) async =>
          (await migrated.customSelect(sql).getSingle()).read<int>('c');

      final tables = await migrated
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
          .get();
      expect(
        tables.map((row) => row.read<String>('name')),
        isNot(contains('genres')),
      );
      expect(await columns('albums'), isNot(contains('genre')));
      expect(
        await columns('library_sync_candidate_albums'),
        isNot(contains('genre')),
      );
      expect(
        await columns('library_sync_state'),
        isNot(contains('last_genres_synced_at')),
      );
      final album = (await migrated.libraryDao.getAlbumById('kept'))!;
      expect(album.name, 'Kept');
      expect(album.year, 2020);
      expect(album.songsHydrated, isTrue);
      expect(
        (await migrated.librarySyncDao.getOrCreateState(serverId)).serverId,
        serverId,
      );
      final work = await migrated
          .customSelect('SELECT entity_id FROM library_sync_work')
          .get();
      expect(work.map((row) => row.read<String>('entity_id')), ['@starred']);
      expect(
        await count(
          'SELECT COUNT(*) AS c FROM library_sync_run_request '
          'WHERE target_kind = 6',
        ),
        0,
      );
      expect(
        await count('SELECT COUNT(*) AS c FROM library_sync_run_request'),
        1,
      );
      expect(
        await count('SELECT COUNT(*) AS c FROM library_sync_run_attempt'),
        1,
      );
      expect(
        await count('SELECT COUNT(*) AS c FROM library_sync_run_outcome'),
        1,
      );
      expect(
        await migrated.librarySyncDao.getRecentSyncRunHistory(serverId),
        hasLength(1),
      );
    },
    skip: !sqliteAvailable,
  );
  test(
    'v89 to v90 adds download preferences and keeps existing settings',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_download_preferences_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.updateWifiOnlyDownloads(enabled: false);
      await seed.appSettingsDao.updateRollingCacheBudgetMb(4096);
      await seed.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'downloaded-before',
          filePath: '/music/Artist/Song.flac',
          fileSize: 1,
          format: 'flac',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      await seed.close();

      final raw = sqlite3.open(file.path);
      for (final column in const [
        'download_quality_mode',
        'download_max_bit_rate',
        'download_format',
        'download_quality_prompted',
        'max_concurrent_downloads',
        'downloads_paused',
      ]) {
        raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
      }
      raw.execute('PRAGMA user_version = 89');
      raw.close();

      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      final settings = (await migrated.appSettingsDao.getSettings())!;
      expect(settings.wifiOnlyDownloads, isFalse);
      expect(settings.rollingCacheBudgetMb, 4096);
      // An install that already has downloads still sees the one-time
      // "always download in this quality?" question.
      expect(
        await migrated.cacheDao.getPermanentlyCachedSongIds(),
        contains('downloaded-before'),
      );
      expect(settings.downloadQualityPrompted, isFalse);
      expect(settings.downloadQualityMode, 'ask');
      expect(settings.downloadMaxBitRate, 320);
      expect(settings.downloadFormat, 'mp3');
      expect(settings.maxConcurrentDownloads, 2);
      expect(settings.downloadsPaused, isFalse);
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
    },
    skip: !sqliteAvailable,
  );
  test(
    'v90 to v91 adds the integration policy and keeps existing settings',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_integration_policy_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.updateWifiOnlyDownloads(enabled: false);
      await seed.appSettingsDao.updateRollingCacheBudgetMb(4096);
      await seed.customUpdate(
        'UPDATE app_settings SET use_lrclib = 0, update_check_enabled = 0, '
        'legacy_instant_mix_enabled = 1',
      );
      await seed.close();

      final raw = sqlite3.open(file.path);
      for (final column in const [
        'external_integrations_enabled',
        'disabled_integrations',
        'integrations_notice_dismissed',
      ]) {
        raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
      }
      raw.execute('PRAGMA user_version = 90');
      raw.close();

      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      final settings = (await migrated.appSettingsDao.getSettings())!;
      expect(settings.wifiOnlyDownloads, isFalse);
      expect(settings.rollingCacheBudgetMb, 4096);
      // The four features that already had a column keep their own values.
      expect(settings.useLrclib, isFalse);
      expect(settings.updateCheckEnabled, isFalse);
      expect(settings.legacyInstantMixEnabled, isTrue);
      expect(settings.externalIntegrationsEnabled, isTrue);
      expect(settings.disabledIntegrations, '[]');
      expect(settings.integrationsNoticeDismissed, isFalse);
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
    },
    skip: !sqliteAvailable,
  );

  for (final (scrobbling, tokenValid, feedbackDisabled) in [
    // A valid token with scrobbling off kept feedback off until now, so the
    // migration keeps it off.
    (false, true, true),
    (true, true, false),
    (false, false, false),
    (true, false, false),
  ]) {
    test('v90 to v91 sets ListenBrainz feedback for scrobbling=$scrobbling '
        'tokenValid=$tokenValid', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_integration_feedback_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.updateListenBrainzScrobblingState(
        enabled: scrobbling,
        tokenValid: tokenValid,
      );
      await seed.close();

      final raw = sqlite3.open(file.path);
      for (final column in const [
        'external_integrations_enabled',
        'disabled_integrations',
        'integrations_notice_dismissed',
      ]) {
        raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
      }
      raw.execute('PRAGMA user_version = 90');
      raw.close();

      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      final settings = (await migrated.appSettingsDao.getSettings())!;
      expect(
        settings.disabledIntegrations,
        feedbackDisabled ? '["listenbrainz.feedback"]' : '[]',
      );
      // Weekly playlists and scrobbling stay as they were.
      expect(settings.listenBrainzScrobblingEnabled, scrobbling);
      expect(settings.externalIntegrationsEnabled, isTrue);
    }, skip: !sqliteAvailable);
  }

  test(
    'v84 working curve migrates into its named draft without rounding',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_eq_draft_upgrade_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      final configuration = EqConfiguration(
        mode: EqMode.advanced,
        enabled: true,
        preampDb: -3.12735,
        filters: const [
          EqFilter(
            frequencyHz: 31.252345,
            gainDb: 2.731,
            q: 1.4142135623730951,
          ),
        ],
      );
      final repository = EqRepository(seed.eqDao);
      await repository.savePreset(
        EqPreset(
          id: 'headphones',
          name: 'Headphones',
          configuration: configuration.copyWith(preampDb: 0),
        ),
      );
      await repository.saveConfiguration(
        configuration: configuration,
        selectedPresetId: null,
        originPresetId: 'headphones',
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      raw.execute('ALTER TABLE eq_state DROP COLUMN workspaces_json');
      raw.execute('PRAGMA user_version = 84');
      raw.close();
      final migrated = createTestDatabase(file: file);
      final stored = await EqRepository(migrated.eqDao).load();
      expect(stored.selectedPresetId, 'headphones');
      expect(stored.configuration, configuration);
      expect(stored.workspaces['headphones']!.configuration, configuration);
      expect(stored.presets.single.configuration.preampDb, 0);
      expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
      await migrated.close();
      await directory.delete(recursive: true);
    },
    skip: !sqliteAvailable,
  );
  for (final affected in [false, true]) {
    test(
      'v83 retires legacy EQ without converting it (affected=$affected)',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis_eq_upgrade_',
        );
        final file = File(p.join(directory.path, 'fixture.sqlite'));
        final seed = createTestDatabase(file: file);
        await seed.appSettingsDao.getSettings();
        await seed.customStatement(
          'UPDATE app_settings SET playback_speed = 1.2735, replay_gain_preamp = -2.5',
        );
        await seed.close();
        final raw = sqlite3.open(file.path);
        raw.execute('DROP TABLE eq_presets');
        raw.execute('DROP TABLE eq_state');
        raw.execute(
          'ALTER TABLE app_settings ADD COLUMN equalizer_enabled INTEGER NOT NULL DEFAULT 0',
        );
        raw.execute(
          'ALTER TABLE app_settings ADD COLUMN equalizer_band_gains TEXT',
        );
        raw.execute(
          'ALTER TABLE app_settings ADD COLUMN loudness_enabled INTEGER NOT NULL DEFAULT 0',
        );
        raw.execute(
          'ALTER TABLE app_settings ADD COLUMN loudness_target_gain_db REAL NOT NULL DEFAULT 0',
        );
        if (affected) {
          raw.execute(
            "UPDATE app_settings SET equalizer_enabled = 1, equalizer_band_gains = '1,2,3', loudness_enabled = 1, loudness_target_gain_db = 6",
          );
        }
        raw.execute('PRAGMA user_version = 83');
        raw.close();
        final migrated = createTestDatabase(file: file);
        final settings = (await migrated.appSettingsDao.getSettings())!;
        expect(settings.playbackSpeed, 1.2735);
        expect(settings.replayGainPreamp, -2.5);
        final eq = (await migrated.eqDao.getState())!;
        expect(eq.configurationJson, isNull);
        expect(eq.legacyResetNotice, affected);
        expect(await migrated.eqDao.getPresets(), isEmpty);
        final columns =
            (await migrated
                    .customSelect('PRAGMA table_info(app_settings)')
                    .get())
                .map((r) => r.read<String>('name'));
        expect(columns, isNot(contains('equalizer_enabled')));
        expect(columns, isNot(contains('equalizer_band_gains')));
        expect(columns, isNot(contains('loudness_enabled')));
        expect(columns, isNot(contains('loudness_target_gain_db')));
        await migrated.close();
        final restarted = createTestDatabase(file: file);
        expect((await restarted.eqDao.getState())!.legacyResetNotice, affected);
        await restarted.eqDao.acknowledgeLegacyReset();
        expect((await restarted.eqDao.getState())!.legacyResetNotice, isFalse);
        await restarted.close();
        await directory.delete(recursive: true);
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'v82 to v83 preserves precise legacy adjustments and defaults lock off',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_lock_migration_',
      );
      final file = File(p.join(directory.path, 'navis.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.getSettings();
      await seed.customStatement(
        "UPDATE app_settings SET playback_speed = 1.2735, playback_pitch_semitones = 2.3456, playback_presets = '[{\"id\":\"legacy\",\"name\":\"Legacy\",\"speed\":1.2735,\"pitchSemitones\":2.3456}]'",
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      raw.execute('ALTER TABLE app_settings DROP COLUMN lock_pitch_to_speed');
      raw.execute('PRAGMA user_version = 82');
      raw.close();
      final migrated = createTestDatabase(file: file);
      final settings = (await migrated.appSettingsDao.getSettings())!;
      expect(settings.playbackSpeed, 1.2735);
      expect(settings.playbackPitchSemitones, 2.3456);
      expect(settings.lockPitchToSpeed, isFalse);
      expect(settings.playbackPresets, contains('2.3456'));
      expect(
        (await migrated.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
      await migrated.appSettingsDao.updatePlaybackAdjustments(
        speed: 1.25,
        pitchSemitones: 3.863137138648348,
        lockPitchToSpeed: true,
        selectedPresetId: null,
      );
      await migrated.close();
      final restarted = createTestDatabase(file: file);
      expect(
        (await restarted.appSettingsDao.getSettings())!.lockPitchToSpeed,
        isTrue,
      );
      await restarted.close();
      await directory.delete(recursive: true);
    },
    skip: !sqliteAvailable,
  );
  test('v81 preserves exact speed and introduces pitch and presets', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navis_adjustment_migration_',
    );
    final file = File(p.join(directory.path, 'fixture.sqlite'));
    final seed = createTestDatabase(file: file);
    await seed.appSettingsDao.getSettings();
    await seed.close();
    final raw = sqlite3.open(file.path);
    raw.execute(
      'ALTER TABLE app_settings DROP COLUMN playback_pitch_semitones',
    );
    raw.execute('ALTER TABLE app_settings DROP COLUMN playback_presets');
    raw.execute(
      'ALTER TABLE app_settings DROP COLUMN selected_playback_preset_id',
    );
    raw.execute(
      "UPDATE app_settings SET playback_speed = 1.375, theme_mode = 'oled'",
    );
    raw.execute('PRAGMA user_version = 81');
    raw.close();
    final migrated = createTestDatabase(file: file);
    addTearDown(() async {
      await migrated.close();
      await directory.delete(recursive: true);
    });
    final settings = (await migrated.appSettingsDao.getSettings())!;
    expect(settings.playbackSpeed, 1.375);
    expect(settings.playbackPitchSemitones, 0);
    expect(settings.playbackPresets, '[]');
    expect(settings.selectedPlaybackPresetId, isNull);
    expect(settings.themeMode, 'oled');
    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
  }, skip: !sqliteAvailable);

  for (final sample in <(int?, String)>[
    (null, 'auto'),
    (1, 'large'),
    (2, 'large'),
    (3, 'medium'),
    (4, 'small'),
    (5, 'small'),
    (9, 'auto'),
  ]) {
    test(
      'v80 artwork size migrates ${sample.$1} once and retains preferences',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis_artwork_migration_',
        );
        final file = File(p.join(directory.path, 'fixture.sqlite'));
        final seed = createTestDatabase(file: file);
        await seed.appSettingsDao.getSettings();
        await seed.close();
        final raw = sqlite3.open(file.path);
        raw.execute('ALTER TABLE app_settings DROP COLUMN grid_artwork_size');
        raw.execute(
          'ALTER TABLE app_settings DROP COLUMN home_recommendations_auto_advance',
        );
        raw.execute(
          "UPDATE app_settings SET album_grid_density = ?, home_density = 'compact', theme_mode = 'oled'",
          [sample.$1],
        );
        raw.execute('PRAGMA user_version = 80');
        raw.close();
        var migrated = createTestDatabase(file: file);
        final row = (await migrated.appSettingsDao.getSettings())!;
        expect(row.gridArtworkSize, sample.$2);
        expect(row.homeRecommendationsAutoAdvance, isFalse);
        expect(row.homeDensity, 'compact');
        expect(row.themeMode, 'oled');
        expect(row.albumGridDensity, sample.$1);
        await migrated.appSettingsDao.updateGridArtworkSize('medium');
        await migrated.appSettingsDao.updateHomeRecommendationsAutoAdvance(
          enabled: true,
        );
        await migrated.close();
        migrated = createTestDatabase(file: file);
        addTearDown(() async {
          await migrated.close();
          await directory.delete(recursive: true);
        });
        final restarted = (await migrated.appSettingsDao.getSettings())!;
        expect(restarted.gridArtworkSize, 'medium');
        expect(restarted.homeRecommendationsAutoAdvance, isTrue);
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'v77 catalog readiness migrates separately from full freshness',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_catalog_readiness_migration_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      await seed.librarySyncDao.getOrCreateState(1);
      await seed.close();
      final raw = sqlite3.open(file.path);
      raw.execute(
        'ALTER TABLE library_sync_state DROP COLUMN initial_catalog_usable_at',
      );
      raw.execute('PRAGMA user_version = 77');
      raw.close();
      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      final state = await migrated.librarySyncDao.getOrCreateState(1);
      expect(state.initialCatalogUsableAt, isNull);
      expect(state.lastCatalogSyncedAt, isNull);
      await migrated.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: const Value(1),
          initialCatalogUsableAt: Value(DateTime.utc(2026, 9, 20)),
        ),
      );
      final ready = await migrated.librarySyncDao.getOrCreateState(1);
      expect(ready.initialCatalogUsableAt, isNotNull);
      expect(ready.lastCatalogSyncedAt, isNull);
      expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    },
  );

  test('v76 attempts survive migration with unknown telemetry', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navis_attempt_migration_',
    );
    final file = File(p.join(directory.path, 'fixture.sqlite'));
    final seed = createTestDatabase(file: file);
    await seed.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://example.test',
        username: 'fixture',
        apiVersion: '1.16.1',
      ),
    );
    final now = DateTime.utc(2026, 9, 19);
    final requestId = await seed
        .into(seed.librarySyncRunRequestTable)
        .insert(
          LibrarySyncRunRequestTableCompanion.insert(
            serverId: 1,
            contractVersion: 1,
            origin: 0,
            intent: 0,
            targetKind: 0,
            networkGrant: 0,
            planKind: 0,
            priority: 1,
            coalescingKey: 'fixture',
            createdAt: now,
            updatedAt: now,
          ),
        );
    final attempt = (await seed.librarySyncDao.beginSyncRunAttempt(
      requestId: requestId,
      androidWorker: true,
      now: now,
    ))!;
    await seed.close();
    final raw = sqlite3.open(file.path);
    raw.execute(
      'ALTER TABLE library_sync_run_attempt DROP COLUMN telemetry_json',
    );
    raw.execute('PRAGMA user_version = 76');
    raw.close();
    final migrated = createTestDatabase(file: file);
    addTearDown(() async {
      await migrated.close();
      await directory.delete(recursive: true);
    });
    final rows = await migrated.librarySyncDao.getRecentSyncAttempts(1);
    expect(rows.single.id, attempt.id);
    expect(rows.single.requestId, requestId);
    expect(rows.single.status, 0);
    expect(rows.single.ownerKind, 1);
    expect(rows.single.telemetryJson, isNull);
    await migrated.librarySyncDao.writeAttemptTelemetry(attempt.id, {
      'version': 1,
    });
    expect(
      (await migrated.librarySyncDao.getRecentSyncAttempts(1))
          .single
          .telemetryJson,
      '{"version":1}',
    );
    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    expect(
      await migrated.customSelect('PRAGMA foreign_key_check').get(),
      isEmpty,
    );
  });

  test(
    'v75 playlist migration preserves rows and allows repeated tracks',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_playlist_migration_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 's', title: 'Song'),
      ]);
      await seed.playlistDao.upsertPlaylists([
        PlaylistsTableCompanion.insert(id: 'p', name: 'Playlist'),
      ]);
      await seed.close();
      final raw = sqlite3.open(file.path);
      raw.execute('DROP TABLE annotation_dispatch_lease');
      raw.execute('DROP TABLE playlist_songs');
      raw.execute(
        'CREATE TABLE playlist_songs (playlist_id TEXT NOT NULL REFERENCES playlists(id), '
        'song_id TEXT NOT NULL REFERENCES songs(id), sort_order INTEGER NOT NULL, PRIMARY KEY (playlist_id, song_id))',
      );
      raw.execute("INSERT INTO playlist_songs VALUES ('p','s',4)");
      raw.execute('PRAGMA user_version = 75');
      raw.close();
      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      expect(
        await migrated.playlistDao.watchPlaylistSongs('p').first,
        hasLength(1),
      );
      await migrated
          .into(migrated.playlistSongsTable)
          .insert(
            PlaylistSongsTableCompanion.insert(
              playlistId: 'p',
              songId: 's',
              sortOrder: 1,
            ),
          );
      expect(
        await migrated.playlistDao.watchPlaylistSongs('p').first,
        hasLength(2),
      );
      expect(
        await migrated.starSyncDao.acquireDispatchLease(
          'fixture',
          DateTime.now(),
        ),
        isTrue,
      );
      expect(
        await migrated.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );
    },
  );
  test(
    'v74 adds unknown verification age without claiming old songs are fresh',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_verification_migration_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'kept',
          name: 'Kept',
          songsHydrated: const Value(true),
        ),
      ]);
      await seed.close();
      final raw = sqlite3.open(file.path);
      raw.execute('ALTER TABLE albums DROP COLUMN songs_verified_at');
      raw.execute('PRAGMA user_version = 74');
      raw.close();
      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      final album = (await migrated.libraryDao.getAlbumById('kept'))!;
      expect(album.songsHydrated, isTrue);
      expect(album.songsVerifiedAt, isNull);
      expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    },
  );
  test(
    'v73 annotation outbox retains pending stars and adds durable retry fields',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_annotation_migration_',
      );
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.starSyncDao.queueStarAction(
        itemId: 'a',
        itemType: 'album',
        action: 'unstar',
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      for (final column in [
        'operation',
        'attempt_count',
        'not_before',
        'last_error_type',
      ]) {
        raw.execute('ALTER TABLE star_sync_queue DROP COLUMN $column');
      }
      raw.execute('PRAGMA user_version = 73');
      raw.close();
      final migrated = createTestDatabase(file: file);
      addTearDown(() async {
        await migrated.close();
        await directory.delete(recursive: true);
      });
      final pending = (await migrated.starSyncDao.getPendingActions()).single;
      expect(pending.itemId, 'a');
      expect(pending.action, 'unstar');
      expect(pending.operation, 'star');
      expect(pending.attemptCount, 0);
      expect(pending.notBefore, isNull);
      expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    },
  );
  for (final obsoleteTablesExist in [true, false]) {
    test('v92 removes write-only sync tables: present=$obsoleteTablesExist', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'navis_migration_v93_',
      );
      final file = File(p.join(tempDir.path, 'navis.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed
          .into(seed.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: 'kept-song',
              title: 'Kept song',
              starred: Value(DateTime.utc(2026)),
            ),
          );
      await seed.customStatement(
        "UPDATE app_settings SET theme_mode = 'light'",
      );
      await seed.cacheSystemStateDao.markVersion(1004);
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (obsoleteTablesExist) {
          raw.execute(
            'CREATE TABLE library_sync_provider_profile (server_id INTEGER PRIMARY KEY)',
          );
          raw.execute('INSERT INTO library_sync_provider_profile VALUES (1)');
          raw.execute(
            'CREATE TABLE library_sync_repair_session (server_id INTEGER, generation INTEGER, PRIMARY KEY(server_id, generation))',
          );
          raw.execute('INSERT INTO library_sync_repair_session VALUES (1, 2)');
        }
        raw.execute('PRAGMA user_version = 92');
      } finally {
        raw.close();
      }
      final database = createTestDatabase(file: file);
      addTearDown(() async {
        await database.close();
        await tempDir.delete(recursive: true);
      });
      final version = await database
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(
        version.read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
      final tables = await database
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN "
            "('library_sync_provider_profile', 'library_sync_repair_session')",
          )
          .get();
      expect(tables, isEmpty);
      final song = (await database.select(database.songsTable).get()).single;
      expect(song.id, 'kept-song');
      expect(song.starred?.toUtc(), DateTime.utc(2026));
      expect((await database.appSettingsDao.getSettings())?.themeMode, 'light');
      expect(await database.cacheSystemStateDao.getVersion(), 1004);
      await database.from92To93(Migrator(database));
      expect(
        (await database.select(database.songsTable).get()).single.id,
        'kept-song',
      );
    }, skip: !sqliteAvailable);
  }

  test('latest schema opens with expected user_version', () async {
    final database = NavisDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    final pragmaRow = await database
        .customSelect('PRAGMA user_version;')
        .getSingle();

    expect(database.schemaVersion, NavisDatabase.currentSchemaVersion);
    expect(
      pragmaRow.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );
    final obsolete = await database
        .customSelect(
          'SELECT name FROM sqlite_master WHERE name IN '
          "('library_sync_provider_profile', 'library_sync_repair_session')",
        )
        .get();
    expect(obsolete, isEmpty);
  }, skip: !sqliteAvailable);

  test('migrates v70 profiles to typed sync lifecycle storage', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v71_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP TABLE library_sync_run_outcome;');
      raw.execute('DROP TABLE library_sync_run_attempt;');
      raw.execute('DROP TABLE library_sync_run_request;');
      raw.execute('PRAGMA user_version = 70;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final tables = await migrated
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'table';")
        .get();
    expect(
      tables.map((row) => row.read<String>('name')).toSet(),
      containsAll(<String>{
        'library_sync_run_request',
        'library_sync_run_attempt',
        'library_sync_run_outcome',
        'song_search_text',
        'album_artist_index',
      }),
    );
  }, skip: !sqliteAvailable);

  test('migrates v71 candidates with a Recently Added rank', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v72_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute(
        'ALTER TABLE library_sync_candidate_albums '
        'DROP COLUMN recently_added_rank;',
      );
      raw.execute('PRAGMA user_version = 71;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final columns = await migrated
        .customSelect("PRAGMA table_info('library_sync_candidate_albums');")
        .get();
    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    expect(
      columns.map((row) => row.read<String>('name')),
      contains('recently_added_rank'),
    );
  }, skip: !sqliteAvailable);

  test('migrates v72 remote-prefixed rows out of the local catalog', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v73_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.libraryDao.upsertArtists(<ArtistsTableCompanion>[
      ArtistsTableCompanion.insert(id: 'ext-artist', name: 'Remote Artist'),
    ]);
    await seedDatabase.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
      AlbumsTableCompanion.insert(
        id: 'ext-album',
        name: 'Remote Album',
        artistId: const Value('ext-artist'),
      ),
    ]);
    await seedDatabase.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'remote-song',
        title: 'Remote Song',
        albumId: const Value('ext-album'),
        artistId: const Value('ext-artist'),
      ),
    ]);
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('PRAGMA user_version = 72;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    expect(
      (await migrated.libraryDao.getArtistById('ext-artist'))?.isExternal,
      isTrue,
    );
    expect(
      (await migrated.libraryDao.getAlbumById('ext-album'))?.isExternal,
      isTrue,
    );
    expect(
      (await migrated.libraryDao.getSongById('remote-song'))?.isExternal,
      isTrue,
    );
    expect(await migrated.libraryDao.watchAllAlbums().first, isEmpty);
  }, skip: !sqliteAvailable);

  test('migrates v65 profiles with a pending cache-system reset', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v66_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP TABLE cache_system_state;');
      raw.execute('PRAGMA user_version = 65;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final version = await migrated
        .customSelect('PRAGMA user_version;')
        .getSingle();
    final marker = await migrated
        .customSelect('SELECT * FROM cache_system_state;')
        .get();
    expect(
      version.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );
    expect(marker, isEmpty);
  }, skip: !sqliteAvailable);

  test('migrates v69 albums with a newest-feed Recently Added rank', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v70_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
      AlbumsTableCompanion.insert(id: 'album-1', name: 'Album 1'),
    ]);
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('ALTER TABLE albums DROP COLUMN recently_added_rank;');
      raw.execute('PRAGMA user_version = 69;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final version = await migrated
        .customSelect('PRAGMA user_version;')
        .getSingle();
    final columns = await migrated
        .customSelect("PRAGMA table_info('albums');")
        .get();

    expect(
      version.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );
    expect(
      columns.map((row) => row.read<String>('name')),
      contains('recently_added_rank'),
    );
    expect(
      (await migrated.libraryDao.getAlbumById('album-1'))?.recentlyAddedRank,
      isNull,
    );
  }, skip: !sqliteAvailable);

  test('latest schema creates app settings defaults', () async {
    final database = NavisDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    final settings = await database.appSettingsDao.getSettings();
    expect(settings, isNotNull);
    expect(settings!.id, AppSettingsDao.primarySettingsId);
    expect(settings.wifiMaxBitRate, isNull);
    expect(settings.wifiFormat, isNull);
    expect(settings.cellularMaxBitRate, AppSettingsDao.defaultCellularBitRate);
    expect(settings.cellularFormat, AppSettingsDao.defaultCellularFormat);
    expect(settings.cachedPlaybackFirst, isFalse);
    expect(settings.scrobbleEnabled, isTrue);
    expect(settings.gaplessEnabled, isTrue);
    expect(settings.skipSilenceEnabled, isFalse);
    expect(settings.showAlbumsPage, isTrue);
    expect(settings.showRadioPage, isTrue);
    expect(settings.showPlaylistsPage, isTrue);
    expect(settings.showArtistsPage, isTrue);
    expect(settings.showLikedPage, isTrue);

    expect(
      settings.rollingCacheBudgetMb,
      AppSettingsDao.defaultRollingCacheBudgetMb,
    );
    expect(settings.autoDownloadStarredOnWifi, isFalse);
    expect(settings.customDownloadFolderEnabled, isFalse);
    expect(settings.customDownloadFolderPath, isNull);
    expect(settings.customDownloadFolderStorageKind, 'filesystem');
    expect(settings.downloadQualityMode, 'ask');
    expect(settings.downloadMaxBitRate, 320);
    expect(settings.downloadFormat, 'mp3');
    expect(settings.downloadQualityPrompted, isFalse);
    expect(settings.maxConcurrentDownloads, 2);
    expect(settings.downloadsPaused, isFalse);
    expect(settings.useLrclib, isTrue);
    expect(settings.updateCheckEnabled, isTrue);
    expect(settings.updateChannel, 'stable');
    expect(settings.homeDensity, 'comfortable');
    expect(settings.matchFlowEnabled, isFalse);
    expect(settings.onboardingVersion, 0);
    expect(settings.albumQueueEnabled, isTrue);
    expect(settings.likedQueueEnabled, isTrue);
    expect(settings.desktopPlaybackVolume, 1);
    expect(settings.desktopLastAudibleVolume, 1);
    final groupListening = await _readRetiredGroupListening(database);
    final columns = await database
        .customSelect("PRAGMA table_info('app_settings');")
        .get();
    final columnNames = columns.map((row) => row.read<String>('name')).toSet();
    expect(
      columnNames,
      containsAll(<String>{
        'group_listening_enabled',
        'voyage_server_url',
        'voyage_display_name',
        'voyage_device_label',
        'voyage_auto_follow_host',
        'match_flow_enabled',
        'custom_download_folder_enabled',
        'custom_download_folder_path',
        'custom_download_folder_storage_kind',
        'cached_playback_first',
        'listen_brainz_user_name',
        'desktop_playback_volume',
        'desktop_last_audible_volume',
        'onboarding_version',
      }),
    );
    expect(groupListening.groupListeningEnabled, isFalse);
    expect(groupListening.voyageServerUrl, isNull);
    expect(groupListening.voyageDisplayName, isNull);
    expect(groupListening.voyageDeviceLabel, isNull);
    expect(groupListening.voyageAutoFollowHost, isTrue);

    final songColumns = await database
        .customSelect("PRAGMA table_info('songs');")
        .get();
    expect(
      songColumns.map((row) => row.read<String>('name')).toSet(),
      contains('recording_mbid'),
    );
    final cachedTrackColumns = await database
        .customSelect("PRAGMA table_info('cached_tracks');")
        .get();
    expect(
      cachedTrackColumns.map((row) => row.read<String>('name')).toSet(),
      contains('storage_kind'),
    );
    final feedbackQueueColumns = await database
        .customSelect("PRAGMA table_info('listenbrainz_feedback_queue');")
        .get();
    expect(feedbackQueueColumns, isNotEmpty);
  }, skip: !sqliteAvailable);

  test('migrates v44 schema to v45 with cached playback setting', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v45_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');

    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute(
        'ALTER TABLE app_settings DROP COLUMN cached_playback_first;',
      );
      raw.execute('PRAGMA user_version = 44;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final versionRow = await migrated
        .customSelect('PRAGMA user_version;')
        .getSingle();
    expect(
      versionRow.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );

    final settingsInfo = await migrated
        .customSelect("PRAGMA table_info('app_settings');")
        .get();
    final settingColumns = settingsInfo
        .map((row) => row.read<String>('name'))
        .toSet();
    expect(settingColumns, contains('cached_playback_first'));

    final settings = await migrated.appSettingsDao.getSettings();
    expect(settings?.cachedPlaybackFirst, isFalse);
  }, skip: !sqliteAvailable);

  test('latest schema creates scrobble queue table', () async {
    final database = NavisDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    final tableInfo = await database
        .customSelect("PRAGMA table_info('scrobble_queue');")
        .get();

    expect(tableInfo, isNotEmpty);
    final columns = tableInfo.map((row) => row.read<String>('name')).toSet();
    expect(
      columns,
      containsAll(<String>{
        'id',
        'song_id',
        'submission',
        'created_at',
        'next_attempt_at',
        'attempts',
        'expires_at',
        'session_key',
        'last_error',
      }),
    );
  }, skip: !sqliteAvailable);

  test('migrates v45 scrobble queue to provider-aware uniqueness', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_scrobble_queue_v46_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');

    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase
        .into(seedDatabase.songsTable)
        .insert(SongsTableCompanion.insert(id: 'song-1', title: 'Song 1'));
    await seedDatabase.close();

    final createdAt = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
    final expiresAt = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch;
    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP TABLE scrobble_queue;');
      raw.execute('''
CREATE TABLE scrobble_queue (
  id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
  song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
  submission INTEGER NOT NULL CHECK (submission IN (0, 1)),
  created_at INTEGER NOT NULL,
  next_attempt_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  expires_at INTEGER NOT NULL,
  session_key TEXT NOT NULL,
  last_error TEXT NULL,
  UNIQUE (song_id, submission, session_key)
);
''');
      raw.execute(
        'INSERT INTO scrobble_queue (song_id, submission, created_at, next_attempt_at, expires_at, session_key) '
        "VALUES ('song-1', 1, $createdAt, $createdAt, $expiresAt, 'session-1');",
      );
      raw.execute('PRAGMA user_version = 45;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final versionRow = await migrated
        .customSelect('PRAGMA user_version;')
        .getSingle();
    expect(
      versionRow.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );

    final now = DateTime.utc(2026, 1, 1, 1);
    await migrated.scrobbleDao.enqueue(
      songId: 'song-1',
      provider: 'lastfm',
      submission: true,
      sessionKey: 'session-1',
      trackTitle: 'Song 1',
      artistName: 'Artist',
      createdAt: now,
      nextAttemptAt: now,
      expiresAt: now.add(const Duration(days: 1)),
    );
    await migrated.scrobbleDao.enqueue(
      songId: 'song-1',
      provider: 'listenbrainz',
      submission: true,
      sessionKey: 'session-1',
      trackTitle: 'Song 1',
      artistName: 'Artist',
      createdAt: now,
      nextAttemptAt: now,
      expiresAt: now.add(const Duration(days: 1)),
    );

    final rows = await migrated.select(migrated.scrobbleQueueTable).get();
    expect(rows.map((row) => row.provider).toSet(), {
      'subsonic',
      'lastfm',
      'listenbrainz',
    });
  }, skip: !sqliteAvailable);

  group('119 to 120 second server address', () {
    Future<File> fixture119({bool withRow = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v120_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      if (withRow) {
        await seed.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: 'https://music.example.test',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
      } else {
        await seed.serverDao.getRetainedServer(); // opens (creates) the file
      }
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('ALTER TABLE server_config DROP COLUMN alternate_url');
        raw.execute(
          'ALTER TABLE server_config DROP COLUMN alternate_is_internal',
        );
        raw.execute('PRAGMA user_version = 119');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 120', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(120));
    });

    test('keeps the profile row and defaults to no second address', () async {
      final db = createTestDatabase(file: await fixture119());
      addTearDown(db.close);
      final row = (await db.serverDao.getRetainedServer())!;
      expect(row.url, 'https://music.example.test');
      expect(row.username, 'alice');
      expect(row.alternateUrl, isNull);
      expect(row.alternateIsInternal, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again keeps a stored address.
      await db.serverDao.updateRetainedServer(
        row.id,
        const ServerConfigTableCompanion(
          alternateUrl: Value('http://192.168.1.5:4533'),
          alternateIsInternal: Value(true),
        ),
      );
      await db.from119To120(Migrator(db));
      expect(
        (await db.serverDao.getRetainedServer())!.alternateUrl,
        'http://192.168.1.5:4533',
      );
    });

    test('adds the two columns with their definitions', () async {
      final db = createTestDatabase(file: await fixture119());
      addTearDown(db.close);
      final info = {
        for (final r
            in await db.customSelect('PRAGMA table_info(server_config)').get())
          r.read<String>('name'): r,
      };
      expect(info['alternate_url']!.read<int>('notnull'), 0);
      expect(info['alternate_is_internal']!.read<int>('notnull'), 1);
      expect(info['alternate_is_internal']!.read<String>('dflt_value'), '0');
    });

    test('a profile with no server row migrates cleanly', () async {
      final db = createTestDatabase(file: await fixture119(withRow: false));
      addTearDown(db.close);
      expect(await db.serverDao.getRetainedServer(), isNull);
    });
  }, skip: !sqliteAvailable);

  group('120 to 121 legacy auth', () {
    Future<File> fixture120({bool withRow = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v121_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      if (withRow) {
        await seed.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: 'https://music.example.test',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
      } else {
        await seed.serverDao.getRetainedServer(); // opens (creates) the file
      }
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('ALTER TABLE server_config DROP COLUMN use_legacy_auth');
        raw.execute('PRAGMA user_version = 120');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 121', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(121));
    });

    test('keeps the profile row and defaults to token auth', () async {
      final db = createTestDatabase(file: await fixture120());
      addTearDown(db.close);
      final row = (await db.serverDao.getRetainedServer())!;
      expect(row.url, 'https://music.example.test');
      expect(row.username, 'alice');
      expect(row.useLegacyAuth, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again keeps a stored flag.
      await db.serverDao.updateRetainedServer(
        row.id,
        const ServerConfigTableCompanion(useLegacyAuth: Value(true)),
      );
      await db.from120To121(Migrator(db));
      expect((await db.serverDao.getRetainedServer())!.useLegacyAuth, isTrue);
    });

    test('adds the column with its definition', () async {
      final db = createTestDatabase(file: await fixture120());
      addTearDown(db.close);
      final info = {
        for (final r
            in await db.customSelect('PRAGMA table_info(server_config)').get())
          r.read<String>('name'): r,
      };
      expect(info['use_legacy_auth']!.read<int>('notnull'), 1);
      expect(info['use_legacy_auth']!.read<String>('dflt_value'), '0');
    });

    test('a profile with no server row migrates cleanly', () async {
      final db = createTestDatabase(file: await fixture120(withRow: false));
      addTearDown(db.close);
      expect(await db.serverDao.getRetainedServer(), isNull);
    });
  }, skip: !sqliteAvailable);

  group('121 to 122 recommendation interval', () {
    Future<File> fixture121() async {
      final directory = await Directory.systemTemp.createTemp('navis_v122_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'ALTER TABLE app_settings '
          'DROP COLUMN home_recommendations_interval_seconds',
        );
        raw.execute('PRAGMA user_version = 121');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 122', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(122));
    });

    test('fresh profiles advance every 8 seconds', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!
            .homeRecommendationsIntervalSeconds,
        8,
      );
    });

    test('adds the column at 8, keeps other values, re-runs safely', () async {
      final db = createTestDatabase(file: await fixture121());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.homeRecommendationsIntervalSeconds, 8);
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again keeps a chosen value.
      await db.appSettingsDao.updateHomeRecommendationsIntervalSeconds(12);
      await db.from121To122(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!
            .homeRecommendationsIntervalSeconds,
        12,
      );
    });
  }, skip: !sqliteAvailable);

  group('122 to 123 cast devices', () {
    Future<File> fixture122({
      bool dropTable = true,
      bool dropColumn = true,
    }) async {
      final directory = await Directory.systemTemp.createTemp('navis_v123_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropTable) raw.execute('DROP TABLE cast_devices');
        if (dropColumn) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN cast_direct_token_note_shown',
          );
        }
        raw.execute('PRAGMA user_version = 122');
      } finally {
        raw.close();
      }
      return file;
    }

    Future<List<Map<String, Object?>>> tableInfo(
      NavisDatabase db,
      String table,
    ) async => [
      for (final r in await db.customSelect('PRAGMA table_info($table)').get())
        {
          'name': r.read<String>('name'),
          'type': r.read<String>('type'),
          'notnull': r.read<int>('notnull'),
          'dflt': r.readNullable<String>('dflt_value'),
          'pk': r.read<int>('pk'),
        },
    ];

    test('the schema version is at least 123', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(123));
    });

    test(
      'creates the table and column, keeps settings, re-runs safely',
      () async {
        final db = createTestDatabase(file: await fixture122());
        addTearDown(db.close);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.hapticsEnabled, isFalse);
        expect(settings.castDirectTokenNoteShown, isFalse);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        expect(await db.select(db.castDevicesTable).get(), isEmpty);
        await db.customStatement(
          "INSERT INTO cast_devices (id, name) VALUES ('uuid:a', 'TV')",
        );
        await db.customStatement(
          'UPDATE app_settings SET cast_direct_token_note_shown = 1',
        );
        // Idempotent: running the step again keeps rows and values.
        await db.from122To123(Migrator(db));
        expect((await db.select(db.castDevicesTable).getSingle()).name, 'TV');
        expect(
          (await db.appSettingsDao.getSettings())!.castDirectTokenNoteShown,
          isTrue,
        );
      },
    );

    for (final (name, dropTable, dropColumn) in [
      ('the table without the column', false, true),
      ('the column without the table', true, false),
    ]) {
      test('a partial state with $name ends with both', () async {
        final db = createTestDatabase(
          file: await fixture122(dropTable: dropTable, dropColumn: dropColumn),
        );
        addTearDown(db.close);
        expect(await db.select(db.castDevicesTable).get(), isEmpty);
        expect(
          (await db.appSettingsDao.getSettings())!.castDirectTokenNoteShown,
          isFalse,
        );
        expect(await tableInfo(db, 'cast_devices'), isNotEmpty);
      });
    }

    test('an upgraded schema equals a fresh one', () async {
      final fresh = createTestDatabase();
      addTearDown(fresh.close);
      final upgraded = createTestDatabase(file: await fixture122());
      addTearDown(upgraded.close);
      await upgraded.customSelect('SELECT 1').get();
      expect(
        await tableInfo(upgraded, 'cast_devices'),
        await tableInfo(fresh, 'cast_devices'),
      );
      expect(
        (await tableInfo(
          upgraded,
          'app_settings',
        )).where((c) => c['name'] == 'cast_direct_token_note_shown'),
        (await tableInfo(
          fresh,
          'app_settings',
        )).where((c) => c['name'] == 'cast_direct_token_note_shown'),
      );
      expect(
        (await tableInfo(
          fresh,
          'app_settings',
        )).where((c) => c['name'] == 'cast_direct_token_note_shown'),
        hasLength(1),
      );
    });
  }, skip: !sqliteAvailable);

  group('123 to 124 redesign layout settings', () {
    const columns = [
      'now_playing_layout',
      'mini_player_style',
      'mini_player_progress',
      'desktop_side_panel_open',
      'desktop_side_panel_tab',
    ];

    Future<File> fixture123({bool noRow = false}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v124_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        for (final column in columns) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
        }
        if (noRow) raw.execute('DELETE FROM app_settings');
        raw.execute('PRAGMA user_version = 123');
      } finally {
        raw.close();
      }
      return file;
    }

    void expectDefaults(
      AppSettingsTableData settings, {
      String layout = 'classic',
    }) {
      expect(settings.nowPlayingLayout, layout);
      expect(settings.miniPlayerStyle, 'floating');
      expect(settings.miniPlayerProgress, 'ring');
      expect(settings.desktopSidePanelOpen, isFalse);
      expect(settings.desktopSidePanelTab, 'queue');
    }

    test('the schema version is at least 124', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(124));
    });

    test('fresh profiles get the layout defaults', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expectDefaults(
        (await db.appSettingsDao.getSettings())!,
        layout: 'coverFirst',
      );
    });

    test('a 1.5.x profile is pinned to classic, then moved once', () async {
      final file = await fixture123();
      final seed = sqlite3.open(file.path);
      try {
        seed.execute(
          "UPDATE app_settings SET now_playing_background = 'tinted'",
        );
      } finally {
        seed.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      var row = (await db.appSettingsDao.getSettings())!;
      expect(
        (row.nowPlayingLayout, row.nowPlayingBackground),
        ('classic', 'tinted'),
      );
      await CacheSystemUpgradeService(
        database: db,
        cacheResetService: LibraryCacheResetService(database: db),
        triggerFullLibraryScan: () async => true,
        currentEpoch: () async => 1006,
        hasCommittedCatalog: () async => true,
      ).applyNowPlayingDefaultsOnce();
      row = (await db.appSettingsDao.getSettings())!;
      expect(
        (row.nowPlayingLayout, row.nowPlayingBackground),
        ('coverFirst', 'artwork'),
      );
    });

    test(
      'upgraders get the defaults, keep other values, re-run safely',
      () async {
        final db = createTestDatabase(file: await fixture123());
        addTearDown(db.close);
        final settings = (await db.appSettingsDao.getSettings())!;
        expectDefaults(settings);
        expect(settings.hapticsEnabled, isFalse);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        // Idempotent: running the step again keeps chosen values.
        await db.appSettingsDao.updateMiniPlayerStyle('docked');
        await db.from123To124(Migrator(db));
        expect(
          (await db.appSettingsDao.getSettings())!.miniPlayerStyle,
          'docked',
        );
      },
    );

    test('a file an older build lowered to 123 keeps its choices', () async {
      final file = await fixture123();
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.updateMiniPlayerStyle('compact');
      await seed.appSettingsDao.updateDesktopSidePanel(open: true, tab: 'info');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('PRAGMA user_version = 123');
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.miniPlayerStyle, 'compact');
      expect(settings.desktopSidePanelOpen, isTrue);
      expect(settings.desktopSidePanelTab, 'info');
    });

    test('a settings row created after the upgrade has the defaults', () async {
      final db = createTestDatabase(file: await fixture123(noRow: true));
      addTearDown(db.close);
      expectDefaults(
        (await db.appSettingsDao.getSettings())!,
        layout: 'coverFirst',
      );
    });
  }, skip: !sqliteAvailable);
  group('124 to 125 side panel style', () {
    Future<File> fixture124({bool noRow = false}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v125_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.appSettingsDao.updateDesktopSidePanel(open: true, tab: 'info');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          'ALTER TABLE app_settings DROP COLUMN desktop_side_panel_style',
        );
        if (noRow) raw.execute('DELETE FROM app_settings');
        raw.execute('PRAGMA user_version = 124');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 125', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(125));
    });

    test('fresh profiles get docked', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.desktopSidePanelStyle,
        'docked',
      );
    });

    test('upgraders get docked, keep other values, re-run safely', () async {
      final db = createTestDatabase(file: await fixture124());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.desktopSidePanelStyle, 'docked');
      expect(settings.desktopSidePanelOpen, isTrue);
      expect(settings.desktopSidePanelTab, 'info');
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again keeps the chosen value.
      await db.appSettingsDao.updateDesktopSidePanelStyle('floating');
      await db.from124To125(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.desktopSidePanelStyle,
        'floating',
      );
    });

    test('a file an older build lowered to 124 keeps its choice', () async {
      final file = await fixture124();
      final seed = createTestDatabase(file: file);
      await seed.appSettingsDao.updateDesktopSidePanelStyle('floating');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('PRAGMA user_version = 124');
      } finally {
        raw.close();
      }
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.desktopSidePanelStyle,
        'floating',
      );
    });

    test('a settings row created after the upgrade has the defaults', () async {
      final db = createTestDatabase(file: await fixture124(noRow: true));
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.desktopSidePanelStyle,
        'docked',
      );
    });
  }, skip: !sqliteAvailable);
  group('125 to 126 Cast key note flag', () {
    Future<File> fixture125({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v126_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN cast_key_note_shown',
          );
        }
        raw.execute('PRAGMA user_version = 125');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 126', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(126));
    });

    test('upgraders get the flag unset, keep values, re-run safely', () async {
      final db = createTestDatabase(file: await fixture125());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.castKeyNoteShown, isFalse);
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(await db.appSettingsDao.claimCastKeyNote(), isTrue);
      // Idempotent: running the step again keeps the claimed flag.
      await db.from125To126(Migrator(db));
      expect((await db.appSettingsDao.getSettings())!.castKeyNoteShown, isTrue);
    });

    test('a column that already exists is left alone', () async {
      final db = createTestDatabase(file: await fixture125(dropColumn: false));
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.castKeyNoteShown,
        isFalse,
      );
    });
  }, skip: !sqliteAvailable);
  group('136 to 137 Nav Bar Style and Labels (#1418)', () {
    Future<File> fixture136(String style, String labels) async {
      final directory = await Directory.systemTemp.createTemp('navis_v137_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          "UPDATE app_settings SET nav_bar_style = '$style', "
          "floating_nav_labels = '$labels'",
        );
        raw.execute('PRAGMA user_version = 136');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles get Floating with Labels', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.navBarStyle, 'floating');
      expect(settings.floatingNavLabels, 'labels');
    });

    for (final (style, labels, expectedStyle, expectedLabels) in [
      ('capsule', 'labels', 'floating', 'labels'),
      ('capsule', 'icons', 'floating', 'icons'),
      ('slim', 'icons', 'docked', 'labels'),
      ('iconOnly', 'labels', 'docked', 'icons'),
      ('somethingNew', 'labels', 'somethingNew', 'labels'),
    ]) {
      test('upgrading $style + $labels stores $expectedStyle + '
          '$expectedLabels, keeps values', () async {
        final db = createTestDatabase(file: await fixture136(style, labels));
        addTearDown(db.close);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.navBarStyle, expectedStyle);
        expect(settings.floatingNavLabels, expectedLabels);
        expect(settings.hapticsEnabled, isFalse);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
        expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(137));
      });
    }

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture136('slim', 'labels'));
      addTearDown(db.close);
      await db.appSettingsDao.updateNavBarStyle('docked');
      await db.appSettingsDao.updateFloatingNavLabels('classic');
      await db.from136To137(Migrator(db));
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.navBarStyle, 'docked');
      expect(settings.floatingNavLabels, 'classic');
    });
  }, skip: !sqliteAvailable);

  group('137 to 138 lyric line while seeking (#1422)', () {
    Future<File> fixture137({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v138_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN lyric_while_seeking',
          );
        }
        raw.execute('PRAGMA user_version = 137');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles have it on', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.lyricWhileSeeking,
        isTrue,
      );
    });

    test('upgrading adds the column on, keeps values', () async {
      final db = createTestDatabase(file: await fixture137());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.lyricWhileSeeking, isTrue);
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(138));
    });

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture137(dropColumn: false));
      addTearDown(db.close);
      await db.customStatement(
        'UPDATE app_settings SET lyric_while_seeking = 0',
      );
      await db.from137To138(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.lyricWhileSeeking,
        isFalse,
      );
    });
  }, skip: !sqliteAvailable);

  group('139 to 140 parent moves', () {
    test('upgrading only adds the table and keeps likes', () async {
      final directory = await Directory.systemTemp.createTemp('navis_v140_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement(
        'INSERT INTO albums (id, name, starred, user_rating, song_count) '
        "VALUES ('a', 'A', 1, 4, 7), ('n', 'N', NULL, NULL, NULL)",
      );
      await seed.customStatement(
        'INSERT INTO star_sync_queue '
        '(item_id, item_type, action, operation, queued_at) '
        "VALUES ('a', 'album', 'star', 'star', 1)",
      );
      await seed.customStatement('DROP TABLE parent_moves');
      await seed.customStatement(
        'ALTER TABLE albums DROP COLUMN max_song_count',
      );
      await seed.customStatement('PRAGMA user_version = 139');
      await seed.close();

      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      expect(await db.select(db.parentMoveTable).get(), isEmpty);
      final album = (await db.libraryDao.getAlbumById('a'))!;
      expect(album.starred, isNotNull);
      expect(album.userRating, 4);
      expect(
        [
          for (final row
              in await db
                  .customSelect(
                    'SELECT max_song_count AS n FROM albums ORDER BY id',
                  )
                  .get())
            row.read<int?>('n'),
        ],
        [7, null],
      );
      expect(await db.starSyncDao.getPendingActions(), hasLength(1));
      expect(
        await db
            .customSelect(
              "SELECT 1 FROM sqlite_master WHERE name = 'idx_parent_moves_song'",
            )
            .get(),
        hasLength(1),
      );
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(140));
      await db.customStatement(
        'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
        "VALUES ('album', 'a', 's', 'b')",
      );
      expect(
        (await db.customSelect('SELECT settled FROM parent_moves').getSingle())
            .read<int>('settled'),
        0,
      );
      // Re-running is harmless.
      await db.from139To140(Migrator(db));
    });
  }, skip: !sqliteAvailable);

  group('138 to 139 lyrics follow seeking', () {
    Future<File> fixture138({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v139_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN lyric_follow_seeking',
          );
        }
        raw.execute('PRAGMA user_version = 138');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles have it on', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.lyricFollowSeeking,
        isTrue,
      );
    });

    test('upgrading adds the column on, keeps values', () async {
      final db = createTestDatabase(file: await fixture138());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.lyricFollowSeeking, isTrue);
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(139));
    });

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture138(dropColumn: false));
      addTearDown(db.close);
      await db.customStatement(
        'UPDATE app_settings SET lyric_follow_seeking = 0',
      );
      await db.from138To139(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.lyricFollowSeeking,
        isFalse,
      );
    });
  }, skip: !sqliteAvailable);

  group('141 to 142 Android Auto layout', () {
    Future<File> fixture141({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v142_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN android_auto_layout',
          );
        }
        raw.execute('PRAGMA user_version = 141');
      } finally {
        raw.close();
      }
      return file;
    }

    test('upgrading adds the column as default, keeps values', () async {
      final db = createTestDatabase(file: await fixture141());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.androidAutoLayout, isNull);
      expect(settings.hapticsEnabled, isFalse);
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(142));
    });

    test('re-running keeps a stored layout', () async {
      final db = createTestDatabase(file: await fixture141(dropColumn: false));
      addTearDown(db.close);
      await db.appSettingsDao.updateAndroidAutoLayout((_) => '{}');
      await db.from141To142(Migrator(db));
      expect((await db.appSettingsDao.getSettings())!.androidAutoLayout, '{}');
    });
  });

  group('140 to 141 large seek time', () {
    Future<File> fixture140({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v141_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN large_seek_time');
        }
        raw.execute('PRAGMA user_version = 140');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles have it on', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect((await db.appSettingsDao.getSettings())!.largeSeekTime, isTrue);
    });

    test('upgrading adds the column on, keeps values', () async {
      final db = createTestDatabase(file: await fixture140());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.largeSeekTime, isTrue);
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(141));
    });

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture140(dropColumn: false));
      addTearDown(db.close);
      await db.customStatement('UPDATE app_settings SET large_seek_time = 0');
      await db.from140To141(Migrator(db));
      expect((await db.appSettingsDao.getSettings())!.largeSeekTime, isFalse);
    });
  }, skip: !sqliteAvailable);

  group('135 to 136 Full Cover settings (#1380)', () {
    const columns = [
      'now_playing_full_cover',
      'now_playing_card_effect',
      'now_playing_push_status_bar',
    ];
    Future<File> fixture135({bool dropColumns = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v136_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumns) {
          for (final column in columns) {
            raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
          }
        }
        raw.execute('PRAGMA user_version = 135');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles get Shadow, Full Cover off, no push-down', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.nowPlayingFullCover, isFalse);
      expect(settings.nowPlayingCardEffect, 'shadow');
      expect(settings.nowPlayingPushStatusBar, isFalse);
    });

    test('upgrading adds the columns with defaults, keeps values', () async {
      final db = createTestDatabase(file: await fixture135());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.nowPlayingFullCover, isFalse);
      expect(settings.nowPlayingCardEffect, 'shadow');
      expect(settings.nowPlayingPushStatusBar, isFalse);
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(136));
    });

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture135(dropColumns: false));
      addTearDown(db.close);
      await db.appSettingsDao.updateNowPlayingFullCover(enabled: true);
      await db.appSettingsDao.updateNowPlayingCardEffect('glow');
      await db.appSettingsDao.updateNowPlayingPushStatusBar(enabled: true);
      await db.from135To136(Migrator(db));
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.nowPlayingFullCover, isTrue);
      expect(settings.nowPlayingCardEffect, 'glow');
      expect(settings.nowPlayingPushStatusBar, isTrue);
    });
  }, skip: !sqliteAvailable);

  group('134 to 135 white controls by default (#1374)', () {
    Future<File> fixture134(String controlColor) async {
      final directory = await Directory.systemTemp.createTemp('navis_v135_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement(
        "UPDATE app_settings SET control_color = '$controlColor'",
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('PRAGMA user_version = 134');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles get White', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect((await db.appSettingsDao.getSettings())!.controlColor, 'white');
    });

    test('a stored accent flips to white once', () async {
      final db = createTestDatabase(file: await fixture134('accent'));
      addTearDown(db.close);
      expect((await db.appSettingsDao.getSettings())!.controlColor, 'white');
      await db.appSettingsDao.updateColorTuning(
        const ColorTuning(controls: NavisControlColor.accent),
      );
      expect((await db.appSettingsDao.getSettings())!.controlColor, 'accent');
    });

    test('a stored white stays white', () async {
      final db = createTestDatabase(file: await fixture134('white'));
      addTearDown(db.close);
      expect((await db.appSettingsDao.getSettings())!.controlColor, 'white');
    });
  }, skip: !sqliteAvailable);

  group('133 to 134 player separation and nav labels', () {
    Future<File> fixture133({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v134_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN player_separation');
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN floating_nav_labels',
          );
        }
        raw.execute('PRAGMA user_version = 133');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles get None and With Labels', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.playerSeparation, 'none');
      expect(settings.floatingNavLabels, 'labels');
    });

    test('upgrading adds the column as None, keeps values', () async {
      final db = createTestDatabase(file: await fixture133());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.playerSeparation, 'none');
      expect(settings.floatingNavLabels, 'labels');
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(135));
    });

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture133(dropColumn: false));
      addTearDown(db.close);
      await db.appSettingsDao.updatePlayerSeparation('plate');
      await db.appSettingsDao.updateFloatingNavLabels('icons');
      await db.from133To134(Migrator(db));
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.playerSeparation, 'plate');
      expect(settings.floatingNavLabels, 'icons');
    });
  }, skip: !sqliteAvailable);

  group('132 to 133 waveform seek bar settings', () {
    const columns = [
      'waveform_seek_bar',
      'waveform_style',
      'waveform_show_handle',
      'waveform_stored_off_wifi',
      'waveform_desktop_bar',
    ];
    Future<File> fixture132({bool dropColumns = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v133_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumns) {
          for (final column in columns) {
            raw.execute('ALTER TABLE app_settings DROP COLUMN $column');
          }
        }
        raw.execute('PRAGMA user_version = 132');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles get the defaults', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.waveformSeekBar, 'always');
      expect(settings.waveformStyle, 'bars');
      expect(settings.waveformShowHandle, isFalse);
      expect(settings.waveformDesktopBar, isFalse);
    });

    test(
      'upgrading adds the five columns with defaults, keeps values',
      () async {
        final db = createTestDatabase(file: await fixture132());
        addTearDown(db.close);
        final settings = (await db.appSettingsDao.getSettings())!;
        expect(settings.waveformSeekBar, 'always');
        expect(settings.waveformStyle, 'bars');
        expect(settings.waveformShowHandle, isFalse);
        expect(settings.waveformDesktopBar, isFalse);
        expect(settings.hapticsEnabled, isFalse);
        expect(
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          ),
          NavisDatabase.currentSchemaVersion,
        );
      },
    );

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture132(dropColumns: false));
      addTearDown(db.close);
      await db.appSettingsDao.updateWaveformSeekBar('always');
      await db.appSettingsDao.updateWaveformStyle('smooth');
      await db.appSettingsDao.updateWaveformShowHandle(enabled: true);
      await db.appSettingsDao.updateWaveformDesktopBar(enabled: true);
      await db.from132To133(Migrator(db));
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.waveformSeekBar, 'always');
      expect(settings.waveformStyle, 'smooth');
      expect(settings.waveformShowHandle, isTrue);
      expect(settings.waveformDesktopBar, isTrue);
    });
  }, skip: !sqliteAvailable);

  group('142 to 143 server identity', () {
    // sha256 of 'https://example.com/music|alice', computed outside Dart.
    const alice =
        '4c45eb6e8177314fcb0f8ae2824967ed9e3a33a9309bfa210c9b7dec94d18157';
    // sha256 of '<alice>|bbbbbbbb', the value for a second row of that account.
    const aliceAgain =
        '4ed071c07f55af9c46e45afaf1b75538a41813125aff7c668df29f9149d7a1c3';
    const added = [
      'source_type',
      'id_key',
      'fingerprint',
      'source_data',
      'removed_at',
      'sort_order',
    ];
    const everyRow = 'SELECT * FROM server_config ORDER BY id';

    String insert(
      int id, {
      String url = 'https://Example.com/music',
      int auth = 1,
      Map<String, String> more = const {},
    }) =>
        'INSERT INTO server_config (id, url, username, api_version, '
        'is_authenticated${more.keys.map((key) => ', $key').join()}) '
        "VALUES ($id, '$url', 'Alice', '1.16.1', $auth"
        "${more.values.map((value) => ", '$value'").join()})";

    void onFile(File file, List<String> statements) {
      final raw = sqlite3.open(file.path);
      try {
        statements.forEach(raw.execute);
      } finally {
        raw.close();
      }
    }

    /// A current file holding [statements], set back to [version]. With
    /// [drop] it is the schema 142 `server_config` again.
    Future<File> fixture(
      List<String> statements, {
      bool drop = true,
      int version = 142,
    }) async {
      final directory = await Directory.systemTemp.createTemp('navis_v143_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customSelect('SELECT 1').get();
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (drop) {
          raw
            ..execute('DROP INDEX IF EXISTS idx_server_config_id_key')
            ..execute('DROP INDEX IF EXISTS idx_server_config_fingerprint');
          final present = {
            for (final row in raw.select('PRAGMA table_info(server_config)'))
              row['name'],
          };
          for (final column in added.where(present.contains)) {
            raw.execute('ALTER TABLE server_config DROP COLUMN $column');
          }
        }
        statements.forEach(raw.execute);
        raw.execute('PRAGMA user_version = $version');
      } finally {
        raw.close();
      }
      return file;
    }

    Future<List<Map<String, Object?>>> rows(
      NavisDatabase db, [
      String sql = everyRow,
    ]) async => [for (final row in await db.customSelect(sql).get()) row.data];

    NavisDatabase open(File file) {
      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      return db;
    }

    test('adds the columns and the fingerprint, keeps the rest', () async {
      final db = open(
        await fixture([
          insert(
            1,
            more: {
              'name': 'Home',
              'alternate_url': 'http://192.168.1.2',
              'capabilities': '{}',
            },
          ),
        ]),
      );

      final row = (await rows(db)).single;
      expect(row['source_type'], 'subsonic');
      expect(row['id_key'], '');
      expect(row['fingerprint'], alice);
      expect(row['source_data'], isNull);
      expect(row['removed_at'], isNull);
      expect(row['sort_order'], 0);
      expect(row['name'], 'Home');
      expect(row['url'], 'https://Example.com/music');
      expect(row['username'], 'Alice');
      expect(row['alternate_url'], 'http://192.168.1.2');
      expect(row['capabilities'], '{}');
      expect(row['is_authenticated'], 1);
      expect(await rows(db, 'PRAGMA foreign_key_check'), isEmpty);
      expect(await rows(db, 'PRAGMA user_version'), [
        {'user_version': NavisDatabase.currentSchemaVersion},
      ]);
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(143));
    });

    test('running again from 142 or 122 changes no row', () async {
      final file = await fixture([insert(1), insert(2, auth: 0)]);
      var db = createTestDatabase(file: file);
      final first = await rows(db);
      expect(first.first['fingerprint'], alice);
      await db.close();

      for (final version in [142, 122]) {
        onFile(file, ['PRAGMA user_version = $version']);
        db = createTestDatabase(file: file);
        expect(await rows(db), first, reason: 'from $version');
        await db.close();
      }
    });

    test('no server row: opens, with the fresh columns and indexes', () async {
      final upgraded = open(await fixture(const []));
      final fresh = createTestDatabase();
      addTearDown(fresh.close);
      Future<List<Object>> shape(NavisDatabase db) async => [
        ...await rows(db, 'PRAGMA table_info(server_config)'),
        ...await rows(
          db,
          'SELECT name, "unique" FROM pragma_index_list(\'server_config\') '
          'ORDER BY name',
        ),
      ];

      expect(await rows(upgraded), isEmpty);
      final expected = await shape(fresh);
      expect(await shape(upgraded), expected);
      expect(
        expected,
        containsAll([
          {'name': 'idx_server_config_fingerprint', 'unique': 1},
          {'name': 'idx_server_config_id_key', 'unique': 1},
        ]),
      );
    });

    test('further unkeyed rows are marked removed, nothing deleted', () async {
      final before = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final db = open(
        await fixture([
          insert(1, auth: 0),
          insert(2),
          insert(3),
          'INSERT INTO library_recovery_review (server_id, entity_type, '
              "old_id, reason, created_at, updated_at) VALUES (1, 'song', "
              "'s', 'missing', 0, 0)",
        ]),
      );

      final [extra, kept, signedIn] = await rows(db);
      // 1.5.5 reads only is_authenticated: a second signed-in row must not stay.
      expect(signedIn['is_authenticated'], 0);
      expect(signedIn['removed_at'], isNotNull);
      expect(kept['id_key'], '');
      expect(kept['is_authenticated'], 1);
      expect(kept['removed_at'], isNull);
      expect(kept['fingerprint'], alice);
      expect(extra['id_key'], matches(RegExp(r'^[a-z2-7]{8}$')));
      expect(extra['is_authenticated'], 0);
      expect(extra['fingerprint'], isNull);
      expect(
        extra['removed_at'],
        allOf(
          greaterThanOrEqualTo(before),
          lessThanOrEqualTo(DateTime.now().millisecondsSinceEpoch ~/ 1000),
        ),
      );
      expect(await rows(db, 'SELECT server_id FROM library_recovery_review'), [
        {'server_id': 1},
      ]);
    });

    test('keyed rows of one account stay, the second gets its own '
        'fingerprint', () async {
      final db = open(
        await fixture([
          insert(1, more: {'id_key': 'aaaaaaaa'}),
          insert(2, more: {'id_key': 'bbbbbbbb'}),
        ], drop: false),
      );

      final found = await rows(db);
      expect(found.map((row) => row['id_key']), ['aaaaaaaa', 'bbbbbbbb']);
      expect(found.map((row) => row['is_authenticated']), [1, 1]);
      expect(found.map((row) => row['removed_at']), [null, null]);
      expect(found.map((row) => row['fingerprint']), [alice, aliceAgain]);
    });

    test('a taken second value leaves the fingerprint empty', () async {
      final db = open(
        await fixture([
          insert(1, more: {'id_key': 'aaaaaaaa'}),
          insert(2, more: {'id_key': 'bbbbbbbb'}),
          insert(3, more: {'id_key': 'cccccccc', 'fingerprint': aliceAgain}),
        ], drop: false),
      );

      expect((await rows(db)).map((row) => row['fingerprint']), [
        alice,
        null,
        aliceAgain,
      ]);
    });

    test('user info in the address is not part of the fingerprint', () async {
      final db = open(
        await fixture([
          insert(1, url: 'https://someone:hidden@example.com/music'),
        ]),
      );

      expect((await rows(db)).single['fingerprint'], alice);
    });

    for (final (kind, url) in [
      ('an empty address', ''),
      ('an unparsable address', 'http://[oops'),
    ]) {
      test('$kind gets no fingerprint and the library opens', () async {
        final file = await fixture([insert(1, url: url)]);
        final db = open(file);

        final row = (await rows(db)).single;
        expect(row['fingerprint'], isNull);
        expect(row['url'], url);
      });
    }

    test(
      'a failure after the step leaves 142 and the next open repeats it',
      () async {
        final file = await fixture([
          insert(1),
          'CREATE TRIGGER inject_failure BEFORE INSERT ON app_settings '
              "BEGIN SELECT RAISE(ABORT, 'injected'); END",
        ]);
        final failing = createTestDatabase(file: file);
        await expectLater(rows(failing), throwsA(anything));
        await failing.close();

        final raw = sqlite3.open(file.path);
        try {
          expect(raw.userVersion, 142);
          expect(
            raw
                .select('PRAGMA table_info(server_config)')
                .map((row) => row['name']),
            isNot(contains('id_key')),
          );
          raw.execute('DROP TRIGGER inject_failure');
        } finally {
          raw.close();
        }

        expect((await rows(open(file))).single['fingerprint'], alice);
      },
    );

    test('a second unkeyed row cannot be inserted', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      await db.customStatement(insert(1));

      await expectLater(
        db.customStatement(insert(2)),
        throwsA(
          isA<SqliteException>().having(
            (error) => error.message,
            'message',
            contains('server_config.id_key'),
          ),
        ),
      );
    });
  });

  group('131 to 132 show remote search results', () {
    Future<File> fixture131({bool dropColumns = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v132_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.com',
          username: 'alice',
          apiVersion: '1.16.1',
        ),
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumns) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN show_remote_search_results',
          );
          raw.execute(
            'ALTER TABLE server_config DROP COLUMN remote_catalogue_seen',
          );
        }
        raw.execute('PRAGMA user_version = 131');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles show remote results, none seen', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.showRemoteSearchResults,
        isTrue,
      );
    });

    test('upgrading adds both columns with defaults, keeps values', () async {
      final db = createTestDatabase(file: await fixture131());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.showRemoteSearchResults, isTrue);
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.serverDao.getActiveServer())!.remoteCatalogueSeen,
        isFalse,
      );
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(132));
    });

    test('re-running keeps a later choice and the seen flag', () async {
      final db = createTestDatabase(file: await fixture131(dropColumns: false));
      addTearDown(db.close);
      await db.appSettingsDao.updateShowRemoteSearchResults(enabled: false);
      await db.serverDao.markRemoteCatalogueSeen(
        (await db.serverDao.getRetainedServer())!.id,
      );
      await db.from131To132(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.showRemoteSearchResults,
        isFalse,
      );
      expect(
        (await db.serverDao.getActiveServer())!.remoteCatalogueSeen,
        isTrue,
      );
    });
  }, skip: !sqliteAvailable);

  group('130 to 131 muted notices', () {
    Future<File> fixture130({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v131_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN muted_notices');
        }
        raw.execute('PRAGMA user_version = 130');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles mute only Download Complete', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.mutedNotices,
        'downloadComplete',
      );
    });

    test('upgrading adds the column with the default, keeps values', () async {
      final db = createTestDatabase(file: await fixture130());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.mutedNotices, 'downloadComplete');
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(132));
    });

    test('re-running keeps a later choice', () async {
      final db = createTestDatabase(file: await fixture130(dropColumn: false));
      addTearDown(db.close);
      await db.appSettingsDao.updateMutedNotices('backOnline,castingTips');
      await db.from130To131(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.mutedNotices,
        'backOnline,castingTips',
      );
    });
  }, skip: !sqliteAvailable);

  group('129 to 130 nav bar style and docked styles', () {
    Future<File> fixture129(String miniStyle, {bool dropColumns = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v130_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumns) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN nav_bar_style');
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN nav_hide_on_scroll',
          );
        }
        raw.execute("UPDATE app_settings SET mini_player_style = '$miniStyle'");
        raw.execute('PRAGMA user_version = 129');
      } finally {
        raw.close();
      }
      return file;
    }

    test('fresh profiles get Floating, hide on scroll off', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.navBarStyle, 'floating');
      expect(settings.navHideOnScroll, isFalse);
    });

    for (final (old, expected) in [
      ('docked', 'floating'),
      ('dockedCompact', 'compact'),
      ('floating', 'floating'),
      ('compact', 'compact'),
      ('somethingNew', 'somethingNew'),
    ]) {
      test(
        'upgrading $old stores $expected, Floating nav, keeps values',
        () async {
          final db = createTestDatabase(file: await fixture129(old));
          addTearDown(db.close);
          final settings = (await db.appSettingsDao.getSettings())!;
          expect(settings.miniPlayerStyle, expected);
          expect(settings.navBarStyle, 'floating');
          expect(settings.navHideOnScroll, isFalse);
          expect(settings.hapticsEnabled, isFalse);
          expect(
            (await db.customSelect('PRAGMA user_version').getSingle())
                .read<int>('user_version'),
            NavisDatabase.currentSchemaVersion,
          );
        },
      );
    }

    test('re-running keeps a later choice and existing columns', () async {
      final db = createTestDatabase(
        file: await fixture129('dockedCompact', dropColumns: false),
      );
      addTearDown(db.close);
      await db.appSettingsDao.updateNavBarStyle('docked');
      await db.appSettingsDao.updateNavHideOnScroll(true);
      await db.from129To130(Migrator(db));
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.navBarStyle, 'docked');
      expect(settings.navHideOnScroll, isTrue);
      expect(settings.miniPlayerStyle, 'compact');
    });
  }, skip: !sqliteAvailable);

  group('128 to 129 mini player art shape', () {
    Future<File> fixture128({bool dropColumn = true, String? miniShape}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v129_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement(
        "UPDATE app_settings SET haptics_enabled = 0, "
        "now_playing_art_shape = 'circle'",
      );
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN mini_player_art_shape',
          );
        } else if (miniShape != null) {
          raw.execute(
            "UPDATE app_settings SET mini_player_art_shape = '$miniShape'",
          );
        }
        raw.execute('PRAGMA user_version = 128');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 129', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(129));
    });

    test('fresh profiles get rounded', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.miniPlayerArtShape,
        'rounded',
      );
    });

    test('upgraders inherit the Now Playing shape, keep values', () async {
      final db = createTestDatabase(file: await fixture128());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.miniPlayerArtShape, 'circle');
      expect(settings.nowPlayingArtShape, 'circle');
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again keeps a later choice.
      await db.appSettingsDao.updateMiniPlayerArtShape('square');
      await db.from128To129(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.miniPlayerArtShape,
        'square',
      );
    });

    test('a column that already exists is left alone', () async {
      final db = createTestDatabase(
        file: await fixture128(dropColumn: false, miniShape: 'square'),
      );
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.miniPlayerArtShape, 'square');
      expect(settings.nowPlayingArtShape, 'circle');
    });
  }, skip: !sqliteAvailable);

  group('127 to 128 now playing title alignment', () {
    Future<File> fixture127({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v128_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute(
            'ALTER TABLE app_settings DROP COLUMN now_playing_title_align',
          );
        }
        raw.execute('PRAGMA user_version = 127');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 128', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(128));
    });

    test('fresh profiles get centred', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.nowPlayingTitleAlign,
        'center',
      );
    });

    test('upgraders get centred, keep values, re-run safely', () async {
      final db = createTestDatabase(file: await fixture127());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.nowPlayingTitleAlign, 'center');
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again keeps the chosen value.
      await db.appSettingsDao.updateNowPlayingTitleAlign('start');
      await db.from127To128(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.nowPlayingTitleAlign,
        'start',
      );
    });

    test('a column that already exists is left alone', () async {
      final db = createTestDatabase(file: await fixture127(dropColumn: false));
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.nowPlayingTitleAlign,
        'center',
      );
    });
  }, skip: !sqliteAvailable);
  group('126 to 127 lyrics mode style', () {
    Future<File> fixture126({bool dropColumn = true}) async {
      final directory = await Directory.systemTemp.createTemp('navis_v127_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      await seed.customStatement('UPDATE app_settings SET haptics_enabled = 0');
      await seed.close();
      final raw = sqlite3.open(file.path);
      try {
        if (dropColumn) {
          raw.execute('ALTER TABLE app_settings DROP COLUMN lyrics_mode_style');
        }
        raw.execute('PRAGMA user_version = 126');
      } finally {
        raw.close();
      }
      return file;
    }

    test('the schema version is at least 127', () {
      expect(NavisDatabase.currentSchemaVersion, greaterThanOrEqualTo(127));
    });

    test('fresh profiles get cover stays', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.lyricsModeStyle,
        'coverStays',
      );
    });

    test('upgraders get cover stays, keep values, re-run safely', () async {
      final db = createTestDatabase(file: await fixture126());
      addTearDown(db.close);
      final settings = (await db.appSettingsDao.getSettings())!;
      expect(settings.lyricsModeStyle, 'coverStays');
      expect(settings.hapticsEnabled, isFalse);
      expect(
        (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
          'user_version',
        ),
        NavisDatabase.currentSchemaVersion,
      );
      // Idempotent: running the step again keeps the chosen value.
      await db.appSettingsDao.updateLyricsModeStyle('immersive');
      await db.from126To127(Migrator(db));
      expect(
        (await db.appSettingsDao.getSettings())!.lyricsModeStyle,
        'immersive',
      );
    });

    test('a column that already exists is left alone', () async {
      final db = createTestDatabase(file: await fixture126(dropColumn: false));
      addTearDown(db.close);
      expect(
        (await db.appSettingsDao.getSettings())!.lyricsModeStyle,
        'coverStays',
      );
    });
  }, skip: !sqliteAvailable);
  test('an upgrade that fails part-way leaves the old schema and data intact', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_upgrade_rollback_test_',
    );
    addTearDown(() => tempDir.delete(recursive: true));
    final dbPath = p.join(tempDir.path, 'navis.sqlite');

    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase
        .into(seedDatabase.songsTable)
        .insert(SongsTableCompanion.insert(id: 'song-1', title: 'Song 1'));
    await seedDatabase
        .into(seedDatabase.playlistsTable)
        .insert(PlaylistsTableCompanion.insert(id: 'p1', name: 'P1'));
    await seedDatabase
        .into(seedDatabase.playlistSongsTable)
        .insert(
          PlaylistSongsTableCompanion.insert(
            playlistId: 'p1',
            songId: 'song-1',
            sortOrder: 0,
          ),
        );
    await seedDatabase.close();

    final createdAt = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
    final raw = sqlite3.open(dbPath);
    addTearDown(raw.close);
    raw.execute('DROP TABLE scrobble_queue;');
    raw.execute('''
CREATE TABLE scrobble_queue (
  id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
  song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
  submission INTEGER NOT NULL CHECK (submission IN (0, 1)),
  created_at INTEGER NOT NULL,
  next_attempt_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  expires_at INTEGER NOT NULL,
  session_key TEXT NOT NULL,
  last_error TEXT NULL,
  UNIQUE (song_id, submission, session_key)
);
''');
    raw.execute(
      'INSERT INTO scrobble_queue (song_id, submission, created_at, next_attempt_at, expires_at, session_key) '
      "VALUES ('song-1', 1, $createdAt, $createdAt, $createdAt, 'session-1');",
    );
    // Fires at _ensureAppSettingsDefaults, after every migration step.
    raw.execute(
      'CREATE TRIGGER inject_failure BEFORE INSERT ON app_settings '
      "BEGIN SELECT RAISE(ABORT, 'injected'); END;",
    );
    raw.execute('PRAGMA user_version = 45;');

    final failing = NavisDatabase(NativeDatabase(File(dbPath)));
    await expectLater(
      failing.customSelect('SELECT 1').get(),
      throwsA(anything),
    );
    await failing.close();

    List<String> scrobbleColumns() => [
      for (final row in raw.select("PRAGMA table_info('scrobble_queue')"))
        row['name'] as String,
    ];
    List<Object?> memberships() => [
      for (final row in raw.select(
        'SELECT playlist_id, song_id, sort_order FROM playlist_songs',
      ))
        row.values,
    ];
    expect(raw.userVersion, 45);
    expect(scrobbleColumns(), isNot(contains('provider')));
    expect(raw.select('SELECT song_id FROM scrobble_queue'), hasLength(1));
    expect(memberships(), [
      ['p1', 'song-1', 0],
    ]);

    raw.execute('DROP TRIGGER inject_failure;');
    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(migrated.close);
    await migrated.customSelect('SELECT 1').get();

    expect(raw.userVersion, NavisDatabase.currentSchemaVersion);
    expect(
      raw.select('SELECT provider FROM scrobble_queue').single['provider'],
      'subsonic',
    );
    expect(memberships(), [
      ['p1', 'song-1', 0],
    ]);
  }, skip: !sqliteAvailable);

  test('latest schema includes local-only song columns', () async {
    final database = NavisDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    final tableInfo = await database
        .customSelect("PRAGMA table_info('songs');")
        .get();
    final columns = tableInfo.map((row) => row.read<String>('name')).toSet();

    expect(columns, contains('created_at'));
    expect(columns, contains('server_deleted_at'));
  }, skip: !sqliteAvailable);

  test('migrates v43 schema to v44 with custom download folder settings', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v44_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');

    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.appSettingsDao.getSettings();
    await seedDatabase.customStatement(
      "UPDATE app_settings SET theme_mode = 'light'",
    );
    await seedDatabase
        .into(seedDatabase.songsTable)
        .insert(
          SongsTableCompanion.insert(id: 'kept-song', title: 'Kept song'),
        );
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute(
        'ALTER TABLE app_settings DROP COLUMN custom_download_folder_enabled;',
      );
      raw.execute(
        'ALTER TABLE app_settings DROP COLUMN custom_download_folder_path;',
      );
      raw.execute('PRAGMA user_version = 43;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final versionRow = await migrated
        .customSelect('PRAGMA user_version;')
        .getSingle();
    expect(
      versionRow.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );

    final settingsInfo = await migrated
        .customSelect("PRAGMA table_info('app_settings');")
        .get();
    final settingColumns = settingsInfo
        .map((row) => row.read<String>('name'))
        .toSet();
    expect(settingColumns, contains('custom_download_folder_enabled'));
    expect(settingColumns, contains('custom_download_folder_path'));
    expect((await migrated.appSettingsDao.getSettings())?.themeMode, 'light');
    expect(
      (await migrated.select(migrated.songsTable).get()).single.id,
      'kept-song',
    );
  }, skip: !sqliteAvailable);

  test('pre-1.0 schema 35 resets every user object and row', () async {
    final tempDir = await Directory.systemTemp.createTemp('navis_reset_v35_');
    final file = File(p.join(tempDir.path, 'navis.sqlite'));
    final raw = sqlite3.open(file.path);
    try {
      raw.execute('PRAGMA foreign_keys = ON');
      raw.execute('CREATE TABLE songs (id TEXT PRIMARY KEY, title TEXT)');
      raw.execute("INSERT INTO songs VALUES ('old-song', 'Old song')");
      raw.execute(
        'CREATE TABLE app_settings (id INTEGER PRIMARY KEY, theme_mode TEXT)',
      );
      raw.execute("INSERT INTO app_settings VALUES (1, 'light')");
      raw.execute(
        'CREATE TABLE "legacy table" (song_id TEXT REFERENCES songs(id))',
      );
      raw.execute("INSERT INTO \"legacy table\" VALUES ('old-song')");
      raw.execute('CREATE INDEX legacy_index ON songs(title)');
      raw.execute('CREATE VIEW legacy_view AS SELECT * FROM songs');
      raw.execute(
        'CREATE TRIGGER legacy_trigger AFTER INSERT ON songs BEGIN DELETE FROM "legacy table"; END',
      );
      raw.execute('PRAGMA user_version = 35');
    } finally {
      raw.close();
    }
    final database = createTestDatabase(file: file);
    addTearDown(() async {
      await database.close();
      await tempDir.delete(recursive: true);
    });
    final version = await database
        .customSelect('PRAGMA user_version')
        .getSingle();
    expect(version.read<int>('user_version'), database.schemaVersion);
    expect(await database.select(database.songsTable).get(), isEmpty);
    expect(await database.select(database.serverConfigTable).get(), isEmpty);
    final objects = await database
        .customSelect(
          "SELECT name FROM sqlite_master WHERE name LIKE 'legacy%'",
        )
        .get();
    expect(objects, isEmpty);
    final settings = await database.appSettingsDao.getSettings();
    expect(settings?.themeMode, 'dark');
    expect(settings?.cellularMaxBitRate, AppSettingsDao.defaultCellularBitRate);
    final foreignKeys = await database
        .customSelect('PRAGMA foreign_keys')
        .getSingle();
    expect(foreignKeys.read<int>('foreign_keys'), 1);
  }, skip: !sqliteAvailable);

  test(
    'migrates v52 schema to v53 clearing retired Listen Together settings',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'navis_migration_v53_test_',
      );
      final dbPath = p.join(tempDir.path, 'navis.sqlite');

      final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
      await seedDatabase.appSettingsDao.getSettings();
      await seedDatabase.close();

      final raw = sqlite3.open(dbPath);
      try {
        raw.execute('''
UPDATE app_settings
SET group_listening_enabled = 1,
    voyage_server_url = 'https://voyage.example.com',
    voyage_display_name = 'Living Room',
    voyage_device_label = 'Pixel Tablet',
    voyage_auto_follow_host = 0,
    custom_voyage_servers = '[{"label":"Custom","url":"https://custom.example.com"}]';
''');
        raw.execute('PRAGMA user_version = 52;');
      } finally {
        raw.close();
      }

      final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
      addTearDown(() async {
        await migrated.close();
        await tempDir.delete(recursive: true);
      });

      final versionRow = await migrated
          .customSelect('PRAGMA user_version;')
          .getSingle();
      expect(
        versionRow.read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );

      final settings = await migrated.appSettingsDao.getSettings();
      expect(settings?.customVoyageServers, isNull);

      final groupListening = await _readRetiredGroupListening(migrated);
      expect(groupListening.groupListeningEnabled, isFalse);
      expect(groupListening.voyageServerUrl, isNull);
      expect(groupListening.voyageDisplayName, isNull);
      expect(groupListening.voyageDeviceLabel, isNull);
      expect(groupListening.voyageAutoFollowHost, isTrue);
    },
    skip: !sqliteAvailable,
  );

  test(
    'migrates v53 schema to v54 with canonical provenance and aliases',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'navis_migration_v54_test_',
      );
      final dbPath = p.join(tempDir.path, 'navis.sqlite');

      final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
      await seedDatabase.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(id: 'artist-1', name: 'Artist 1'),
      ]);
      await seedDatabase.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          id: 'album-1',
          name: 'Album 1',
          artistId: const Value('artist-1'),
        ),
      ]);
      await seedDatabase.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Song 1',
          albumId: const Value('album-1'),
          artistId: const Value('artist-1'),
        ),
      ]);
      await seedDatabase.close();

      final raw = sqlite3.open(dbPath);
      try {
        raw.execute('DROP INDEX IF EXISTS idx_artists_provisional;');
        raw.execute('DROP INDEX IF EXISTS idx_albums_provisional;');
        raw.execute('DROP INDEX IF EXISTS idx_songs_provisional;');
        raw.execute(
          'DROP INDEX IF EXISTS idx_song_identity_aliases_canonical;',
        );
        raw.execute('DROP TABLE IF EXISTS song_identity_aliases;');
        raw.execute('ALTER TABLE artists DROP COLUMN is_provisional;');
        raw.execute('ALTER TABLE albums DROP COLUMN is_provisional;');
        raw.execute('ALTER TABLE songs DROP COLUMN is_provisional;');
        raw.execute('PRAGMA user_version = 53;');
      } finally {
        raw.close();
      }

      final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
      addTearDown(() async {
        await migrated.close();
        await tempDir.delete(recursive: true);
      });

      final versionRow = await migrated
          .customSelect('PRAGMA user_version;')
          .getSingle();
      expect(
        versionRow.read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );

      for (final table in <String>['artists', 'albums', 'songs']) {
        final columns = await migrated
            .customSelect("PRAGMA table_info('$table');")
            .get();
        expect(
          columns.map((row) => row.read<String>('name')),
          contains('is_provisional'),
        );
      }
      final aliasTable = await migrated
          .customSelect(
            'SELECT name FROM sqlite_master '
            "WHERE type = 'table' AND name = 'song_identity_aliases';",
          )
          .get();
      expect(aliasTable, isEmpty);

      expect(
        (await migrated.libraryDao.getArtistById('artist-1'))?.isProvisional,
        isFalse,
      );
      expect(
        (await migrated.libraryDao.getAlbumById('album-1'))?.isProvisional,
        isFalse,
      );
      expect(
        (await migrated.libraryDao.getSongById('song-1'))?.isProvisional,
        isFalse,
      );
    },
    skip: !sqliteAvailable,
  );

  test('migrates v54 sync state and catalog generations to v55', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v55_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final checkedAt = DateTime.utc(2026, 7, 1, 12);

    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://music.example.test',
        username: 'listener',
        apiVersion: '1.16.1',
        capabilities: Value(
          '{"navis":{"libraryIndexesCursor":"${checkedAt.toIso8601String()}",'
          '"libraryIndexesFingerprint":"artist-1",'
          '"bulkSongSearchWildcardQuery":"*",'
          '"libraryPendingIndexesOffset":3}}',
        ),
        lastSynced: Value(checkedAt),
      ),
    );
    await seedDatabase.libraryDao.upsertArtists([
      ArtistsTableCompanion.insert(id: 'artist-1', name: 'Artist 1'),
    ]);
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP INDEX IF EXISTS idx_artists_catalog_generation;');
      raw.execute('DROP INDEX IF EXISTS idx_albums_catalog_generation;');
      raw.execute('DROP INDEX IF EXISTS idx_songs_catalog_generation;');
      raw.execute('DROP INDEX IF EXISTS idx_network_usage_operation;');
      raw.execute('DROP INDEX IF EXISTS idx_library_sync_work_due;');
      raw.execute('DROP TABLE IF EXISTS library_sync_work;');
      raw.execute('DROP TABLE IF EXISTS library_sync_state;');
      raw.execute('ALTER TABLE artists DROP COLUMN catalog_generation;');
      raw.execute('ALTER TABLE albums DROP COLUMN catalog_generation;');
      raw.execute('ALTER TABLE songs DROP COLUMN catalog_generation;');
      raw.execute('ALTER TABLE network_usage_events DROP COLUMN operation;');
      raw.execute('ALTER TABLE server_config RENAME TO server_config_legacy;');
      raw.execute('''
          CREATE TABLE server_config (
            id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
            name TEXT NULL,
            url TEXT NOT NULL,
            username TEXT NOT NULL,
            api_version TEXT NOT NULL,
            capabilities TEXT NULL,
            last_synced INTEGER NULL,
            last_full_synced INTEGER NULL,
            is_authenticated INTEGER NULL
          );
        ''');
      raw.execute('''
          INSERT INTO server_config (
            id, name, url, username, api_version, capabilities, last_synced,
            last_full_synced, is_authenticated
          )
          SELECT id, name, url, username, api_version, capabilities,
            last_synced, last_full_synced, NULL
          FROM server_config_legacy;
        ''');
      raw.execute('DROP TABLE server_config_legacy;');
      raw.execute('PRAGMA user_version = 54;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final version = await migrated
        .customSelect('PRAGMA user_version;')
        .getSingle();
    expect(
      version.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );
    final state = await migrated.librarySyncDao.getOrCreateState(1);
    expect(state.conditionalIndexesMode, 'reliable');
    expect(state.bulkSearchMode, 'supported');
    expect(state.bulkSearchQuery, '*');
    expect(state.catalogCursor?.toUtc(), checkedAt);
    expect(state.catalogFingerprint, 'artist-1');
    expect(state.auditOffset, 3);
    expect(state.currentGeneration, 1);
    expect(
      (await migrated.serverDao.getActiveServer())?.isAuthenticated,
      isTrue,
    );
    expect(
      (await migrated.libraryDao.getArtistById('artist-1'))?.catalogGeneration,
      1,
    );

    final usageColumns = await migrated
        .customSelect("PRAGMA table_info('network_usage_events');")
        .get();
    expect(
      usageColumns.map((row) => row.read<String>('name')),
      contains('operation'),
    );
  }, skip: !sqliteAvailable);

  test('migrates v55 to v56 with atomic catalog candidate storage', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v56_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');

    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP TABLE IF EXISTS library_sync_candidate_songs;');
      raw.execute('DROP TABLE IF EXISTS library_sync_candidate_albums;');
      raw.execute('DROP TABLE IF EXISTS library_sync_candidate_artists;');
      raw.execute('DROP TABLE IF EXISTS library_sync_local_mutations;');
      raw.execute(
        'ALTER TABLE library_sync_state DROP COLUMN candidate_generation;',
      );
      raw.execute(
        'ALTER TABLE library_sync_state DROP COLUMN candidate_status;',
      );
      raw.execute(
        'ALTER TABLE library_sync_state DROP COLUMN candidate_started_at;',
      );
      raw.execute(
        'ALTER TABLE library_sync_state '
        'DROP COLUMN candidate_carried_forward_count;',
      );
      raw.execute(
        'ALTER TABLE library_sync_state DROP COLUMN last_apply_duration_ms;',
      );
      raw.execute('PRAGMA user_version = 55;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    final version = await migrated
        .customSelect('PRAGMA user_version;')
        .getSingle();
    expect(
      version.read<int>('user_version'),
      NavisDatabase.currentSchemaVersion,
    );
    final tables = await migrated
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'table';")
        .get();
    expect(
      tables.map((row) => row.read<String>('name')),
      containsAll(<String>[
        'library_sync_candidate_artists',
        'library_sync_candidate_albums',
        'library_sync_candidate_songs',
        'library_sync_local_mutations',
      ]),
    );
    final stateColumns = await migrated
        .customSelect("PRAGMA table_info('library_sync_state');")
        .get();
    expect(
      stateColumns.map((row) => row.read<String>('name')),
      containsAll(<String>[
        'candidate_generation',
        'candidate_status',
        'candidate_started_at',
        'candidate_carried_forward_count',
        'last_apply_duration_ms',
      ]),
    );
  }, skip: !sqliteAvailable);

  test(
    'migrates v56 to v57 with resumable candidate classifications',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'navis_migration_v57_test_',
      );
      final dbPath = p.join(tempDir.path, 'navis.sqlite');
      final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
      await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
      await seedDatabase.close();

      final raw = sqlite3.open(dbPath);
      try {
        raw.execute(
          'DROP INDEX idx_library_sync_candidate_artists_unclassified;',
        );
        raw.execute(
          'DROP INDEX idx_library_sync_candidate_albums_unclassified;',
        );
        raw.execute(
          'DROP INDEX idx_library_sync_candidate_songs_unclassified;',
        );
        raw.execute(
          'ALTER TABLE library_sync_candidate_artists '
          'DROP COLUMN apply_state;',
        );
        raw.execute(
          'ALTER TABLE library_sync_candidate_albums '
          'DROP COLUMN apply_state;',
        );
        raw.execute(
          'ALTER TABLE library_sync_candidate_songs '
          'DROP COLUMN apply_state;',
        );
        raw.execute(
          'ALTER TABLE library_sync_state '
          'DROP COLUMN last_promotion_diagnostics_json;',
        );
        raw.execute('PRAGMA user_version = 56;');
      } finally {
        raw.close();
      }

      final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
      addTearDown(() async {
        await migrated.close();
        await tempDir.delete(recursive: true);
      });

      final version = await migrated
          .customSelect('PRAGMA user_version;')
          .getSingle();
      expect(
        version.read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
      for (final table in <String>[
        'library_sync_candidate_artists',
        'library_sync_candidate_albums',
        'library_sync_candidate_songs',
      ]) {
        final columns = await migrated
            .customSelect("PRAGMA table_info('$table');")
            .get();
        expect(
          columns.map((row) => row.read<String>('name')),
          contains('apply_state'),
        );
      }
      final stateColumns = await migrated
          .customSelect("PRAGMA table_info('library_sync_state');")
          .get();
      expect(
        stateColumns.map((row) => row.read<String>('name')),
        contains('last_promotion_diagnostics_json'),
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'migrates v57 to v58 with sync work class and unmetered setting',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'navis_migration_v58_test_',
      );
      final dbPath = p.join(tempDir.path, 'navis.sqlite');
      final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
      await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
      await seedDatabase.close();

      final raw = sqlite3.open(dbPath);
      try {
        raw.execute(
          'ALTER TABLE app_settings '
          'DROP COLUMN background_sync_unmetered_only;',
        );
        raw.execute('ALTER TABLE library_sync_work DROP COLUMN work_class;');
        raw.execute('PRAGMA user_version = 57;');
      } finally {
        raw.close();
      }

      final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
      addTearDown(() async {
        await migrated.close();
        await tempDir.delete(recursive: true);
      });

      final version = await migrated
          .customSelect('PRAGMA user_version;')
          .getSingle();
      expect(
        version.read<int>('user_version'),
        NavisDatabase.currentSchemaVersion,
      );
      final settingsColumns = await migrated
          .customSelect("PRAGMA table_info('app_settings');")
          .get();
      expect(
        settingsColumns.map((row) => row.read<String>('name')),
        contains('background_sync_unmetered_only'),
      );
      final workColumns = await migrated
          .customSelect("PRAGMA table_info('library_sync_work');")
          .get();
      expect(
        workColumns.map((row) => row.read<String>('name')),
        contains('work_class'),
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'migrates v58 provenance while retaining cache and download ownership',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'navis_migration_v59_test_',
      );
      final dbPath = p.join(tempDir.path, 'navis.sqlite');
      final seed = NavisDatabase(NativeDatabase(File(dbPath)));
      await seed.libraryDao.upsertProvisionalArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          id: 'ext-deezer-artist-1',
          name: 'Remote Artist',
        ),
      ]);
      await seed.libraryDao.upsertProvisionalAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          id: 'pl-deezer-album-1',
          name: 'Remote Album',
          artistId: const Value('ext-deezer-artist-1'),
        ),
      ]);
      await seed.libraryDao.upsertProvisionalSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'remote-song-1',
          title: 'Remote Song',
          artistId: const Value('ext-deezer-artist-1'),
          albumId: const Value('pl-deezer-album-1'),
        ),
      ]);
      await seed.customStatement(
        'UPDATE artists SET is_provisional = 0; '
        'UPDATE albums SET is_provisional = 0; '
        'UPDATE songs SET is_provisional = 0;',
      );
      await seed.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'remote-song-1',
          filePath: '/tmp/remote-song-1.mp3',
          fileSize: 100,
          format: 'mp3',
          lastAccessedAt: DateTime.utc(2026),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
      );
      await seed.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('remote-song-1'),
          status: DownloadStatus.queued,
          addedAt: DateTime.utc(2026),
        ),
      );
      await seed.close();

      final raw = sqlite3.open(dbPath);
      try {
        raw.execute('ALTER TABLE artists DROP COLUMN is_external;');
        raw.execute('ALTER TABLE albums DROP COLUMN is_external;');
        raw.execute('ALTER TABLE songs DROP COLUMN is_external;');
        raw.execute('PRAGMA user_version = 58;');
      } finally {
        raw.close();
      }

      final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
      addTearDown(() async {
        await migrated.close();
        await tempDir.delete(recursive: true);
      });

      expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
      final artist = await migrated.libraryDao.getArtistById(
        'ext-deezer-artist-1',
      );
      final album = await migrated.libraryDao.getAlbumById('pl-deezer-album-1');
      final song = await migrated.libraryDao.getSongById('remote-song-1');
      expect(artist?.isExternal, isTrue);
      expect(artist?.isProvisional, isTrue);
      expect(album?.isExternal, isTrue);
      expect(album?.isProvisional, isTrue);
      expect(song?.isExternal, isTrue);
      expect(song?.isProvisional, isTrue);
      expect(
        await migrated.cacheDao.getCachedTrack('remote-song-1'),
        isNotNull,
      );
      expect(
        await migrated.downloadQueueDao.findBySongId('remote-song-1'),
        isNotNull,
      );
      final integrity = await migrated
          .customSelect('PRAGMA foreign_key_check;')
          .get();
      expect(integrity, isEmpty);
    },
    skip: !sqliteAvailable,
  );

  test('migrates v59 to v60 with desktop volume defaults', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v60_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seed = NavisDatabase(NativeDatabase(File(dbPath)));
    await seed.customSelect('PRAGMA user_version;').getSingle();
    await seed.customStatement(
      "UPDATE app_settings SET theme_mode = 'oled' WHERE id = 1;",
    );
    await seed.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute(
        'ALTER TABLE app_settings DROP COLUMN desktop_playback_volume;',
      );
      raw.execute(
        'ALTER TABLE app_settings '
        'DROP COLUMN desktop_last_audible_volume;',
      );
      raw.execute('PRAGMA user_version = 59;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final settings = await migrated.appSettingsDao.getSettings();
    expect(settings, isNotNull);
    expect(settings!.themeMode, 'oled');
    expect(settings.desktopPlaybackVolume, 1.0);
    expect(settings.desktopLastAudibleVolume, 1.0);
  }, skip: !sqliteAvailable);

  test('migrates v60 retained server as authenticated', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v61_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seed = NavisDatabase(NativeDatabase(File(dbPath)));
    await seed.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://example.test',
        username: 'alice',
        apiVersion: '1.16.1',
      ),
    );
    await seed.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('ALTER TABLE server_config DROP COLUMN is_authenticated;');
      raw.execute('PRAGMA user_version = 60;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final retained = await migrated.serverDao.getRetainedServer();
    expect(retained, isNotNull);
    expect(retained!.isAuthenticated, isTrue);
  }, skip: !sqliteAvailable);

  test('migrates v61 with the starred-absence safety ledger', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v62_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seed = NavisDatabase(NativeDatabase(File(dbPath)));
    await seed.customSelect('PRAGMA user_version;').getSingle();
    await seed.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP TABLE starred_absence_candidates;');
      raw.execute('PRAGMA user_version = 61;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final table = await migrated
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name = 'starred_absence_candidates';",
        )
        .getSingleOrNull();
    expect(table, isNotNull);
  }, skip: !sqliteAvailable);

  test('migrates v62 with a durable automatic sync deadline', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v63_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seed = NavisDatabase(NativeDatabase(File(dbPath)));
    await seed.customSelect('PRAGMA user_version;').getSingle();
    await seed.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute(
        'ALTER TABLE library_sync_state '
        'DROP COLUMN next_automatic_check_at;',
      );
      raw.execute('PRAGMA user_version = 62;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final column = await migrated
        .customSelect(
          "SELECT name FROM pragma_table_info('library_sync_state') "
          "WHERE name = 'next_automatic_check_at';",
        )
        .getSingleOrNull();
    expect(column, isNotNull);
  }, skip: !sqliteAvailable);

  test('migrates v63 with the durable sync operation ledger', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v64_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seed = NavisDatabase(NativeDatabase(File(dbPath)));
    await seed.customSelect('PRAGMA user_version;').getSingle();
    await seed.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP TABLE library_sync_operation_ledger;');
      raw.execute('PRAGMA user_version = 63;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final table = await migrated
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name = 'library_sync_operation_ledger';",
        )
        .getSingleOrNull();
    expect(table, isNotNull);
  }, skip: !sqliteAvailable);

  test('migrates v64 with Android background-sync persistence', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v65_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seed = NavisDatabase(NativeDatabase(File(dbPath)));
    await seed.customSelect('PRAGMA user_version;').getSingle();
    await seed.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP TABLE library_sync_execution_lease;');
      for (final column in <String>[
        'android_background_sync_enabled',
        'android_schedule_reconciled_at',
        'android_requested_interval_minutes',
        'android_work_id',
        'android_work_state',
        'android_work_attempt_count',
        'android_worker_started_at',
        'android_worker_completed_at',
        'android_worker_duration_ms',
        'android_worker_result',
        'android_worker_stop_reason',
      ]) {
        raw.execute('ALTER TABLE library_sync_state DROP COLUMN $column;');
      }
      raw.execute('PRAGMA user_version = 64;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final columns = await migrated
        .customSelect("PRAGMA table_info('library_sync_state');")
        .get();
    expect(
      columns.map((row) => row.read<String>('name')).toSet(),
      containsAll(<String>{
        'android_background_sync_enabled',
        'android_schedule_reconciled_at',
        'android_requested_interval_minutes',
        'android_work_id',
        'android_work_state',
        'android_work_attempt_count',
        'android_worker_started_at',
        'android_worker_completed_at',
        'android_worker_duration_ms',
        'android_worker_result',
        'android_worker_stop_reason',
      }),
    );
    final leaseTable = await migrated
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name = 'library_sync_execution_lease';",
        )
        .getSingleOrNull();
    expect(leaseTable, isNotNull);
  }, skip: !sqliteAvailable);

  test(
    'v79 adds availability, identity, review, and scan-observation storage',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'navis_migration_v79_test_',
      );
      final dbPath = p.join(tempDir.path, 'navis.sqlite');
      final seed = createTestDatabase(file: File(dbPath));
      await seed.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      // A local-only row keeps its download semantics through the migration.
      await seed
          .into(seed.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: 'legacy-missing',
              title: 'Kept Download',
            ),
          );
      await seed.customStatement(
        "UPDATE songs SET server_deleted_at = '2026-09-01 00:00:00.000' "
        "WHERE id = 'legacy-missing';",
      );
      await seed.close();

      final raw = sqlite3.open(dbPath);
      try {
        raw.execute(
          'CREATE TABLE song_identity_aliases ( '
          'old_song_id TEXT NOT NULL PRIMARY KEY, canonical_song_id TEXT NOT NULL, '
          'match_reason TEXT NOT NULL, matched_at INTEGER NOT NULL)',
        );
        raw.execute('INSERT INTO song_identity_aliases VALUES (?, ?, ?, ?)', [
          'old-id',
          'new-id',
          'recordingMbid',
          DateTime.utc(2026, 9, 1).millisecondsSinceEpoch ~/ 1000,
        ]);
        raw.execute('DROP TABLE library_scan_observation;');
        raw.execute('DROP TABLE library_recovery_review;');
        raw.execute('DROP TABLE entity_identity_aliases;');
        for (final entry in <List<String>>[
          <String>['songs', 'cover_art_revision'],
          <String>['songs', 'album_mbid'],
          <String>['songs', 'artist_mbid'],
          <String>['songs', 'catalog_availability'],
          <String>['albums', 'cover_art_revision'],
          <String>['albums', 'release_mbid'],
          <String>['albums', 'catalog_availability'],
          <String>['artists', 'cover_art_revision'],
          <String>['artists', 'artist_mbid'],
          <String>['artists', 'catalog_availability'],
        ]) {
          raw.execute('ALTER TABLE ${entry[0]} DROP COLUMN ${entry[1]};');
        }
        raw.execute('PRAGMA user_version = 78;');
      } finally {
        raw.close();
      }

      final migrated = createTestDatabase(file: File(dbPath));
      addTearDown(() async {
        await migrated.close();
        await tempDir.delete(recursive: true);
      });

      expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
      for (final tableName in <String>[
        'library_scan_observation',
        'library_recovery_review',
        'entity_identity_aliases',
      ]) {
        final table = await migrated
            .customSelect(
              "SELECT name FROM sqlite_master WHERE type = 'table' "
              "AND name = '$tableName';",
            )
            .getSingleOrNull();
        expect(table, isNotNull, reason: tableName);
      }

      final missing = await migrated
          .customSelect(
            'SELECT catalog_availability FROM songs '
            "WHERE id = 'legacy-missing';",
          )
          .getSingle();
      expect(missing.read<String>('catalog_availability'), 'confirmedMissing');

      final aliases = await migrated
          .customSelect(
            'SELECT old_id, new_id FROM entity_identity_aliases '
            "WHERE entity_type = 'song';",
          )
          .get();
      expect(aliases, hasLength(1));
      expect(aliases.single.read<String>('old_id'), 'old-id');
      expect(aliases.single.read<String>('new_id'), 'new-id');
    },
    skip: !sqliteAvailable,
  );

  test('v80 adds candidate release/artist MusicBrainz identifiers', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v80_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seed = createTestDatabase(file: File(dbPath));
    await seed.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: 'https://example.test',
        username: 'fixture',
        apiVersion: '1.16.1',
      ),
    );
    await seed.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute(
        'ALTER TABLE library_sync_candidate_albums DROP COLUMN release_mbid;',
      );
      raw.execute(
        'ALTER TABLE library_sync_candidate_artists DROP COLUMN artist_mbid;',
      );
      raw.execute('PRAGMA user_version = 79;');
    } finally {
      raw.close();
    }

    final migrated = createTestDatabase(file: File(dbPath));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final albumColumns = await migrated
        .customSelect("PRAGMA table_info('library_sync_candidate_albums');")
        .get();
    expect(
      albumColumns.map((row) => row.read<String>('name')),
      contains('release_mbid'),
    );
    final artistColumns = await migrated
        .customSelect("PRAGMA table_info('library_sync_candidate_artists');")
        .get();
    expect(
      artistColumns.map((row) => row.read<String>('name')),
      contains('artist_mbid'),
    );
  }, skip: !sqliteAvailable);

  test('migrates v86 to v87 with track-matching keys and the album artist '
      'index', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v87_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('DROP INDEX IF EXISTS idx_song_search_text_match_title;');
      raw.execute('DROP INDEX IF EXISTS idx_song_search_text_search;');
      raw.execute('DROP INDEX IF EXISTS idx_song_search_text_match_artist;');
      for (final column in ['match_title', 'match_artist', 'match_album']) {
        raw.execute('ALTER TABLE song_search_text DROP COLUMN $column;');
      }
      raw.execute('DROP TABLE album_artist_index;');
      raw.execute(
        "INSERT INTO songs (id, title, artist_name) VALUES ('s1', 'Song (Live)', 'Artist');",
      );
      raw.execute(
        'INSERT INTO song_search_text (song_id, source, search_text) VALUES '
        "('s1', 'Song (Live)' || char(31) || 'Artist' || char(31) || '', "
        "'song live|artist|');",
      );
      raw.execute('PRAGMA user_version = 86;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final columns = await migrated
        .customSelect("PRAGMA table_info('song_search_text');")
        .get();
    expect(
      columns.map((row) => row.read<String>('name')),
      containsAll(<String>['match_title', 'match_artist', 'match_album']),
    );
    final indexes = await migrated
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'index';")
        .get();
    expect(
      indexes.map((row) => row.read<String>('name')),
      containsAll(<String>[
        'idx_song_search_text_match_title',
        'idx_song_search_text_search',
      ]),
    );
    // A pre-87 row keeps working for search and counts as stale for matching
    // until the lazy refresh writes its keys.
    expect(await migrated.libraryDao.refreshSongSearchIndex(), 1);
    final row = await migrated
        .customSelect(
          "SELECT match_title, match_artist FROM song_search_text WHERE song_id = 's1';",
        )
        .getSingle();
    expect(row.read<String>('match_title'), 'song');
    expect(row.read<String>('match_artist'), 'artist');
    expect(await migrated.libraryDao.refreshAlbumArtistIndex(), 0);
  }, skip: !sqliteAvailable);
  test('migrates v87 to v88 keeping a saved queue and adding its original '
      'order', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'navis_migration_v88_test_',
    );
    final dbPath = p.join(tempDir.path, 'navis.sqlite');
    final seedDatabase = NavisDatabase(NativeDatabase(File(dbPath)));
    await seedDatabase.customSelect('PRAGMA user_version;').getSingle();
    await seedDatabase.close();

    final raw = sqlite3.open(dbPath);
    try {
      raw.execute('ALTER TABLE play_queue_items DROP COLUMN original_order;');
      raw.execute(
        "INSERT INTO songs (id, title) VALUES ('a', 'A'), ('b', 'B');",
      );
      raw.execute(
        'INSERT INTO play_queue (id, current_index, shuffle_mode, repeat_mode, '
        "position_ms, updated_at) VALUES (1, 1, 'all', 'off', 0, 0);",
      );
      raw.execute(
        'INSERT INTO play_queue_items (queue_id, song_id, sort_order) VALUES '
        "(1, 'a', 0), (1, 'b', 1);",
      );
      raw.execute('PRAGMA user_version = 87;');
    } finally {
      raw.close();
    }

    final migrated = NavisDatabase(NativeDatabase(File(dbPath)));
    addTearDown(() async {
      await migrated.close();
      await tempDir.delete(recursive: true);
    });

    expect(migrated.schemaVersion, NavisDatabase.currentSchemaVersion);
    final entries = await migrated.playQueueDao.getQueueEntries();
    expect(entries.map((entry) => entry.song.id), ['a', 'b']);
    // Saved before v88: no original order, so restore reshuffles.
    expect(entries.map((entry) => entry.originalOrder), [null, null]);

    await migrated.playQueueDao.saveQueue(
      currentIndex: 0,
      songIds: const ['b', 'a'],
      originalOrder: const [1, 0],
    );
    final saved = await migrated.playQueueDao.getQueueEntries();
    expect(saved.map((entry) => entry.song.id), ['b', 'a']);
    expect(saved.map((entry) => entry.originalOrder), [1, 0]);
  }, skip: !sqliteAvailable);

  test(
    'a 144 database gains the song artist columns, keeping its rows',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis_v145_');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'fixture.sqlite'));
      final seed = createTestDatabase(file: file);
      for (final statement in [
        "INSERT INTO songs (id, title, starred) VALUES ('s', 'S', 1)",
        'ALTER TABLE songs DROP COLUMN artists',
        'ALTER TABLE library_sync_candidate_songs DROP COLUMN artists',
        'PRAGMA user_version = 144',
      ]) {
        await seed.customStatement(statement);
      }
      await seed.close();

      final db = createTestDatabase(file: file);
      addTearDown(db.close);
      Future<List<String>> values(String sql) async => [
        for (final row in await db.customSelect(sql).get())
          row.data.values.join('|'),
      ];
      expect(await values('SELECT id, starred, artists FROM songs'), [
        's|1|null',
      ]);
      expect(
        await values('SELECT artists FROM library_sync_candidate_songs'),
        isEmpty,
      );
      expect(await values('PRAGMA user_version'), [
        '${NavisDatabase.currentSchemaVersion}',
      ]);
    },
  );
}

/// Reads the retired Listen Together columns straight from SQLite; the app no
/// longer exposes them, but upgrades must keep resetting them.
Future<
  ({
    bool groupListeningEnabled,
    String? voyageServerUrl,
    String? voyageDisplayName,
    String? voyageDeviceLabel,
    bool voyageAutoFollowHost,
  })
>
_readRetiredGroupListening(NavisDatabase database) async {
  final row = await database.customSelect('''
    SELECT
      group_listening_enabled,
      voyage_server_url,
      voyage_display_name,
      voyage_device_label,
      voyage_auto_follow_host
    FROM app_settings
    WHERE id = 1
    LIMIT 1;
    ''').getSingleOrNull();
  final data = row?.data ?? const <String, Object?>{};
  return (
    groupListeningEnabled: (data['group_listening_enabled'] as int? ?? 0) != 0,
    voyageServerUrl: data['voyage_server_url'] as String?,
    voyageDisplayName: data['voyage_display_name'] as String?,
    voyageDeviceLabel: data['voyage_device_label'] as String?,
    voyageAutoFollowHost: (data['voyage_auto_follow_host'] as int? ?? 1) != 0,
  );
}
