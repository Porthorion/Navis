import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:navis/src/features/cache/data/cache_system_upgrade_service.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';

import '../../../../helpers/test_database.dart';

final _package = PackageInfo(
  appName: 'Navis',
  packageName: 'navis',
  version: '1.4.3',
  buildNumber: '10403',
);

const _profile = ServerConfigModel(
  id: 1,
  url: 'https://example.test',
  username: 'fixture',
  password: '',
  apiVersion: '1.16.1',
);

Future<void> _saveProfile(NavisDatabase database) =>
    database.serverDao.saveServer(
      ServerConfigTableCompanion.insert(
        url: _profile.url,
        username: _profile.username,
        apiVersion: _profile.apiVersion,
      ),
    );

/// The app dies while the old library is being erased.
class _InterruptedReset extends LibraryCacheResetService {
  new(NavisDatabase database) : super(database: database);

  @override
  Future<void> reset({int? renewalEpoch}) =>
      Future<void>.error(StateError('interrupted'));
}

void main() {
  for (final (version, epoch) in [
    ('1.4.3', 1004),
    ('1.4.99+10499', 1004),
    ('1.5.0', 1005),
    ('1.5.7+10507', 1005),
    // A 1.6 dev build: its version name is 1.6.0.
    ('1.6.0+41634265', 1006),
    ('2.0.0', 2000),
  ]) {
    test('cache epoch for $version is $epoch', () {
      expect(CacheSystemUpgradeService.epochFromVersion(version), epoch);
    });
  }
  test('invalid cache epochs fail parsing', () {
    for (final version in ['unknown', '1.4', '-1.4.0', '1.1000.0']) {
      expect(
        () => CacheSystemUpgradeService.epochFromVersion(version),
        throwsFormatException,
      );
    }
  });

  for (final (stored, required) in <(int?, bool)>[
    (1004, false),
    (1003, true),
    (1005, true),
    (3, true),
    (0, true),
    (null, true),
  ]) {
    test(
      'committed catalog with epoch $stored needs reset: $required',
      () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        if (stored != null) {
          await database.cacheSystemStateDao.markVersion(stored);
        }
        final service = CacheSystemUpgradeService(
          database: database,
          cacheResetService: LibraryCacheResetService(database: database),
          triggerFullLibraryScan: () async => true,
          currentEpoch: () async => 1004,
          hasCommittedCatalog: () async => true,
        );
        expect(await service.needsReset(), required);
      },
      skip: !sqliteAvailable,
    );
  }

  for (final stored in <int?>[null, 3, 1003]) {
    test('never-synced profile adopts epoch from $stored', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _saveProfile(database);
      if (stored != null) {
        await database.cacheSystemStateDao.markVersion(stored);
      }
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(_profile),
            ),
            packageInfoProvider.overrideWith((ref) async => _package),
          ],
        ),
      );
      addTearDown(container.dispose);
      expect(
        await container.read(cacheSystemUpgradeNeededProvider.future),
        isFalse,
      );
      expect(await database.cacheSystemStateDao.getVersion(), 1004);
      expect(
        await container.refresh(cacheSystemUpgradeNeededProvider.future),
        isFalse,
      );
    }, skip: !sqliteAvailable);
  }

  test(
    'partial usable catalog renews and refreshes after acknowledgement',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _saveProfile(database);
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: const Value(1),
          currentGeneration: const Value(1),
          initialCatalogUsableAt: Value(DateTime.now()),
        ),
      );
      await database.cacheSystemStateDao.markVersion(1003);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(_profile),
            ),
            packageInfoProvider.overrideWith((ref) async => _package),
          ],
        ),
      );
      addTearDown(container.dispose);
      expect(
        await container.read(cacheSystemUpgradeNeededProvider.future),
        isTrue,
      );
      expect(container.read(cacheSystemUpgradeRequiredProvider), isTrue);
      await container
          .read(cacheSystemUpgradeServiceProvider)
          .markCurrentVersionAfterSuccessfulScan();
      expect(
        await container.refresh(cacheSystemUpgradeNeededProvider.future),
        isFalse,
      );
    },
    skip: !sqliteAvailable,
  );

  test('package metadata loading holds routing until it resolves', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _saveProfile(database);
    final package = Completer<PackageInfo>();
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: withTestDatabase(
        database,
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(_profile),
          ),
          packageInfoProvider.overrideWith((ref) => package.future),
        ],
      ),
    );
    addTearDown(container.dispose);
    expect(container.read(cacheSystemUpgradeRequiredProvider), isNull);
    package.complete(_package);
    expect(
      await container.read(cacheSystemUpgradeNeededProvider.future),
      isFalse,
    );
    expect(container.read(cacheSystemUpgradeRequiredProvider), isFalse);
  }, skip: !sqliteAvailable);

  test(
    'package metadata errors skip renewal without changing its marker',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _saveProfile(database);
      await database.cacheSystemStateDao.markVersion(3);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(_profile),
            ),
            packageInfoProvider.overrideWith(
              (ref) => throw StateError('Package unavailable'),
            ),
          ],
        ),
      );
      addTearDown(container.dispose);
      expect(
        await container.read(cacheSystemUpgradeNeededProvider.future),
        isFalse,
      );
      expect(container.read(cacheSystemUpgradeRequiredProvider), isFalse);
      expect(await database.cacheSystemStateDao.getVersion(), 3);
    },
    skip: !sqliteAvailable,
  );

  test(
    'stalled package metadata skips renewal without changing its marker',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _saveProfile(database);
      await database.cacheSystemStateDao.markVersion(3);
      final package = Completer<PackageInfo>();
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(_profile),
            ),
            packageInfoProvider.overrideWith((ref) => package.future),
          ],
        ),
      );
      addTearDown(container.dispose);
      expect(
        await container.read(cacheSystemUpgradeNeededProvider.future),
        isFalse,
      );
      expect(container.read(libraryCacheEpochProvider).requireValue, isNull);
      expect(container.read(cacheSystemUpgradeRequiredProvider), isFalse);
      expect(await database.cacheSystemStateDao.getVersion(), 3);
      package.complete(_package);
    },
    skip: !sqliteAvailable,
  );

  test('marker read errors keep renewal required', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _saveProfile(database);
    await database.customStatement('DROP TABLE cache_system_state');
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: withTestDatabase(
        database,
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(_profile),
          ),
          packageInfoProvider.overrideWith((ref) async => _package),
        ],
      ),
    );
    addTearDown(container.dispose);
    await expectLater(
      container.read(cacheSystemUpgradeNeededProvider.future),
      throwsA(isA<Exception>()),
    );
    expect(container.read(cacheSystemUpgradeRequiredProvider), isTrue);
  }, skip: !sqliteAvailable);

  for (final succeeds in [false, true]) {
    test('cache renewal stamps only a successful scan: $succeeds', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _saveProfile(database);
      await database.cacheSystemStateDao.markVersion(3);
      var scanCalls = 0;
      final service = CacheSystemUpgradeService(
        database: database,
        cacheResetService: LibraryCacheResetService(database: database),
        currentEpoch: () async => 1004,
        hasCommittedCatalog: () async => true,
        triggerFullLibraryScan: () async {
          scanCalls++;
          return succeeds;
        },
      );
      if (succeeds) {
        await service.resetAndMarkCurrent();
      } else {
        await expectLater(service.resetAndMarkCurrent(), throwsStateError);
      }
      expect(scanCalls, 1);
      expect(
        await database.cacheSystemStateDao.getVersion(),
        succeeds ? 1004 : 3,
      );
      expect(await service.needsReset(), !succeeds);
    }, skip: !sqliteAvailable);
  }

  test('a renewal is recorded before anything is erased', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final service = CacheSystemUpgradeService(
      database: database,
      cacheResetService: _InterruptedReset(database),
      currentEpoch: () async => 1006,
      hasCommittedCatalog: () async => true,
      triggerFullLibraryScan: () async => true,
    );
    await expectLater(service.resetRecoverableCache(1004), throwsStateError);
    expect(
      await database.cacheSystemStateDao.watchRenewalUnfinished().first,
      isTrue,
    );
  }, skip: !sqliteAvailable);

  test(
    'reset preserves device playlists, entries and provisional parents',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database
          .into(database.artistsTable)
          .insert(ArtistsTableCompanion.insert(id: 'artist', name: 'Artist'));
      await database
          .into(database.albumsTable)
          .insert(
            AlbumsTableCompanion.insert(
              id: 'album',
              name: 'Album',
              artistId: const Value('artist'),
            ),
          );
      for (final id in ['kept', 'server-only', 'unowned']) {
        await database
            .into(database.songsTable)
            .insert(
              SongsTableCompanion.insert(
                id: id,
                title: id,
                albumId: const Value('album'),
                artistId: const Value('artist'),
              ),
            );
      }
      await database.customStatement(
        "INSERT INTO playlists (id, name, is_local) VALUES ('local:list', 'Device list', 1), ('server', 'Server list', 0)",
      );
      await database.customStatement(
        "INSERT INTO playlist_songs VALUES ('local:list', 'kept', 0), ('local:list', 'kept', 1), ('server', 'server-only', 0)",
      );
      await database.customStatement(
        "INSERT INTO local_radio_stations (id, name, stream_url) VALUES ('local:radio', 'Radio', 'https://example.test/live')",
      );

      for (var reset = 0; reset < 2; reset++) {
        await LibraryCacheResetService(database: database).reset();
        await database.songIdentityDao
            .garbageCollectUnreferencedProvisionalMetadata();
        expect(
          await database.select(database.playlistsTable).get(),
          hasLength(2),
        );
        expect(
          (await database.playlistDao.watchPlaylistSongs('local:list').first)
              .map((s) => s.id),
          ['kept', 'kept'],
        );
        expect(
          await database.playlistDao.watchPlaylistSongs('server').first,
          isEmpty,
        );
        final song = (await database.select(database.songsTable).get()).single;
        expect(song.id, 'kept');
        expect(song.isProvisional, isTrue);
        expect(
          song.catalogAvailability,
          CatalogAvailability.pendingRebuild.name,
        );
        expect(
          (await database.select(database.albumsTable).get())
              .single
              .isProvisional,
          isTrue,
        );
        expect(
          (await database.select(database.artistsTable).get())
              .single
              .isProvisional,
          isTrue,
        );
        expect(
          await database
              .customSelect('SELECT * FROM local_radio_stations')
              .get(),
          hasLength(1),
        );
      }
      await database.libraryDao.retainOrRemoveServerSongs(
        await database.select(database.songsTable).get(),
      );
      expect(
        (await database.select(database.songsTable).get())
            .single
            .serverDeletedAt,
        isNotNull,
      );
      expect(
        await database.playlistDao.watchPlaylistSongs('local:list').first,
        hasLength(2),
      );
    },
    skip: !sqliteAvailable,
  );

  test('reset keeps the rows of finished downloads, and only those', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    // Same shape as `registerUnmatchedDownload` and retained downloads.
    final gone = DateTime(2026, 12, 1);
    for (final (id, deletedAt) in <(String, DateTime?)>[
      ('local-download', gone),
      ('local-no-download', gone),
      ('local-rolling', gone),
      ('server-download', null),
    ]) {
      await database
          .into(database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: id,
              title: 'Title $id',
              artistName: const Value('Folder'),
              serverDeletedAt: Value(deletedAt),
              catalogAvailability: Value(
                deletedAt == null
                    ? CatalogAvailability.present.name
                    : CatalogAvailability.confirmedMissing.name,
              ),
            ),
          );
    }
    for (final (id, type) in <(String, CacheType)>[
      ('local-download', CacheType.permanent),
      ('local-rolling', CacheType.rolling),
      ('server-download', CacheType.permanent),
    ]) {
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: id,
          filePath: '/tmp/navis_reset_none/$id.flac',
          fileSize: 5,
          format: 'flac',
          lastAccessedAt: DateTime.now(),
          cacheType: type,
          downloadStatus: DownloadStatus.complete,
        ),
      );
    }

    for (var round = 0; round < 2; round++) {
      await LibraryCacheResetService(database: database).reset();
      await database.songIdentityDao
          .garbageCollectUnreferencedProvisionalMetadata();

      final songs = await database.select(database.songsTable).get();
      expect(
        songs.map((song) => song.id),
        unorderedEquals(['local-download', 'server-download']),
      );
      // A live one waits for the rebuild (#1833).
      final live = songs.singleWhere((song) => song.id == 'server-download');
      expect(live.isProvisional, isTrue);
      expect(live.catalogAvailability, CatalogAvailability.pendingRebuild.name);
      // The retained-download shape is untouched: not provisional, still
      // confirmed missing, metadata intact, nothing re-queued for rebuild.
      final song = songs.singleWhere((song) => song.id == 'local-download');
      expect(song.title, 'Title local-download');
      expect(song.artistName, 'Folder');
      expect(song.serverDeletedAt, gone);
      expect(song.isProvisional, isFalse);
      expect(
        song.catalogAvailability,
        CatalogAvailability.confirmedMissing.name,
      );
      expect(
        (await database.cacheDao.getCachedTracks()).map((t) => t.songId),
        unorderedEquals(['local-download', 'server-download']),
      );
    }
  }, skip: !sqliteAvailable);

  test(
    'reset removes recoverable cache and metadata but keeps downloads',
    () async {
      final database = NavisDatabase(NativeDatabase.memory());
      final directory = await Directory.systemTemp.createTemp(
        'navis_cache_reset_',
      );
      addTearDown(() async {
        await database.close();
        if (directory.existsSync()) {
          await directory.delete(recursive: true);
        }
      });

      final rollingPath = '${directory.path}/rolling.mp3';
      final downloadPath = '${directory.path}/download.mp3';
      await File(rollingPath).writeAsString('rolling');
      await File('$rollingPath.part').writeAsString('part');
      await File(downloadPath).writeAsString('download');
      var clearCoverArtCalls = 0;

      await database
          .into(database.artistsTable)
          .insert(ArtistsTableCompanion.insert(id: 'artist-1', name: 'Artist'));
      await database
          .into(database.albumsTable)
          .insert(
            AlbumsTableCompanion.insert(
              id: 'album-1',
              name: 'Album',
              artistId: const Value('artist-1'),
            ),
          );
      await database
          .into(database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: 'song-1',
              title: 'Song',
              albumId: const Value('album-1'),
              artistId: const Value('artist-1'),
            ),
          );
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: rollingPath,
          fileSize: 7,
          format: 'mp3',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
        ),
      );
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'download-1',
          filePath: downloadPath,
          fileSize: 8,
          format: 'mp3',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
      );

      await LibraryCacheResetService(
        database: database,
        clearCoverArt: () async => clearCoverArtCalls += 1,
      ).reset();

      expect(File(rollingPath).existsSync(), isFalse);
      expect(File('$rollingPath.part').existsSync(), isFalse);
      expect(File(downloadPath).existsSync(), isTrue);
      expect(await database.cacheDao.getCachedTracks(), hasLength(1));
      expect(
        (await database.cacheDao.getCachedTracks()).single.songId,
        'download-1',
      );
      expect(await database.select(database.songsTable).get(), isEmpty);
      expect(await database.select(database.albumsTable).get(), isEmpty);
      expect(await database.select(database.artistsTable).get(), isEmpty);
      expect(clearCoverArtCalls, 1);
    },
    skip: !sqliteAvailable,
  );

  test('a library cache reset keeps the Performance Mode rows', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final dao = database.cacheSystemStateDao;
    await dao.markVersion(1, id: CacheSystemStateDao.performanceModeId);
    await dao.markVersion(11, id: CacheSystemStateDao.performanceTierId);

    await LibraryCacheResetService(database: database).reset();

    expect(await dao.getVersion(id: CacheSystemStateDao.performanceModeId), 1);
    expect(await dao.getVersion(id: CacheSystemStateDao.performanceTierId), 11);
  }, skip: !sqliteAvailable);

  group('2.0 Home defaults', () {
    const customOrder = '["recently_added","jump_back_in"]';
    const customHidden = '["quick_picks"]';
    const otherOrder = '["albums","artists"]';

    CacheSystemUpgradeService serviceFor(
      NavisDatabase database, {
      int epoch = 1006,
      bool scan = true,
    }) => CacheSystemUpgradeService(
      database: database,
      cacheResetService: LibraryCacheResetService(database: database),
      triggerFullLibraryScan: () async => scan,
      currentEpoch: () async => epoch,
      hasCommittedCatalog: () async => true,
    );

    Future<void> seedExistingInstall(NavisDatabase database) async {
      await database.appSettingsDao.completeOnboarding(1);
      await database.appSettingsDao.updateHomeSectionOrder(customOrder);
      await database.appSettingsDao.updateHomeSectionsHidden(customHidden);
      await database.appSettingsDao.updateLibraryPageOrder(otherOrder);
    }

    Future<int?> marker(NavisDatabase database) => database.cacheSystemStateDao
        .getVersion(id: CacheSystemStateDao.homeDefaultsId);

    ProviderContainer containerFor(
      NavisDatabase database, {
      CacheSystemUpgradeService? service,
    }) {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(_profile),
            ),
            packageInfoProvider.overrideWith((ref) async => _package),
            if (service != null)
              cacheSystemUpgradeServiceProvider.overrideWithValue(service),
          ],
        ),
      );
      addTearDown(container.dispose);
      return container;
    }

    test('1.5.x upgrade resets Home once and leaves other settings', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await seedExistingInstall(database);
      await database.cacheSystemStateDao.markVersion(1005);
      final before = (await database.appSettingsDao.getSettings())!;
      await serviceFor(database).applyHomeDefaultsOnce();
      final after = (await database.appSettingsDao.getSettings())!;
      expect(after.homeSectionOrder, isNull);
      expect(after.homeSectionsHidden, isNull);
      expect(after.libraryPageOrder, otherOrder);
      expect(
        after.copyWith(
          homeSectionOrder: const Value(customOrder),
          homeSectionsHidden: const Value(customHidden),
          updatedAt: before.updatedAt,
        ),
        before,
      );
      expect(await marker(database), 1006);
      expect(await database.cacheSystemStateDao.getVersion(), 1005);
    }, skip: !sqliteAvailable);

    test(
      '1.6 dev install without marker resets once via the provider',
      () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        await _saveProfile(database);
        await seedExistingInstall(database);
        await database.cacheSystemStateDao.markVersion(1006);
        final container = containerFor(database);
        expect(
          await container.read(cacheSystemUpgradeNeededProvider.future),
          isFalse,
        );
        var settings = (await database.appSettingsDao.getSettings())!;
        expect(settings.homeSectionOrder, isNull);
        expect(settings.homeSectionsHidden, isNull);
        expect(await marker(database), 1006);
        // The next launch does nothing.
        await database.appSettingsDao.updateHomeSectionOrder(customOrder);
        expect(
          await container.refresh(cacheSystemUpgradeNeededProvider.future),
          isFalse,
        );
        settings = (await database.appSettingsDao.getSettings())!;
        expect(settings.homeSectionOrder, customOrder);
      },
      skip: !sqliteAvailable,
    );

    test('second call is a no-op', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await seedExistingInstall(database);
      final service = serviceFor(database);
      await service.applyHomeDefaultsOnce();
      await database.appSettingsDao.updateHomeSectionOrder(customOrder);
      await database.appSettingsDao.updateHomeSectionsHidden(customHidden);
      await service.applyHomeDefaultsOnce();
      final settings = (await database.appSettingsDao.getSettings())!;
      expect(settings.homeSectionOrder, customOrder);
      expect(settings.homeSectionsHidden, customHidden);
    }, skip: !sqliteAvailable);

    test('fresh install only records the marker', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final service = serviceFor(database);
      await service.applyHomeDefaultsOnce();
      expect(await marker(database), 1006);
      expect(
        (await database.appSettingsDao.getSettings())?.homeSectionOrder,
        isNull,
      );
      // A pre-seeded value on a fresh install proves the branch, not null-over-null.
      final other = createTestDatabase();
      addTearDown(other.close);
      await other.appSettingsDao.updateHomeSectionOrder(customOrder);
      await serviceFor(other).applyHomeDefaultsOnce();
      expect(
        (await other.appSettingsDao.getSettings())!.homeSectionOrder,
        customOrder,
      );
      expect(await marker(other), 1006);
      // The user later completes onboarding and customises: it survives.
      await other.appSettingsDao.completeOnboarding(1);
      await other.appSettingsDao.updateHomeSectionsHidden(customHidden);
      await serviceFor(other).applyHomeDefaultsOnce();
      final settings = (await other.appSettingsDao.getSettings())!;
      expect(settings.homeSectionOrder, customOrder);
      expect(settings.homeSectionsHidden, customHidden);
    }, skip: !sqliteAvailable);

    test('failure is silent and retries next launch', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _saveProfile(database);
      await seedExistingInstall(database);
      await database.cacheSystemStateDao.markVersion(1006);
      final container = containerFor(
        database,
        service: _ThrowingHomeDefaultsService(database),
      );
      expect(
        await container.read(cacheSystemUpgradeNeededProvider.future),
        isFalse,
      );
      expect(container.read(cacheSystemUpgradeRequiredProvider), isFalse);
      expect(await marker(database), isNull);
      expect(
        (await database.appSettingsDao.getSettings())!.homeSectionOrder,
        customOrder,
      );
    }, skip: !sqliteAvailable);

    test('reset and marker commit together', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await seedExistingInstall(database);
      await database.customStatement(
        'CREATE TRIGGER fail_marker BEFORE INSERT ON cache_system_state '
        "WHEN NEW.id = 2 BEGIN SELECT RAISE(ABORT, 'boom'); END",
      );
      final service = serviceFor(database);
      await expectLater(service.applyHomeDefaultsOnce(), throwsA(anything));
      var settings = (await database.appSettingsDao.getSettings())!;
      expect(settings.homeSectionOrder, customOrder);
      expect(settings.homeSectionsHidden, customHidden);
      expect(await marker(database), isNull);
      await database.customStatement('DROP TRIGGER fail_marker');
      await service.applyHomeDefaultsOnce();
      settings = (await database.appSettingsDao.getSettings())!;
      expect(settings.homeSectionOrder, isNull);
      expect(await marker(database), 1006);
    }, skip: !sqliteAvailable);

    for (final path in [
      'cache upgrade rebuild',
      'manual cache reset',
      'sign-out wipe',
    ]) {
      test('marker survives $path and Home is not reset again', () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        await _saveProfile(database);
        await seedExistingInstall(database);
        await database.cacheSystemStateDao.markVersion(1005);
        final service = serviceFor(database);
        await service.applyHomeDefaultsOnce();
        expect(await marker(database), 1006);
        await database.appSettingsDao.updateHomeSectionOrder(customOrder);
        if (path == 'cache upgrade rebuild') {
          await service.resetAndMarkCurrent();
          expect(await database.cacheSystemStateDao.getVersion(), 1006);
        } else if (path == 'manual cache reset') {
          await LibraryCacheResetService(database: database).reset();
        } else {
          await ServerDataResetService(database: database)
              .reset(fenceSync: true);
        }
        expect(await marker(database), 1006);
        await service.applyHomeDefaultsOnce();
        expect(
          (await database.appSettingsDao.getSettings())!.homeSectionOrder,
          customOrder,
        );
      }, skip: !sqliteAvailable);
    }
  });

  group('2.0 Now Playing defaults', () {
    CacheSystemUpgradeService serviceFor(NavisDatabase database) =>
        CacheSystemUpgradeService(
          database: database,
          cacheResetService: LibraryCacheResetService(database: database),
          triggerFullLibraryScan: () async => true,
          currentEpoch: () async => 1006,
          hasCommittedCatalog: () async => true,
        );

    Future<int?> marker(NavisDatabase database) => database.cacheSystemStateDao
        .getVersion(id: CacheSystemStateDao.npDefaultsId);

    Future<NavisDatabase> install({
      required String layout,
      required String background,
      String? lookId,
    }) async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.appSettingsDao.completeOnboarding(1);
      await database.appSettingsDao.updateNowPlayingLayout(layout);
      await database.appSettingsDao.updateNowPlayingBackground(background);
      if (lookId != null) {
        // A real Look selection stores the baseline the save bar compares
        // against; without it isAppearanceLookModified is always false.
        final installed = await SettingsRepository(database.appSettingsDao)
            .getSettings();
        await database.appSettingsDao.updateAppearanceLooks(
          selectedLookId: lookId,
          looksJson: encodeAppearanceLooks(
            const [],
            AppearanceLookBaseline(
              lookId: lookId,
              snapshot: AppearanceSnapshot.capture(installed),
            ),
          ),
        );
      }
      return database;
    }

    Future<(String, String)> values(NavisDatabase database) async {
      final row = (await database.appSettingsDao.getSettings())!;
      return (row.nowPlayingLayout, row.nowPlayingBackground);
    }

    test('fresh installs default to Cover First and Artwork', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      expect(await values(database), ('coverFirst', 'artwork'));
      await serviceFor(database).applyNowPlayingDefaultsOnce();
      expect(await values(database), ('coverFirst', 'artwork'));
      expect(await marker(database), 1006);
    }, skip: !sqliteAvailable);

    test('classic + tinted with no Look moves once', () async {
      final database = await install(layout: 'classic', background: 'tinted');
      final service = serviceFor(database);
      await service.applyNowPlayingDefaultsOnce();
      expect(await values(database), ('coverFirst', 'artwork'));
      expect(await marker(database), 1006);
      // Once only: a later deliberate return to the old pair stays.
      await database.appSettingsDao.updateNowPlayingLayout('classic');
      await database.appSettingsDao.updateNowPlayingBackground('tinted');
      await service.applyNowPlayingDefaultsOnce();
      expect(await values(database), ('classic', 'tinted'));
    }, skip: !sqliteAvailable);

    for (final (layout, background) in [
      ('classic', 'plain'),
      ('classic', 'artwork'),
      ('upNext', 'tinted'),
      ('upNext', 'artwork'),
      ('coverFirst', 'tinted'),
    ]) {
      test('$layout + $background is kept', () async {
        final database = await install(layout: layout, background: background);
        await serviceFor(database).applyNowPlayingDefaultsOnce();
        expect(await values(database), (layout, background));
        expect(await marker(database), 1006);
      }, skip: !sqliteAvailable);
    }

    for (final lookId in ['starter.navis', 'starter.evening']) {
      test('$lookId selected keeps classic + tinted, no save bar', () async {
        final database = await install(
          layout: 'classic',
          background: 'tinted',
          lookId: lookId,
        );
        final repository = SettingsRepository(database.appSettingsDao);
        // The baseline is live, so moving the layout would turn the bar on.
        expect(
          activeAppearanceLookBaseline(await repository.getSettings()),
          isNotNull,
        );
        await serviceFor(database).applyNowPlayingDefaultsOnce();
        expect(await values(database), ('classic', 'tinted'));
        final settings = await repository.getSettings();
        expect(activeAppearanceLookBaseline(settings)?.lookId, lookId);
        expect(isAppearanceLookModified(settings), isFalse);
      }, skip: !sqliteAvailable);
    }

    test('failure leaves the marker unset and the values untouched', () async {
      final database = await install(layout: 'classic', background: 'tinted');
      await database.customStatement(
        'CREATE TRIGGER fail_marker BEFORE INSERT ON cache_system_state '
        "WHEN NEW.id = 3 BEGIN SELECT RAISE(ABORT, 'boom'); END",
      );
      final service = serviceFor(database);
      await expectLater(
        service.applyNowPlayingDefaultsOnce(),
        throwsA(anything),
      );
      expect(await values(database), ('classic', 'tinted'));
      expect(await marker(database), isNull);
      await database.customStatement('DROP TRIGGER fail_marker');
      await service.applyNowPlayingDefaultsOnce();
      expect(await values(database), ('coverFirst', 'artwork'));
    }, skip: !sqliteAvailable);

    test('the provider applies it before Home, then never again', () async {
      final database = await install(layout: 'classic', background: 'tinted');
      await _saveProfile(database);
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(_profile),
            ),
            packageInfoProvider.overrideWith((ref) async => _package),
          ],
        ),
      );
      addTearDown(container.dispose);
      await container.read(cacheSystemUpgradeNeededProvider.future);
      expect(await values(database), ('coverFirst', 'artwork'));
      expect(await marker(database), 1006);
    }, skip: !sqliteAvailable);

    for (final path in ['manual cache reset', 'sign-out wipe']) {
      test('marker survives $path', () async {
        final database = await install(layout: 'classic', background: 'tinted');
        final service = serviceFor(database);
        await service.applyNowPlayingDefaultsOnce();
        if (path == 'manual cache reset') {
          await LibraryCacheResetService(database: database).reset();
        } else {
          await ServerDataResetService(database: database)
              .reset(fenceSync: true);
        }
        expect(await marker(database), 1006);
        await database.appSettingsDao.updateNowPlayingLayout('classic');
        await database.appSettingsDao.updateNowPlayingBackground('tinted');
        await service.applyNowPlayingDefaultsOnce();
        expect(await values(database), ('classic', 'tinted'));
      }, skip: !sqliteAvailable);
    }
  });

  group("QU1 Cover with What's Next retired on phones", () {
    CacheSystemUpgradeService serviceFor(NavisDatabase database) =>
        CacheSystemUpgradeService(
          database: database,
          cacheResetService: LibraryCacheResetService(database: database),
          triggerFullLibraryScan: () async => true,
          currentEpoch: () async => 1006,
          hasCommittedCatalog: () async => true,
        );

    Future<int?> marker(NavisDatabase database) => database.cacheSystemStateDao
        .getVersion(id: CacheSystemStateDao.nowPlayingLayoutRetiredId);

    Future<String> layout(NavisDatabase database) async =>
        (await database.appSettingsDao.getSettings())!.nowPlayingLayout;

    Future<NavisDatabase> install(String stored) async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.appSettingsDao.updateNowPlayingLayout(stored);
      return database;
    }

    test('a phone with upNext moves to Cover First once', () async {
      final database = await install('upNext');
      final service = serviceFor(database);
      await service.applyNowPlayingLayoutRetiredOnce(phone: true);
      expect(await layout(database), 'coverFirst');
      expect(await marker(database), 1006);
      // Once only: a later deliberate pick on a tablet-class device stays.
      await database.appSettingsDao.updateNowPlayingLayout('upNext');
      await service.applyNowPlayingLayoutRetiredOnce(phone: true);
      expect(await layout(database), 'upNext');
    }, skip: !sqliteAvailable);

    for (final stored in ['classic', 'coverFirst']) {
      test('a phone with $stored keeps it, marker written', () async {
        final database = await install(stored);
        await serviceFor(database)
            .applyNowPlayingLayoutRetiredOnce(phone: true);
        expect(await layout(database), stored);
        expect(await marker(database), 1006);
      }, skip: !sqliteAvailable);
    }

    test('a phone with a Look selected keeps upNext, no save bar, marker '
        'written', () async {
      final database = await install('upNext');
      const lookId = 'starter.navis';
      final repository = SettingsRepository(database.appSettingsDao);
      // A real Look selection stores the baseline the save bar compares
      // against; the Look carries upNext, so moving the layout would turn the
      // Update bar on (Look matching compares nowPlayingLayout).
      await database.appSettingsDao.updateAppearanceLooks(
        selectedLookId: lookId,
        looksJson: encodeAppearanceLooks(
          const [],
          AppearanceLookBaseline(
            lookId: lookId,
            snapshot: AppearanceSnapshot.capture(
              await repository.getSettings(),
            ),
          ),
        ),
      );
      await serviceFor(database).applyNowPlayingLayoutRetiredOnce(phone: true);
      expect(await layout(database), 'upNext');
      expect(await marker(database), 1006);
      final settings = await repository.getSettings();
      expect(activeAppearanceLookBaseline(settings)?.lookId, lookId);
      expect(isAppearanceLookModified(settings), isFalse);
    }, skip: !sqliteAvailable);

    test('a tablet or desktop keeps upNext, marker written', () async {
      final database = await install('upNext');
      final service = serviceFor(database);
      await service.applyNowPlayingLayoutRetiredOnce(phone: false);
      expect(await layout(database), 'upNext');
      expect(await marker(database), 1006);
      // The marker is spent: even on a phone later, nothing moves.
      await service.applyNowPlayingLayoutRetiredOnce(phone: true);
      expect(await layout(database), 'upNext');
    }, skip: !sqliteAvailable);

    test(
      'failure leaves the value and marker untouched, retry works',
      () async {
        final database = await install('upNext');
        await database.customStatement(
          'CREATE TRIGGER fail_marker BEFORE INSERT ON cache_system_state '
          "WHEN NEW.id = 6 BEGIN SELECT RAISE(ABORT, 'boom'); END",
        );
        final service = serviceFor(database);
        await expectLater(
          service.applyNowPlayingLayoutRetiredOnce(phone: true),
          throwsA(anything),
        );
        expect(await layout(database), 'upNext');
        expect(await marker(database), isNull);
        await database.customStatement('DROP TRIGGER fail_marker');
        await service.applyNowPlayingLayoutRetiredOnce(phone: true);
        expect(await layout(database), 'coverFirst');
      },
      skip: !sqliteAvailable,
    );

    test('the provider logs a failure and the app still opens', () async {
      final database = await install('upNext');
      await _saveProfile(database);
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(_profile),
            ),
            packageInfoProvider.overrideWith((ref) async => _package),
            cacheSystemUpgradeServiceProvider.overrideWithValue(
              _ThrowingLayoutRetiredService(database),
            ),
          ],
        ),
      );
      addTearDown(container.dispose);
      // The provider swallows the failure: it still answers, no throw.
      await container.read(cacheSystemUpgradeNeededProvider.future);
      expect(await layout(database), 'upNext');
      expect(await marker(database), isNull);
    }, skip: !sqliteAvailable);
  });
}

class _ThrowingLayoutRetiredService extends CacheSystemUpgradeService {
  new(NavisDatabase database)
    : super(
        database: database,
        cacheResetService: LibraryCacheResetService(database: database),
        triggerFullLibraryScan: () async => true,
        currentEpoch: () async => 1006,
        hasCommittedCatalog: () async => true,
      );

  @override
  Future<void> applyNowPlayingLayoutRetiredOnce({required bool phone}) =>
      throw StateError('boom');
}

class _ThrowingHomeDefaultsService extends CacheSystemUpgradeService {
  new(NavisDatabase database)
    : super(
        database: database,
        cacheResetService: LibraryCacheResetService(database: database),
        triggerFullLibraryScan: () async => true,
        currentEpoch: () async => 1006,
        hasCommittedCatalog: () async => true,
      );

  @override
  Future<void> applyHomeDefaultsOnce() => throw StateError('boom');
}
