import 'dart:io';
import 'dart:async';

import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/library/data/android_background_sync.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart';
import 'package:navis/src/features/player/data/waveform/waveform_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:logger/logger.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/sync_write_fence.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart'
    show serverConfigRepositoryProvider;
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';

import '../../../../helpers/expect_owned.dart';
import '../../../../helpers/test_database.dart';

class _FakeCredentialStore implements SecureCredentialStore {
  String? password;

  @override
  Future<void> clearPassword({String idKey = ''}) async {
    password = null;
  }

  @override
  Future<String?> readPassword({String idKey = ''}) async => password;

  @override
  Future<void> savePassword(String password, {String idKey = ''}) async {
    this.password = password;
  }
}

class _ListenBrainzStore
    extends CloneDiagnosticsExternalScrobbleCredentialStore {
  bool failDelete = false;
  int deletes = 0;
  @override
  Future<void> clearListenBrainzToken() async {
    deletes++;
    if (failDelete) throw StateError('fixture storage failure');
    await super.clearListenBrainzToken();
  }
}

class _CountingRepository extends ServerConfigRepository {
  new(super.database, {required super.credentials, required this.onKeep});
  final void Function() onKeep;

  @override
  Future<void> signOutKeepData({bool Function()? abandoned}) {
    onKeep();
    return super.signOutKeepData(abandoned: abandoned);
  }
}

class _ThrowingKeepRepository extends ServerConfigRepository {
  new(super.database, {required super.credentials});

  @override
  Future<void> signOutKeepData({bool Function()? abandoned}) =>
      throw StateError('keep-data clear failed');
}

class _FailingReset extends ServerDataResetService {
  new({required super.database});

  @override
  Future<void> reset({
    bool fenceSync = false,
    bool Function()? abandoned,
  }) async => throw StateError('reset failed');
}

class _FailingClearStore extends _FakeCredentialStore {
  @override
  Future<void> clearPassword({String idKey = ''}) async =>
      throw StateError('clear failed');
}

class _ArtworkCacheManager extends Fake implements CacheManager {
  new(this.onClear);
  final void Function() onClear;

  @override
  Future<void> emptyCache() async => onClear();
}

class _GatedCacheManager extends RollingCacheManager {
  new({required super.cacheDao});

  /// Completes when the second file is about to be judged; [gate] lets it go.
  final held = Completer<void>();
  final gate = Completer<void>();
  var _asked = 0;

  @override
  Future<bool> mayForget(CachedTracksTableData entry) async {
    if (++_asked == 2) {
      held.complete();
      await gate.future;
    }
    return super.mayForget(entry);
  }
}

class _SlowServerRepository extends ServerConfigRepository {
  new(super.database, {required super.credentials, required this.answer});
  final Future<void> answer;

  /// The next session's server, once [answer] completes.
  @override
  Future<ServerConfigModel?> getActiveServer() async {
    await answer;
    return _otherAccount;
  }
}

class _Reconciler extends Fake implements AndroidBackgroundSyncReconciler {
  var cancels = 0;
  Future<void>? hold;
  bool Function()? abandoned;

  @override
  Future<void> cancelFor(
    ServerConfigModel config, {
    bool Function()? abandoned,
  }) async {
    cancels++;
    this.abandoned = abandoned;
    await hold;
  }
}

class _CastKeys extends Fake implements CastApiKeyController {
  new(this.revoked);
  final Future<void> revoked;
  final calls = <String>[];

  @override
  Future<void> revokeKey(String serverId) {
    calls.add('revoke');
    return revoked;
  }

  @override
  Future<bool> sweepSessionKeys(String serverId) async {
    calls.add('sweep');
    return true;
  }
}

class _SlowReset extends ServerDataResetService {
  new(this.done, {required super.database});
  final Future<void> done;
  bool Function()? abandoned;

  @override
  Future<void> reset({bool fenceSync = false, bool Function()? abandoned}) {
    this.abandoned = abandoned;
    return done;
  }
}

class _Waveforms extends Fake implements WaveformStore {
  var deletes = 0;

  @override
  Future<void> deleteAll() async => deletes++;
}

CachedTracksTableCompanion _cachedTrack(String songId, String path) =>
    CachedTracksTableCompanion.insert(
      songId: songId,
      filePath: path,
      fileSize: 4,
      format: 'mp3',
      lastAccessedAt: DateTime.now(),
      cacheType: CacheType.rolling,
      downloadStatus: DownloadStatus.complete,
    );

void main() {
  group('SignOutService', () {
    late NavisDatabase database;
    late _FakeCredentialStore credentials;
    late ServerConfigRepository repository;
    late SignOutService service;
    late Directory tmpDir;
    var coverClears = 0;
    var systemArtworkClears = 0;
    late ProviderContainer container;

    setUp(() {
      coverClears = 0;
      systemArtworkClears = 0;
      database = createTestDatabase();
      container = ProviderContainer(
        overrides: [
          coverArtCacheManagerProvider.overrideWithValue(
            _ArtworkCacheManager(() => coverClears++),
          ),
          systemArtworkCacheManagerProvider.overrideWithValue(
            _ArtworkCacheManager(() => systemArtworkClears++),
          ),
        ],
      );
      credentials = _FakeCredentialStore();
      repository = ServerConfigRepository(database, credentials: credentials);
      service = SessionLifecycleService(
        credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
        serverConfigRepository: repository,
        database: database,
        clearCoverArt: container.read(clearCoverArtCachesProvider),
      );
      tmpDir = Directory.systemTemp.createTempSync('navis_sign_out_test_');
    });

    tearDown(() async {
      container.dispose();
      await database.close();
      if (tmpDir.existsSync()) {
        tmpDir.deleteSync(recursive: true);
      }
    });

    for (final fails in [false, true]) {
      for (final wipe in [false, true]) {
        test('ListenBrainz cleanup wipe=$wipe deletionFails=$fails', () async {
          final tokenStore = _ListenBrainzStore()..failDelete = fails;
          await tokenStore.saveListenBrainzToken('fixture-token');
          await database.appSettingsDao.updateListenBrainzScrobblingState(
            tokenValid: true,
            enabled: true,
            userName: 'fixture-user',
          );
          service = SessionLifecycleService(
            serverConfigRepository: repository,
            database: database,
            credentials: tokenStore,
          );
          await service.signOut(wipeLocalData: wipe);
          expect(tokenStore.deletes, 1);
          expect(
            await tokenStore.readListenBrainzToken(),
            fails ? 'fixture-token' : null,
          );
          final settings = await database.appSettingsDao.getSettings();
          expect(settings!.listenBrainzTokenValid, isFalse);
          expect(settings.listenBrainzScrobblingEnabled, isFalse);
          expect(settings.listenBrainzUserName, isNull);
          expect(await database.serverDao.getActiveServer(), isNull);
        }, skip: !sqliteAvailable);
      }
    }

    for (final wipe in [false, true]) {
      test('sign out device playlists and stations, wipe=$wipe', () async {
        final cacheFile = File('${tmpDir.path}/device-items.mp3');
        await cacheFile.writeAsString('audio');
        await _seedAuthenticatedData(database, repository, cacheFile.path);
        await database
            .into(database.songsTable)
            .insert(SongsTableCompanion.insert(id: 'kept', title: 'Kept'));
        await database.customStatement(
          "INSERT INTO playlists (id, name, is_local) VALUES ('local:list', 'Device list', 1)",
        );
        await database.customStatement(
          "INSERT INTO playlist_songs VALUES ('local:list', 'kept', 0)",
        );
        await database.customStatement(
          "INSERT INTO local_radio_stations (id, name, stream_url) VALUES ('local:radio', 'Radio', 'https://example.test/live')",
        );
        await database.customStatement(
          "INSERT INTO cast_devices (id, name) VALUES ('uuid:tv', 'TV')",
        );
        await service.signOut(wipeLocalData: wipe);
        // Cast devices describe the LAN, not the account: kept by both forms.
        expect(
          await database.customSelect('SELECT * FROM cast_devices').get(),
          hasLength(1),
        );
        expect(
          await database.select(database.playlistsTable).get(),
          hasLength(wipe ? 0 : 2),
        );
        expect(
          await database.select(database.playlistSongsTable).get(),
          hasLength(wipe ? 0 : 2),
        );
        expect(
          await database
              .customSelect('SELECT * FROM local_radio_stations')
              .get(),
          hasLength(wipe ? 0 : 1),
        );
      }, skip: !sqliteAvailable);
    }

    for (final wipe in [false, true]) {
      test('sign out keeps the Performance Mode rows, wipe=$wipe', () async {
        final dao = database.cacheSystemStateDao;
        await dao.markVersion(2, id: CacheSystemStateDao.performanceModeId);
        await dao.markVersion(11, id: CacheSystemStateDao.performanceTierId);

        await service.signOut(wipeLocalData: wipe);

        expect(
          await dao.getVersion(id: CacheSystemStateDao.performanceModeId),
          2,
        );
        expect(
          await dao.getVersion(id: CacheSystemStateDao.performanceTierId),
          11,
        );
      }, skip: !sqliteAvailable);
    }

    test('credentials-only sign out keeps local data', () async {
      final cacheFile = File('${tmpDir.path}/track.mp3');
      cacheFile.writeAsStringSync('audio');
      await _seedAuthenticatedData(database, repository, cacheFile.path);

      await service.signOut(wipeLocalData: false);
      expect(coverClears, 1);
      expect(systemArtworkClears, 1);

      expect(await database.serverDao.getActiveServer(), isNull);
      expect(await database.serverDao.getRetainedServer(), isNotNull);
      expect(
        (await database.serverDao.getRetainedServer())?.isAuthenticated,
        isFalse,
      );
      expect(credentials.password, isNull);
      expect((await database.select(database.artistsTable).get()).length, 1);
      expect(
        (await database.select(database.cachedTracksTable).get()).length,
        1,
      );
      expect(await database.starSyncDao.getPendingActions(), hasLength(1));
      expect(await database.playQueueDao.watchQueueItems().first, isEmpty);
      expect(await database.select(database.downloadQueueTable).get(), isEmpty);
      expect(await database.scrobbleDao.countEntries(), 1);
      expect(
        await database.listenBrainzFeedbackDao.getDueFeedback(
          now: DateTime.now().add(const Duration(days: 1)),
        ),
        isEmpty,
      );
      expect(
        await database.select(database.librarySyncWorkTable).get(),
        isEmpty,
      );
      expect(cacheFile.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test(
      'server data reset clears typed aliases for every entity kind',
      () async {
        for (final kind in ['song', 'album', 'artist']) {
          await database
              .into(database.entityIdentityAliasTable)
              .insert(
                EntityIdentityAliasTableCompanion.insert(
                  entityType: kind,
                  oldId: 'old',
                  newId: 'new',
                  matchReason: 'metadata',
                  matchedAt: DateTime.now(),
                ),
              );
        }
        await ServerDataResetService(database: database).reset();
        expect(
          await database.select(database.entityIdentityAliasTable).get(),
          isEmpty,
        );
      },
      skip: !sqliteAvailable,
    );

    for (final wipe in [false, true]) {
      test('sign out forgets moved album evidence, wipe=$wipe', () async {
        await database
            .into(database.parentMoveTable)
            .insert(
              ParentMoveTableCompanion.insert(
                parentType: 'album',
                oldId: 'old',
                songId: 'song',
                targetId: 'new',
              ),
            );
        // A wipe also resets the server data; keep that step out of the way so
        // the dedicated clearing step is what this run proves.
        await SessionLifecycleService(
          credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
          serverConfigRepository: repository,
          database: database,
          wipeServerData: (_) async {},
        ).signOut(wipeLocalData: wipe);
        expect(await database.select(database.parentMoveTable).get(), isEmpty);
      }, skip: !sqliteAvailable);
    }

    test('server data reset forgets moved album evidence', () async {
      await database
          .into(database.parentMoveTable)
          .insert(
            ParentMoveTableCompanion.insert(
              parentType: 'album',
              oldId: 'old',
              songId: 'song',
              targetId: 'new',
            ),
          );
      await ServerDataResetService(database: database).reset();
      expect(await database.select(database.parentMoveTable).get(), isEmpty);
    }, skip: !sqliteAvailable);

    test('server data reset leaves no table with library text', () async {
      const text = 'Zebra';
      await database.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(id: 'ar', name: '$text artist'),
      ]);
      await database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'al',
          name: '$text album',
          artistName: const Value('$text artist'),
        ),
      ]);
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'song-1',
          title: '$text song',
          albumId: const Value('al'),
          artistName: const Value('$text artist'),
        ),
      ]);
      await database.libraryDao.refreshSongSearchIndex();
      await database.libraryDao.refreshAlbumArtistIndex();
      final server = await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: 'https://example.test',
              username: 'fixture',
              apiVersion: '1.16.1',
            ),
          );
      await database.librarySyncDao.recordRecoveryReview(
        serverId: server,
        entityType: 'song',
        oldId: 'gone',
        savedTitle: '$text gone',
        savedSubtitle: '$text artist',
        reason: 'ambiguousMatch',
        evidenceGeneration: 1,
        candidateJson: '{"candidateIds":["song-1"]}',
      );

      Future<List<String>> tablesWithText() async => [
        for (final table in database.allTables)
          if ((await database
                  .customSelect('SELECT * FROM "${table.actualTableName}"')
                  .get())
              .any(
                (row) => '${row.data.values}'.toLowerCase().contains(
                  text.toLowerCase(),
                ),
              ))
            table.actualTableName,
      ];
      expect(
        await tablesWithText(),
        containsAll([
          'song_search_text',
          'album_artist_index',
          'library_recovery_review',
        ]),
      );

      await ServerDataResetService(database: database).reset();

      expect(await tablesWithText(), isEmpty);
    }, skip: !sqliteAvailable);

    // Seeds every table of the schema, so a new one that keeps library text
    // fails here until the reset empties it.
    test('server data reset empties every table of library text', () async {
      await database.customStatement('PRAGMA foreign_keys = OFF');
      await database.customStatement('PRAGMA ignore_check_constraints = ON');
      // Enum columns must hold a name the reset can read back.
      String sample(GeneratedColumn column) => switch (column) {
        GeneratedColumnWithTypeConverter(
          converter: EnumNameConverter(:final values),
        ) =>
          "'${values.first.name}'",
        _ => column.type == DriftSqlType.string ? "'Zebra'" : '1',
      };
      for (final table in database.allTables) {
        final columns = table.$columns;
        await database.customStatement(
          'INSERT OR REPLACE INTO "${table.actualTableName}" '
          '(${columns.map((c) => '"${c.name}"').join(', ')}) '
          'VALUES (${columns.map(sample).join(', ')})',
        );
      }

      // As in the app, so a delete takes its cascading rows along.
      await database.customStatement('PRAGMA foreign_keys = ON');

      await ServerDataResetService(database: database).reset();

      final kept = <String>[
        for (final table in database.allTables)
          if ((await database
                  .customSelect('SELECT * FROM "${table.actualTableName}"')
                  .get())
              .any((row) => '${row.data.values}'.contains('Zebra')))
            table.actualTableName,
      ];
      // Kept on purpose, none of it library titles: the account and the
      // person's own settings, and sync bookkeeping by id that goes with the
      // server row. A table that is not listed here must be emptied.
      expect(
        kept,
        unorderedEquals(<String>[
          'server_config',
          'app_settings',
          'eq_presets',
          'eq_state',
          'cast_devices',
          'annotation_dispatch_lease',
          'starred_absence_candidates',
          'library_sync_operation_ledger',
          'library_sync_execution_lease',
          'library_sync_run_request',
          'library_sync_run_attempt',
          'library_scan_observation',
        ]),
      );
    }, skip: !sqliteAvailable);

    test('server data reset empties the genre index', () async {
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'One',
          genres: const Value(['Rock']),
        ),
      ]);
      await database.libraryDao.refreshSongGenreIndex();
      expect(
        await database.select(database.songGenreIndexTable).get(),
        hasLength(1),
      );

      await ServerDataResetService(database: database).reset();

      expect(
        await database.select(database.songGenreIndexTable).get(),
        isEmpty,
      );
    }, skip: !sqliteAvailable);

    test('full wipe clears local data and deletes cached files', () async {
      final cacheFile = File('${tmpDir.path}/track.mp3');
      cacheFile.writeAsStringSync('audio');
      await _seedAuthenticatedData(database, repository, cacheFile.path);
      await expectOwned(database);

      await service.signOut(wipeLocalData: true);
      expect(coverClears, 1);
      expect(systemArtworkClears, 1);

      expect(await database.select(database.serverConfigTable).get(), isEmpty);
      expect(credentials.password, isNull);
      expect(await database.select(database.artistsTable).get(), isEmpty);
      expect(await database.select(database.albumsTable).get(), isEmpty);
      expect(await database.select(database.songsTable).get(), isEmpty);
      expect(await database.select(database.playlistsTable).get(), isEmpty);
      expect(await database.select(database.playlistSongsTable).get(), isEmpty);
      expect(await database.select(database.playHistoryTable).get(), isEmpty);
      expect(
        await database.select(database.recentSearchesTable).get(),
        isEmpty,
      );
      expect(await database.select(database.downloadQueueTable).get(), isEmpty);
      expect(await database.select(database.cachedTracksTable).get(), isEmpty);
      expect(await database.playQueueDao.watchQueueItems().first, isEmpty);
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
      expect(
        await database.select(database.appSettingsTable).get(),
        hasLength(1),
      );
      expect(cacheFile.existsSync(), isFalse);
    }, skip: !sqliteAvailable);

    test('a file cached just before the wipe deletes is deleted too', () async {
      final cacheFile = File('${tmpDir.path}/track.mp3')
        ..writeAsStringSync('audio');
      await _seedAuthenticatedData(database, repository, cacheFile.path);
      final lateFile = File('${tmpDir.path}/late.mp3')
        ..writeAsStringSync('late');

      await ServerDataResetService(database: database).reset(
        // Asked first in the wipe transaction: a download that finishes now.
        abandoned: () {
          unawaited(
            database
                .into(database.cachedTracksTable)
                .insert(_cachedTrack('late', lateFile.path)),
          );
          return false;
        },
      );

      expect(await database.select(database.cachedTracksTable).get(), isEmpty);
      expect(lateFile.existsSync(), isFalse);
    }, skip: !sqliteAvailable);

    test(
      'full wipe keeps files in the user download folder and Android folders',
      () async {
        final navisFile = File('${tmpDir.path}/track.mp3')
          ..writeAsStringSync('audio');
        final userFolder = Directory('${tmpDir.path}/My Music')..createSync();
        final userFile = File('${userFolder.path}/Artist/Song.flac')
          ..createSync(recursive: true)
          ..writeAsStringSync('mine');
        final earlierFile = File('${tmpDir.path}/Old Drive/Song.flac')
          ..createSync(recursive: true);
        final appFile = File('${tmpDir.path}/audio/permanent/Artist/Song.flac')
          ..createSync(recursive: true);
        await _seedAuthenticatedData(database, repository, navisFile.path);
        await database.appSettingsDao.updateCustomDownloadFolderPath(
          userFolder.path,
        );
        await database.appSettingsDao.updateCustomDownloadFolderEnabled(
          enabled: true,
        );
        for (final (songId, path, kind) in <(String, String, String)>[
          ('song-user', userFile.path, 'filesystem'),
          ('song-saf', 'content://tree/music/document/a', 'androidSaf'),
          // Kept from a folder used before, or unplugged when it was left.
          ('song-earlier', earlierFile.path, 'filesystem'),
          ('song-app', appFile.path, 'filesystem'),
        ]) {
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: songId,
              filePath: path,
              storageKind: Value(kind),
              fileSize: 4,
              format: 'flac',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime(2026),
            ),
          );
        }

        service = SessionLifecycleService(
          credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
          serverConfigRepository: repository,
          database: database,
          wipeServerData: (_) => ServerDataResetService(
            database: database,
            cacheManager: RollingCacheManager(
              cacheDao: database.cacheDao,
              readSupportDirectory: () async => tmpDir,
            ),
          ).reset(),
        );
        await service.signOut(wipeLocalData: true);

        expect(navisFile.existsSync(), isFalse);
        expect(userFile.existsSync(), isTrue);
        expect(earlierFile.existsSync(), isTrue);
        expect(appFile.existsSync(), isFalse);
        expect(
          await database.select(database.cachedTracksTable).get(),
          isEmpty,
        );
      },
      skip: !sqliteAvailable,
    );

    group('the list of downloaded files', () {
      late Directory root;
      late File index;

      setUp(() {
        root = Directory('${tmpDir.path}/audio/permanent')
          ..createSync(recursive: true);
        index = File('${root.path}/$permanentDownloadManifestFileName');
      });

      Future<File> download(
        String relativePath, {
        Directory? folder,
        bool cached = false,
      }) async {
        final target = folder ?? root;
        final file = File('${target.path}/$relativePath')
          ..createSync(recursive: true)
          ..writeAsStringSync('audio');
        await PermanentDownloadImportService(
          cacheDao: database.cacheDao,
          libraryDao: database.libraryDao,
          readProfileIdentity: () => 'profile',
        ).recordDownloaded(
          root: target,
          file: file,
          songId: relativePath,
          format: 'flac',
        );
        if (cached) {
          await database.cacheDao.upsertCachedTrack(
            _cachedTrack(relativePath, file.path),
          );
        }
        return file;
      }

      Set<String> rows() {
        final db = sqlite3.open(index.path);
        try {
          return {
            for (final row in db.select(
              'SELECT relative_path FROM download_records',
            ))
              row['relative_path'] as String,
          };
        } finally {
          db.close();
        }
      }

      Future<void> reset([Future<Directory> Function()? readRoot]) =>
          ServerDataResetService(
            database: database,
            cacheManager: RollingCacheManager(
              cacheDao: database.cacheDao,
              readSupportDirectory: () async => tmpDir,
            ),
            readDefaultDownloadRoot: readRoot ?? () async => root,
          ).reset();

      test('goes with the files a wipe deletes', () async {
        final file = await download('Artist/Song.flac', cached: true);

        await reset();

        expect(file.existsSync(), isFalse);
        expect(index.existsSync(), isFalse);
        // The folder is named after the artist.
        expect(root.listSync(), isEmpty);
      }, skip: !sqliteAvailable);

      test('takes the empty folders along, and only those', () async {
        Directory('${root.path}/Artist/Album').createSync(recursive: true);
        File('${root.path}/Other/Stays.flac')
          ..createSync(recursive: true)
          ..writeAsStringSync('audio');
        final mine = Directory('${tmpDir.path}/mine/Album')
          ..createSync(recursive: true);
        if (!Platform.isWindows) {
          Link('${root.path}/Linked').createSync(mine.parent.path);
        }

        await reset();

        expect(Directory('${root.path}/Artist').existsSync(), isFalse);
        expect(File('${root.path}/Other/Stays.flac').existsSync(), isTrue);
        expect(mine.existsSync(), isTrue);
      }, skip: !sqliteAvailable);

      test('keeps the row of a file it may not look at', () async {
        final file = await download('Artist/Song.flac');
        Process.runSync('chmod', ['000', file.parent.path]);
        addTearDown(() => Process.runSync('chmod', ['755', file.parent.path]));

        await reset();

        expect(rows(), {'Artist/Song.flac'});
      }, skip: !sqliteAvailable || Platform.isWindows);

      test('of an earlier sign-out goes without any cached track', () async {
        (await download('Artist/Song.flac')).deleteSync();

        await reset();

        expect(index.existsSync(), isFalse);
      }, skip: !sqliteAvailable);

      test('keeps only the rows of files that stay', () async {
        const gone = 'Zanzibar Artist/Quixotic Nightfall Serenade.flac';
        final removed = await download(gone, cached: true);
        // Written again, as a repeat download is: no old copy may stay.
        await download(gone);
        await download('Other/Stays.flac');
        // An older build's key on Windows, with its separator.
        await download('Old/Kept.flac');
        final db = sqlite3.open(index.path);
        db.execute(
          r"UPDATE download_records SET relative_path = 'Old\Kept.flac' "
          "WHERE relative_path = 'Old/Kept.flac'",
        );
        // A library's worth of rows: pages split, and a split leaves copies
        // that deleting the row does not reach.
        db.execute('BEGIN');
        for (var i = 0; i < 400; i++) {
          db.execute(
            "INSERT INTO download_records VALUES (?, 'id', 'p', 1, 'flac', 1)",
            ['Zanzibar Artist/Quixotic ${i * 151 % 400} of a long title.flac'],
          );
        }
        db
          ..execute('COMMIT')
          ..close();

        await reset();

        expect(removed.existsSync(), isFalse);
        expect(rows(), {'Other/Stays.flac', r'Old\Kept.flac'});
        final bytes = String.fromCharCodes(index.readAsBytesSync());
        expect(bytes, isNot(contains('Quixotic')));
        expect(bytes, isNot(contains('Zanzibar')));
      }, skip: !sqliteAvailable);

      test('in a folder of the user is left as it is', () async {
        final folder = Directory('${tmpDir.path}/My Music')..createSync();
        final file = await download('Artist/Song.flac', folder: folder);
        final own = File('${folder.path}/$permanentDownloadManifestFileName');
        final before = own.readAsBytesSync();

        await reset();

        expect(file.existsSync(), isTrue);
        expect(own.readAsBytesSync(), before);
      }, skip: !sqliteAvailable);

      test('is not created where there is none', () async {
        root.deleteSync();

        await reset(
          PermanentDownloadPathResolver(
            readCustomDownloadFolderEnabled: () => false,
            readCustomDownloadFolderPath: () => null,
            readApplicationSupportDirectory: () async => tmpDir,
            isIOS: false,
          ).defaultRoot,
        );

        expect(root.existsSync(), isFalse);
      }, skip: !sqliteAvailable);

      test('that is damaged does not stop the wipe', () async {
        index.writeAsStringSync(
          'not a database, long enough to be read as one',
        );
        var covers = 0;

        await ServerDataResetService(
          database: database,
          readDefaultDownloadRoot: () async => root,
          clearCoverArt: () async => covers++,
        ).reset();

        expect(covers, 1);
        expect(index.existsSync(), isTrue);
      }, skip: !sqliteAvailable);

      test('stays for a step that ran out of time', () async {
        (await download('Artist/Song.flac')).deleteSync();

        await forgetMissingIndexedDownloads(root, abandoned: () => true);

        expect(rows(), isEmpty);
      }, skip: !sqliteAvailable);
    });

    test('a wipe whose server delete fails still signs out', () async {
      await _seedAuthenticatedData(
        database,
        repository,
        '${tmpDir.path}/unused.mp3',
      );
      await database.customStatement(
        'CREATE TRIGGER keep_server BEFORE DELETE ON server_config '
        "BEGIN SELECT RAISE(ABORT, 'keep_server'); END",
      );

      // The sign-out service logs the failure and goes on.
      await service.signOut(wipeLocalData: true);

      expect(credentials.password, isNull);
      expect(await database.serverDao.getActiveServer(), isNull);
      expect(await database.serverDao.getRetainedServer(), isNotNull);
    });

    test('a failed server delete leaves the library rows', () async {
      await _seedAuthenticatedData(database, repository, '${tmpDir.path}/a');
      await database.customStatement(
        'CREATE TRIGGER keep_server BEFORE DELETE ON server_config '
        "BEGIN SELECT RAISE(ABORT, 'keep_server'); END",
      );

      await expectLater(
        database.serverDao.clearServer(emptyLibrary: true),
        throwsA(predicate((error) => '$error'.contains('keep_server'))),
      );

      expect(await database.select(database.songsTable).get(), hasLength(1));
      expect(await database.select(database.albumsTable).get(), hasLength(1));
      expect(await database.select(database.artistsTable).get(), hasLength(1));
      expect(
        await database.select(database.playlistsTable).get(),
        hasLength(1),
      );
    }, skip: !sqliteAvailable);

    // RESTRICT: a server row goes only after all that is its own.
    final ownWrites = <String, Future<void> Function()>{
      'songs': () => database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 'x', title: 't'),
      ]),
      'albums': () => database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(id: 'x', name: 'n'),
      ]),
      'artists': () => database.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(id: 'x', name: 'n'),
      ]),
      'playlists': () => database.playlistDao.upsertPlaylists([
        PlaylistsTableCompanion.insert(id: 'x', name: 'n'),
      ]),
    };
    for (final MapEntry(key: table, value: write) in ownWrites.entries) {
      test(
        'the server row stays while $table holds a row of its own',
        () async {
          await repository.save(_otherAccount);
          await write();

          await expectLater(
            database.serverDao.clearServer(),
            throwsA(predicate((error) => '$error'.contains('FOREIGN KEY'))),
          );
          expect(await database.serverDao.getRetainedServer(), isNotNull);
        },
        skip: !sqliteAvailable,
      );
    }

    test('a wipe whose reset fails keeps the data with its server, and a '
        'second Replace succeeds', () async {
      await _seedAuthenticatedData(
        database,
        repository,
        '${tmpDir.path}/unused.mp3',
      );
      // On a table a cascade from the server row would not reach, so only
      // RESTRICT keeps that row.
      await database.customStatement(
        'CREATE TRIGGER keep_searches BEFORE DELETE ON recent_searches '
        "BEGIN SELECT RAISE(ABORT, 'keep_searches'); END",
      );

      // Replace, step one. The failure is logged and the sign-out goes on.
      await service.signOut(wipeLocalData: true);

      await expectOwned(database);
      expect(await database.serverDao.getActiveServer(), isNull);
      expect(await database.serverDao.getRetainedServer(), isNotNull);
      // Step two: the new account is refused and cannot take the old rows.
      await expectLater(
        repository.save(_otherAccount),
        throwsA(isA<RetainedServerMismatchException>()),
      );

      await database.customStatement('DROP TRIGGER keep_searches');
      await service.signOut(wipeLocalData: true);
      await repository.save(_otherAccount);

      expect((await database.serverDao.getActiveServer())!.username, 'bob');
      expect(await database.select(database.songsTable).get(), isEmpty);
      expect(await database.select(database.playlistsTable).get(), isEmpty);
    }, skip: !sqliteAvailable);

    test('full wipe tolerates missing cached files', () async {
      final missingPath = '${tmpDir.path}/missing-track.mp3';
      await _seedAuthenticatedData(database, repository, missingPath);

      await service.signOut(wipeLocalData: true);

      expect(await database.serverDao.getActiveServer(), isNull);
      expect(credentials.password, isNull);
      expect(await database.select(database.cachedTracksTable).get(), isEmpty);
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
    }, skip: !sqliteAvailable);

    test(
      'teardown is single-flight and continues after a failed step',
      () async {
        final cacheFile = File('${tmpDir.path}/track.mp3');
        cacheFile.writeAsStringSync('audio');
        await _seedAuthenticatedData(database, repository, cacheFile.path);
        final syncGate = Completer<void>();
        var apiCalls = 0;
        var syncCalls = 0;
        var downloadCalls = 0;
        var playbackCalls = 0;
        var invalidationCalls = 0;
        final transitions = <SessionTransition>[];
        service = SessionLifecycleService(
          credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
          serverConfigRepository: repository,
          database: database,
          cancelApiRequests: () async {
            apiCalls += 1;
            throw StateError('contains sensitive server detail');
          },
          cancelSync: () async {
            syncCalls += 1;
            await syncGate.future;
          },
          stopDownloads: () async => downloadCalls += 1,
          resetPlayback: () async => playbackCalls += 1,
          invalidateSessionProviders: () => invalidationCalls += 1,
          onTransition: transitions.add,
        );

        final first = service.signOut(wipeLocalData: false);
        final second = service.signOut(wipeLocalData: false);
        await Future<void>.delayed(Duration.zero);
        expect(apiCalls, 1);
        expect(syncCalls, 1);
        syncGate.complete();
        await Future.wait(<Future<void>>[first, second]);

        expect(downloadCalls, 1);
        expect(playbackCalls, 1);
        expect(invalidationCalls, 1);
        expect(transitions, <SessionTransition>[
          SessionTransition.stoppingSync,
          SessionTransition.clearingData,
          SessionTransition.finishing,
          SessionTransition.idle,
        ]);
        expect(await database.serverDao.getActiveServer(), isNull);
        expect(credentials.password, isNull);
        expect(await database.playQueueDao.watchQueueItems().first, isEmpty);
      },
      skip: !sqliteAvailable,
    );

    test('signing out starts a fresh album colour cache', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final sessionContainer = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          serverConfigRepositoryProvider.overrideWithValue(repository),
          externalScrobbleCredentialStoreProvider.overrideWithValue(
            CloneDiagnosticsExternalScrobbleCredentialStore(),
          ),
          coverArtCacheManagerProvider.overrideWithValue(
            _ArtworkCacheManager(() {}),
          ),
          systemArtworkCacheManagerProvider.overrideWithValue(
            _ArtworkCacheManager(() {}),
          ),
        ],
      );
      addTearDown(sessionContainer.dispose);
      final cache = sessionContainer.read(dynamicAccentColorCacheProvider);

      await sessionContainer
          .read(signOutServiceProvider)
          .signOut(wipeLocalData: false);

      // A new server's cover ids must not hit the old server's colours.
      expect(
        sessionContainer.read(dynamicAccentColorCacheProvider),
        isNot(same(cache)),
      );
    }, skip: !sqliteAvailable);

    test('a failed cache clear does not stop a wipe', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await _seedAuthenticatedData(database, repository, '${tmpDir.path}/a');
      var cacheClears = 0;
      final sessionContainer = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          serverConfigRepositoryProvider.overrideWithValue(repository),
          externalScrobbleCredentialStoreProvider.overrideWithValue(
            CloneDiagnosticsExternalScrobbleCredentialStore(),
          ),
          coverArtCacheManagerProvider.overrideWithValue(
            _ArtworkCacheManager(() {}),
          ),
          systemArtworkCacheManagerProvider.overrideWithValue(
            _ArtworkCacheManager(() {}),
          ),
          serverDataResetServiceProvider.overrideWithValue(
            ServerDataResetService(database: database),
          ),
          clearIntegrationLibraryCacheProvider.overrideWithValue(() async {
            cacheClears++;
            // A late write: only a wipe that still counts as done takes it
            // along with the server row.
            await database.libraryDao.upsertArtists([
              ArtistsTableCompanion.insert(id: 'late', name: 'n'),
            ]);
            throw StateError('cache clear failed');
          }),
        ],
      );
      addTearDown(sessionContainer.dispose);

      await sessionContainer
          .read(signOutServiceProvider)
          .signOut(wipeLocalData: true);

      expect(cacheClears, 1);
      expect(await database.serverDao.getRetainedServer(), isNull);
      expect(await database.select(database.artistsTable).get(), isEmpty);
      expect(credentials.password, isNull);
    }, skip: !sqliteAvailable);

    group('a failed wipe is reported', () {
      const keepServer =
          'CREATE TRIGGER keep_server BEFORE DELETE ON server_config '
          "BEGIN SELECT RAISE(ABORT, 'keep_server'); END";
      late List<bool> reports;
      late bool resetFails;

      SessionLifecycleService reporting({
        ServerConfigRepository? serverConfigRepository,
        // The shape of the service's callback.
        // ignore: avoid_positional_boolean_parameters
        void Function(bool)? onWipeFailed,
      }) => SessionLifecycleService(
        credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
        serverConfigRepository: serverConfigRepository ?? repository,
        database: database,
        wipeServerData: (_) async {
          if (resetFails) throw StateError('reset failed');
          await ServerDataResetService(database: database)
              .reset(fenceSync: true);
        },
        onWipeFailed: onWipeFailed ?? reports.add,
      );

      setUp(() {
        reports = <bool>[];
        resetFails = false;
      });

      test('a failed reset with no library rows keeps the row, signed out, '
          'and the real provider reports it', () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        await repository.save(_otherAccount);
        final sessionContainer = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            serverConfigRepositoryProvider.overrideWithValue(repository),
            externalScrobbleCredentialStoreProvider.overrideWithValue(
              CloneDiagnosticsExternalScrobbleCredentialStore(),
            ),
            coverArtCacheManagerProvider.overrideWithValue(
              _ArtworkCacheManager(() {}),
            ),
            systemArtworkCacheManagerProvider.overrideWithValue(
              _ArtworkCacheManager(() {}),
            ),
            serverDataResetServiceProvider.overrideWithValue(
              _FailingReset(database: database),
            ),
          ],
        );
        addTearDown(sessionContainer.dispose);

        await sessionContainer
            .read(signOutServiceProvider)
            .signOut(wipeLocalData: true);

        final row = await database.serverDao.getRetainedServer();
        expect(row, isNotNull);
        expect(row!.isAuthenticated, isFalse);
        expect(credentials.password, isNull);
        expect(sessionContainer.read(signOutWipeFailedProvider), isTrue);
      }, skip: !sqliteAvailable);

      test(
        'a wipe and a keep-data sign-out that work report nothing',
        () async {
          await repository.save(_otherAccount);
          await reporting().signOut(wipeLocalData: false);
          await reporting().signOut(wipeLocalData: true);
          expect(reports, [false, false]);
          expect(await database.serverDao.getRetainedServer(), isNull);
        },
        skip: !sqliteAvailable,
      );

      test('a server row that could not be deleted is reported', () async {
        await repository.save(_otherAccount);
        await database.customStatement(keepServer);
        await reporting().signOut(wipeLocalData: true);
        expect(reports, [false, true]);
      }, skip: !sqliteAvailable);

      test('a password that could not be cleared is not left data', () async {
        await repository.save(_otherAccount);
        await reporting(
          serverConfigRepository: ServerConfigRepository(
            database,
            credentials: _FailingClearStore(),
          ),
        ).signOut(wipeLocalData: true);
        // Only the start of the sign-out: nothing is left behind.
        expect(reports, [false]);
        expect(await database.serverDao.getRetainedServer(), isNull);
      }, skip: !sqliteAvailable);

      test('the next sign-out forgets it, and a chained wipe after keep-data '
          'decides again', () async {
        await repository.save(_otherAccount);
        final service = reporting();
        resetFails = true;
        await service.signOut(wipeLocalData: true);
        expect(reports, [false, true]);

        reports.clear();
        final keep = service.signOut(wipeLocalData: false);
        final wipe = service.signOut(wipeLocalData: true);
        await Future.wait([keep, wipe]);
        expect(reports, [false, false, true]);

        reports.clear();
        resetFails = false;
        await service.signOut(wipeLocalData: false);
        await service.signOut(wipeLocalData: true);
        expect(reports, [false, false]);
        expect(await database.serverDao.getRetainedServer(), isNull);
      }, skip: !sqliteAvailable);

      test('a report that throws skips no step', () async {
        await repository.save(_otherAccount);
        await reporting(onWipeFailed: (_) => throw StateError('disposed'))
            .signOut(wipeLocalData: true);
        expect(credentials.password, isNull);
        expect(await database.serverDao.getRetainedServer(), isNull);
      }, skip: !sqliteAvailable);
    });

    group('bounded teardown and write fence', () {
      late List<LogEvent> logs;

      setUp(() {
        logs = <LogEvent>[];
        void record(LogEvent event) => logs.add(event);
        Logger.addLogListener(record);
        addTearDown(() => Logger.removeLogListener(record));
      });

      Iterable<String> messages(Level level) => logs
          .where((event) => event.level == level)
          .map((event) => event.message.toString());

      // 0.02 turns the 30 s step bound into 600 ms and the 180 s wipe bound
      // into 3.6 s, long enough for in-memory SQLite and short enough to wait.
      SessionLifecycleService scaled({
        Future<void> Function()? cancelSync,
        Future<void> Function()? resetPlayback,
        Future<void> Function(bool Function())? wipeServerData,
        void Function(SessionTransition)? onTransition,
      }) => SessionLifecycleService(
        credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
        serverConfigRepository: repository,
        database: database,
        cancelSync: cancelSync,
        resetPlayback: resetPlayback,
        wipeServerData: wipeServerData,
        onTransition: onTransition,
        timeoutScale: 0.02,
      );

      test(
        'a step that never completes is timed out and later steps still run',
        () async {
          final cacheFile = File('${tmpDir.path}/track.mp3')
            ..writeAsStringSync('audio');
          await _seedAuthenticatedData(database, repository, cacheFile.path);
          final hung = Completer<void>();
          var playbackCalls = 0;
          service = scaled(
            cancelSync: () => hung.future,
            resetPlayback: () async => playbackCalls++,
          );

          await service
              .signOut(wipeLocalData: false)
              .timeout(const Duration(seconds: 20));

          expect(playbackCalls, 1);
          expect(await database.serverDao.getActiveServer(), isNull);
          expect(credentials.password, isNull);
          expect(await database.playQueueDao.watchQueueItems().first, isEmpty);
          expect(
            messages(Level.warning),
            contains(
              allOf(contains('cancel library sync'), contains('timed out')),
            ),
          );
          // Only the hung step is a problem: no other step fails or times out.
          expect(
            messages(Level.warning).where(
              (message) =>
                  message.startsWith('Session teardown step') &&
                  !message.contains('cancel library sync'),
            ),
            isEmpty,
          );
          expect(
            messages(Level.info),
            containsAll(<Matcher>[
              allOf(contains('reset playback'), contains(' ms')),
              allOf(contains('clear authentication'), contains(' ms')),
            ]),
          );

          // The abandoned future failing later must not surface as an
          // unhandled error (the test framework fails the test if it does).
          hung.completeError(StateError('late failure'));
          await Future<void>.delayed(Duration.zero);
        },
        skip: !sqliteAvailable,
      );

      test('a zombie sync run cannot write after the fence, even mid-wipe', () async {
        await _seedAuthenticatedData(
          database,
          repository,
          '${tmpDir.path}/unused.mp3',
        );
        final serverId = (await database.serverDao.getActiveServer())!.id;
        await database.librarySyncDao.acquireExecutionLease(
          serverId: serverId,
          ownerToken: 'zombie',
          ownerKind: 'foreground',
          now: DateTime.now(),
          ttl: const Duration(minutes: 10),
        );
        final gate = Completer<void>();
        final zombie =
            SyncWriteFence(
              serverId: serverId,
              ownerToken: 'zombie',
              now: DateTime.now,
            ).run(() async {
              await gate.future;
              final errors = <Object>[];
              for (final write in <Future<void> Function()>[
                () => database.libraryDao.upsertSongs([
                  SongsTableCompanion.insert(
                    id: 'zombie-song',
                    title: 'Zombie',
                  ),
                ]),
                () => database.customStatement(
                  'INSERT INTO library_sync_candidate_artists '
                  "(server_id, generation, id, name) VALUES ($serverId, 2, 'z', 'Z')",
                ),
              ]) {
                try {
                  await write();
                } on Object catch (error) {
                  errors.add(error);
                }
              }
              return errors;
            });
        service = scaled(
          cancelSync: () => Completer<void>().future,
          wipeServerData: (_) async {
            await ServerDataResetService(database: database).reset();
            // The cancelled run wakes up after the reset and before the
            // server row is deleted: the window the fence must close.
            gate.complete();
            await zombie;
          },
        );

        await service
            .signOut(wipeLocalData: true)
            .timeout(const Duration(seconds: 20));

        expect(await zombie, everyElement(isA<SyncLeaseLostException>()));
        expect(await zombie, hasLength(2));
        expect(await database.select(database.songsTable).get(), isEmpty);
        expect(
          await database
              .customSelect('SELECT * FROM library_sync_candidate_artists')
              .get(),
          isEmpty,
        );
      }, skip: !sqliteAvailable);

      test('an Android worker on its own connection is fenced too', () async {
        final file = File('${tmpDir.path}/worker.sqlite');
        // Two engines on one file is the point of this test: each has its own
        // connection, so drift's shared-executor warning does not apply.
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        addTearDown(
          () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
        );
        final main = createTestDatabase(file: file);
        final worker = createTestDatabase(file: file);
        addTearDown(() async {
          await worker.close();
          await main.close();
        });
        final mainRepository = ServerConfigRepository(
          main,
          credentials: credentials,
        );
        await _seedAuthenticatedData(
          main,
          mainRepository,
          '${tmpDir.path}/unused.mp3',
        );
        final serverId = (await main.serverDao.getActiveServer())!.id;
        await main.librarySyncDao.acquireExecutionLease(
          serverId: serverId,
          ownerToken: 'worker',
          ownerKind: 'androidWorker',
          now: DateTime.now(),
          ttl: const Duration(minutes: 10),
        );
        final gate = Completer<void>();
        final zombie =
            SyncWriteFence(
              serverId: serverId,
              ownerToken: 'worker',
              now: DateTime.now,
            ).run(() async {
              await gate.future;
              try {
                await worker.libraryDao.upsertSongs([
                  SongsTableCompanion.insert(
                    id: 'worker-song',
                    title: 'Worker',
                  ),
                ]);
                return null;
              } on Object catch (error) {
                return error;
              }
            });
        final signOutService = SessionLifecycleService(
          credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
          serverConfigRepository: mainRepository,
          database: main,
          wipeServerData: (_) async {
            await ServerDataResetService(database: main).reset();
            gate.complete();
            await zombie;
          },
          timeoutScale: 0.02,
        );

        await signOutService
            .signOut(wipeLocalData: true)
            .timeout(const Duration(seconds: 20));

        expect(await zombie, isA<SyncLeaseLostException>());
        expect(await main.select(main.songsTable).get(), isEmpty);
      }, skip: !sqliteAvailable);

      test('sync bookkeeping written between the reset and the server delete '
          'does not outlive a wipe', () async {
        await _seedAuthenticatedData(
          database,
          repository,
          '${tmpDir.path}/unused.mp3',
        );
        final serverId = (await database.serverDao.getActiveServer())!.id;
        service = scaled(
          wipeServerData: (_) async {
            await ServerDataResetService(database: database).reset();
            await database.librarySyncDao.getOrCreateState(serverId);
            await database.librarySyncDao.enqueueWork(
              serverId: serverId,
              kind: 'catalogSnapshot',
              priority: 1,
            );
            expect(
              await database.select(database.librarySyncWorkTable).get(),
              hasLength(1),
            );
          },
        );

        await service.signOut(wipeLocalData: true);

        expect(
          await database.select(database.librarySyncStateTable).get(),
          isEmpty,
        );
        expect(
          await database.select(database.librarySyncWorkTable).get(),
          isEmpty,
        );
        expect(
          await database.select(database.librarySyncExecutionLeaseTable).get(),
          isEmpty,
        );
      }, skip: !sqliteAvailable);

      test('library rows written between the reset and the server delete do '
          'not keep the server row', () async {
        await _seedAuthenticatedData(
          database,
          repository,
          '${tmpDir.path}/unused.mp3',
        );
        service = scaled(
          wipeServerData: (_) async {
            await ServerDataResetService(database: database).reset();
            await database.libraryDao.upsertArtists([
              ArtistsTableCompanion.insert(id: 'late', name: 'n'),
            ]);
            await database.libraryDao.upsertAlbums([
              AlbumsTableCompanion.insert(id: 'late', name: 'n'),
            ]);
            await database.libraryDao.upsertSongs([
              SongsTableCompanion.insert(
                id: 'late',
                title: 't',
                genres: const Value(['Rock']),
              ),
            ]);
            await database.libraryDao.refreshSongGenreIndex();
            await database.playlistDao.upsertPlaylists([
              PlaylistsTableCompanion.insert(id: 'late', name: 'n'),
            ]);
          },
        );

        await service.signOut(wipeLocalData: true);

        expect(await database.serverDao.getRetainedServer(), isNull);
        expect(await database.select(database.songsTable).get(), isEmpty);
        // No foreign key empties the genre index with its songs.
        expect(
          await database.select(database.songGenreIndexTable).get(),
          isEmpty,
        );
        expect(await database.select(database.albumsTable).get(), isEmpty);
        expect(await database.select(database.artistsTable).get(), isEmpty);
        expect(await database.select(database.playlistsTable).get(), isEmpty);
      }, skip: !sqliteAvailable);

      test('keep-data sign out blocks sync until the next sign-in clears the fence', () async {
        await _seedAuthenticatedData(
          database,
          repository,
          '${tmpDir.path}/unused.mp3',
        );
        final serverId = (await database.serverDao.getActiveServer())!.id;
        Future<bool> acquire(String kind) =>
            database.librarySyncDao.acquireExecutionLease(
              serverId: serverId,
              ownerToken: 'next-$kind',
              ownerKind: kind,
              now: DateTime.now(),
              ttl: const Duration(minutes: 10),
            );

        await service.signOut(wipeLocalData: false);
        expect(await acquire('foreground'), isFalse);
        expect(await acquire('androidWorker'), isFalse);

        await repository.save(
          const ServerConfigModel(
            name: 'example.com',
            url: 'https://example.com',
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
        );

        expect(await acquire('foreground'), isTrue);
      }, skip: !sqliteAvailable);

      group('a step that ran out of time', () {
        // Another transaction holds the writer lock, so a step that starts
        // now waits before its check. The returned release runs [next] (the
        // session that signs in meanwhile) under that lock: it commits first.
        Future<Future<void> Function()> holdWriter([
          Future<void> Function()? next,
        ]) async {
          final release = Completer<void>();
          final holding = Completer<void>();
          final holder = database.transaction(() async {
            await database.customStatement('UPDATE app_settings SET id = id');
            holding.complete();
            await release.future;
            await next?.call();
          });
          await holding.future;
          return () async {
            release.complete();
            await holder;
            // Every abandoned step has had its turn after this.
            await database.transaction(() async {});
            await pumpEventQueue();
          };
        }

        void expectTimedOut(String label) => expect(
          messages(Level.warning),
          contains(contains('timed out ($label)')),
        );

        Future<void> seed([String path = 'unused.mp3']) =>
            _seedAuthenticatedData(
              database,
              repository,
              '${tmpDir.path}/$path',
            );

        /// The next session: signs in, then writes a song, like, play, queue
        /// entry and download.
        Future<void> signInAndWrite({bool insertRow = false}) async {
          if (insertRow) {
            // The profile was removed in between: the sign-in inserts one.
            await ServerDataResetService(database: database).reset();
            await database.serverDao.clearServer(emptyLibrary: true);
          }
          await repository.save(
            const ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'new-secret',
              apiVersion: '1.16.1',
            ),
          );
          await database
              .into(database.songsTable)
              .insert(SongsTableCompanion.insert(id: 'new', title: 'New'));
          await database.starSyncDao.queueStarAction(
            itemId: 'new',
            itemType: 'song',
            action: 'star',
          );
          await database
              .into(database.playHistoryTable)
              .insert(
                PlayHistoryTableCompanion.insert(
                  songId: 'new',
                  playedAt: DateTime.now(),
                ),
              );
          await database.playQueueDao.saveQueue(songIds: const ['new']);
          await database.cacheDao.upsertCachedTrack(
            _cachedTrack('new', '${tmpDir.path}/new.mp3'),
          );
        }

        Future<void> expectNewSession() async {
          final row = await database.serverDao.getRetainedServer();
          expect(row?.isAuthenticated, isTrue);
          expect(credentials.password, 'new-secret');
          expect(
            (await database.select(database.songsTable).get()).map((r) => r.id),
            contains('new'),
          );
          expect(
            (await database.starSyncDao.getPendingActions()).map(
              (r) => r.itemId,
            ),
            contains('new'),
          );
          expect(
            (await database.select(database.playHistoryTable).get()).map(
              (r) => r.songId,
            ),
            contains('new'),
          );
          expect(
            (await database.select(database.playQueueItemsTable).get()).map(
              (r) => r.songId,
            ),
            contains('new'),
          );
          expect(await database.cacheDao.getCachedTrack('new'), isNotNull);
          expect(
            await database.librarySyncDao.getExecutionLease(row!.id),
            isNull,
          );
          expect(
            await database.librarySyncDao.acquireExecutionLease(
              serverId: row.id,
              ownerToken: 'next',
              ownerKind: 'app',
              now: DateTime.now(),
              ttl: const Duration(minutes: 1),
            ),
            isTrue,
          );
        }

        for (final insertRow in [false, true]) {
          test('a late wipe leaves the next session alone, row '
              '${insertRow ? 'inserted' : 'retained'}', () async {
            await seed();
            final release = await holdWriter(
              () => signInAndWrite(insertRow: insertRow),
            );
            await scaled().signOut(wipeLocalData: true);
            expectTimedOut('clear server-scoped data');
            await release();
            await expectNewSession();
          }, skip: !sqliteAvailable);
        }

        for (final wipe in [false, true]) {
          test(
            'a late row step leaves the new row signed in, wipe=$wipe',
            () async {
              await seed();
              late Future<void> Function() release;
              await SessionLifecycleService(
                credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
                serverConfigRepository: repository,
                database: database,
                // The last step before the credentials and the row.
                revokeCastApiKey: (_) async =>
                    release = await holdWriter(signInAndWrite),
                timeoutScale: 0.02,
              ).signOut(wipeLocalData: wipe);
              expectTimedOut('clear authentication');
              await release();
              await expectNewSession();
            },
            skip: !sqliteAvailable,
          );
        }

        test('a late fallback leaves the new row signed in', () async {
          await seed();
          // The stored URL cannot be cleaned, so the row write fails and the
          // "mark signed out" fallback runs, after the limit.
          await database.serverDao.updateRetainedServer(
            (await database.serverDao.getRetainedServer())!.id,
            const ServerConfigTableCompanion(url: Value('http://[bad')),
          );
          final release = await holdWriter();
          await scaled().signOut(wipeLocalData: false);
          expectTimedOut('clear authentication');
          await release();
          expect(
            (await database.serverDao.getRetainedServer())?.isAuthenticated,
            isTrue,
          );
        }, skip: !sqliteAvailable);

        test('a wipe already writing at the limit finishes first', () async {
          await seed();
          final inside = Completer<void>();
          final gate = Completer<void>();
          late Future<void> wipe;
          await scaled(
            wipeServerData: (abandoned) =>
                wipe = database.transaction(() async {
                  await ServerDataResetService(database: database)
                      .reset(fenceSync: true, abandoned: abandoned);
                  inside.complete();
                  await gate.future;
                }),
          ).signOut(wipeLocalData: true);
          await inside.future;
          expectTimedOut('clear server-scoped data');
          final signIn = signInAndWrite();
          gate.complete();
          await Future.wait([wipe, signIn]);
          await database.transaction(() async {});
          await pumpEventQueue();
          await expectNewSession();
          expect(
            (await database.select(database.songsTable).get()).map((r) => r.id),
            ['new'],
          );
        }, skip: !sqliteAvailable);

        test('a late file loop keeps the file a new row names', () async {
          await seed('1.mp3');
          final files = [
            for (var i = 1; i <= 4; i++)
              File('${tmpDir.path}/$i.mp3')..writeAsStringSync('old'),
          ];
          for (var i = 2; i <= 4; i++) {
            await database.cacheDao.upsertCachedTrack(
              _cachedTrack('old-$i', files[i - 1].path),
            );
          }
          final cache = _GatedCacheManager(cacheDao: database.cacheDao);
          late Future<void> reset;
          await scaled(
            wipeServerData: (abandoned) => reset = ServerDataResetService(
              database: database,
              cacheManager: cache,
            ).reset(fenceSync: true, abandoned: abandoned),
          ).signOut(wipeLocalData: true);
          expectTimedOut('clear server-scoped data');
          await cache.held.future;
          await database.cacheDao.upsertCachedTrack(
            _cachedTrack('new', files[2].path),
          );
          files[2].writeAsStringSync('new');
          cache.gate.complete();
          await reset;
          expect(
            [for (final file in files) file.existsSync()],
            [false, false, true, false],
          );
        }, skip: !sqliteAvailable);

        test('every late database step leaves its rows', () async {
          await seed();
          final serverId = (await database.serverDao.getActiveServer())!.id;
          await database
              .into(database.librarySyncCandidateSongsTable)
              .insert(
                LibrarySyncCandidateSongsTableCompanion.insert(
                  serverId: serverId,
                  generation: 1,
                  id: 'c',
                  title: 'c',
                ),
              );
          await database
              .into(database.librarySyncLocalMutationsTable)
              .insert(
                LibrarySyncLocalMutationsTableCompanion.insert(
                  entityType: 'song',
                  entityId: 'song-1',
                  operation: 'star',
                  createdAt: DateTime.now(),
                ),
              );
          await database
              .into(database.parentMoveTable)
              .insert(
                ParentMoveTableCompanion.insert(
                  parentType: 'album',
                  oldId: 'a',
                  songId: 'song-1',
                  targetId: 'b',
                ),
              );
          await database.appSettingsDao.updateListenBrainzScrobblingState(
            tokenValid: true,
            enabled: true,
          );

          final release = await holdWriter();
          await SessionLifecycleService(
            credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
            serverConfigRepository: repository,
            database: database,
            // Its own lock would hide which step deleted a table.
            wipeServerData: (_) async {},
            timeoutScale: 0.005,
          ).signOut(wipeLocalData: true);
          await release();

          final left = <String, Future<List<Object?>> Function()>{
            'clear persisted playback queue': () =>
                database.select(database.playQueueItemsTable).get(),
            'clear pending download queue': () =>
                database.select(database.downloadQueueTable).get(),
            'clear pending star actions': () =>
                database.select(database.starSyncQueueTable).get(),
            'reset ListenBrainz connection': () async => [
              for (final row
                  in await database.select(database.appSettingsTable).get())
                if (row.listenBrainzScrobblingEnabled) row,
            ],
            'clear pending scrobbles': () =>
                database.select(database.scrobbleQueueTable).get(),
            'clear pending ListenBrainz feedback': () =>
                database.select(database.listenBrainzFeedbackQueueTable).get(),
            'clear sync candidates': () =>
                database.select(database.librarySyncCandidateSongsTable).get(),
            'clear sync mutations': () =>
                database.select(database.librarySyncLocalMutationsTable).get(),
            'clear moved album and artist evidence': () =>
                database.select(database.parentMoveTable).get(),
            'clear durable sync work': () =>
                database.select(database.librarySyncWorkTable).get(),
            'clear authentication': () =>
                database.select(database.serverConfigTable).get(),
          };
          for (final MapEntry(key: label, value: rows) in left.entries) {
            expectTimedOut(label);
            expect(await rows(), isNotEmpty, reason: label);
          }
        }, skip: !sqliteAvailable);

        for (final signsIn in [false, true]) {
          test('a late fence takes no lease, sign-in=$signsIn', () async {
            await seed();
            final serverId = (await database.serverDao.getActiveServer())!.id;
            late Future<void> Function() release;
            await SessionLifecycleService(
              credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
              serverConfigRepository: repository,
              database: database,
              // The step before the fence.
              cancelAndroidBackgroundSync: (_) async =>
                  release = await holdWriter(signsIn ? signInAndWrite : null),
              timeoutScale: 0.02,
            ).signOut(wipeLocalData: false);
            expectTimedOut('fence library sync');
            await release();
            expect(
              await database.librarySyncDao.getExecutionLease(serverId),
              isNull,
            );
          }, skip: !sqliteAvailable);
        }

        test('a late wipe without a sign-in does nothing and is reported, and '
            'the next one empties everything', () async {
          await seed();
          final reports = <bool>[];
          final service = SessionLifecycleService(
            credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
            serverConfigRepository: repository,
            database: database,
            onWipeFailed: reports.add,
            timeoutScale: 0.02,
          );
          final release = await holdWriter();
          await service.signOut(wipeLocalData: true);
          await release();
          expect(reports.last, isTrue);
          expect(await database.select(database.songsTable).get(), isNotEmpty);
          expect(await database.serverDao.getRetainedServer(), isNotNull);

          await service.signOut(wipeLocalData: true);
          expect(reports.last, isFalse);
          expect(await database.select(database.songsTable).get(), isEmpty);
          expect(await database.serverDao.getRetainedServer(), isNull);
        }, skip: !sqliteAvailable);

        for (final late in [false, true]) {
          test('a wipe that ${late ? 'hangs' : 'fails'} keeps the server row '
              'signed out, so it can be tried again', () async {
            await seed();
            var broken = true;
            final service = scaled(
              wipeServerData: (abandoned) async {
                if (!broken) {
                  return ServerDataResetService(database: database)
                      .reset(fenceSync: true, abandoned: abandoned);
                }
                if (late) return Completer<void>().future;
                throw StateError('fixture reset failure');
              },
            );
            await service.signOut(wipeLocalData: true);
            final row = await database.serverDao.getRetainedServer();
            expect(row?.isAuthenticated, isFalse);
            expect(credentials.password, isNull);
            expect(
              await database.select(database.songsTable).get(),
              isNotEmpty,
            );

            broken = false;
            await service.signOut(wipeLocalData: true);
            expect(await database.select(database.songsTable).get(), isEmpty);
            expect(await database.serverDao.getRetainedServer(), isNull);
          }, skip: !sqliteAvailable);
        }

        test('a step inside its limit is not refused during a save', () async {
          await seed();
          late Future<void> save;
          await SessionLifecycleService(
            credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
            serverConfigRepository: repository,
            database: database,
            cancelSync: () async => save = signInAndWrite(),
          ).signOut(wipeLocalData: true);
          await save;
          expect(
            messages(
              Level.warning,
            ).where((message) => message.startsWith('Session teardown step')),
            isEmpty,
          );
        }, skip: !sqliteAvailable);

        // The real signOutServiceProvider with one dependency held past its
        // step's limit, on a fake clock.
        void signOutHeld(FakeAsync async, List<Override> overrides) {
          final container = ProviderContainer(
            overrides: [
              navisDatabaseProvider.overrideWithValue(database),
              externalScrobbleCredentialStoreProvider.overrideWithValue(
                CloneDiagnosticsExternalScrobbleCredentialStore(),
              ),
              coverArtCacheManagerProvider.overrideWithValue(
                _ArtworkCacheManager(() {}),
              ),
              systemArtworkCacheManagerProvider.overrideWithValue(
                _ArtworkCacheManager(() {}),
              ),
              ...overrides,
            ],
          );
          var done = false;
          unawaited(
            container
                .read(signOutServiceProvider)
                .signOut(wipeLocalData: true)
                .then((_) => done = true),
          );
          async.elapse(const Duration(minutes: 10));
          expect(done, isTrue);
        }

        for (final late in ['active server', 'key revoke']) {
          test('late Android cancel and cast revoke stop after the $late', () {
            TestWidgetsFlutterBinding.ensureInitialized();
            fakeAsync((async) {
              final gate = Completer<void>();
              final keys = _CastKeys(
                late == 'key revoke' ? gate.future : Future.value(),
              );
              final reconciler = _Reconciler();
              signOutHeld(async, [
                serverConfigRepositoryProvider.overrideWithValue(
                  _SlowServerRepository(
                    database,
                    credentials: credentials,
                    answer: late == 'active server'
                        ? gate.future
                        : Future.value(),
                  ),
                ),
                androidBackgroundSyncReconcilerProvider.overrideWithValue(
                  reconciler,
                ),
                castApiKeyControllerProvider.overrideWithValue(keys),
              ]);
              gate.complete();
              async.elapse(const Duration(minutes: 1));

              if (late == 'active server') {
                expect(reconciler.cancels, 0);
                expect(keys.calls, isEmpty);
              } else {
                expect(keys.calls, ['revoke']);
              }
            });
          }, skip: !sqliteAvailable);
        }

        test('a late Android cancel is told that its time ran out', () {
          TestWidgetsFlutterBinding.ensureInitialized();
          fakeAsync((async) {
            final gate = Completer<void>();
            final reconciler = _Reconciler()..hold = gate.future;
            signOutHeld(async, [
              serverConfigRepositoryProvider.overrideWithValue(
                _SlowServerRepository(
                  database,
                  credentials: credentials,
                  answer: Future.value(),
                ),
              ),
              androidBackgroundSyncReconcilerProvider.overrideWithValue(
                reconciler,
              ),
              castApiKeyControllerProvider.overrideWithValue(
                _CastKeys(Future.value()),
              ),
            ]);

            expect(reconciler.abandoned?.call(), isTrue);
            gate.complete();
            async.elapse(const Duration(minutes: 1));
          });
        }, skip: !sqliteAvailable);

        for (final late in ['reset', 'integration cache']) {
          test('a late wipe stops clearing caches after the $late', () {
            TestWidgetsFlutterBinding.ensureInitialized();
            fakeAsync((async) {
              final gate = Completer<void>();
              final reset = _SlowReset(
                late == 'reset' ? gate.future : Future.value(),
                database: database,
              );
              var caches = 0;
              final waveforms = _Waveforms();
              signOutHeld(async, [
                serverConfigRepositoryProvider.overrideWithValue(repository),
                serverDataResetServiceProvider.overrideWithValue(reset),
                clearIntegrationLibraryCacheProvider.overrideWithValue(
                  () async {
                    caches++;
                    if (late == 'integration cache') await gate.future;
                  },
                ),
                waveformStoreProvider.overrideWithValue(waveforms),
              ]);
              gate.complete();
              async.elapse(const Duration(minutes: 1));

              expect(reset.abandoned!(), isTrue);
              expect(caches, late == 'reset' ? 0 : 1);
              expect(waveforms.deletes, 0);
            });
          }, skip: !sqliteAvailable);
        }
      });

      group('round 2', () {
        // An Android worker on its own connection, parked inside a write
        // transaction: it holds the writer lock until [release] completes.
        Future<
          ({
            NavisDatabase main,
            ServerConfigRepository repository,
            int serverId,
            Completer<void> release,
            Future<void> transaction,
            Future<Object?> lateWrite,
            Completer<void> lateGate,
          })
        >
        lockedWorker() async {
          final file = File('${tmpDir.path}/round2.sqlite');
          // Two engines on one file is the point of this test: each has its own
          // connection, so drift's shared-executor warning does not apply.
          driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
          addTearDown(
            () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
          );
          final main = createTestDatabase(file: file);
          final worker = createTestDatabase(file: file);
          addTearDown(() async {
            await worker.close();
            await main.close();
          });
          final mainRepository = ServerConfigRepository(
            main,
            credentials: credentials,
          );
          await _seedAuthenticatedData(
            main,
            mainRepository,
            '${tmpDir.path}/unused.mp3',
          );
          final serverId = (await main.serverDao.getActiveServer())!.id;
          await main.librarySyncDao.acquireExecutionLease(
            serverId: serverId,
            ownerToken: 'worker',
            ownerKind: 'androidWorker',
            now: DateTime.now(),
            ttl: const Duration(minutes: 10),
          );
          final fence = SyncWriteFence(
            serverId: serverId,
            ownerToken: 'worker',
            now: DateTime.now,
          );
          final release = Completer<void>();
          final lateGate = Completer<void>();
          final holding = Completer<void>();
          final transaction = fence.run(
            () => worker.transaction(() async {
              await worker.libraryDao.upsertSongs([
                SongsTableCompanion.insert(id: 'early', title: 'Early'),
              ]);
              holding.complete();
              await release.future;
            }),
          );
          await holding.future;
          final lateWrite = fence.run<Object?>(() async {
            await lateGate.future;
            try {
              await worker.libraryDao.upsertSongs([
                SongsTableCompanion.insert(id: 'late', title: 'Late'),
              ]);
              return null;
            } on Object catch (error) {
              return error;
            }
          });
          return (
            main: main,
            repository: mainRepository,
            serverId: serverId,
            release: release,
            transaction: transaction,
            lateWrite: lateWrite,
            lateGate: lateGate,
          );
        }

        test('a failed fence step cannot leave the wipe unfenced', () async {
          final w = await lockedWorker();
          final signOutService = SessionLifecycleService(
            credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
            serverConfigRepository: w.repository,
            database: w.main,
            // Runs after the fence step gave up on the locked writer: the
            // worker commits and lets go, as a long promotion does.
            stopDownloads: () async {
              w.release.complete();
              await w.transaction;
            },
            wipeServerData: (_) async {
              await ServerDataResetService(database: w.main)
                  .reset(fenceSync: true);
              w.lateGate.complete();
              await w.lateWrite;
            },
            timeoutScale: 0.02,
          );

          await signOutService
              .signOut(wipeLocalData: true)
              .timeout(const Duration(seconds: 20));

          expect(
            messages(Level.warning),
            contains(contains('fence library sync')),
            reason: 'the early fence must have failed for this to matter',
          );
          expect(await w.lateWrite, isA<SyncLeaseLostException>());
          expect(await w.main.select(w.main.songsTable).get(), isEmpty);
        }, skip: !sqliteAvailable);

        test(
          'the fence step retries a busy writer lock until it lands',
          () async {
            final w = await lockedWorker();
            Timer(const Duration(milliseconds: 150), w.release.complete);
            final signOutService = SessionLifecycleService(
              credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
              serverConfigRepository: w.repository,
              database: w.main,
              timeoutScale: 0.02,
            );

            await signOutService
                .signOut(wipeLocalData: false)
                .timeout(const Duration(seconds: 20));
            await w.transaction;

            expect(
              messages(Level.warning),
              isNot(contains(contains('fence library sync'))),
            );
            expect(
              (await w.main.librarySyncDao.getExecutionLease(w.serverId))
                  ?.ownerKind,
              'signout',
            );
          },
          skip: !sqliteAvailable,
        );

        test('a stalled database cannot keep the password stored', () async {
          await _seedAuthenticatedData(
            database,
            repository,
            '${tmpDir.path}/unused.mp3',
          );
          final stall = Completer<void>();
          final holding = Completer<void>();
          final stalled = database.transaction(() async {
            await database.customStatement('UPDATE app_settings SET id = id');
            holding.complete();
            await stall.future;
          });
          await holding.future;

          await scaled()
              .signOut(wipeLocalData: false)
              .timeout(const Duration(seconds: 30));

          expect(credentials.password, isNull);
          expect(
            messages(Level.warning),
            contains(contains('clear authentication')),
          );
          stall.complete();
          await stalled;
        }, skip: !sqliteAvailable);

        for (final wipe in [false, true]) {
          test(
            'sign-out dismisses every sync notification, wipe=$wipe',
            () async {
              await _seedAuthenticatedData(
                database,
                repository,
                '${tmpDir.path}/unused.mp3',
              );
              final passwordAtDismiss = <String?>[];
              service = SessionLifecycleService(
                credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
                serverConfigRepository: repository,
                database: database,
                dismissSyncNotifications: () async =>
                    passwordAtDismiss.add(credentials.password),
                timeoutScale: 0.02,
              );
              await service.signOut(wipeLocalData: wipe);
              // Both the progress and the completion notice go, once early
              // and once more after the credentials are gone.
              expect(passwordAtDismiss, ['secret', null]);
            },
            skip: !sqliteAvailable,
          );
        }

        for (final wipe in [false, true]) {
          test(
            'a throwing phase callback still clears credentials, wipe=$wipe',
            () async {
              await _seedAuthenticatedData(
                database,
                repository,
                '${tmpDir.path}/unused.mp3',
              );
              var resetPlayback = 0;
              service = scaled(
                resetPlayback: () async => resetPlayback++,
                onTransition: (_) => throw StateError('ref disposed'),
              );

              await service.signOut(wipeLocalData: wipe);

              expect(credentials.password, isNull);
              expect(await database.serverDao.getActiveServer(), isNull);
              expect(resetPlayback, 1);
              expect(
                await database.starSyncDao.getPendingActions(),
                hasLength(wipe ? 0 : 1),
              );
            },
            skip: !sqliteAvailable,
          );
        }
      });
    });

    group('concurrent sign-out modes', () {
      late Completer<void> gate;
      late int wipes;
      late int keeps;
      late SignOutService held;

      setUp(() async {
        gate = Completer<void>();
        wipes = 0;
        keeps = 0;
        final cacheFile = File('${tmpDir.path}/race.mp3')
          ..writeAsStringSync('audio');
        await _seedAuthenticatedData(database, repository, cacheFile.path);
        // Counts the keep-data credential step through the real repository.
        final counting = _CountingRepository(
          database,
          credentials: credentials,
          onKeep: () => keeps++,
        );
        held = SessionLifecycleService(
          credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
          serverConfigRepository: counting,
          database: database,
          stopDownloads: () => gate.future,
          wipeServerData: (_) async {
            wipes++;
            await ServerDataResetService(database: database)
                .reset(fenceSync: true);
          },
        );
      });

      Future<void> expectWiped() async {
        expect(wipes, 1);
        expect(await database.serverDao.getRetainedServer(), isNull);
        expect(await database.select(database.artistsTable).get(), isEmpty);
      }

      test('a wipe asked during a keep-data sign-out still wipes', () async {
        final keep = held.signOut(wipeLocalData: false);
        final wipe = held.signOut(wipeLocalData: true);
        gate.complete();
        await Future.wait([keep, wipe]);
        await expectWiped();
      }, skip: !sqliteAvailable);

      test('a keep-data request during a wipe joins the wipe', () async {
        final wipe = held.signOut(wipeLocalData: true);
        final keep = held.signOut(wipeLocalData: false);
        expect(identical(wipe, keep), isTrue);
        gate.complete();
        await Future.wait([wipe, keep]);
        await expectWiped();
        expect(keeps, 0);
      }, skip: !sqliteAvailable);

      test('a third caller during the chained wipe joins the chain', () async {
        final keep = held.signOut(wipeLocalData: false);
        final wipe = held.signOut(wipeLocalData: true);
        final third = held.signOut(wipeLocalData: false);
        expect(identical(wipe, third), isTrue);
        gate.complete();
        await Future.wait([keep, wipe, third]);
        await expectWiped();
      }, skip: !sqliteAvailable);

      test(
        'a sign-in waiting on the pending sign-out survives a chained wipe',
        () async {
          final wipeGate = Completer<void>();
          var stops = 0;
          final chained = SessionLifecycleService(
            credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
            serverConfigRepository: repository,
            database: database,
            stopDownloads: () => ++stops == 1 ? gate.future : wipeGate.future,
            wipeServerData: (_) async {
              wipes++;
              await ServerDataResetService(database: database)
                  .reset(fenceSync: true);
            },
          );
          expect(chained.pendingSignOut, completes);
          final keep = chained.signOut(wipeLocalData: false);
          final wipe = chained.signOut(wipeLocalData: true);
          gate.complete();
          await keep; // the keep caller routes to login
          // What a sign-in path does: wait for the pending sign-out, then save.
          var saved = false;
          final signIn = () async {
            await chained.pendingSignOut;
            await repository.save(
              const ServerConfigModel(
                name: 'example.com',
                url: 'https://example.com',
                username: 'alice',
                password: 'new-secret',
                apiVersion: '1.16.1',
              ),
            );
            saved = true;
          }();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(saved, isFalse, reason: 'must wait for the chained wipe');
          wipeGate.complete();
          await Future.wait([wipe, signIn]);
          expect(wipes, 1);
          expect((await repository.getActiveServer())?.username, 'alice');
          expect(credentials.password, 'new-secret');
          await chained.pendingSignOut; // idle again: completes at once
        },
        skip: !sqliteAvailable,
      );

      test(
        'a wipe is chained even when the keep-data run had failing steps',
        () async {
          final wipeGate = Completer<void>();
          final failing = SessionLifecycleService(
            credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
            serverConfigRepository: _ThrowingKeepRepository(
              database,
              credentials: credentials,
            ),
            database: database,
            stopDownloads: () => gate.future,
            resetPlayback: () async => throw StateError('keep run step failed'),
            wipeServerData: (_) async {
              wipes++;
              await wipeGate.future;
              await ServerDataResetService(database: database)
                  .reset(fenceSync: true);
            },
          );
          final keep = failing.signOut(wipeLocalData: false);
          final wipe = failing.signOut(wipeLocalData: true);
          gate.complete();
          await keep; // the keep run's failures never reach its caller
          var pendingDone = false;
          unawaited(failing.pendingSignOut.then((_) => pendingDone = true));
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(pendingDone, isFalse, reason: 'the wipe is still running');
          wipeGate.complete();
          await wipe;
          await failing.pendingSignOut;
          await expectWiped();
        },
        skip: !sqliteAvailable,
      );

      test('the next sign-out after an upgraded pair starts fresh', () async {
        final keep = held.signOut(wipeLocalData: false);
        final wipe = held.signOut(wipeLocalData: true);
        gate.complete();
        await Future.wait([keep, wipe]);
        await expectWiped();
        final keepsBefore = keeps;
        await held.signOut(wipeLocalData: false);
        expect(wipes, 1);
        expect(keeps, keepsBefore + 1);
      }, skip: !sqliteAvailable);
    });

    test(
      'keep-data sign-out keeps unsent likes, ratings and plays for the same '
      'account',
      () async {
        await _seedAuthenticatedData(database, repository, '${tmpDir.path}/a');
        await database.starSyncDao.setRating(
          itemId: 'song-1',
          itemType: 'song',
          rating: 4,
        );
        final now = DateTime.now();
        await database.scrobbleDao.enqueue(
          songId: 'song-1',
          provider: 'listenbrainz',
          submission: true,
          sessionKey: 'lb',
          createdAt: now,
          nextAttemptAt: now,
          expiresAt: now.add(const Duration(days: 1)),
        );
        // Error 40 had put the like off for a day.
        final like = (await database.starSyncDao.getPendingActions()).first;
        await database.starSyncDao.recordFailure(
          like,
          errorType: 'authentication',
          retryAt: now.add(const Duration(days: 1)),
        );

        await service.signOut(wipeLocalData: false);
        await repository.save(
          const ServerConfigModel(
            url: 'https://example.com',
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
        );

        final pending = await database.starSyncDao.getPendingActions();
        expect(pending.map((row) => row.operation), ['star', 'rating']);
        expect(pending.map((row) => row.notBefore), everyElement(isNull));
        final plays = await database.select(database.scrobbleQueueTable).get();
        expect(plays.map((row) => row.provider), ['subsonic']);
      },
      skip: !sqliteAvailable,
    );

    test('unsent actions never survive into another account', () async {
      await _seedAuthenticatedData(database, repository, '${tmpDir.path}/a');
      await service.signOut(wipeLocalData: false);
      // Another account cannot take over the kept data and its queues.
      await expectLater(
        repository.save(
          const ServerConfigModel(
            url: 'https://example.com',
            username: 'bob',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
        ),
        throwsA(isA<RetainedServerMismatchException>()),
      );
      expect(await database.starSyncDao.getPendingActions(), hasLength(1));
      // The only way in is the data reset, which empties them.
      await ServerDataResetService(database: database).reset();

      expect(await database.starSyncDao.getPendingActions(), isEmpty);
      expect(await database.scrobbleDao.countEntries(), 0);
    }, skip: !sqliteAvailable);
  });
}

const _otherAccount = ServerConfigModel(
  url: 'https://other.example',
  username: 'bob',
  password: 'secret',
  apiVersion: '1.16.1',
);

Future<void> _seedAuthenticatedData(
  NavisDatabase database,
  ServerConfigRepository repository,
  String cacheFilePath,
) async {
  await repository.save(
    const ServerConfigModel(
      name: 'example.com',
      url: 'https://example.com',
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    ),
  );
  await database
      .into(database.appSettingsTable)
      .insert(
        AppSettingsTableCompanion.insert(
          id: const Value(1),
          updatedAt: DateTime.now(),
        ),
        mode: InsertMode.insertOrIgnore,
      );
  final server = await database.serverDao.getActiveServer();
  await database.librarySyncDao.enqueueWork(
    serverId: server!.id,
    kind: 'catalogSnapshot',
    priority: 1,
  );

  await database
      .into(database.artistsTable)
      .insert(ArtistsTableCompanion.insert(id: 'artist-1', name: 'Artist 1'));
  await database
      .into(database.albumsTable)
      .insert(
        AlbumsTableCompanion.insert(
          id: 'album-1',
          name: 'Album 1',
          artistId: const Value('artist-1'),
          artistName: const Value('Artist 1'),
        ),
      );
  await database
      .into(database.songsTable)
      .insert(
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Song 1',
          albumId: const Value('album-1'),
          artistId: const Value('artist-1'),
          albumName: const Value('Album 1'),
          artistName: const Value('Artist 1'),
        ),
      );
  await database
      .into(database.playlistsTable)
      .insert(
        PlaylistsTableCompanion.insert(id: 'playlist-1', name: 'Playlist 1'),
      );
  await database
      .into(database.playlistSongsTable)
      .insert(
        PlaylistSongsTableCompanion.insert(
          playlistId: 'playlist-1',
          songId: 'song-1',
          sortOrder: 0,
        ),
      );
  await database
      .into(database.playHistoryTable)
      .insert(
        PlayHistoryTableCompanion.insert(
          songId: 'song-1',
          playedAt: DateTime.now(),
        ),
      );
  await database
      .into(database.recentSearchesTable)
      .insert(
        RecentSearchesTableCompanion.insert(
          query: 'rock',
          searchedAt: DateTime.now(),
        ),
      );
  await database.cacheDao.upsertCachedTrack(
    CachedTracksTableCompanion.insert(
      songId: 'song-1',
      filePath: cacheFilePath,
      fileSize: 4,
      format: 'mp3',
      bitRate: const Value(320),
      lastAccessedAt: DateTime.now(),
      cacheType: CacheType.rolling,
      downloadStatus: DownloadStatus.complete,
    ),
  );
  await database.downloadQueueDao.enqueue(
    DownloadQueueTableCompanion.insert(
      songId: const Value('song-1'),
      status: DownloadStatus.queued,
      addedAt: DateTime.now(),
    ),
  );
  await database.playQueueDao.saveQueue(songIds: const ['song-1']);
  await database.starSyncDao.queueStarAction(
    itemId: 'song-1',
    itemType: 'song',
    action: 'star',
  );
  final now = DateTime.now();
  await database.scrobbleDao.enqueue(
    songId: 'song-1',
    provider: 'subsonic',
    submission: true,
    sessionKey: 'session-1',
    createdAt: now,
    nextAttemptAt: now,
    expiresAt: now.add(const Duration(days: 1)),
  );
  await database.listenBrainzFeedbackDao.queueFeedback(
    songId: 'song-1',
    score: 1,
    title: 'Song 1',
    artist: 'Artist 1',
  );
  // The inserts above are bare; the app's writers stamp the owner.
  await database.serverDao.claimOwnerlessRows(server.id);
}
