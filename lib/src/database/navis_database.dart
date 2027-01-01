import 'package:navis/src/features/settings/domain/auto_theme.dart';
import 'package:navis/src/features/settings/domain/night_schedule.dart';
import 'package:navis/src/database/tables/annotation_dispatch_lease_table.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/database_utils.dart'
    show isCorruptResultCode;
import 'package:navis/src/database/source_id.dart';
import 'package:navis/src/database/sync_write_fence.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:drift/native.dart';
import 'package:navis/src/utils/search_text.dart';
// ignore: experimental_member_use, reason: DriftRemoteException is how drift's isolates report a SQLite error.
import 'package:drift/remote.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/database/daos/eq_dao.dart';
import 'package:navis/src/database/tables/eq_tables.dart';
import 'package:navis/src/database/tables/artist_ref_converter.dart';
import 'package:navis/src/database/tables/string_list_converter.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/daos/download_queue_dao.dart';
import 'package:navis/src/database/daos/history_dao.dart';
import 'package:navis/src/database/daos/listenbrainz_feedback_dao.dart';
import 'package:navis/src/database/daos/library_sync_dao.dart';
import 'package:navis/src/database/daos/library_sync_candidate_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/daos/match_flow_dao.dart';
import 'package:navis/src/database/daos/network_usage_dao.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/daos/playlist_dao.dart';
import 'package:navis/src/database/daos/local_radio_station_dao.dart';
import 'package:navis/src/database/daos/scrobble_dao.dart';
import 'package:navis/src/database/daos/server_dao.dart';
import 'package:navis/src/database/daos/song_identity_dao.dart';
import 'package:navis/src/database/daos/star_sync_dao.dart';
import 'package:navis/src/database/tables/albums_table.dart';
import 'package:navis/src/database/tables/app_settings_table.dart';
import 'package:navis/src/database/tables/artists_table.dart';
import 'package:navis/src/database/tables/album_info_cache_table.dart';
import 'package:navis/src/database/tables/cached_tracks_table.dart';
import 'package:navis/src/database/tables/cache_system_state_table.dart';
import 'package:navis/src/database/tables/download_queue_table.dart';
import 'package:navis/src/database/tables/external_lyrics_cache_table.dart';
import 'package:navis/src/database/tables/listenbrainz_feedback_queue_table.dart';
import 'package:navis/src/database/tables/listenbrainz_weekly_cache_table.dart';
import 'package:navis/src/database/tables/library_sync_state_table.dart';
import 'package:navis/src/database/tables/library_sync_work_table.dart';
import 'package:navis/src/database/tables/library_scan_observation_table.dart';
import 'package:navis/src/database/tables/library_recovery_review_table.dart';
import 'package:navis/src/database/tables/entity_identity_aliases_table.dart';
import 'package:navis/src/database/tables/parent_moves_table.dart';
import 'package:navis/src/database/tables/library_sync_candidate_albums_table.dart';
import 'package:navis/src/database/tables/library_sync_candidate_artists_table.dart';
import 'package:navis/src/database/tables/library_sync_candidate_songs_table.dart';
import 'package:navis/src/database/tables/library_sync_local_mutations_table.dart';
import 'package:navis/src/database/tables/library_sync_operation_ledger_table.dart';
import 'package:navis/src/database/tables/library_sync_execution_lease_table.dart';
import 'package:navis/src/database/tables/library_sync_run_attempt_table.dart';
import 'package:navis/src/database/tables/library_sync_run_outcome_table.dart';
import 'package:navis/src/database/tables/library_sync_run_request_table.dart';
import 'package:navis/src/database/tables/match_flow_songs_table.dart';
import 'package:navis/src/database/tables/match_flows_table.dart';
import 'package:navis/src/database/tables/cast_devices_table.dart';
import 'package:navis/src/database/tables/play_history_table.dart';
import 'package:navis/src/database/tables/network_usage_table.dart';
import 'package:navis/src/database/tables/play_queue_items_table.dart';
import 'package:navis/src/database/tables/play_queue_table.dart';
import 'package:navis/src/database/tables/playlist_songs_table.dart';
import 'package:navis/src/database/tables/playlists_table.dart';
import 'package:navis/src/database/tables/local_radio_stations_table.dart';
import 'package:navis/src/database/tables/recent_searches_table.dart';
import 'package:navis/src/database/tables/scrobble_queue_table.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/database/tables/server_config_table.dart';
import 'package:navis/src/database/tables/songs_table.dart';
import 'package:navis/src/database/tables/song_search_text_table.dart';
import 'package:navis/src/database/tables/album_artist_index_table.dart';
import 'package:navis/src/database/tables/song_genre_index_table.dart';
import 'package:navis/src/database/tables/star_sync_queue_table.dart';
import 'package:navis/src/database/tables/starred_absence_candidates_table.dart';
import 'package:navis/src/database/database_location.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:sqlite3/sqlite3.dart';

part 'navis_database.g.dart';

@DriftDatabase(
  tables: [
    ServerConfigTable,
    AppSettingsTable,
    EqPresetsTable,
    EqStateTable,
    ArtistsTable,
    AlbumsTable,
    SongsTable,
    SongSearchTextTable,
    AlbumArtistIndexTable,
    SongGenreIndexTable,
    AlbumInfoCacheTable,
    ExternalLyricsCacheTable,
    PlaylistsTable,
    LocalRadioStationsTable,
    CastDevicesTable,
    PlaylistSongsTable,
    CachedTracksTable,
    CacheSystemStateTable,
    DownloadQueueTable,
    PlayHistoryTable,
    RecentSearchesTable,
    PlayQueueTable,
    PlayQueueItemsTable,
    MatchFlowsTable,
    MatchFlowSongsTable,
    ScrobbleQueueTable,
    StarSyncQueueTable,
    AnnotationDispatchLeaseTable,
    ListenBrainzFeedbackQueueTable,
    ListenBrainzWeeklyCacheTable,
    NetworkUsageTable,
    LibrarySyncStateTable,
    LibrarySyncWorkTable,
    LibrarySyncCandidateArtistsTable,
    LibrarySyncCandidateAlbumsTable,
    LibrarySyncCandidateSongsTable,
    LibrarySyncLocalMutationsTable,
    StarredAbsenceCandidatesTable,
    LibrarySyncOperationLedgerTable,
    LibrarySyncExecutionLeaseTable,
    LibrarySyncRunRequestTable,
    LibrarySyncRunAttemptTable,
    LibrarySyncRunOutcomeTable,
    LibraryScanObservationTable,
    LibraryRecoveryReviewTable,
    EntityIdentityAliasTable,
    ParentMoveTable,
  ],
  daos: [
    AppSettingsDao,
    EqDao,
    ServerDao,
    LibraryDao,
    PlaylistDao,
    LocalRadioStationDao,
    CacheDao,
    CacheSystemStateDao,
    DownloadQueueDao,
    HistoryDao,
    PlayQueueDao,
    MatchFlowDao,
    ScrobbleDao,
    StarSyncDao,
    ListenBrainzFeedbackDao,
    NetworkUsageDao,
    SongIdentityDao,
    LibrarySyncDao,
    LibrarySyncCandidateDao,
  ],
)
class NavisDatabase extends _$NavisDatabase {
  new([QueryExecutor? executor])
    : super(_withSyncWriteFence(executor ?? _openConnection()));

  /// The default database file with a custom busy wait. Android's background
  /// sync worker uses a longer one than the app's [defaultBusyLimit], so it
  /// outlasts a long foreground write without delaying startup or UI writes.
  new withBusyLimit(Duration busyLimit)
    : this(_openConnection(busyLimit: busyLimit));

  /// [checkFile] and [damageCooldown] are test seams for the damage check.
  new atPath(
    String databasePath, {
    @visibleForTesting Future<DamageVerdict> Function(File)? checkFile,
    @visibleForTesting Duration damageCooldown = const Duration(minutes: 10),
    @visibleForTesting
    Future<void> Function(File source, String destination)? renameFile,
  }) : this(
         _ReopeningExecutor(
           () async => File(databasePath),
           defaultBusyLimit,
           checkFile: checkFile ?? checkDatabaseFile,
           cooldown: damageCooldown,
           renameFile: renameFile,
         ),
       );

  /// Reads SQLite's connection-local counter on the same writer every time.
  /// Ordinary pooled reads cannot be compared: each reader has its own counter.
  Future<int> readDataVersion() => exclusively(() async {
    final row = await customSelect('PRAGMA main.data_version').getSingle();
    return row.read<int>('data_version');
  });

  /// Announces an external commit to this engine's existing Drift subscribers.
  /// SQLite does not identify its changed tables, so all mapped tables are
  /// announced once; only subscribed queries are re-read.
  void invalidateExternalChanges() {
    notifyUpdates({
      for (final table in allTables) TableUpdate(table.actualTableName),
    });
  }

  /// Fences sync writes. A supplied [DatabaseConnection] keeps its own stream
  /// store, so tests can opt into synchronous stream closing.
  static QueryExecutor _withSyncWriteFence(QueryExecutor executor) {
    if (executor is DatabaseConnection) {
      return DatabaseConnection(
        executor.executor.interceptWith(SyncWriteFenceInterceptor()),
        streamQueries: executor.streamQueries,
        connectionData: executor.connectionData,
      );
    }
    // The damage interceptor sits inside the fence, so it sees raw errors,
    // statements inside transactions included.
    final watched = executor is _ReopeningExecutor
        ? executor.interceptWith(_DatabaseDamageInterceptor(executor))
        : executor;
    final fenced = watched.interceptWith(SyncWriteFenceInterceptor());
    if (executor is _ReopeningExecutor) _reopening[fenced] = executor;
    return fenced;
  }

  static final _reopening = Expando<_ReopeningExecutor>('reopening');
  static final _noDamage = ValueNotifier<DatabaseDamage?>(null);
  static final _notNewer = ValueNotifier<bool>(false);

  /// The proven damage that blocks this database, or null. Executors that are
  /// not file-backed (in-memory tests) never report damage.
  ValueListenable<DatabaseDamage?> get damage =>
      _reopening[executor]?.damage ?? _noDamage;

  /// True once the file proved to come from a newer Navis; it is then never
  /// opened, moved or repaired.
  ValueListenable<bool> get newerFile =>
      _reopening[executor]?.newer ?? _notNewer;

  /// The file this database opens (resolved once, the same file every reopen,
  /// check and marker uses), or null when it is not file-backed. A database
  /// opened at a custom path (clone diagnostics) answers with that path.
  Future<File>? get databaseFile => _reopening[executor]?._resolve();

  /// The shared, deduplicated damage check: records the marker and blocks
  /// this database when the file is proven damaged. Returns `unknown` while a
  /// recent check cools down or when the executor has no file.
  Future<DamageVerdict> confirmDamage([Object? error]) =>
      _reopening[executor]?.confirmDamage(error: error) ??
      Future.value(DamageVerdict.unknown);

  /// Repair step 0: re-runs the file check unless a repair already started.
  /// `clean` drops the marker, unblocks this database and destroys nothing.
  Future<DamageVerdict> reverifyDamage() =>
      _reopening[executor]?.reverify() ?? Future.value(DamageVerdict.unknown);

  /// Repair steps 2-4: sets the damaged set aside (`.corrupt.N`, forward-only
  /// and resumable), opens a fresh database on this same instance and, only
  /// after `SELECT 1` succeeded on it, removes `.damage`. Throws when a step
  /// fails; the marker keeps the claimed N, so the next call resumes.
  Future<void> repairDamagedFile() async {
    final reopening = _reopening[executor];
    if (reopening == null) throw StateError('database has no file to repair');
    await reopening.repair(() => customSelect('SELECT 1').get());
    invalidateExternalChanges();
  }

  static QueryExecutor _openConnection({
    Duration busyLimit = defaultBusyLimit,
  }) => _ReopeningExecutor(resolveDatabaseFile, busyLimit);

  /// Only the app engine migrates. A background engine must not race it, so
  /// any version other than the current one (or an unreadable file) defers.
  static bool schemaUpgradePending(File file) =>
      readSchemaVersion(file) != currentSchemaVersion;

  static QueryExecutor _openFileConnection(
    File file, [
    Duration busyLimit = defaultBusyLimit,
  ]) {
    return NativeDatabase.createInBackground(
      file,
      setup: (database) => _configureNativeDatabase(database, busyLimit),
      // WAL lets ordinary reads continue while sync writes its hidden
      // candidate catalog. A second reader keeps interactive queries moving
      // while a large catalog read occupies the first reader.
      readPool: 2,
    );
  }

  /// How long a write waits for another connection's writer lock.
  static const defaultBusyLimit = Duration(seconds: 5);

  static const currentSchemaVersion = 145;

  /// Whether a file at [version] was used by a newer Navis. A number no Navis
  /// will reach is damage, which the repair page handles.
  static bool isNewerSchema(int? version) =>
      version != null && version > currentSchemaVersion && version < 100000;

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: _createFreshDatabase,
    onUpgrade: (m, from, to) async {
      // Drift also calls this for a newer file and would then write the
      // version down. Reached only when the read before the open failed.
      if (isNewerSchema(from)) throw const DatabaseNewerException();
      if (from < 43) {
        await _resetPreReleaseDatabase(m);
        return;
      }
      // One transaction: a failure or lock timeout part-way leaves the old
      // schema intact. v75 and the v46 scrobble rebuild cannot be re-entered
      // after a partial run.
      final watch = Stopwatch()..start();
      await transaction(() async {
        await _runMigrations(m, from, to);
        await _createIndexes();
        await _ensureAppSettingsDefaults();
        // Commit the version with the schema. Drift's own write after this is
        // then a same-value no-op that a reopen can safely repeat.
        await customStatement('PRAGMA user_version = $to');
      });
      AppLogger.info(
        'Database upgraded from $from to $to in '
        '${watch.elapsedMilliseconds} ms.',
      );
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA journal_mode = WAL');
      await _createIndexes();
      await _rebaseContainerPaths();
    },
  );

  /// Reads the current iOS container root; replaced by tests.
  @visibleForTesting
  static Future<String?> Function() containerHomeReader = iosContainerHome;

  /// True when this launch could not move stored iOS container paths. The
  /// stored paths may then be stale, so the startup passes that delete records
  /// or files because a path looks missing must not run.
  bool containerRebaseFailed = false;

  /// [containerRebaseFailed] once the database is open. The rebase runs in
  /// `beforeOpen` on the first query, so a caller that has not queried yet
  /// would read the flag too early; this opens the database first.
  Future<bool> hasUnverifiedContainerPaths() async {
    await customSelect('SELECT 1').get();
    return containerRebaseFailed;
  }

  /// Runs inside beforeOpen, which Drift completes before any other query:
  /// the audio handler's cache pruning and the download service's startup
  /// recovery can only read paths already moved to the current iOS container.
  Future<void> _rebaseContainerPaths() async {
    try {
      final home = await containerHomeReader();
      if (home == null) return;
      final rewritten = await cacheDao.rebaseContainerPaths(home);
      if (rewritten > 0) {
        AppLogger.info(
          'Moved $rewritten stored file path(s) to this container.',
        );
      }
    } on Object catch (error) {
      // The database still opens; the destructive startup passes stay off.
      containerRebaseFailed = true;
      AppLogger.warning(
        'Container path rebase failed, startup cleanup skipped: '
        '${error.runtimeType}',
      );
    }
  }

  Future<void> _createFreshDatabase(Migrator migrator) async {
    await migrator.createAll();
    await _ensureGroupListeningColumns();
    await _createIndexes();
    await _ensureAppSettingsDefaults();
  }

  Future<void> _resetPreReleaseDatabase(Migrator migrator) async {
    await customStatement('PRAGMA foreign_keys = OFF');
    try {
      await transaction(() async {
        final objects = await customSelect(
          "SELECT type, name FROM sqlite_master WHERE name NOT GLOB 'sqlite_*' "
          "AND type IN ('table', 'index', 'view', 'trigger') "
          "ORDER BY CASE type WHEN 'table' THEN 1 ELSE 0 END",
        ).get();
        for (final object in objects) {
          final type = object.read<String>('type');
          final name = object.read<String>('name').replaceAll('"', '""');
          await customStatement('DROP $type IF EXISTS "$name"');
        }
        await _createFreshDatabase(migrator);
      });
    } finally {
      await customStatement('PRAGMA foreign_keys = ON');
    }
  }

  Future<void> _runMigrations(Migrator migrator, int from, int to) async {
    const firstStepFrom = 43;
    final steps = <Future<void> Function(Migrator)>[
      from43To44,
      from44To45,
      from45To46,
      from46To47,
      from47To48,
      from48To49,
      from49To50,
      from50To51,
      from51To52,
      from52To53,
      from53To54,
      from54To55,
      from55To56,
      from56To57,
      from57To58,
      from58To59,
      from59To60,
      from60To61,
      from61To62,
      from62To63,
      from63To64,
      from64To65,
      from65To66,
      from66To67,
      from67To68,
      from68To69,
      from69To70,
      from70To71,
      from71To72,
      from72To73,
      from73To74,
      from74To75,
      from75To76,
      from76To77,
      from77To78,
      from78To79,
      from79To80,
      from80To81,
      from81To82,
      from82To83,
      from83To84,
      from84To85,
      from85To86,
      from86To87,
      from87To88,
      from88To89,
      from89To90,
      from90To91,
      from91To92,
      from92To93,
      from93To94,
      _noMigration, // 94–97 were only used by colour-style development builds.
      _noMigration,
      _noMigration,
      from97To98,
      from98To99,
      from99To100,
      from100To101,
      from101To102,
      from102To103,
      from103To104,
      from104To105,
      from105To106,
      from106To107,
      from107To108,
      from108To109,
      from109To110,
      from110To111,
      from111To112,
      from112To113,
      from113To114,
      from114To115,
      from115To116,
      from116To117,
      from117To118,
      from118To119,
      from119To120,
      from120To121,
      from121To122,
      from122To123,
      from123To124,
      from124To125,
      from125To126,
      from126To127,
      from127To128,
      from128To129,
      from129To130,
      from130To131,
      from131To132,
      from132To133,
      from133To134,
      from134To135,
      from135To136,
      from136To137,
      from137To138,
      from138To139,
      from139To140,
      from140To141,
      from141To142,
      from142To143,
      from143To144,
      from144To145,
    ];
    for (var version = from; version < to; version++) {
      await steps[version - firstStepFrom](migrator);
    }
  }

  /// Genre browsing: per-song genre lists and the derived genre index. Adds
  /// columns and a table only. It neither resets the cache nor queues the
  /// resync itself: the startup sync-model check (`currentLibrarySyncModelVersion`)
  /// runs one full, non-destructive library sync, which fills the new columns.
  Future<void> from107To108(Migrator migrator) async {
    if (!await _columnExists('songs', 'genres')) {
      await migrator.addColumn(songsTable, songsTable.genres);
    }
    if (!await _columnExists('library_sync_candidate_songs', 'genres')) {
      await migrator.addColumn(
        librarySyncCandidateSongsTable,
        librarySyncCandidateSongsTable.genres,
      );
    }
    if (!await _tableExists('song_genre_index')) {
      await migrator.createTable(songGenreIndexTable);
    }
    // The Genres Library page is shown by default like the others.
    if (!await _columnExists('app_settings', 'show_genres_page')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.showGenresPage,
      );
    }
  }

  /// ReplayGain level for untagged songs (null = Automatic). Adds one nullable
  /// column; the stored ReplayGain mode and pre-amp are left as they are.
  Future<void> from110To111(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'replay_gain_untagged_db')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.replayGainUntaggedDb,
      );
    }
  }

  /// Haptics settings: a master switch (on) and a mask of switched-off
  /// categories (0 = all on). Adds two columns only, so every profile starts
  /// with every haptic on and the library cache is untouched.
  Future<void> from111To112(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'haptics_enabled')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.hapticsEnabled,
      );
    }
    if (!await _columnExists('app_settings', 'haptics_disabled')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.hapticsDisabled,
      );
    }
  }

  /// Scheduled Auto theme and per-mode Auto Looks: seven columns, all with
  /// defaults that keep today's behaviour (Auto follows the device, no Looks).
  Future<void> from112To113(Migrator migrator) async {
    final table = appSettingsTable;
    for (final (name, column) in <(String, GeneratedColumn<Object>)>[
      ('auto_theme_source', table.autoThemeSource),
      ('auto_dark_start_minutes', table.autoDarkStartMinutes),
      ('auto_dark_end_minutes', table.autoDarkEndMinutes),
      ('auto_looks_enabled', table.autoLooksEnabled),
      ('auto_light_look_id', table.autoLightLookId),
      ('auto_dark_look_id', table.autoDarkLookId),
      ('auto_looks_applied_mode', table.autoLooksAppliedMode),
    ]) {
      if (!await _columnExists('app_settings', name)) {
        await migrator.addColumn(table, column);
      }
    }
  }

  /// Sheets & Menus style (`app_settings.sheet_style`, retired by G3). Adds one
  /// column that defaults to match_now_playing, so every profile keeps its
  /// current look.
  Future<void> from113To114(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'sheet_style')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.sheetStyle);
    }
  }

  /// Keep Song Versions Visible (`app_settings.keep_title_version_visible`).
  /// Adds one column that defaults on, so every profile keeps today's titles.
  Future<void> from114To115(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'keep_title_version_visible')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.keepTitleVersionVisible,
      );
    }
  }

  /// Customize Queue and Menus (removed again by G4, columns kept unused):
  /// three columns replace the legacy `sheet_style`. Only when the toggle
  /// column was absent (first run) the old choice maps once: album_color
  /// becomes on with Tinted picks, theme becomes on with Plain picks, anything
  /// else stays off. Re-runs never overwrite a later user change.
  Future<void> from115To116(Migrator migrator) async {
    final first = !await _columnExists('app_settings', 'customize_queue_menus');
    final table = appSettingsTable;
    for (final (name, column) in <(String, GeneratedColumn<Object>)>[
      ('customize_queue_menus', table.customizeQueueMenus),
      ('queue_background', table.queueBackground),
      ('menu_background', table.menuBackground),
    ]) {
      if (!await _columnExists('app_settings', name)) {
        await migrator.addColumn(table, column);
      }
    }
    if (!first) return;
    await customStatement(
      'UPDATE app_settings SET customize_queue_menus = 1, '
      "queue_background = 'plain', menu_background = 'plain' "
      "WHERE sheet_style = 'theme'",
    );
    await customStatement(
      'UPDATE app_settings SET customize_queue_menus = 1 '
      "WHERE sheet_style = 'album_color'",
    );
  }

  /// Sidebar on medium screens (`app_settings.tablet_medium_sidebar`). Adds
  /// one column that defaults off, so every profile keeps the bottom tabs.
  Future<void> from116To117(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'tablet_medium_sidebar')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.tabletMediumSidebar,
      );
    }
  }

  /// "When the queue ends" (`app_settings.queue_end_start_again`). Adds one
  /// column that defaults on, so every profile starts new queues on Repeat All.
  Future<void> from117To118(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'queue_end_start_again')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.queueEndStartAgain,
      );
    }
  }

  /// ReplayGain loudness preset (`app_settings.replay_gain_loudness`). The
  /// column default moves every profile to 'normal'; the stored pre-amp stays
  /// as Custom's value.
  Future<void> from118To119(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'replay_gain_loudness')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.replayGainLoudness,
      );
    }
  }

  /// A second server address (`server_config.alternate_url`,
  /// `alternate_is_internal`). Two columns; the identity `url` is untouched
  /// and existing profiles start with no second address.
  Future<void> from119To120(Migrator migrator) async {
    if (!await _columnExists('server_config', 'alternate_url')) {
      await migrator.addColumn(
        serverConfigTable,
        serverConfigTable.alternateUrl,
      );
    }
    if (!await _columnExists('server_config', 'alternate_is_internal')) {
      await migrator.addColumn(
        serverConfigTable,
        serverConfigTable.alternateIsInternal,
      );
    }
  }

  /// Legacy authentication (`server_config.use_legacy_auth`) is stored with
  /// the profile, so a legacy-only server keeps working after a sync update
  /// or a restart. Existing profiles start on token auth, as they ran; one
  /// re-sign-in re-probes it.
  Future<void> from120To121(Migrator migrator) async {
    if (!await _columnExists('server_config', 'use_legacy_auth')) {
      await migrator.addColumn(
        serverConfigTable,
        serverConfigTable.useLegacyAuth,
      );
    }
  }

  /// You Might Like auto-advance interval
  /// (`app_settings.home_recommendations_interval_seconds`). One column that
  /// defaults to 8 s, the previous fixed interval, so nothing changes until a
  /// user picks another value.
  Future<void> from121To122(Migrator migrator) async {
    if (!await _columnExists(
      'app_settings',
      'home_recommendations_interval_seconds',
    )) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.homeRecommendationsIntervalSeconds,
      );
    }
  }

  /// Casting: the `cast_devices` table (settings and known devices) and the
  /// once-only direct-token note flag. A new table and one column; nothing
  /// existing is touched.
  Future<void> from122To123(Migrator migrator) async {
    if (!await _tableExists('cast_devices')) {
      await migrator.createTable(castDevicesTable);
    }
    if (!await _columnExists('app_settings', 'cast_direct_token_note_shown')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.castDirectTokenNoteShown,
      );
    }
  }

  /// Redesign layout settings: five `app_settings` columns (Now Playing
  /// layout, mini player style and progress, desktop side panel open flag
  /// and tab). No backfill: each column default is the upgrade value, so
  /// upgraders get the floating mini player along with fresh profiles. The
  /// layout is the exception: its default became Cover First in 2.0, so the
  /// step pins the historical 'classic' and `applyNowPlayingDefaultsOnce` is
  /// the single place that decides who moves.
  Future<void> from123To124(Migrator migrator) async {
    for (final (name, column) in [
      ('now_playing_layout', appSettingsTable.nowPlayingLayout),
      ('mini_player_style', appSettingsTable.miniPlayerStyle),
      ('mini_player_progress', appSettingsTable.miniPlayerProgress),
      ('desktop_side_panel_open', appSettingsTable.desktopSidePanelOpen),
      ('desktop_side_panel_tab', appSettingsTable.desktopSidePanelTab),
    ]) {
      if (!await _columnExists('app_settings', name)) {
        await migrator.addColumn(appSettingsTable, column);
        if (name == 'now_playing_layout') {
          await customStatement(
            "UPDATE app_settings SET now_playing_layout = 'classic'",
          );
        }
      }
    }
  }

  /// Desktop side panel style: one `app_settings` column. No backfill: the
  /// column default `'docked'` is the upgrade value.
  Future<void> from124To125(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'desktop_side_panel_style')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.desktopSidePanelStyle,
      );
    }
  }

  /// Cast key note: one `app_settings` column. No backfill: the column
  /// default (unset) is the upgrade value.
  Future<void> from125To126(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'cast_key_note_shown')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.castKeyNoteShown,
      );
    }
  }

  /// Lyrics mode style: one `app_settings` column. No backfill: the column
  /// default `'coverStays'` is the upgrade value.
  Future<void> from126To127(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'lyrics_mode_style')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.lyricsModeStyle,
      );
    }
  }

  /// Now Playing title alignment: one `app_settings` column. No backfill: the
  /// column default `'center'` is the upgrade value.
  Future<void> from127To128(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'now_playing_title_align')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.nowPlayingTitleAlign,
      );
    }
  }

  /// Mini Player Art Shape: one `app_settings` column. The mini player used to
  /// follow Now Playing Art Shape, so an upgrader starts with that shape and
  /// sees no change. The copy runs only when the column is added, so a re-run
  /// never overwrites a later choice.
  Future<void> from128To129(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'mini_player_art_shape')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.miniPlayerArtShape,
      );
      await customStatement(
        'UPDATE app_settings SET mini_player_art_shape = now_playing_art_shape',
      );
    }
  }

  /// Nav Bar Style and Hide on Scroll: two `app_settings` columns, no
  /// backfill (the defaults are the upgrade values). Docked and Docked Compact
  /// left Mini Player Style: they become Floating and Compact, so the user
  /// keeps the Compact choice. Re-running changes nothing.
  Future<void> from129To130(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'nav_bar_style')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.navBarStyle);
    }
    if (!await _columnExists('app_settings', 'nav_hide_on_scroll')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.navHideOnScroll,
      );
    }
    await customStatement(
      "UPDATE app_settings SET mini_player_style = CASE mini_player_style "
      "WHEN 'docked' THEN 'floating' WHEN 'dockedCompact' THEN 'compact' "
      "ELSE mini_player_style END "
      "WHERE mini_player_style IN ('docked', 'dockedCompact')",
    );
  }

  /// Notifications settings: one `muted_notices` column; the default mutes
  /// only Download Complete for everyone. Re-running changes nothing.
  Future<void> from130To131(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'muted_notices')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.mutedNotices);
    }
  }

  /// Show Remote Results (`show_remote_search_results`, default on) and the
  /// per-server `remote_catalogue_seen` flag. Re-running changes nothing.
  Future<void> from131To132(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'show_remote_search_results')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.showRemoteSearchResults,
      );
    }
    if (!await _columnExists('server_config', 'remote_catalogue_seen')) {
      await migrator.addColumn(
        serverConfigTable,
        serverConfigTable.remoteCatalogueSeen,
      );
    }
  }

  /// Waveform seek bar settings (#1359). Re-running changes nothing.
  Future<void> from132To133(Migrator migrator) async {
    for (final (name, column) in [
      ('waveform_seek_bar', appSettingsTable.waveformSeekBar),
      ('waveform_style', appSettingsTable.waveformStyle),
      ('waveform_show_handle', appSettingsTable.waveformShowHandle),
      ('waveform_stored_off_wifi', appSettingsTable.waveformStoredOffWifi),
      ('waveform_desktop_bar', appSettingsTable.waveformDesktopBar),
    ]) {
      if (!await _columnExists('app_settings', name)) {
        await migrator.addColumn(appSettingsTable, column);
      }
    }
  }

  /// Player Separation and Floating Nav Labels (#1325): two `app_settings`
  /// columns, no backfill (the default is the upgrade value). Re-running
  /// changes nothing.
  Future<void> from133To134(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'player_separation')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.playerSeparation,
      );
    }
    if (!await _columnExists('app_settings', 'floating_nav_labels')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.floatingNavLabels,
      );
    }
  }

  /// White is the default control colour (#1374). The stored value cannot tell
  /// "never chose" from "chose Accent", so every stored `accent` flips to
  /// `white` once; people who want Accent switch back. Runs once per upgrade,
  /// so a later choice of Accent is not touched again.
  Future<void> from134To135(Migrator migrator) => customStatement(
    "UPDATE app_settings SET control_color = 'white' "
    "WHERE control_color = 'accent'",
  );

  /// Full Cover, Card Effect and Push Status Bar Down (#1380): three
  /// `app_settings` columns, no backfill (the default is the upgrade value).
  /// Re-running changes nothing.
  Future<void> from135To136(Migrator migrator) async {
    for (final (name, column) in [
      ('now_playing_full_cover', appSettingsTable.nowPlayingFullCover),
      ('now_playing_card_effect', appSettingsTable.nowPlayingCardEffect),
      ('now_playing_push_status_bar', appSettingsTable.nowPlayingPushStatusBar),
    ]) {
      if (!await _columnExists('app_settings', name)) {
        await migrator.addColumn(appSettingsTable, column);
      }
    }
  }

  /// Nav Bar Style x Labels (#1418): the three styles become Floating or
  /// Docked plus a label mode. Capsule keeps its label mode; Slim becomes
  /// Docked with Labels and Icon Only becomes Docked with Icon Only. Unknown
  /// values are left as they are (the reader falls back); re-running changes
  /// nothing, as no rewritten value matches again.
  Future<void> from136To137(Migrator migrator) async {
    await customStatement(
      "UPDATE app_settings SET nav_bar_style = 'floating' "
      "WHERE nav_bar_style = 'capsule'",
    );
    await customStatement(
      "UPDATE app_settings SET nav_bar_style = 'docked', "
      "floating_nav_labels = 'labels' WHERE nav_bar_style = 'slim'",
    );
    await customStatement(
      "UPDATE app_settings SET nav_bar_style = 'docked', "
      "floating_nav_labels = 'icons' WHERE nav_bar_style = 'iconOnly'",
    );
  }

  /// Lyric line while seeking (#1422): one `app_settings` column, no backfill
  /// (the default, on, is the upgrade value). Re-running changes nothing.
  Future<void> from137To138(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'lyric_while_seeking')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.lyricWhileSeeking,
      );
    }
  }

  /// Lyrics follow seeking: one `app_settings` column, no backfill (the
  /// default, on, is the upgrade value). Re-running changes nothing.
  Future<void> from138To139(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'lyric_follow_seeking')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.lyricFollowSeeking,
      );
    }
  }

  /// Moved album and artist evidence (#1454): one new, empty table, and the
  /// largest song count of each album, starting at the current one.
  // Released 1.5.5 databases already carry these: keep this shape and its checks.
  Future<void> from139To140(Migrator migrator) async {
    if (!await _tableExists('parent_moves')) {
      await migrator.createTable(parentMoveTable);
    }
    if (!await _columnExists('albums', 'max_song_count')) {
      await migrator.addColumn(albumsTable, albumsTable.maxSongCount);
      await customStatement('UPDATE albums SET max_song_count = song_count');
    }
  }

  /// Large Seek Time: one `app_settings` column, no backfill (the default,
  /// on, is the upgrade value). Re-running changes nothing.
  Future<void> from140To141(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'large_seek_time')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.largeSeekTime,
      );
    }
  }

  /// The Android Auto layout: one nullable `app_settings` column, no backfill
  /// (null is the default tree). Re-running changes nothing.
  Future<void> from141To142(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'android_auto_layout')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.androidAutoLayout,
      );
    }
  }

  /// Identity columns on the server row. Re-running changes nothing. A
  /// statement that throws here means the app never opens: extra rows are
  /// marked removed, not deleted (a delete cascades into review entries and
  /// aliases), and an address without a usable fingerprint gets none. Plain SQL
  /// for the rows, so later columns cannot change this step.
  Future<void> from142To143(Migrator migrator) async {
    for (final (name, column) in [
      ('source_type', serverConfigTable.sourceType),
      ('id_key', serverConfigTable.idKey),
      ('fingerprint', serverConfigTable.fingerprint),
      ('source_data', serverConfigTable.sourceData),
      ('removed_at', serverConfigTable.removedAt),
      ('sort_order', serverConfigTable.sortOrder),
    ]) {
      if (!await _columnExists('server_config', name)) {
        await migrator.addColumn(serverConfigTable, column);
      }
    }

    // Only one row may stay unkeyed: the signed-in one, else the oldest.
    final unkeyed = await customSelect(
      "SELECT id FROM server_config WHERE id_key = '' "
      'ORDER BY is_authenticated DESC, id',
    ).get();
    final random = Random.secure();
    for (final row in unkeyed.skip(1)) {
      await customStatement(
        'UPDATE server_config SET id_key = ?, is_authenticated = 0, '
        'removed_at = ? WHERE id = ?',
        [
          newIdKey(random),
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
          row.read<int>('id'),
        ],
      );
    }

    final unmarked = await customSelect(
      'SELECT id, url, username, id_key FROM server_config '
      "WHERE fingerprint IS NULL AND url <> '' AND removed_at IS NULL "
      'ORDER BY id',
    ).get();
    for (final row in unmarked) {
      final String fingerprint;
      try {
        fingerprint = accountFingerprintFor(
          row.read<String>('url'),
          row.read<String>('username'),
        );
      } on Object catch (error) {
        // The type only: the message would repeat the address.
        AppLogger.warning('No account fingerprint: ${error.runtimeType}.');
        continue;
      }
      await customStatement(
        'UPDATE server_config SET fingerprint = ? WHERE id = ?',
        [
          await serverDao.freeFingerprint(
            fingerprint,
            row.read<String>('id_key'),
          ),
          row.read<int>('id'),
        ],
      );
    }
  }

  /// Library rows and server playlists say which server they came from. Only
  /// null values are filled, from the unkeyed profile. Without a server row
  /// they stay null until a sign-in claims them.
  Future<void> from143To144(Migrator migrator) async {
    for (final (name, table, column)
        in <(String, TableInfo<Table, Object?>, GeneratedColumn<Object>)>[
          ('songs', songsTable, songsTable.serverId),
          ('albums', albumsTable, albumsTable.serverId),
          ('artists', artistsTable, artistsTable.serverId),
          ('playlists', playlistsTable, playlistsTable.serverId),
        ]) {
      if (!await _columnExists(name, 'server_id')) {
        await migrator.addColumn(table, column);
      }
    }
    final unkeyed = await customSelect(
      "SELECT id FROM server_config WHERE id_key = ''",
    ).getSingleOrNull();
    if (unkeyed != null) {
      await serverDao.claimOwnerlessRows(unkeyed.read<int>('id'));
    }
  }

  /// Every artist of a song. Columns only: the sync model '60' resync fills
  /// them. A file from 1.5.6 (schema 122) already has both.
  Future<void> from144To145(Migrator migrator) async {
    if (!await _columnExists('songs', 'artists')) {
      await migrator.addColumn(songsTable, songsTable.artists);
    }
    if (!await _columnExists('library_sync_candidate_songs', 'artists')) {
      await migrator.addColumn(
        librarySyncCandidateSongsTable,
        librarySyncCandidateSongsTable.artists,
      );
    }
  }

  /// Search ranking by Deezer popularity (`deezer.searchRanking`) is on by
  /// default, but it sends what you type in Search to Deezer. A profile that
  /// already had Deezer off, or Online services off, starts with it off too,
  /// so an update never begins sending searches for someone who opted out of
  /// Deezer. Data only; damaged JSON is left as it is (readers ignore it) and
  /// re-running changes nothing.
  Future<void> from109To110(Migrator migrator) async {
    final row = await customSelect(
      'SELECT disabled_integrations, external_integrations_enabled '
      'FROM app_settings WHERE id = 1',
    ).getSingleOrNull();
    if (row == null) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(row.read<String>('disabled_integrations'));
    } on FormatException {
      return;
    }
    if (decoded is! List) return;
    final keys = decoded.whereType<String>().toSet();
    final deezerOff =
        keys.contains(IntegrationService.deezer.key) ||
        !row.read<bool>('external_integrations_enabled');
    if (!deezerOff || !keys.add(IntegrationFeature.deezerSearchRanking.key)) {
      return;
    }
    await customStatement(
      'UPDATE app_settings SET disabled_integrations = ? WHERE id = 1',
      <Object>[encodeDisabledIntegrationKeys(keys)],
    );
  }

  /// The narrow sidebar became the default and 'comfortable' became the
  /// optional Large one, so profiles still on the old default move to the new
  /// default once. A user who picks Large afterwards keeps it (the schema
  /// version is the completion marker).
  Future<void> from108To109(Migrator migrator) async {
    await customStatement(
      "UPDATE app_settings SET desktop_navbar_style = 'compact' "
      "WHERE desktop_navbar_style = 'comfortable'",
    );
  }

  Future<void> from106To107(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'prefetch_next_on_mobile_data')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.prefetchNextOnMobileData,
      );
    }
  }

  Future<void> from105To106(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'fast_seeking_enabled')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.fastSeekingEnabled,
      );
    }
  }

  Future<void> from104To105(Migrator migrator) async {
    if (!await _columnExists('external_lyrics_cache', 'instrumental')) {
      await migrator.addColumn(
        externalLyricsCacheTable,
        externalLyricsCacheTable.instrumental,
      );
    }
  }

  Future<void> from103To104(Migrator migrator) async {
    for (final column in [playlistsTable.isLocal, playlistsTable.readOnly]) {
      if (!await _columnExists('playlists', column.name)) {
        await migrator.addColumn(playlistsTable, column);
      }
    }
    if (!await _columnExists('app_settings', 'playlist_create_on_server')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.playlistCreateOnServer,
      );
    }
    if (!await _tableExists('local_radio_stations')) {
      await migrator.createTable(localRadioStationsTable);
    }
    // The AudioMuse client is retired and its settings reset is gone: clear
    // its stored server and key once, so no stale credential stays behind.
    if (await _columnExists('app_settings', 'audio_muse_api_key')) {
      await customStatement(
        'UPDATE app_settings SET audio_muse_server_url = NULL, '
        'audio_muse_api_key = NULL, audio_muse_enabled = 0',
      );
    }
  }

  Future<void> from102To103(Migrator migrator) async {
    for (final column in [
      downloadQueueTable.failureReason,
      downloadQueueTable.failureDetail,
      downloadQueueTable.finishJournal,
    ]) {
      if (!await _columnExists('download_queue', column.name)) {
        await migrator.addColumn(downloadQueueTable, column);
      }
    }
  }

  Future<void> from93To94(Migrator _) async {
    if (await _tableExists('song_identity_aliases')) {
      // Song readers used the legacy table, so its targets take precedence.
      await customStatement(
        "DELETE FROM entity_identity_aliases WHERE entity_type = 'song' "
        'AND old_id IN (SELECT old_song_id FROM song_identity_aliases)',
      );
      await customStatement(
        'INSERT INTO entity_identity_aliases '
        '(entity_type, old_id, new_id, match_reason, matched_at, server_id) '
        "SELECT 'song', old_song_id, canonical_song_id, match_reason, matched_at, NULL "
        'FROM song_identity_aliases',
      );
    }
    await customStatement(
      'DELETE FROM entity_identity_aliases WHERE id NOT IN ( '
      'SELECT MAX(id) FROM entity_identity_aliases GROUP BY entity_type, old_id)',
    );
    await customStatement(
      "UPDATE entity_identity_aliases SET server_id = NULL WHERE entity_type = 'song'",
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_entity_identity_aliases_kind_old '
      'ON entity_identity_aliases(entity_type, old_id)',
    );
    await customStatement('DROP TABLE IF EXISTS song_identity_aliases');
  }

  Future<void> from92To93(Migrator migrator) async {
    await customStatement('DROP TABLE IF EXISTS library_sync_provider_profile');
    await customStatement('DROP TABLE IF EXISTS library_sync_repair_session');
  }

  Future<void> from98To99(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'flat_areas')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.flatAreas);
    }
    if (!await _columnExists('app_settings', 'album_art_colored_shade')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.albumArtColoredShade,
      );
    }
  }

  Future<void> from99To100(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'album_art_shade')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.albumArtShade,
      );
      // Preserve enabled cover colour without overwriting later shade choices.
      await customStatement(
        'UPDATE app_settings SET album_art_shade = 1 '
        'WHERE album_art_colored_shade = 1',
      );
    }
  }

  Future<void> from100To101(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'color_vividness')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.colorVividness,
      );
    }
    if (!await _columnExists('app_settings', 'surface_depth_light')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.surfaceDepthLight,
      );
    }
    if (!await _columnExists('app_settings', 'surface_depth_dark')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.surfaceDepthDark,
      );
    }
    if (!await _columnExists('app_settings', 'surface_tint_light')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.surfaceTintLight,
      );
    }
    if (!await _columnExists('app_settings', 'surface_tint_dark')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.surfaceTintDark,
      );
    }
    if (!await _columnExists('app_settings', 'control_color')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.controlColor);
    }
    if (!await _columnExists('app_settings', 'appearance_looks')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.appearanceLooks,
      );
    }
    if (!await _columnExists('app_settings', 'selected_appearance_look_id')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.selectedAppearanceLookId,
      );
    }
  }

  /// Re-runs the guarded 101 step. Development builds published 101 before
  /// Tint and Controls joined it, so those installs report 101 but lack
  /// `surface_tint_light`, `surface_tint_dark` and `control_color`; the column
  /// guards skip everything already present.
  Future<void> from101To102(Migrator migrator) => from100To101(migrator);

  Future<void> _noMigration(Migrator _) async {}

  /// Adds the appearance and setup columns in one guarded upgrade.
  ///
  /// Colour-style development builds reached 93–97 with these columns but
  /// without the sync steps 93 and 94, so those idempotent steps run again and
  /// the column guards skip anything already added.
  Future<void> from97To98(Migrator migrator) async {
    await from92To93(migrator);
    await from93To94(migrator);
    if (!await _columnExists('app_settings', 'color_style')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.colorStyle);
    }
    if (!await _columnExists('app_settings', 'oled_for_auto')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.oledForAuto);
    }
    if (!await _columnExists('app_settings', 'night_schedule_enabled')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.nightScheduleEnabled,
      );
    }
    if (!await _columnExists('app_settings', 'night_schedule_start_minutes')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.nightScheduleStartMinutes,
      );
    }
    if (!await _columnExists('app_settings', 'night_schedule_end_minutes')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.nightScheduleEndMinutes,
      );
    }
    if (!await _columnExists('app_settings', 'flat_surfaces')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.flatSurfaces);
    }
    if (!await _columnExists('app_settings', 'setup_highlights_seen_release')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.setupHighlightsSeenRelease,
      );
    }
    if (!await _columnExists('app_settings', 'setup_card_dismissed_release')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.setupCardDismissedRelease,
      );
    }
    if (!await _columnExists('app_settings', 'now_playing_background')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.nowPlayingBackground,
      );
      await customStatement("""
        UPDATE app_settings
        SET now_playing_background = CASE
          WHEN art_tinted_now_playing = 1 THEN 'tinted' ELSE 'plain' END
      """);
    }
    if (!await _columnExists('app_settings', 'corner_style')) {
      await migrator.addColumn(appSettingsTable, appSettingsTable.cornerStyle);
    }
    if (!await _columnExists('app_settings', 'setup_highlights_seen')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.setupHighlightsSeen,
      );
    }
  }

  /// Clears LRCLIB lyrics selected before edition-aware matching.
  ///
  /// The schema version is the durable marker: newly fetched lyrics and
  /// server lyrics survive subsequent opens and upgrades.
  Future<void> from91To92(Migrator migrator) async {
    await customStatement(
      'DELETE FROM external_lyrics_cache WHERE source IN '
      "('lrclibSynced', 'lrclibPlain', 'lrclib_synced', 'lrclib_plain')",
    );
  }

  /// Adds the external-integration policy: the "Online services" master
  /// switch, the JSON set of disabled services and features, and the one-time
  /// notice flag. The four features that already have a column keep it, so
  /// nothing else moves. An install that scrobbles nothing to ListenBrainz
  /// but holds a valid token turns ListenBrainz feedback off, which keeps
  /// today's coupling of feedback to the scrobbling switch.
  Future<void> from90To91(Migrator migrator) async {
    for (final column in <GeneratedColumn<Object>>[
      appSettingsTable.externalIntegrationsEnabled,
      appSettingsTable.disabledIntegrations,
      appSettingsTable.integrationsNoticeDismissed,
    ]) {
      if (!await _columnExists('app_settings', column.name)) {
        await migrator.addColumn(appSettingsTable, column);
      }
    }
    await customStatement(
      'UPDATE app_settings SET disabled_integrations = '
      "'[\"listenbrainz.feedback\"]' "
      'WHERE listen_brainz_scrobbling_enabled = 0 '
      'AND listen_brainz_token_valid = 1 '
      "AND disabled_integrations = '[]'",
    );
  }

  /// Adds the download preferences: the saved download quality, the
  /// one-time "always download in this quality?" prompt flag, the number of
  /// concurrent downloads, and the global pause. The prompt flag starts false
  /// for every existing install, so each user is asked once.
  Future<void> from89To90(Migrator migrator) async {
    for (final column in <GeneratedColumn<Object>>[
      appSettingsTable.downloadQualityMode,
      appSettingsTable.downloadMaxBitRate,
      appSettingsTable.downloadFormat,
      appSettingsTable.downloadQualityPrompted,
      appSettingsTable.maxConcurrentDownloads,
      appSettingsTable.downloadsPaused,
    ]) {
      if (!await _columnExists('app_settings', column.name)) {
        await migrator.addColumn(appSettingsTable, column);
      }
    }
  }

  /// Records each saved queue row's unshuffled position, so a shuffled
  /// queue restores in the order it was playing and can still be
  /// unshuffled. Existing rows stay null: they were saved in unshuffled
  /// order.
  Future<void> from87To88(Migrator migrator) async {
    if (!await _columnExists(
      'play_queue_items',
      playQueueItemsTable.originalOrder.name,
    )) {
      await migrator.addColumn(
        playQueueItemsTable,
        playQueueItemsTable.originalOrder,
      );
    }
  }

  /// Adds track-matching keys to the derived search index and the derived
  /// album artist index. Both are lazily maintained derived data, so there is
  /// no blocking backfill: existing search rows count as stale until their
  /// keys are written.
  Future<void> from86To87(Migrator migrator) async {
    for (final column in <GeneratedColumn<Object>>[
      songSearchTextTable.matchTitle,
      songSearchTextTable.matchArtist,
      songSearchTextTable.matchAlbum,
    ]) {
      if (!await _columnExists('song_search_text', column.name)) {
        await migrator.addColumn(songSearchTextTable, column);
      }
    }
    if (!await _tableExists('album_artist_index')) {
      await migrator.createTable(albumArtistIndexTable);
    }
  }

  /// Genres are not a Navis concept (product decision 2026-09-30). Drops the
  /// unused genre cache and genre columns, and purges durable genre sync work
  /// so no retired target can be resumed or keep the sync backlog non-empty.
  ///
  /// This step was briefly numbered 87 on a development branch, so a database
  /// from that branch reports version 87 without the track-matching keys (87)
  /// and the saved shuffle order (88). Both steps are idempotent; repeating
  /// them here repairs such a database.
  Future<void> from88To89(Migrator migrator) async {
    await from86To87(migrator);
    await from87To88(migrator);
    await customStatement('DROP TABLE IF EXISTS genres');
    for (final (table, column) in const [
      ('albums', 'genre'),
      ('library_sync_candidate_albums', 'genre'),
      ('library_sync_state', 'last_genres_synced_at'),
    ]) {
      if (await _columnExists(table, column)) {
        await customStatement('ALTER TABLE $table DROP COLUMN $column');
      }
    }
    if (await _tableExists('library_sync_work')) {
      await customStatement(
        "DELETE FROM library_sync_work WHERE entity_id = '@genres'",
      );
    }
    // Run requests store the target-kind enum index; 6 was always the retired
    // genres target and no longer decodes. Dependent attempt and outcome rows
    // are removed explicitly rather than relying on foreign-key enforcement.
    if (await _tableExists('library_sync_run_request')) {
      const retired =
          'SELECT id FROM library_sync_run_request WHERE target_kind = 6';
      await customStatement(
        'DELETE FROM library_sync_run_outcome WHERE request_id IN ($retired)',
      );
      await customStatement(
        'DELETE FROM library_sync_run_attempt WHERE request_id IN ($retired)',
      );
      await customStatement(
        'DELETE FROM library_sync_run_request WHERE target_kind = 6',
      );
    }
  }

  /// Adds the lazily maintained local-search index. Rows are derived data, so
  /// there is no blocking backfill: searches normalize and store stale rows.
  Future<void> from85To86(Migrator migrator) async {
    if (!await _tableExists('song_search_text')) {
      await migrator.createTable(songSearchTextTable);
    }
  }

  Future<void> from84To85(Migrator migrator) async {
    if (!await _columnExists('eq_state', 'workspaces_json')) {
      await migrator.addColumn(eqStateTable, eqStateTable.workspacesJson);
    }
    final rows = await customSelect(
      'SELECT id, configuration_json, selected_preset_id, origin_preset_id FROM eq_state WHERE workspaces_json IS NULL',
    ).get();
    for (final row in rows) {
      final raw = row.readNullable<String>('configuration_json');
      if (raw == null) continue;
      try {
        final curve = jsonDecode(raw) as Map<String, dynamic>;
        final mode = curve['mode'] as String;
        final identity =
            row.readNullable<String>('selected_preset_id') ??
            row.readNullable<String>('origin_preset_id') ??
            'custom';
        await customStatement(
          'UPDATE eq_state SET workspaces_json = ? WHERE id = ?',
          [
            jsonEncode({
              identity: {
                'mode': mode,
                'curves': {mode: curve},
              },
            }),
            row.read<int>('id'),
          ],
        );
      } on FormatException {
        // Retain damaged legacy JSON for repository recovery reporting.
      } on TypeError {
        // Retain malformed legacy shapes as well as malformed JSON.
      }
    }
  }

  Future<void> from83To84(Migrator migrator) async {
    if (!await _tableExists('eq_presets')) {
      await migrator.createTable(eqPresetsTable);
    }
    if (!await _tableExists('eq_state')) {
      await migrator.createTable(eqStateTable);
    }
    final hasLegacy = await _columnExists('app_settings', 'equalizer_enabled');
    var affected = false;
    if (hasLegacy) {
      final row = await customSelect(
        'SELECT equalizer_enabled, loudness_enabled, equalizer_band_gains '
        'FROM app_settings WHERE id = 1',
      ).getSingleOrNull();
      affected =
          row != null &&
          (row.read<int>('equalizer_enabled') != 0 ||
              row.read<int>('loudness_enabled') != 0 ||
              (row.readNullable<String>('equalizer_band_gains')?.isNotEmpty ??
                  false));
    }
    await into(eqStateTable).insert(
      EqStateTableCompanion.insert(
        id: const Value(1),
        legacyResetNotice: Value(affected),
      ),
      mode: InsertMode.insertOrIgnore,
    );
    // SQLite shipped by sqlite3 3.x supports DROP COLUMN. Keeping this narrow
    // preserves raw compatibility columns outside the generated Drift table.
    for (final column in [
      'equalizer_enabled',
      'equalizer_band_gains',
      'loudness_enabled',
      'loudness_target_gain_db',
    ]) {
      if (await _columnExists('app_settings', column)) {
        await customStatement('ALTER TABLE app_settings DROP COLUMN $column');
      }
    }
  }

  Future<void> from82To83(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'lock_pitch_to_speed')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.lockPitchToSpeed,
      );
    }
  }

  Future<void> from81To82(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'playback_pitch_semitones')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.playbackPitchSemitones,
      );
    }
    if (!await _columnExists('app_settings', 'playback_presets')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.playbackPresets,
      );
    }
    if (!await _columnExists('app_settings', 'selected_playback_preset_id')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.selectedPlaybackPresetId,
      );
    }
  }

  Future<void> from80To81(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'grid_artwork_size')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.gridArtworkSize,
      );
      await customStatement(
        'UPDATE app_settings SET grid_artwork_size = CASE '
        "WHEN album_grid_density IN (1, 2) THEN 'large' "
        "WHEN album_grid_density = 3 THEN 'medium' "
        "WHEN album_grid_density IN (4, 5) THEN 'small' ELSE 'auto' END;",
      );
    }
    if (!await _columnExists(
      'app_settings',
      'home_recommendations_auto_advance',
    )) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.homeRecommendationsAutoAdvance,
      );
    }
  }

  /// Adds scan observation, typed availability, recovery review, typed
  /// aliases, MusicBrainz identity metadata, and artwork revisions.
  Future<void> from78To79(Migrator migrator) async {
    if (!await _tableExists('library_scan_observation')) {
      await migrator.createTable(libraryScanObservationTable);
    }
    if (!await _tableExists('library_recovery_review')) {
      await migrator.createTable(libraryRecoveryReviewTable);
    }
    if (!await _tableExists('entity_identity_aliases')) {
      await migrator.createTable(entityIdentityAliasTable);
    }
    if (!await _columnExists('songs', 'cover_art_revision')) {
      await migrator.addColumn(songsTable, songsTable.coverArtRevision);
    }
    if (!await _columnExists('songs', 'album_mbid')) {
      await migrator.addColumn(songsTable, songsTable.albumMbid);
    }
    if (!await _columnExists('songs', 'artist_mbid')) {
      await migrator.addColumn(songsTable, songsTable.artistMbid);
    }
    if (!await _columnExists('songs', 'catalog_availability')) {
      await migrator.addColumn(songsTable, songsTable.catalogAvailability);
    }
    if (!await _columnExists('albums', 'cover_art_revision')) {
      await migrator.addColumn(albumsTable, albumsTable.coverArtRevision);
    }
    if (!await _columnExists('albums', 'release_mbid')) {
      await migrator.addColumn(albumsTable, albumsTable.releaseMbid);
    }
    if (!await _columnExists('albums', 'catalog_availability')) {
      await migrator.addColumn(albumsTable, albumsTable.catalogAvailability);
    }
    if (!await _columnExists('artists', 'cover_art_revision')) {
      await migrator.addColumn(artistsTable, artistsTable.coverArtRevision);
    }
    if (!await _columnExists('artists', 'artist_mbid')) {
      await migrator.addColumn(artistsTable, artistsTable.artistMbid);
    }
    if (!await _columnExists('artists', 'catalog_availability')) {
      await migrator.addColumn(artistsTable, artistsTable.catalogAvailability);
    }
    // Existing local-only rows keep their serverDeletedAt marker and local
    // download semantics; typed availability mirrors the same evidence.
    await customStatement(
      "UPDATE songs SET catalog_availability = 'confirmedMissing' "
      'WHERE server_deleted_at IS NOT NULL;',
    );
    // Copy legacy songs with a null profile to preserve cross-profile resolution.
    if (await _tableExists('song_identity_aliases')) {
      await customStatement('''
      INSERT OR IGNORE INTO entity_identity_aliases
        (server_id, entity_type, old_id, new_id, match_reason, matched_at)
      SELECT NULL, 'song', old_song_id, canonical_song_id, match_reason, matched_at
      FROM song_identity_aliases;
    ''');
    }
  }

  /// Adds MusicBrainz release/artist identifiers to the candidate staging
  /// tables so OpenSubsonic stable IDs survive promotion into the committed
  /// catalog rows, enabling album/artist relinking.
  Future<void> from79To80(Migrator migrator) async {
    if (!await _columnExists('library_sync_candidate_albums', 'release_mbid')) {
      await migrator.addColumn(
        librarySyncCandidateAlbumsTable,
        librarySyncCandidateAlbumsTable.releaseMbid,
      );
    }
    if (!await _columnExists('library_sync_candidate_artists', 'artist_mbid')) {
      await migrator.addColumn(
        librarySyncCandidateArtistsTable,
        librarySyncCandidateArtistsTable.artistMbid,
      );
    }
  }

  Future<void> from77To78(Migrator migrator) async {
    if (!await _columnExists(
      'library_sync_state',
      'initial_catalog_usable_at',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.initialCatalogUsableAt,
      );
    }
  }

  Future<void> from76To77(Migrator migrator) async {
    if (!await _columnExists('library_sync_run_attempt', 'telemetry_json')) {
      await migrator.addColumn(
        librarySyncRunAttemptTable,
        librarySyncRunAttemptTable.telemetryJson,
      );
    }
  }

  Future<void> from75To76(Migrator migrator) async {
    await customStatement(
      'CREATE TEMP TABLE playlist_membership_v75 AS SELECT * FROM playlist_songs',
    );
    await migrator.deleteTable('playlist_songs');
    await migrator.createTable(playlistSongsTable);
    // Legacy rows can share a sort index. Preserve every row in a stable order.
    await customStatement(
      'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
      'SELECT playlist_id, song_id, ROW_NUMBER() OVER ( '
      'PARTITION BY playlist_id ORDER BY sort_order, song_id) - 1 FROM playlist_membership_v75',
    );
    await customStatement('DROP TABLE playlist_membership_v75');
    if (!await _tableExists('annotation_dispatch_lease')) {
      await migrator.createTable(annotationDispatchLeaseTable);
    }
  }

  Future<void> from74To75(Migrator migrator) async {
    if (!await _columnExists('albums', 'songs_verified_at')) {
      await migrator.addColumn(albumsTable, albumsTable.songsVerifiedAt);
    }
  }

  Future<void> from73To74(Migrator migrator) async {
    for (final column in [
      starSyncQueueTable.operation,
      starSyncQueueTable.attemptCount,
      starSyncQueueTable.notBefore,
      starSyncQueueTable.lastErrorType,
    ]) {
      if (!await _columnExists('star_sync_queue', column.$name)) {
        await migrator.addColumn(starSyncQueueTable, column);
      }
    }
  }

  /// Repairs legacy remote-prefixed rows that were written before source
  /// provenance was persisted reliably. Without this pass they look local to
  /// Home and album-list queries despite being remote-only releases.
  Future<void> from72To73(Migrator migrator) async {
    for (final table in <String>['artists', 'albums', 'songs']) {
      await customStatement('''
        UPDATE $table
        SET is_external = 1,
            is_provisional = 1
        WHERE is_external = 0
          AND (
            lower(id) LIKE 'ext-%'
            OR lower(id) LIKE 'remote-%'
            OR lower(id) LIKE 'pl-deezer-%'
          );
      ''');
    }
  }

  /// Persists server-authoritative Recently Added order through a hidden
  /// full-catalog candidate before its atomic promotion.
  Future<void> from71To72(Migrator migrator) async {
    if (!await _columnExists(
      'library_sync_candidate_albums',
      'recently_added_rank',
    )) {
      await migrator.addColumn(
        librarySyncCandidateAlbumsTable,
        librarySyncCandidateAlbumsTable.recentlyAddedRank,
      );
    }
  }

  /// Adds the typed sync-lifecycle store alongside the legacy work rows.
  ///
  /// The current executor continues to mirror legacy work during the first
  /// compatibility release, so an app rollback never needs to reverse a
  /// schema migration or reconstruct a catalog from diagnostics.
  Future<void> from70To71(Migrator migrator) async {
    if (!await _tableExists('library_sync_run_request')) {
      await migrator.createTable(librarySyncRunRequestTable);
    }
    if (!await _tableExists('library_sync_run_attempt')) {
      await migrator.createTable(librarySyncRunAttemptTable);
    }
    if (!await _tableExists('library_sync_run_outcome')) {
      await migrator.createTable(librarySyncRunOutcomeTable);
    }
  }

  Future<void> from69To70(Migrator migrator) async {
    if (!await _columnExists('albums', 'recently_added_rank')) {
      await migrator.addColumn(albumsTable, albumsTable.recentlyAddedRank);
    }
  }

  Future<void> from68To69(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'onboarding_version')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.onboardingVersion,
      );
    }
    // This release intentionally makes album and liked-page queue expansion
    // the default for every local profile, not only new installations.
    await customStatement('''
      UPDATE app_settings
      SET album_queue_enabled = 1, liked_queue_enabled = 1;
    ''');
  }

  Future<void> from67To68(Migrator migrator) async {
    if (!await _columnExists(
      'app_settings',
      'custom_download_folder_storage_kind',
    )) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.customDownloadFolderStorageKind,
      );
    }
  }

  Future<void> from66To67(Migrator migrator) async {
    if (!await _columnExists('cached_tracks', 'storage_kind')) {
      await migrator.addColumn(
        cachedTracksTable,
        cachedTracksTable.storageKind,
      );
    }
  }

  /// Adds the durable marker without marking an upgraded profile as current.
  /// A missing row is therefore the explicit legacy-cache upgrade signal.
  Future<void> from65To66(Migrator migrator) async {
    if (!await _tableExists('cache_system_state')) {
      await migrator.createTable(cacheSystemStateTable);
    }
  }

  Future<void> from64To65(Migrator migrator) async {
    if (!await _tableExists('library_sync_execution_lease')) {
      await migrator.createTable(librarySyncExecutionLeaseTable);
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_background_sync_enabled',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidBackgroundSyncEnabled,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_schedule_reconciled_at',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidScheduleReconciledAt,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_requested_interval_minutes',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidRequestedIntervalMinutes,
      );
    }
    if (!await _columnExists('library_sync_state', 'android_work_id')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkId,
      );
    }
    if (!await _columnExists('library_sync_state', 'android_work_state')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkState,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_work_attempt_count',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkAttemptCount,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_worker_started_at',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkerStartedAt,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_worker_completed_at',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkerCompletedAt,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_worker_duration_ms',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkerDurationMs,
      );
    }
    if (!await _columnExists('library_sync_state', 'android_worker_result')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkerResult,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'android_worker_stop_reason',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.androidWorkerStopReason,
      );
    }
  }

  Future<void> from63To64(Migrator migrator) async {
    if (!await _tableExists('library_sync_operation_ledger')) {
      await migrator.createTable(librarySyncOperationLedgerTable);
    }
  }

  Future<void> from62To63(Migrator migrator) async {
    if (!await _columnExists('library_sync_state', 'next_automatic_check_at')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.nextAutomaticCheckAt,
      );
    }
  }

  Future<void> from61To62(Migrator migrator) async {
    if (!await _tableExists('starred_absence_candidates')) {
      await migrator.createTable(starredAbsenceCandidatesTable);
    }
  }

  Future<void> from60To61(Migrator migrator) async {
    if (!await _columnExists('server_config', 'is_authenticated')) {
      await migrator.addColumn(
        serverConfigTable,
        serverConfigTable.isAuthenticated,
      );
    }
    await customStatement(
      'UPDATE server_config SET is_authenticated = 1 '
      'WHERE is_authenticated IS NULL',
    );
  }

  Future<void> from59To60(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'desktop_playback_volume')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.desktopPlaybackVolume,
      );
    }
    if (!await _columnExists('app_settings', 'desktop_last_audible_volume')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.desktopLastAudibleVolume,
      );
    }
  }

  Future<void> from58To59(Migrator migrator) async {
    if (!await _columnExists('artists', 'is_external')) {
      await migrator.addColumn(artistsTable, artistsTable.isExternal);
    }
    if (!await _columnExists('albums', 'is_external')) {
      await migrator.addColumn(albumsTable, albumsTable.isExternal);
    }
    if (!await _columnExists('songs', 'is_external')) {
      await migrator.addColumn(songsTable, songsTable.isExternal);
    }

    for (final table in <String>['artists', 'albums', 'songs']) {
      await customStatement('''
        UPDATE $table
        SET is_external = 1,
            is_provisional = 1
        WHERE lower(id) LIKE 'ext-%'
           OR lower(id) LIKE 'remote-%'
           OR lower(id) LIKE 'pl-deezer-%';
      ''');
    }
  }

  Future<void> from45To46(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'last_fm_scrobbling_enabled')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.lastFmScrobblingEnabled,
      );
    }
    if (!await _columnExists('app_settings', 'last_fm_session_connected')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.lastFmSessionConnected,
      );
    }
    if (!await _columnExists(
      'app_settings',
      'listen_brainz_scrobbling_enabled',
    )) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.listenBrainzScrobblingEnabled,
      );
    }
    if (!await _columnExists('app_settings', 'listen_brainz_token_valid')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.listenBrainzTokenValid,
      );
    }
    if (!await _columnExists('app_settings', 'custom_voyage_servers')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.customVoyageServers,
      );
    }
    await _rebuildScrobbleQueueForProviders();
  }

  Future<void> from46To47(Migrator migrator) async {
    if (!await _tableExists('network_usage_events')) {
      await migrator.createTable(networkUsageTable);
    }
  }

  Future<void> from47To48(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'listen_brainz_user_name')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.listenBrainzUserName,
      );
    }
  }

  Future<void> from48To49(Migrator migrator) async {
    if (!await _columnExists('songs', 'recording_mbid')) {
      await migrator.addColumn(songsTable, songsTable.recordingMbid);
    }
    if (!await _tableExists('listenbrainz_feedback_queue')) {
      await migrator.createTable(listenBrainzFeedbackQueueTable);
    }
  }

  Future<void> from49To50(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'library_page_order')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.libraryPageOrder,
      );
    }
  }

  Future<void> from50To51(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'show_albums_page')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.showAlbumsPage,
      );
    }
  }

  Future<void> from51To52(Migrator migrator) async {
    if (!await _tableExists('listenbrainz_weekly_cache')) {
      await migrator.createTable(listenBrainzWeeklyCacheTable);
    }
  }

  Future<void> from52To53(Migrator _) async {
    await _clearRetiredGroupListeningSettings();
  }

  Future<void> from53To54(Migrator migrator) async {
    if (!await _columnExists('artists', 'is_provisional')) {
      await migrator.addColumn(artistsTable, artistsTable.isProvisional);
    }
    if (!await _columnExists('albums', 'is_provisional')) {
      await migrator.addColumn(albumsTable, albumsTable.isProvisional);
    }
    if (!await _columnExists('songs', 'is_provisional')) {
      await migrator.addColumn(songsTable, songsTable.isProvisional);
    }
    if (!await _tableExists('song_identity_aliases')) {
      await customStatement(
        'CREATE TABLE song_identity_aliases ( '
        'old_song_id TEXT NOT NULL PRIMARY KEY, canonical_song_id TEXT NOT NULL, '
        'match_reason TEXT NOT NULL, matched_at INTEGER NOT NULL)',
      );
    }
  }

  Future<void> from54To55(Migrator migrator) async {
    if (!await _columnExists('artists', 'catalog_generation')) {
      await migrator.addColumn(artistsTable, artistsTable.catalogGeneration);
    }
    if (!await _columnExists('albums', 'catalog_generation')) {
      await migrator.addColumn(albumsTable, albumsTable.catalogGeneration);
    }
    if (!await _columnExists('songs', 'catalog_generation')) {
      await migrator.addColumn(songsTable, songsTable.catalogGeneration);
    }
    if (!await _columnExists('network_usage_events', 'operation')) {
      await migrator.addColumn(networkUsageTable, networkUsageTable.operation);
    }
    if (!await _tableExists('library_sync_state')) {
      await migrator.createTable(librarySyncStateTable);
    }
    if (!await _tableExists('library_sync_work')) {
      await migrator.createTable(librarySyncWorkTable);
    }
    await _importLegacyLibrarySyncState();
    await customStatement(
      'UPDATE artists SET catalog_generation = 1 '
      'WHERE is_provisional = 0 AND '
      '(catalog_generation IS NULL OR catalog_generation = 0)',
    );
    await customStatement(
      'UPDATE albums SET catalog_generation = 1 '
      'WHERE is_provisional = 0 AND '
      '(catalog_generation IS NULL OR catalog_generation = 0)',
    );
    await customStatement(
      'UPDATE songs SET catalog_generation = 1 '
      'WHERE is_provisional = 0 AND '
      '(catalog_generation IS NULL OR catalog_generation = 0)',
    );
    await customStatement(
      'UPDATE library_sync_state SET current_generation = 1 '
      'WHERE last_catalog_synced_at IS NOT NULL AND current_generation = 0',
    );
  }

  Future<void> from55To56(Migrator migrator) async {
    if (!await _columnExists('library_sync_state', 'candidate_generation')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.candidateGeneration,
      );
    }
    if (!await _columnExists('library_sync_state', 'candidate_status')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.candidateStatus,
      );
    }
    if (!await _columnExists('library_sync_state', 'candidate_started_at')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.candidateStartedAt,
      );
    }
    if (!await _columnExists(
      'library_sync_state',
      'candidate_carried_forward_count',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.candidateCarriedForwardCount,
      );
    }
    if (!await _columnExists('library_sync_state', 'last_apply_duration_ms')) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.lastApplyDurationMs,
      );
    }
    if (!await _tableExists('library_sync_candidate_artists')) {
      await migrator.createTable(librarySyncCandidateArtistsTable);
    }
    if (!await _tableExists('library_sync_candidate_albums')) {
      await migrator.createTable(librarySyncCandidateAlbumsTable);
    }
    if (!await _tableExists('library_sync_candidate_songs')) {
      await migrator.createTable(librarySyncCandidateSongsTable);
    }
    if (!await _tableExists('library_sync_local_mutations')) {
      await migrator.createTable(librarySyncLocalMutationsTable);
    }
  }

  Future<void> from56To57(Migrator migrator) async {
    if (!await _columnExists(
      'library_sync_state',
      'last_promotion_diagnostics_json',
    )) {
      await migrator.addColumn(
        librarySyncStateTable,
        librarySyncStateTable.lastPromotionDiagnosticsJson,
      );
    }
    if (!await _columnExists('library_sync_candidate_artists', 'apply_state')) {
      await migrator.addColumn(
        librarySyncCandidateArtistsTable,
        librarySyncCandidateArtistsTable.applyState,
      );
    }
    if (!await _columnExists('library_sync_candidate_albums', 'apply_state')) {
      await migrator.addColumn(
        librarySyncCandidateAlbumsTable,
        librarySyncCandidateAlbumsTable.applyState,
      );
    }
    if (!await _columnExists('library_sync_candidate_songs', 'apply_state')) {
      await migrator.addColumn(
        librarySyncCandidateSongsTable,
        librarySyncCandidateSongsTable.applyState,
      );
    }
  }

  Future<void> from57To58(Migrator migrator) async {
    if (!await _columnExists(
      'app_settings',
      'background_sync_unmetered_only',
    )) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.backgroundSyncUnmeteredOnly,
      );
    }
    if (!await _columnExists('library_sync_work', 'work_class')) {
      await migrator.addColumn(
        librarySyncWorkTable,
        librarySyncWorkTable.workClass,
      );
    }
  }

  Future<void> _importLegacyLibrarySyncState() async {
    if (!await _tableExists('server_config') ||
        !await _tableExists('library_sync_state')) {
      return;
    }
    // An interrupted development-era migration can leave the later-added
    // is_authenticated column nullable. Read only the v54 fields needed here;
    // v61 normalizes that column before the app consumes server records.
    final servers =
        await (selectOnly(serverConfigTable)..addColumns(<Expression<Object>>[
              serverConfigTable.id,
              serverConfigTable.capabilities,
              serverConfigTable.lastSynced,
            ]))
            .get();
    for (final server in servers) {
      final serverId = server.read(serverConfigTable.id)!;
      final navis = _readLegacyNavisCapabilities(
        server.read(serverConfigTable.capabilities),
      );
      final lastSynced = server.read(serverConfigTable.lastSynced);
      final cursor = _parseSyncDate(navis['libraryIndexesCursor']);
      final unsupportedAt = _parseSyncDate(
        navis['libraryIndexesUnsupportedAt'],
      );
      final bulkQuery = _legacyString(navis['bulkSongSearchWildcardQuery']);
      await into(librarySyncStateTable).insert(
        LibrarySyncStateTableCompanion.insert(
          serverId: Value(serverId),
          conditionalIndexesMode: Value(
            unsupportedAt != null
                ? 'unsupported'
                : cursor != null
                ? 'reliable'
                : 'unknown',
          ),
          bulkSearchMode: Value(bulkQuery == null ? 'unknown' : 'supported'),
          bulkSearchQuery: Value(bulkQuery),
          catalogCursor: Value(cursor),
          catalogFingerprint: Value(
            _legacyString(navis['libraryIndexesFingerprint']),
          ),
          lastCheckedAt: Value(lastSynced),
          lastCatalogSyncedAt: Value(lastSynced),
          lastAuxiliarySyncedAt: Value(
            _parseSyncDate(navis['auxiliarySyncLastSyncedAt']),
          ),
          lastAuditAt: Value(_parseSyncDate(navis['libraryHealthCheckedAt'])),
          auditOffset: Value(_legacyInt(navis['libraryPendingIndexesOffset'])),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
  }

  String? _legacyString(Object? value) {
    if (value is! String) {
      return null;
    }
    final normalized = value.trim();
    return normalized.isEmpty ? null : normalized;
  }

  int _legacyInt(Object? value) {
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value) ?? 0;
    }
    return 0;
  }

  Map<String, Object?> _readLegacyNavisCapabilities(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const <String, Object?>{};
    }
    try {
      final root = jsonDecode(raw);
      if (root is! Map<String, dynamic>) {
        return const <String, Object?>{};
      }
      final navis = root['navis'];
      return navis is Map<String, dynamic> ? navis : const <String, Object?>{};
    } on FormatException {
      return const <String, Object?>{};
    }
  }

  DateTime? _parseSyncDate(Object? raw) {
    if (raw is! String || raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw);
  }

  Future<void> _clearRetiredGroupListeningSettings() async {
    if (!await _tableExists('app_settings')) {
      return;
    }
    await _ensureGroupListeningColumns();
    if (!await _columnExists('app_settings', 'custom_voyage_servers')) {
      await customStatement('''
        ALTER TABLE app_settings
        ADD COLUMN custom_voyage_servers TEXT;
      ''');
    }
    await customStatement('''
      UPDATE app_settings
      SET group_listening_enabled = 0,
          voyage_server_url = NULL,
          voyage_display_name = NULL,
          voyage_device_label = NULL,
          voyage_auto_follow_host = 1,
          custom_voyage_servers = NULL;
    ''');
  }

  Future<void> _rebuildScrobbleQueueForProviders() async {
    if (!await _tableExists('scrobble_queue')) {
      return;
    }

    await customStatement('DROP TABLE IF EXISTS scrobble_queue_v46;');
    await customStatement('''
CREATE TABLE scrobble_queue_v46 (
  id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
  song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE,
  provider TEXT NOT NULL DEFAULT 'subsonic',
  submission INTEGER NOT NULL CHECK (submission IN (0, 1)),
  track_title TEXT NULL,
  artist_name TEXT NULL,
  album_name TEXT NULL,
  duration_seconds INTEGER NULL,
  created_at INTEGER NOT NULL,
  next_attempt_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  expires_at INTEGER NOT NULL,
  session_key TEXT NOT NULL,
  last_error TEXT NULL,
  UNIQUE (song_id, provider, submission, session_key)
);
''');
    await customStatement('''
INSERT OR IGNORE INTO scrobble_queue_v46 (
  id,
  song_id,
  provider,
  submission,
  created_at,
  next_attempt_at,
  attempts,
  expires_at,
  session_key,
  last_error
)
SELECT
  id,
  song_id,
  'subsonic',
  submission,
  created_at,
  next_attempt_at,
  attempts,
  expires_at,
  session_key,
  last_error
FROM scrobble_queue;
''');
    await customStatement('DROP TABLE scrobble_queue;');
    await customStatement(
      'ALTER TABLE scrobble_queue_v46 RENAME TO scrobble_queue;',
    );
  }

  Future<void> from43To44(Migrator migrator) async {
    if (!await _columnExists(
      'app_settings',
      'custom_download_folder_enabled',
    )) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.customDownloadFolderEnabled,
      );
    }
    if (!await _columnExists('app_settings', 'custom_download_folder_path')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.customDownloadFolderPath,
      );
    }
  }

  Future<void> from44To45(Migrator migrator) async {
    if (!await _columnExists('app_settings', 'cached_playback_first')) {
      await migrator.addColumn(
        appSettingsTable,
        appSettingsTable.cachedPlaybackFirst,
      );
    }
  }

  Future<void> _ensureGroupListeningColumns() async {
    if (!await _columnExists('app_settings', 'group_listening_enabled')) {
      await customStatement('''
        ALTER TABLE app_settings
        ADD COLUMN group_listening_enabled INTEGER NOT NULL DEFAULT 0;
      ''');
    }
    if (!await _columnExists('app_settings', 'voyage_server_url')) {
      await customStatement('''
        ALTER TABLE app_settings
        ADD COLUMN voyage_server_url TEXT;
      ''');
    }
    if (!await _columnExists('app_settings', 'voyage_display_name')) {
      await customStatement('''
        ALTER TABLE app_settings
        ADD COLUMN voyage_display_name TEXT;
      ''');
    }
    if (!await _columnExists('app_settings', 'voyage_device_label')) {
      await customStatement('''
        ALTER TABLE app_settings
        ADD COLUMN voyage_device_label TEXT;
      ''');
    }
    if (!await _columnExists('app_settings', 'voyage_auto_follow_host')) {
      await customStatement('''
        ALTER TABLE app_settings
        ADD COLUMN voyage_auto_follow_host INTEGER NOT NULL DEFAULT 1;
      ''');
    }
  }

  Future<void> _ensureAppSettingsDefaults() {
    return into(appSettingsTable).insert(
      AppSettingsTableCompanion.insert(
        id: Value(AppSettingsDao.primarySettingsId),
        wifiMaxBitRate: const Value(null),
        wifiFormat: const Value(null),
        cellularMaxBitRate: const Value(AppSettingsDao.defaultCellularBitRate),
        cellularFormat: const Value(AppSettingsDao.defaultCellularFormat),
        cachedPlaybackFirst: const Value(false),
        scrobbleEnabled: const Value(true),
        gaplessEnabled: const Value(true),
        skipSilenceEnabled: const Value(false),
        showAlbumsPage: const Value(true),
        showRadioPage: const Value(true),
        showPlaylistsPage: const Value(true),
        showArtistsPage: const Value(true),
        showLikedPage: const Value(true),
        showGenresPage: const Value(true),
        libraryPageOrder: const Value(null),
        rollingCacheBudgetMb: const Value(
          AppSettingsDao.defaultRollingCacheBudgetMb,
        ),
        wifiOnlyDownloads: const Value(true),
        autoDownloadStarredOnWifi: const Value(false),
        customDownloadFolderEnabled: const Value(false),
        customDownloadFolderPath: const Value(null),
        useLrclib: const Value(true),
        themeMode: const Value('dark'),
        colorStyle: const Value('neutral'),
        oledForAuto: const Value(false),
        nightScheduleEnabled: const Value(false),
        nightScheduleStartMinutes: const Value(
          NightSchedule.defaultStartMinutes,
        ),
        nightScheduleEndMinutes: const Value(NightSchedule.defaultEndMinutes),
        autoThemeSource: const Value(AutoThemeSource.device),
        autoDarkStartMinutes: const Value(
          AutoThemeSource.defaultDarkStartMinutes,
        ),
        autoDarkEndMinutes: const Value(AutoThemeSource.defaultDarkEndMinutes),
        autoLooksEnabled: const Value(false),
        autoLightLookId: const Value(null),
        autoDarkLookId: const Value(null),
        autoLooksAppliedMode: const Value(null),
        flatSurfaces: const Value(false),
        flatAreas: const Value(7),
        colorVividness: const Value(0),
        surfaceDepthLight: const Value(0),
        surfaceDepthDark: const Value(0),
        appearanceLooks: const Value('[]'),
        selectedAppearanceLookId: const Value(null),
        albumArtShade: const Value(false),
        albumArtColoredShade: const Value(false),
        colorSchemeSeed: const Value(null),
        onboardingVersion: const Value(0),
        setupHighlightsSeenRelease: const Value(null),
        setupCardDismissedRelease: const Value(null),
        albumQueueEnabled: const Value(true),
        likedQueueEnabled: const Value(true),
        matchFlowEnabled: const Value(false),
        // Only applies when this creates the row (insertOrIgnore). A profile
        // upgraded from older schemas keeps a SQL default of 'off', and the
        // column's own default stays 'track' (changing it is a schema change).
        replayGainMode: const Value('smart'),
        replayGainLoudness: const Value('normal'),
        // Explicit: an upgraded profile's SQL default stays 'accent' (#1374).
        controlColor: const Value('white'),
        updatedAt: DateTime.now(),
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<void> _createIndexes() async {
    // One unkeyed profile, one row per account. NULL fingerprints don't count.
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_server_config_id_key '
      'ON server_config(id_key);',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_server_config_fingerprint '
      'ON server_config(fingerprint);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_artists_name ON artists(name);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_artists_provisional ON artists(is_provisional, name);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_artists_catalog_generation ON artists(catalog_generation, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_albums_artist_year ON albums(artist_id, year);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_albums_year_name ON albums(year DESC, name ASC, id ASC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_albums_artist_name_sort ON albums(artist_name ASC, name ASC, id ASC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_albums_songs_hydrated ON albums(songs_hydrated, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_albums_provisional ON albums(is_provisional, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_albums_catalog_generation ON albums(catalog_generation, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_songs_album_track ON songs(album_id, track);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_songs_created_at ON songs(created_at DESC, id ASC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_songs_server_deleted_at ON songs(server_deleted_at, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_songs_provisional ON songs(is_provisional, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_songs_catalog_generation ON songs(catalog_generation, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_playlist_songs_order ON playlist_songs(playlist_id, sort_order);',
    );
    // Reverse lookups by song. These are also the child side of cascading
    // foreign keys, so without them every song delete scans the table.
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_playlist_songs_song ON playlist_songs(song_id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_play_queue_items_song ON play_queue_items(song_id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_songs_artist ON songs(artist_id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_song_genre_index_key '
      'ON song_genre_index(genre_key, song_id);',
    );
    // Exact lookups on the derived search index: track-matching title and
    // artist keys, and title-then-artist prefixes for downloads-folder
    // matching.
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_song_search_text_match_title '
      'ON song_search_text(match_title);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_song_search_text_match_artist '
      'ON song_search_text(match_artist);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_song_search_text_search '
      'ON song_search_text(search_text);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_songs_starred ON songs(starred) WHERE starred IS NOT NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_play_queue_items_order ON play_queue_items(queue_id, sort_order);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_match_flow_songs_order ON match_flow_songs(flow_id, sort_order);',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_match_flow_unique_master ON match_flow_songs(song_id) WHERE sort_order = 0;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_scrobble_queue_due ON scrobble_queue(next_attempt_at, expires_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_network_usage_occurred_at ON network_usage_events(occurred_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_network_usage_category_network ON network_usage_events(category, network_type);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_network_usage_operation ON network_usage_events(operation, occurred_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_listenbrainz_weekly_cache_fetched_at ON listenbrainz_weekly_cache(fetched_at);',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_entity_identity_aliases_kind_old '
      'ON entity_identity_aliases(entity_type, old_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_library_sync_work_due ON library_sync_work(server_id, status, not_before, priority);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_library_sync_run_request_active '
      'ON library_sync_run_request(server_id, status, coalescing_key, updated_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_library_sync_run_attempt_request '
      'ON library_sync_run_attempt(request_id, status, started_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_library_sync_run_outcome_completed '
      'ON library_sync_run_outcome(completed_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_library_sync_candidate_albums_pending '
      'ON library_sync_candidate_albums( '
      'server_id, generation, songs_hydrated, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_library_sync_candidate_songs_album '
      'ON library_sync_candidate_songs( '
      'server_id, generation, album_id, id);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS '
      'idx_library_sync_candidate_artists_unclassified '
      'ON library_sync_candidate_artists( '
      'server_id, generation, id) WHERE apply_state IS NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS '
      'idx_library_sync_candidate_albums_unclassified '
      'ON library_sync_candidate_albums( '
      'server_id, generation, id) WHERE apply_state IS NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS '
      'idx_library_sync_candidate_songs_unclassified '
      'ON library_sync_candidate_songs( '
      'server_id, generation, id) WHERE apply_state IS NULL;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_library_sync_local_mutations_entity '
      'ON library_sync_local_mutations(entity_type, entity_id, created_at);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_parent_moves_song '
      'ON parent_moves(song_id);',
    );
    // Only the parents with a row awake are ever read.
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_parent_moves_awake '
      'ON parent_moves(parent_type, old_id) WHERE settled = 0;',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_starred_absence_candidates_server '
      'ON starred_absence_candidates(server_id, entity_type, last_observed_at);',
    );
  }

  /// Low-priority maintenance run after startup: refresh bounded planner
  /// statistics and the local-search index. Safe to call repeatedly.
  Future<void> runDeferredMaintenance() async {
    await customStatement('PRAGMA analysis_limit = 400');
    await customStatement('PRAGMA optimize');
    await libraryDao.scheduleSongSearchIndexRefresh();
    await libraryDao.refreshAlbumArtistIndex();
  }

  Future<bool> _tableExists(String tableName) async {
    final rows = await customSelect(
      'SELECT 1 AS value FROM sqlite_master '
      "WHERE type = 'table' AND name = ? LIMIT 1;",
      variables: <Variable<Object>>[Variable<String>(tableName)],
    ).get();
    return rows.isNotEmpty;
  }

  Future<bool> _columnExists(String tableName, String columnName) async {
    final rows = await customSelect("PRAGMA table_info('$tableName');").get();
    for (final row in rows) {
      if (row.read<String>('name') == columnName) {
        return true;
      }
    }
    return false;
  }
}

/// Registers `navis_fold(text)`: the lowercased, accent-folded form the
/// local artist and album search matches on (same fold as the song search).
/// NULL in, NULL out. Every connection that runs those searches needs it.
void registerSearchFoldFunction(Database database) {
  database.createFunction(
    functionName: 'navis_fold',
    argumentCount: const AllowedArgumentCount(1),
    deterministic: true,
    function: (args) {
      final value = args[0];
      return value is String ? foldSearchLetters(value.toLowerCase()) : null;
    },
  );
}

void _configureNativeDatabase(Database database, Duration busyLimit) {
  registerSearchFoldFunction(database);
  database.execute('PRAGMA foreign_keys = ON');
  database.execute('PRAGMA journal_mode = WAL');
  // Not PRAGMA busy_timeout: SQLite's own wait sleeps with nanosleep, which the
  // Dart profiler's SIGPROF cuts short in debug and profile builds (it gave up
  // within ~30 ms), and the pragma would replace this handler. Dart's sleep
  // resumes after signals; this runs on Drift's database isolate, never the UI.
  final busy = Stopwatch();
  database.busyHandler = (count) {
    if (count == 0) busy.reset();
    busy.start();
    if (busy.elapsed >= busyLimit) return false;
    sleep(const Duration(milliseconds: 10));
    return true;
  };
  // WAL with synchronous=NORMAL is corruption-safe; only the last commits can
  // be lost on an OS crash or power loss, never on an app kill. It avoids an
  // fsync on every commit.
  database.execute('PRAGMA synchronous = NORMAL');
  // 8 MiB page cache per connection (the default is 2 MiB) for a catalog of
  // tens of thousands of rows, sorts in memory, and a bounded WAL file after
  // large catalog promotions.
  database.execute('PRAGMA cache_size = -8192');
  database.execute('PRAGMA temp_store = MEMORY');
  database.execute('PRAGMA journal_size_limit = 67108864');
}

// Top level, so the closure sends nothing but the path. An isolate, because a
// killed app leaves a `-wal` to recover.
Future<int?> _readVersionInIsolate(String path) =>
    Isolate.run(() => readSchemaVersion(File(path)));

/// Drift caches an opening or migration failure on its executor for good
/// (`DelegatedDatabase._migrationError`, `LazyDatabase._openDelegate`). A lock
/// timeout is transient: discard that executor and open a fresh connection, a
/// bounded number of times. A corruption error (11/26) is retried once more,
/// then the file is checked: proven damage is recorded in `<db>.damage` and
/// blocks the executor. Other errors keep today's behaviour.
class _ReopeningExecutor extends QueryExecutor {
  new(
    this._resolveFile,
    this._busyLimit, {
    this.checkFile = checkDatabaseFile,
    this.cooldown = const Duration(minutes: 10),
    this.renameFile,
  }) {
    _delegate = LazyDatabase(_opener);
  }

  static const _attempts = 3;
  final Future<File> Function() _resolveFile;
  final Duration _busyLimit;
  final Future<DamageVerdict> Function(File) checkFile;

  /// After a `clean` or `unknown` verdict no new check starts for this long.
  final Duration cooldown;

  /// Test seam of the set-aside renames.
  final Future<void> Function(File source, String destination)? renameFile;
  late QueryExecutor _delegate;
  Future<void>? _repair;

  /// True only while a repair probes its fresh database: the one-shot bypass
  /// of the marker block.
  bool _repairing = false;
  Future<bool>? _opening;
  bool _closed = false;
  bool _launchChecked = false;

  /// Set by the first successful open; the damage marker is read only before.
  bool _opened = false;
  Future<DamageVerdict>? _checking;
  DateTime? _coolUntil;

  /// Resolved once: every reopen, damage check and marker uses this file, so
  /// a later legacy-location move can never redirect them.
  Future<File>? _fileFuture;

  /// Non-null while proven damage blocks this executor.
  final damage = ValueNotifier<DatabaseDamage?>(null);

  /// True once the file proved to come from a newer Navis, for good.
  final newer = ValueNotifier<bool>(false);

  Future<File> _resolve() => _fileFuture ??= () async {
    try {
      return await _resolveFile();
    } on Object {
      _fileFuture = null; // a failed resolve is retried, as before
      rethrow;
    }
  }();

  Future<QueryExecutor> _opener() async =>
      NavisDatabase._openFileConnection(await _resolve(), _busyLimit);

  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  // Concurrent queries share one open (and its retries); later calls re-check.
  // Statements inside beforeOpen/onUpgrade run on Drift's before-open executor
  // and never re-enter this, so the shared future cannot wait on itself.
  @override
  Future<bool> ensureOpen(QueryExecutorUser user) {
    // A closed executor must not silently open a fresh connection.
    if (_closed) return Future.error(StateError('database closed'));
    return _opening ??= _open(user).whenComplete(() => _opening = null);
  }

  Future<bool> _open(QueryExecutorUser user) async {
    if (newer.value) throw const DatabaseNewerException();
    final file = await _resolve();
    // Before the marker check and Drift, which both open the file to write.
    // Never while damage blocks: a query would open the file a repair renames.
    if (!_repairing && !_opened && damage.value == null) {
      final version = await _readVersionInIsolate(file.path);
      // Closed while reading: a closed executor must not open.
      if (_closed) throw StateError('database closed');
      if (NavisDatabase.isNewerSchema(version)) {
        newer.value = true;
        throw const DatabaseNewerException();
      }
    }
    if (!_repairing) {
      if (damage.value case final confirmed?) {
        throw DatabaseDamagedException(confirmed);
      }
    }
    // Read only until the first successful open: later damage sets
    // `damage.value` (checked above) itself, so a statement never stats the
    // marker.
    final marker = _repairing || _opened ? null : readDamageMarker(file);
    if (marker != null) {
      // A started repair never re-verifies: the next Repair tap resumes it.
      if (marker.setAside != null) {
        damage.value = marker;
        throw DatabaseDamagedException(marker);
      }
      if (!file.existsSync()) {
        // The user renamed or deleted the damaged file. A fresh database
        // opens, and it does not know the downloads on disk: hand over to
        // re-adoption as a repair does (artwork is not pruned), then
        // drop the marker.
        await readoptMarkerFile(file).writeAsString('', flush: true);
        await _dropMarker(file).catchError((Object _) {});
        AppLogger.info('Database damage marker dropped: file is missing');
      } else if (!_launchChecked) {
        // Launch re-verify, once: the fault may have been transient.
        _launchChecked = true;
        switch (await checkFile(file)) {
          case DamageVerdict.damaged:
            damage.value = marker;
            throw DatabaseDamagedException(marker);
          case DamageVerdict.clean:
            await _dropMarker(file).catchError((Object _) {});
            AppLogger.info('Database damage marker dropped: file is clean');
          case DamageVerdict.unknown:
            break;
        }
      }
    }
    for (var attempt = 1; ; attempt++) {
      final executor = _delegate;
      try {
        final opened = await executor.ensureOpen(user);
        _opened = true;
        if (attempt > 1) {
          AppLogger.startup(
            StartupEvent.databaseOpen,
            attempt: attempt,
            outcome: StartupOutcome.success,
          );
        }
        return opened;
      } on Object catch (error) {
        var cause = error;
        while (cause is DriftRemoteException) {
          cause = cause.remoteCause;
        }
        // From `onUpgrade`, wrapped by Drift's isolate.
        if (cause is DatabaseNewerException) {
          newer.value = true;
          throw const DatabaseNewerException();
        }
        final corrupt = isDatabaseCorruption(error);
        if (!corrupt && !isDatabaseLockTimeout(error)) rethrow;
        // Replaced before any rethrow: the next query anywhere opens afresh.
        _delegate = LazyDatabase(_opener);
        // ponytail: per-isolate write chain, rows can race the app engine.
        AppLogger.startup(
          StartupEvent.databaseOpen,
          attempt: attempt,
          outcome: StartupOutcome.failure,
          failureType: StartupFailure.storage,
        );
        // Only closes connections (and their isolates); never touches the file.
        await executor.close().catchError((Object _) {});
        if (corrupt && attempt >= 2) {
          // Second corruption error: only a file check can condemn the file.
          await confirmDamage(stage: 'open', error: error, force: true);
          if (damage.value case final confirmed?) {
            throw DatabaseDamagedException(confirmed);
          }
          rethrow;
        }
        if (attempt >= _attempts) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
        if (_closed) rethrow;
      }
    }
  }

  /// The one confirm path of the open retry, the statement interceptor and
  /// Repair Library. At most one check runs at a time; after a `clean` or
  /// `unknown` verdict no new one starts for [cooldown] (unless [force]).
  /// A `damaged` verdict records the marker, blocks this executor and closes
  /// its delegate, so this process keeps no handle on the file.
  Future<DamageVerdict> confirmDamage({
    String stage = 'query',
    String? statement,
    Object? error,
    bool force = false,
  }) {
    // The check opens the file to write.
    if (newer.value) return Future.value(DamageVerdict.unknown);
    if (damage.value != null) return Future.value(DamageVerdict.damaged);
    final running = _checking;
    if (running != null) return running;
    final cool = _coolUntil;
    if (!force && cool != null && DateTime.now().isBefore(cool)) {
      return Future.value(DamageVerdict.unknown);
    }
    return _checking = _confirm(
      stage,
      statement,
      error,
    ).whenComplete(() => _checking = null);
  }

  Future<DamageVerdict> _confirm(
    String stage,
    String? statement,
    Object? error,
  ) async {
    final file = await _resolve();
    final verdict = await checkFile(file);
    if (verdict != DamageVerdict.damaged) {
      _coolUntil = DateTime.now().add(cooldown);
      AppLogger.info(
        'Database check after a corruption error: ${verdict.name}',
      );
      return verdict;
    }
    var cause = error;
    while (cause is DriftRemoteException) {
      cause = cause.remoteCause;
    }
    final record = DatabaseDamage(
      code: cause is SqliteException ? cause.resultCode & 0xff : 0,
      stage: stage,
      statement: statement,
      at: DateTime.now().toUtc(),
    );
    try {
      await writeDamageMarker(file, record);
    } on Object catch (error) {
      // Still blocks this process; the next launch re-detects.
      AppLogger.warning('Database damage marker not written: $error');
    }
    damage.value = record;
    AppLogger.warning('Database damage confirmed: code ${record.code}');
    await _delegate.close().catchError((Object _) {});
    return verdict;
  }

  /// Step 0 of a repair (see [NavisDatabase.reverifyDamage]).
  Future<DamageVerdict> reverify() async {
    if (newer.value) return DamageVerdict.unknown;
    final file = await _resolve();
    final marker = damage.value ?? readDamageMarker(file);
    if (marker == null) return DamageVerdict.clean;
    if (marker.setAside != null) return DamageVerdict.damaged;
    final verdict = await checkFile(file);
    if (verdict == DamageVerdict.clean) {
      await _unblock(file);
      AppLogger.info('Database damage marker dropped: file is clean');
    }
    return verdict;
  }

  /// Drops the marker and clears the block; [replaceDelegate] gives the executor
  /// a new delegate (the old one was closed when the damage was confirmed).
  Future<void> _unblock(File file, {bool replaceDelegate = true}) async {
    if (replaceDelegate && damage.value != null) {
      await _delegate.close().catchError((Object _) {});
      _delegate = LazyDatabase(_opener);
    }
    await _dropMarker(file);
    damage.value = null;
    _coolUntil = null;
  }

  /// A marker that is already gone is the state wanted, not an error.
  Future<void> _dropMarker(File file) => damageMarkerFile(file).delete().then(
    (_) {},
    onError: (Object error) {
      if (error is! PathNotFoundException) throw error;
    },
  );

  Future<void> repair(Future<void> Function() probe) =>
      _repair ??= _runRepair(probe).whenComplete(() => _repair = null);

  Future<void> _runRepair(Future<void> Function() probe) async {
    if (newer.value) throw const DatabaseNewerException();
    final file = await _resolve();
    // The file wins: a failed earlier call recorded its claimed N there.
    final marker = readDamageMarker(file) ?? damage.value;
    if (marker == null) throw StateError('database is not marked damaged');
    // Every pooled connection and its isolate, before any file moves.
    await _delegate.close().catchError((Object _) {});
    final number = await setAsideCorruptDatabase(
      file,
      marker,
      renameFile: renameFile,
    );
    damage.value = marker.withSetAside(number);
    _delegate = LazyDatabase(_opener);
    _repairing = true;
    try {
      await probe();
    } on Object {
      await _delegate.close().catchError((Object _) {});
      _delegate = LazyDatabase(_opener);
      rethrow;
    } finally {
      _repairing = false;
    }
    // Only a fresh database that answered may lift the marker.
    await _unblock(file, replaceDelegate: false);
    AppLogger.info('Database repaired: set aside as .corrupt number $number');
  }

  @override
  QueryExecutor beginExclusive() => _delegate.beginExclusive();

  @override
  TransactionExecutor beginTransaction() => _delegate.beginTransaction();

  @override
  Future<void> runBatched(BatchedStatements statements) =>
      _delegate.runBatched(statements);

  @override
  Future<void> runCustom(String statement, [List<Object?>? args]) =>
      _delegate.runCustom(statement, args);

  @override
  Future<int> runDelete(String statement, List<Object?> args) =>
      _delegate.runDelete(statement, args);

  @override
  Future<int> runInsert(String statement, List<Object?> args) =>
      _delegate.runInsert(statement, args);

  @override
  Future<List<Map<String, Object?>>> runSelect(
    String statement,
    List<Object?> args,
  ) => _delegate.runSelect(statement, args);

  @override
  Future<int> runUpdate(String statement, List<Object?> args) =>
      _delegate.runUpdate(statement, args);

  @override
  Future<void> close() {
    _closed = true;
    return _delegate.close();
  }
}

/// Sync's retry delay after a lock timeout, before the normal backoff applies.
const databaseBusyRetryDelay = Duration(minutes: 1);

/// Whether [error] is SQLite's corruption (11) or not-a-database (26): the
/// only codes that can ever send a user to repair.
bool isDatabaseCorruption(Object error) {
  var cause = error;
  while (cause is DriftRemoteException) {
    cause = cause.remoteCause;
  }
  return cause is SqliteException && isCorruptResultCode(cause.resultCode);
}

/// Reports a corruption error from any statement to [_executor], which
/// confirms it with one deduplicated file check. The caller always gets the
/// original error at once.
class _DatabaseDamageInterceptor extends QueryInterceptor {
  new(this._executor);

  final _ReopeningExecutor _executor;

  Future<T> _watch<T>(String? statement, Future<T> Function() run) async {
    try {
      return await run();
    } on Object catch (error) {
      if (isDatabaseCorruption(error)) {
        // Statement text only, never its arguments.
        final text = statement == null || statement.length <= 200
            ? statement
            : statement.substring(0, 200);
        unawaited(
          _executor
              .confirmDamage(statement: text, error: error)
              .then<void>((_) {}, onError: (Object _) {}),
        );
      }
      rethrow;
    }
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) => _watch('batch', () => executor.runBatched(statements));

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _watch(statement, () => executor.runCustom(statement, args));

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _watch(statement, () => executor.runInsert(statement, args));

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _watch(statement, () => executor.runDelete(statement, args));

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _watch(statement, () => executor.runUpdate(statement, args));

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) => _watch(statement, () => executor.runSelect(statement, args));

  @override
  Future<void> commitTransaction(TransactionExecutor inner) =>
      _watch(null, inner.send);
}

bool isDatabaseLockTimeout(Object error) {
  var cause = error;
  while (cause is DriftRemoteException) {
    cause = cause.remoteCause;
  }
  // SQLITE_BUSY (5) and SQLITE_LOCKED (6), primary codes.
  return cause is SqliteException &&
      (cause.resultCode == 5 || cause.resultCode == 6);
}

/// Routes DAO transactions through the database's single transaction entry point.
mixin NavisDaoTransactions on DatabaseAccessor<NavisDatabase> {
  @override
  Future<T> transaction<T>(
    Future<T> Function() action, {
    bool requireNew = false,
  }) => attachedDatabase.transaction(action, requireNew: requireNew);
}
