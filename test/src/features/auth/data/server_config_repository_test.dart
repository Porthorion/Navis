import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:navis/src/api/models/server_capabilities.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/utils/app_logger.dart';

import '../../../../helpers/test_database.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage;

class _FakeCredentialStore implements ServerUrlCredentialStore {
  /// Entries by `id_key`. [password] and [userInfo] are the bare profile's.
  final passwords = <String, String?>{};
  final userInfos = <String, String?>{};

  /// Profiles whose password cannot be read.
  final unreadable = <String>{};

  String? get password => passwords[''];
  set password(String? value) => passwords[''] = value;
  String? get userInfo => userInfos[''];
  set userInfo(String? value) => userInfos[''] = value;

  bool failUserInfoRead = false;
  int userInfoSaves = 0;
  int clearCalls = 0;

  @override
  Future<void> saveUserInfo(String userInfo, {String idKey = ''}) async {
    userInfoSaves++;
    userInfos[idKey] = userInfo;
  }

  @override
  Future<String?> readUserInfo({String idKey = ''}) async {
    if (failUserInfoRead) throw const CredentialReadException();
    return userInfos[idKey];
  }

  @override
  Future<void> clearUserInfo({String idKey = ''}) async =>
      userInfos.remove(idKey);

  @override
  Future<void> clearPassword({String idKey = ''}) async {
    clearCalls++;
    passwords.remove(idKey);
  }

  @override
  Future<String?> readPassword({String idKey = ''}) async {
    if (unreadable.contains(idKey)) throw const CredentialReadException();
    return passwords[idKey];
  }

  @override
  Future<void> savePassword(String password, {String idKey = ''}) async {
    passwords[idKey] = password;
  }
}

/// Runs [onSaved] right after the password is stored, like another reader of
/// the active server landing between save()'s two writes.
class _LoggingCredentialStore extends _FakeCredentialStore {
  new(this.log);

  final List<String> log;

  @override
  Future<String?> readPassword({String idKey = ''}) {
    log.add('password');
    return super.readPassword(idKey: idKey);
  }
}

class _ReadDuringSaveCredentialStore extends _FakeCredentialStore {
  Future<void> Function()? onSaved;

  @override
  Future<void> savePassword(String password, {String idKey = ''}) async {
    await super.savePassword(password, idKey: idKey);
    await onSaved?.call();
  }
}

class _LogLines extends LogOutput {
  final lines = <String>[];

  @override
  void output(OutputEvent event) => lines.addAll(event.lines);
}

/// A real keychain's behaviour over [persisted], by literal entry name.
_MockSecureStorage _mapStorage(Map<String, String> persisted) {
  final storage = _MockSecureStorage();
  when(
    () => storage.write(
      key: any(named: 'key'),
      value: any(named: 'value'),
    ),
  ).thenAnswer((invocation) async {
    persisted[invocation.namedArguments[#key]! as String] =
        invocation.namedArguments[#value]! as String;
  });
  when(() => storage.read(key: any(named: 'key'))).thenAnswer(
    (invocation) async => persisted[invocation.namedArguments[#key]! as String],
  );
  when(() => storage.delete(key: any(named: 'key')))
      .thenAnswer((invocation) async {
        persisted.remove(invocation.namedArguments[#key]);
      });
  return storage;
}

/// The first read after [held] is set answers with what was stored then, and
/// only once [held] completes.
class _HeldReadCredentialStore extends _ReadDuringSaveCredentialStore {
  Completer<void>? held;
  var reading = Completer<void>();

  @override
  Future<String?> readPassword({String idKey = ''}) async {
    final value = password;
    final gate = held;
    held = null;
    if (gate != null) {
      reading.complete();
      await gate.future;
    }
    return value;
  }
}

class _ThrowingCredentialStore implements SecureCredentialStore {
  new({this.throwOnRead = false});

  final bool throwOnRead;

  @override
  Future<void> clearPassword({String idKey = ''}) async {}

  @override
  Future<String?> readPassword({String idKey = ''}) async {
    if (throwOnRead) {
      throw const CredentialReadException();
    }
    return null;
  }

  @override
  Future<void> savePassword(String password, {String idKey = ''}) async {}
}

void main() {
  test(
    'clone diagnostics credential clear never mutates backing storage',
    () async {
      final backing = _FakeCredentialStore()..password = 'real-secret';
      final clone = CloneDiagnosticsCredentialStore(backing);

      expect(await clone.readPassword(), 'real-secret');
      await clone.clearPassword();

      expect(await clone.readPassword(), isNull);
      expect(backing.password, 'real-secret');
      expect(backing.clearCalls, 0);
    },
  );

  test(
    'clone diagnostics can seed its isolated credential from a file',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-clone-credentials-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final credentialFile = File('${directory.path}/password')
        ..writeAsStringSync('fixture-secret\n');
      final backing = _FakeCredentialStore()..password = 'real-secret';
      final clone = CloneDiagnosticsCredentialStore(
        backing,
        credentialPath: credentialFile.path,
      );

      expect(await clone.readPassword(), 'fixture-secret');
      await clone.clearPassword();

      expect(await clone.readPassword(), isNull);
      expect(backing.password, 'real-secret');
      expect(backing.clearCalls, 0);
    },
  );

  test('clone diagnostics shares one concurrent credential load', () async {
    final backing = _FakeCredentialStore()..password = 'fixture-secret';
    final clone = CloneDiagnosticsCredentialStore(backing);

    final values = await Future.wait([
      clone.readPassword(),
      clone.readPassword(),
    ]);

    expect(values, everyElement('fixture-secret'));
  });

  test('URL secure storage failure uses memory only and clears it', () async {
    final storage = _MockSecureStorage();
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenThrow(StateError('unavailable'));
    when(() => storage.read(key: any(named: 'key')))
        .thenThrow(StateError('unavailable'));
    when(() => storage.delete(key: any(named: 'key')))
        .thenThrow(StateError('unavailable'));
    final store = FlutterSecureCredentialStore(storage: storage);
    await store.saveUserInfo('proxy:fixture');
    expect(await store.readUserInfo(), 'proxy:fixture');
    await store.clearUserInfo();
    // Neither the delete nor the empty overwrite worked, so the clear is
    // remembered instead of reporting the unreadable keychain.
    expect(await store.readUserInfo(), isNull);
    verify(
      () => storage.write(
        key: 'navis.auth.active_server.user_info',
        value: 'proxy:fixture',
      ),
    ).called(3);
  });

  group('ServerConfigRepository', () {
    late NavisDatabase database;
    late _FakeCredentialStore credentials;
    late ServerConfigRepository repository;

    setUp(() {
      resetUnclearableSecureKeys();
      database = createTestDatabase();
      credentials = _FakeCredentialStore();
      repository = ServerConfigRepository(database, credentials: credentials);
    });

    tearDown(() async {
      await database.close();
    });

    // A sign-out that lands while the keys load must still be seen.
    test('the keys are loaded before the password is read', () async {
      final log = <String>[];
      final logged = createTestDatabase(
        interceptor: KeyReads()..onRead = () => log.add('keys'),
      );
      addTearDown(logged.close);
      await logged.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.com',
          username: 'alice',
          apiVersion: '1.16.1',
          isAuthenticated: const Value(true),
        ),
      );
      final store = _LoggingCredentialStore(log)..password = 'secret';
      log.clear();

      await ServerConfigRepository(
        logged,
        credentials: store,
      ).getActiveServer();

      expect(log, ['keys', 'password']);
    });

    group('a sign-in claims what has no owner', () {
      const config = ServerConfigModel(
        url: 'https://example.com/music',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      );
      // Everything that waits to be sent to, or was read for, an account.
      const waiting = [
        'star_sync_queue',
        'scrobble_queue',
        'listenbrainz_feedback_queue',
        'library_sync_local_mutations',
        'download_queue',
        'parent_moves',
        // No foreign key to the server, so they can outlive it.
        'library_sync_candidate_songs',
        'library_sync_candidate_albums',
        'library_sync_candidate_artists',
      ];

      Future<int> count(String table) async =>
          (await database
                  .customSelect('SELECT COUNT(*) AS c FROM $table')
                  .getSingle())
              .read<int>('c');

      Future<List<Object?>> column(String sql) async => [
        for (final row in await database.customSelect(sql).get())
          row.data.values.first,
      ];

      Future<void> seedOwnerless() async {
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(
            id: 's',
            title: 't',
            starred: Value(DateTime(2026)),
            userRating: const Value(4),
          ),
        ]);
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(
            id: 'al',
            name: 'n',
            starred: Value(DateTime(2026)),
            userRating: const Value(5),
          ),
        ]);
        await database.libraryDao.upsertArtists([
          ArtistsTableCompanion.insert(
            id: 'ar',
            name: 'n',
            starred: Value(DateTime(2026)),
          ),
        ]);
        await database.playlistDao.upsertPlaylists([
          PlaylistsTableCompanion.insert(id: 'pl', name: 'n'),
        ]);
        await database.playlistDao.createLocalPlaylist('device', const ['s']);
      }

      Future<void> seedWaiting() async {
        // The second like has no library row at all.
        for (final (id, operation, action) in [
          ('s', 'star', 'star'),
          ('gone', 'star', 'star'),
          ('s', 'rating', '4'),
        ]) {
          await database.starSyncDao.queueAction(
            itemId: id,
            itemType: 'song',
            operation: operation,
            action: action,
            queuedAt: DateTime(2026),
          );
        }
        for (final provider in ['subsonic', 'listenbrainz']) {
          await database.customStatement(
            'INSERT INTO scrobble_queue (song_id, provider, submission, '
            'created_at, next_attempt_at, expires_at, session_key) '
            "VALUES ('s', '$provider', 1, 0, 0, 0, 'k')",
          );
        }
        await database.customStatement(
          'INSERT INTO listenbrainz_feedback_queue (song_id, score, title, '
          "artist, queued_at, next_attempt_at) VALUES ('s', 1, 't', 'a', 0, 0)",
        );
        await database.customStatement(
          'INSERT INTO library_sync_local_mutations (entity_type, entity_id, '
          "operation, created_at) VALUES ('song', 's', 'star', 0)",
        );
        await database.customStatement(
          'INSERT INTO download_queue (song_id, status, added_at) '
          "VALUES ('s', 'queued', 0)",
        );
        await database.customStatement(
          'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
          "VALUES ('album', 'al', 's', 'next')",
        );
        await database
            .into(database.librarySyncCandidateSongsTable)
            .insert(
              LibrarySyncCandidateSongsTableCompanion.insert(
                serverId: 3,
                generation: 1,
                id: 's',
                title: 't',
              ),
            );
        await database
            .into(database.librarySyncCandidateAlbumsTable)
            .insert(
              LibrarySyncCandidateAlbumsTableCompanion.insert(
                serverId: 3,
                generation: 1,
                id: 'al',
                name: 'n',
              ),
            );
        await database
            .into(database.librarySyncCandidateArtistsTable)
            .insert(
              LibrarySyncCandidateArtistsTableCompanion.insert(
                serverId: 3,
                generation: 1,
                id: 'ar',
                name: 'n',
              ),
            );
      }

      // The likes and ratings on the rows of one kind of library table.
      Future<List<Object?>> annotations() async => [
        ...await column(
          'SELECT COALESCE(starred, user_rating) IS NOT NULL FROM songs',
        ),
        ...await column(
          'SELECT COALESCE(starred, user_rating) IS NOT NULL FROM albums',
        ),
        ...await column('SELECT starred IS NOT NULL FROM artists'),
      ];

      test('claimed likes and ratings are never queued again', () async {
        await seedOwnerless();
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(id: 's2', title: 't'),
        ]);
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(id: 'al2', name: 'n'),
        ]);
        await database.libraryDao.upsertArtists([
          ArtistsTableCompanion.insert(id: 'ar2', name: 'n'),
        ]);

        await repository.save(config);

        expect(await annotations(), everyElement(0));
        final identity = database.songIdentityDao;
        await identity.remapSongIdentity(
          oldSongId: 's',
          canonicalSongId: 's2',
          matchReason: 'test',
        );
        await identity.remapAlbumIdentity(
          oldAlbumId: 'al',
          canonicalAlbumId: 'al2',
          matchReason: 'test',
        );
        await identity.remapArtistIdentity(
          oldArtistId: 'ar',
          canonicalArtistId: 'ar2',
          matchReason: 'test',
        );
        expect(await count('star_sync_queue'), 0);
      });

      test('a rating without a like is claimed away too', () async {
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(
            id: 's',
            title: 't',
            userRating: const Value(4),
          ),
        ]);
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(
            id: 'al',
            name: 'n',
            userRating: const Value(5),
          ),
        ]);

        await repository.save(config);

        expect(await annotations(), [0, 0]);
      });

      test('a row that has an owner keeps its like and rating', () async {
        await seedOwnerless();
        // A keyed profile is not the unkeyed one a sign-in adds.
        final owner = await database
            .into(database.serverConfigTable)
            .insert(
              ServerConfigTableCompanion.insert(
                url: 'https://other.example',
                username: 'bob',
                apiVersion: '1.16.1',
                idKey: const Value('other'),
              ),
            );
        await database
            .into(database.songsTable)
            .insert(
              SongsTableCompanion.insert(
                id: 'owned',
                title: 't',
                serverId: Value(owner),
                starred: Value(DateTime(2026)),
                userRating: const Value(3),
              ),
            );

        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: config.url,
            username: config.username,
            apiVersion: config.apiVersion,
          ),
        );

        expect(
          await column(
            'SELECT starred IS NOT NULL AND user_rating IS 3 FROM songs '
            'ORDER BY id',
          ),
          // 'owned', then the ownerless 's'.
          [1, 0],
        );
      });

      test('rows get the new server and nothing is left to send', () async {
        await seedOwnerless();
        await seedWaiting();
        await database.customStatement(
          'INSERT INTO play_queue (id, updated_at) VALUES (1, 0)',
        );
        await database.customStatement(
          'INSERT INTO play_queue_items (queue_id, song_id, sort_order) '
          "VALUES (1, 's', 0)",
        );
        await database.customStatement(
          "INSERT INTO play_history (song_id, played_at) VALUES ('s', 0)",
        );
        await database.customStatement(
          "INSERT INTO recent_searches (query, searched_at) VALUES ('q', 0)",
        );
        for (final table in waiting) {
          expect(await count(table), isPositive, reason: table);
        }

        await repository.save(config);

        final id = (await database.serverDao.getRetainedServer())!.id;
        expect(await column('SELECT server_id FROM songs'), [id]);
        expect(
          await column('SELECT server_id FROM playlists ORDER BY is_local'),
          [id, null],
        );
        for (final table in waiting) {
          expect(await count(table), 0, reason: table);
        }
        // Kept data stays: nothing of it is sent.
        for (final table in [
          'playlist_songs',
          'play_queue',
          'play_queue_items',
          'play_history',
          'recent_searches',
        ]) {
          expect(await count(table), 1, reason: table);
        }
      });

      test('signing back in to a kept server keeps unsent writes', () async {
        await repository.save(config);
        await seedOwnerless();
        await seedWaiting();
        final before = [for (final table in waiting) await count(table)];
        await database.serverDao.markSignedOut(
          (await database.serverDao.getRetainedServer())!.id,
        );

        await repository.save(config);

        expect([for (final table in waiting) await count(table)], before);
        expect(await annotations(), everyElement(1));
      });

      // "Sign out (keep local data)" of 1.0.0 to 1.1.1 deleted the server row
      // and kept the library and the downloads.
      test('a download without a server row is kept and owned', () async {
        final directory = await Directory.systemTemp.createTemp('navis_claim_');
        addTearDown(() => directory.delete(recursive: true));
        final file = File('${directory.path}/s.mp3')..writeAsStringSync('a');
        await seedOwnerless();
        await database.customStatement(
          'INSERT INTO cached_tracks (song_id, file_path, file_size, format, '
          'cache_type, download_status, last_accessed_at) '
          "VALUES ('s', '${file.path}', 1, 'mp3', 'permanent', 'complete', 0)",
        );

        await repository.save(config);

        final id = (await database.serverDao.getRetainedServer())!.id;
        expect(await column('SELECT server_id FROM songs'), [id]);
        expect(await column('SELECT file_path FROM cached_tracks'), [
          file.path,
        ]);
        expect(file.existsSync(), isTrue);
        // The download stays although its like is gone.
        expect(await annotations(), everyElement(0));
      });
    });

    const proxyConfig = ServerConfigModel(
      url: 'https://proxy:p%40ss@example.com/music',
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    );

    test(
      'a row that goes while signing in again fails the save, and the next one '
      'works',
      () async {
        final store = _ReadDuringSaveCredentialStore();
        final repository = ServerConfigRepository(database, credentials: store);
        const config = ServerConfigModel(
          url: 'https://music.example',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        );
        await repository.save(config);
        // A late clear() deletes the row between the read and the update.
        store.onSaved = database.serverDao.clearServer;

        await expectLater(repository.save(config), throwsStateError);
        expect(store.password, isNull);

        store.onSaved = null;
        await repository.save(config);
        expect((await repository.getActiveServer())?.username, 'alice');
      },
      skip: !sqliteAvailable,
    );

    test(
      'a sign-in that cannot update the row leaves the sign-out fence',
      () async {
        final repository = ServerConfigRepository(
          database,
          credentials: _FakeCredentialStore(),
        );
        const config = ServerConfigModel(
          url: 'https://music.example',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        );
        await repository.save(config);
        final serverId = (await database.serverDao.getActiveServer())!.id;
        await database.librarySyncDao.fenceAllExecutionLeasesForSignOut(
          now: DateTime.now(),
        );
        await database.customStatement(
          'CREATE TRIGGER refuse_sign_in BEFORE UPDATE ON server_config '
          "BEGIN SELECT RAISE(ABORT, 'refused'); END",
        );

        await expectLater(repository.save(config), throwsA(anything));

        expect(
          (await database.librarySyncDao.getExecutionLease(serverId))
              ?.ownerKind,
          'signout',
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'a read that found no password does not sign out a sign-in that commits '
      'before its write',
      () async {
        // The app's database isolate: there a write outside a transaction waits
        // for every open one, and a later BEGIN gets in ahead of it.
        final directory = await Directory.systemTemp.createTemp('navis-server');
        addTearDown(() => directory.delete(recursive: true));
        // A second database with its own executor, beside the group's.
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        addTearDown(
          () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
        );
        final database = NavisDatabase(
          NativeDatabase.createInBackground(
            File('${directory.path}/navis.sqlite'),
            readPool: 2,
          ),
        );
        addTearDown(database.close);
        final store = _HeldReadCredentialStore();
        final repository = ServerConfigRepository(database, credentials: store);
        const config = ServerConfigModel(
          url: 'https://music.example',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        );
        await repository.save(config);
        // An abandoned "clear authentication": row active, password gone.
        store.password = null;
        final answer = store.held = Completer<void>();
        final read = repository.getActiveServer();
        await store.reading.future;

        final release = Completer<void>();
        final stored = Completer<void>();
        late Future<void> other;
        store.onSaved = () async {
          final holding = Completer<void>();
          other = database.transaction(() async {
            await database.customSelect('SELECT 1').get();
            holding.complete();
            await release.future;
          });
          await holding.future;
          stored.complete();
        };
        final save = repository.save(config);
        await stored.future;
        await pumpEventQueue(); // save()'s transaction waits on the lock
        answer.complete();
        await pumpEventQueue(); // and the read's write after it
        release.complete();
        await Future.wait([other, save, read]);

        expect((await repository.getActiveServer())?.username, 'alice');
      },
      skip: !sqliteAvailable,
    );

    test('a sign-in waits for the second look at a missing password', () async {
      final store = _HeldReadCredentialStore();
      final repository = ServerConfigRepository(database, credentials: store);
      const config = ServerConfigModel(
        url: 'https://music.example',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      );
      await repository.save(config);
      store.password = null;
      final first = store.held = Completer<void>();
      final read = repository.getActiveServer();
      await store.reading.future;
      store.reading = Completer<void>();
      final second = store.held = Completer<void>();
      first.complete();
      await store.reading.future; // found nothing, about to sign out
      final save = repository.save(config);
      await pumpEventQueue();
      second.complete();
      await Future.wait([read, save]);

      expect((await repository.getActiveServer())?.username, 'alice');
    }, skip: !sqliteAvailable);

    test('fresh sign-in works without a keyring or URL credentials', () async {
      final storage = _MockSecureStorage();
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((_) async {});
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenThrow(StateError('fixture keyring unavailable'));
      when(() => storage.read(key: any(named: 'key')))
          .thenThrow(StateError('fixture keyring unavailable'));
      final store = FlutterSecureCredentialStore(storage: storage);
      await store.clearPassword();
      await store.clearUserInfo();
      addTearDown(() async {
        await store.clearPassword();
        await store.clearUserInfo();
      });
      repository = ServerConfigRepository(database, credentials: store);
      final config = proxyConfig.copyWith(url: 'https://example.com/music');

      await repository.save(config);

      expect((await repository.getActiveServer())?.password, config.password);
      expect((await repository.watchActiveServer().first)?.url, config.url);
      expect(
        (await database.serverDao.getActiveServer())?.isAuthenticated,
        isTrue,
      );
    }, skip: !sqliteAvailable);

    test(
      'durable save failure leaves no authenticated profile to reload',
      () async {
        final storage = _MockSecureStorage();
        when(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenThrow(StateError('fixture keystore unavailable'));
        when(() => storage.read(key: any(named: 'key')))
            .thenThrow(StateError('fixture keystore unavailable'));
        when(() => storage.delete(key: any(named: 'key')))
            .thenAnswer((_) async {});
        final store = FlutterSecureCredentialStore(
          storage: storage,
          requiresDurableCredentials: true,
        );
        repository = ServerConfigRepository(database, credentials: store);

        await expectLater(
          repository.save(proxyConfig),
          throwsA(isA<CredentialWriteException>()),
        );
        expect(await database.serverDao.getRetainedServer(), isNull);

        // A cold start with recovered, empty storage finds no profile
        // claiming a durable login, so no sign-out is recorded either.
        when(() => storage.read(key: any(named: 'key')))
            .thenAnswer((_) async => null);
        expect(await repository.getActiveServer(), isNull);
        expect(await database.serverDao.getRetainedServer(), isNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'URL credential read failure preserves authentication and secrets',
      () async {
        await repository.save(proxyConfig);
        credentials.failUserInfoRead = true;

        await expectLater(
          repository.getActiveServer(),
          throwsA(isA<CredentialReadException>()),
        );
        expect(
          (await database.serverDao.getRetainedServer())?.isAuthenticated,
          isTrue,
        );
        expect(credentials.password, 'secret');
        expect(credentials.userInfo, 'proxy:p%40ss');
        expect(credentials.clearCalls, 0);
        credentials.failUserInfoRead = false;
        expect((await repository.getActiveServer())?.url, proxyConfig.url);
      },
      skip: !sqliteAvailable,
    );

    test(
      'empty secure password still signs out the retained profile',
      () async {
        await repository.save(proxyConfig);
        credentials.password = '';

        expect(await repository.getActiveServer(), isNull);
        expect(
          (await database.serverDao.getRetainedServer())?.isAuthenticated,
          isFalse,
        );
        expect(credentials.clearCalls, 0);
      },
      skip: !sqliteAvailable,
    );

    test(
      'URL credentials live only in secure storage and the loaded model',
      () async {
        await repository.save(proxyConfig);
        expect(
          (await database.serverDao.getActiveServer())?.url,
          'https://example.com/music',
        );
        expect(credentials.userInfo, 'proxy:p%40ss');
        expect((await repository.getActiveServer())?.url, proxyConfig.url);
        expect(
          (await repository.watchActiveServer().first)?.url,
          proxyConfig.url,
        );
        expect(
          await repository.compareRetainedServer(proxyConfig),
          RetainedServerMatch.same,
        );
        await repository.save(
          proxyConfig.copyWith(url: 'https://new:proxy@example.com/music'),
        );
        expect(credentials.userInfo, 'new:proxy');
      },
      skip: !sqliteAvailable,
    );

    test(
      'load migrates legacy URL once, preserving transport credentials',
      () async {
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: proxyConfig.url,
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
        credentials.password = 'secret';
        expect((await repository.getActiveServer())?.url, proxyConfig.url);
        expect(
          (await database.serverDao.getActiveServer())?.url,
          'https://example.com/music',
        );
        expect((await repository.getActiveServer())?.url, proxyConfig.url);
        expect(credentials.userInfoSaves, 1);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a re-sign-in with a re-spelled address keeps the row identity',
      () async {
        Future<ServerConfigTableData> row() =>
            database.select(database.serverConfigTable).getSingle();
        await repository.save(proxyConfig);
        final first = await row();
        expect(
          first.fingerprint,
          accountFingerprintFor('https://example.com/music', 'alice'),
        );

        await repository.save(
          proxyConfig.copyWith(url: 'https://example.com/music/'),
        );

        final second = await row();
        expect(second.url, isNot(first.url));
        expect(second.fingerprint, first.fingerprint);
        expect(second.idKey, first.idKey);
      },
      skip: !sqliteAvailable,
    );

    for (final wipe in [false, true]) {
      test('sign-out wipes URL credentials (wipe: $wipe)', () async {
        await repository.save(proxyConfig);
        if (wipe) {
          await repository.clear();
        } else {
          await repository.signOutKeepData();
          expect(
            (await repository.getRetainedServer())?.url,
            'https://example.com/music',
          );
        }
        expect(credentials.userInfo, isNull);
        expect(credentials.password, isNull);
      }, skip: !sqliteAvailable);
    }

    test(
      'signed-out legacy profile is scrubbed without resurrecting credentials',
      () async {
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: proxyConfig.url,
            username: 'alice',
            apiVersion: '1.16.1',
            isAuthenticated: const Value(false),
          ),
        );
        expect(await repository.getActiveServer(), isNull);
        expect(
          (await database.serverDao.getRetainedServer())?.url,
          'https://example.com/music',
        );
        expect(credentials.userInfo, isNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a failed user-info delete never leaks the old account into a new URL',
      () async {
        final backing = <String, String>{};
        final storage = _MockSecureStorage();
        when(() => storage.delete(key: any(named: 'key')))
            .thenThrow(PlatformException(code: '-25244'));
        when(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenAnswer((invocation) async {
          backing[invocation.namedArguments[#key]! as String] =
              invocation.namedArguments[#value]! as String;
        });
        when(() => storage.read(key: any(named: 'key'))).thenAnswer(
          (invocation) async =>
              backing[invocation.namedArguments[#key]! as String],
        );
        final store = FlutterSecureCredentialStore(storage: storage);
        repository = ServerConfigRepository(database, credentials: store);

        await repository.save(proxyConfig);
        await repository.save(
          proxyConfig.copyWith(url: 'https://example.com/music'),
        );

        expect(await store.readUserInfo(), isNull);
        expect(
          (await repository.getActiveServer())?.url,
          'https://example.com/music',
        );
      },
      skip: !sqliteAvailable,
    );

    group('a profile with its own key', () {
      const idKey = 'bbbbbbbb';
      const signIn = ServerConfigModel(
        url: 'https://example.com/music',
        username: 'alice',
        password: 'keyed-secret',
        apiVersion: '1.16.1',
      );
      const secrets = [
        'bare-secret',
        'keyed-secret',
        'user:pass',
        'bare:proxy',
      ];
      late _LogLines log;

      setUp(() {
        log = _LogLines();
        AppLogger.debugLogger = Logger(
          filter: ProductionFilter(),
          printer: SimplePrinter(),
          output: log,
        );
        credentials
          ..password = 'bare-secret'
          ..userInfo = 'bare:proxy';
      });

      // No secret reaches a log line.
      tearDown(() {
        AppLogger.debugLogger = Logger();
        for (final secret in secrets) {
          expect(log.lines.join('\n'), isNot(contains(secret)));
        }
      });

      Matcher withoutSecrets() => predicate(
        (error) => secrets.every((secret) => !'$error'.contains(secret)),
        'holds no secret',
      );

      Future<void> insertKeyedRow({
        String url = 'https://example.com/music',
        bool authenticated = true,
      }) => database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: url,
              username: 'alice',
              apiVersion: '1.16.1',
              idKey: const Value(idKey),
              isAuthenticated: Value(authenticated),
            ),
          );

      Future<bool> signedIn() async =>
          (await database.serverDao.getRetainedServer())!.isAuthenticated;

      void expectBareUntouched() {
        expect(credentials.password, 'bare-secret');
        expect(credentials.userInfo, 'bare:proxy');
      }

      test('never gets the bare password', () async {
        await insertKeyedRow();

        expect(await repository.getActiveServer(), isNull);
        expect(await repository.watchActiveServer().first, isNull);
        expect((await repository.getRetainedServer())!.password, '');
        expect(await signedIn(), isFalse);
        expectBareUntouched();
      });

      test('stays signed in when its own entry is unreadable', () async {
        await insertKeyedRow();
        final persisted = {'navis.auth.active_server.password': 'bare-secret'};
        final storage = _mapStorage(persisted);
        when(() => storage.read(key: 'navis.auth.profile.$idKey.password'))
            .thenThrow(PlatformException(code: 'keystore_busy'));
        repository = ServerConfigRepository(
          database,
          credentials: FlutterSecureCredentialStore(storage: storage),
        );

        await expectLater(
          repository.getActiveServer(),
          throwsA(allOf(isA<CredentialReadException>(), withoutSecrets())),
        );
        expect(await signedIn(), isTrue);
        // The log check above saw real lines.
        expect(log.lines.join(), contains('Secure credential read failed'));
      });

      test('signs in and rolls back with its own entries only', () async {
        await insertKeyedRow(authenticated: false);

        await repository.save(signIn);
        expect(credentials.passwords[idKey], 'keyed-secret');
        expect(credentials.userInfos[idKey], isNull);
        expectBareUntouched();

        final proxied = signIn.copyWith(
          url: 'https://user:pass@example.com/music',
        );
        await repository.save(proxied);
        expect(credentials.userInfos[idKey], 'user:pass');
        expect((await repository.getActiveServer())?.url, proxied.url);
        expect((await repository.getActiveServer())?.password, 'keyed-secret');
        expectBareUntouched();

        await database.customStatement(
          'CREATE TRIGGER keep_row BEFORE UPDATE ON server_config '
          "BEGIN SELECT RAISE(ABORT, 'keep_row'); END",
        );
        await expectLater(
          repository.save(proxied),
          throwsA(
            allOf(
              predicate((error) => '$error'.contains('keep_row')),
              withoutSecrets(),
            ),
          ),
        );
        expect(credentials.passwords, isNot(contains(idKey)));
        expect(credentials.userInfos, isNot(contains(idKey)));
        expectBareUntouched();
      });

      test('moves URL credentials to its own entry', () async {
        await insertKeyedRow(url: 'https://user:pass@example.com/music');
        credentials.passwords[idKey] = 'keyed-secret';

        final config = await repository.getActiveServer();

        expect(config?.url, 'https://user:pass@example.com/music');
        expect(config?.password, 'keyed-secret');
        expect(credentials.userInfos[idKey], 'user:pass');
        expect(
          (await database.serverDao.getRetainedServer())!.url,
          'https://example.com/music',
        );
        expectBareUntouched();
      });
    }, skip: !sqliteAvailable);

    test('a password written by 1.5.5 is read after the update', () async {
      final persisted = <String, String>{};
      repository = ServerConfigRepository(
        database,
        credentials: FlutterSecureCredentialStore(
          storage: _mapStorage(persisted),
        ),
      );
      const config = ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'first',
        apiVersion: '1.16.1',
      );
      await repository.save(config);

      // 1.5.5 deletes every row, inserts one without `id_key` and writes the
      // raw password under the bare name.
      await database.delete(database.serverConfigTable).go();
      await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: config.url,
              username: config.username,
              apiVersion: config.apiVersion,
              isAuthenticated: const Value(true),
            ),
          );
      persisted['navis.auth.active_server.password'] = 'changed-in-1.5.5';

      expect(
        (await repository.getActiveServer())?.password,
        'changed-in-1.5.5',
      );
    }, skip: !sqliteAvailable);

    test('leftover keychain entries are never read without a row', () async {
      final persisted = {
        'navis.auth.active_server.password': 'old-password',
        'navis.auth.active_server.user_info': 'old:proxy',
      };
      final storage = _mapStorage(persisted);
      repository = ServerConfigRepository(
        database,
        credentials: FlutterSecureCredentialStore(storage: storage),
      );

      expect(await repository.getActiveServer(), isNull);
      verifyNever(() => storage.read(key: any(named: 'key')));

      await repository.save(
        const ServerConfigModel(
          url: 'https://example.com',
          username: 'alice',
          password: 'new-password',
          apiVersion: '1.16.1',
        ),
      );
      expect(persisted, {'navis.auth.active_server.password': 'new-password'});
    }, skip: !sqliteAvailable);

    group('second server address', () {
      const outside = 'https://music.example.com/navidrome';
      const home = 'http://192.168.1.5:4533/navidrome';
      const twoAddresses = ServerConfigModel(
        url: outside,
        alternateUrl: home,
        alternateIsInternal: true,
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      );

      test(
        'stores both addresses credential-free and maps them back',
        () async {
          await repository.save(twoAddresses);

          final row = (await database.serverDao.getActiveServer())!;
          expect(row.url, outside);
          expect(row.alternateUrl, home);
          expect(row.alternateIsInternal, isTrue);
          final config = (await repository.getActiveServer())!;
          expect(config.alternateUrl, home);
          expect(config.internalUrl, home);
          expect(config.externalUrl, outside);
          expect(config.serverUrls, [outside, home]);
        },
        skip: !sqliteAvailable,
      );

      test(
        'the server fingerprint joins the capabilities and keeps other keys',
        () async {
          await repository.save(
            twoAddresses.copyWith(
              capabilitiesJson: '{"extensions":[],"navis":{"a":"b"}}',
            ),
          );
          const fingerprint = (
            type: 'navidrome',
            serverVersion: '0.53.3',
            openSubsonic: true,
            version: null,
            error: null,
          );

          await repository.saveServerFingerprint(
            (await repository.getRetainedServer())!.id!,
            fingerprint,
          );

          final json =
              (await database.serverDao.getActiveServer())!.capabilities!;
          expect(storedServerFingerprint(json), fingerprint);
          expect(jsonDecode(json), containsPair('navis', {'a': 'b'}));
          expect(jsonDecode(json), contains('extensions'));
        },
        skip: !sqliteAvailable,
      );

      test(
        'refreshing the extensions keeps navis and the fingerprint',
        () async {
          await repository.save(twoAddresses);
          const fingerprint = (
            type: 'navidrome',
            serverVersion: '0.53.3',
            openSubsonic: true,
            version: null,
            error: null,
          );
          await repository.saveServerFingerprint(
            (await repository.getRetainedServer())!.id!,
            fingerprint,
          );
          await repository.updateCapabilitiesJson(
            (await repository.getRetainedServer())!.id!,
            jsonEncode({
              ...jsonDecode(
                (await database.serverDao.getActiveServer())!.capabilities!,
              ) as Map<String, dynamic>,
              'extensions': <Object>[],
              'navis': {'a': 'b'},
            }),
          );

          await repository.refreshCapabilityExtensions(
            const ServerCapabilities(
              extensions: [OpenSubsonicExtension(name: 'transcodeOffset')],
            ),
          );

          final json =
              (await database.serverDao.getActiveServer())!.capabilities!;
          expect(ServerCapabilities.supportsTranscodeOffsetIn(json), isTrue);
          expect(storedServerFingerprint(json), fingerprint);
          expect(jsonDecode(json), containsPair('navis', {'a': 'b'}));
        },
        skip: !sqliteAvailable,
      );

      test('an empty fresh list never wipes stored extensions', () async {
        const stored =
            '{"extensions":[{"name":"transcodeOffset","versions":["1"]}]}';
        await repository.save(twoAddresses.copyWith(capabilitiesJson: stored));

        await repository.refreshCapabilityExtensions(
          const ServerCapabilities(),
        );

        expect(
          (await database.serverDao.getActiveServer())!.capabilities,
          stored,
        );
      }, skip: !sqliteAvailable);

      test('a single address has no alternate and no role getters', () async {
        await repository.save(twoAddresses.copyWith(alternateUrl: null));

        final config = (await repository.getActiveServer())!;
        expect(config.alternateUrl, isNull);
        expect(config.internalUrl, isNull);
        expect(config.externalUrl, isNull);
        expect(config.serverUrls, [outside]);
      }, skip: !sqliteAvailable);

      test(
        'an alternate with user-info is rejected and nothing is stored',
        () async {
          await expectLater(
            repository.save(
              twoAddresses.copyWith(
                alternateUrl: 'http://u:p@192.168.1.5:4533',
              ),
            ),
            throwsArgumentError,
          );
          expect(await database.serverDao.getRetainedServer(), isNull);
          expect(credentials.password, isNull);
        },
        skip: !sqliteAvailable,
      );

      test('an alternate equal to the primary is rejected', () async {
        for (final same in [
          outside,
          '$outside/',
          'HTTPS://Music.Example.com:443/navidrome',
        ]) {
          await expectLater(
            repository.save(twoAddresses.copyWith(alternateUrl: same)),
            throwsArgumentError,
            reason: same,
          );
        }
        expect(await database.serverDao.getRetainedServer(), isNull);
      }, skip: !sqliteAvailable);

      test('re-sign-in with the outside address is the same profile', () async {
        await repository.save(twoAddresses);
        expect(
          await repository.compareRetainedServer(
            twoAddresses.copyWith(alternateUrl: null),
          ),
          RetainedServerMatch.same,
        );
      }, skip: !sqliteAvailable);

      test('re-sign-in via the alternate keeps the identity url', () async {
        await repository.save(twoAddresses);
        final viaHome = twoAddresses.copyWith(
          url: home,
          alternateUrl: null,
          alternateIsInternal: false,
        );
        expect(
          await repository.compareRetainedServer(viaHome),
          RetainedServerMatch.same,
        );

        await repository.save(viaHome);

        final row = (await database.serverDao.getRetainedServer())!;
        expect(row.url, outside);
        expect(row.alternateUrl, home);
        expect(row.alternateIsInternal, isTrue);
      }, skip: !sqliteAvailable);

      test('re-sign-in via the alternate with a changed LAN address replaces '
          'only the non-identity address', () async {
        await repository.save(twoAddresses);
        const newHome = 'http://10.0.0.7:4533/navidrome';
        // The login brings the outside address plus the new LAN address.
        final viaOutside = twoAddresses.copyWith(alternateUrl: newHome);
        // ...or only the stored LAN address plus a changed outside one.
        final viaAlternate = twoAddresses.copyWith(
          url: 'https://other.example.org/navidrome',
          alternateUrl: home,
        );
        expect(
          await repository.compareRetainedServer(viaOutside),
          RetainedServerMatch.same,
        );
        expect(
          await repository.compareRetainedServer(viaAlternate),
          RetainedServerMatch.same,
        );

        await repository.save(viaOutside);
        var row = (await database.serverDao.getRetainedServer())!;
        expect(row.url, outside);
        expect(row.alternateUrl, newHome);
        expect(row.alternateIsInternal, isTrue);

        // Via the (new) alternate only: the third address is ignored and the
        // retained alternate and its role stay.
        await repository.save(
          twoAddresses.copyWith(
            url: 'https://other.example.org/navidrome',
            alternateUrl: newHome,
          ),
        );
        row = (await database.serverDao.getRetainedServer())!;
        expect(row.url, outside);
        expect(row.alternateUrl, newHome);
        expect(row.alternateIsInternal, isTrue);
      }, skip: !sqliteAvailable);

      test('re-sign-in keeps the stored roles', () async {
        await repository.save(twoAddresses);
        // Matched via the alternate: the third address C is ignored.
        final viaHome = twoAddresses.copyWith(
          url: home,
          alternateUrl: 'http://10.1.1.1:4533',
          alternateIsInternal: false,
        );
        await repository.save(viaHome);
        var row = (await database.serverDao.getRetainedServer())!;
        expect(
          (row.url, row.alternateUrl, row.alternateIsInternal),
          (outside, home, true),
        );
        // Identity included: the other address replaces the alternate, and
        // the retained role wins over the candidate's flag.
        const z = 'http://10.2.2.2:4533';
        await repository.save(
          twoAddresses.copyWith(alternateUrl: z, alternateIsInternal: false),
        );
        row = (await database.serverDao.getRetainedServer())!;
        expect(
          (row.url, row.alternateUrl, row.alternateIsInternal),
          (outside, z, true),
        );
      }, skip: !sqliteAvailable);

      test('a candidate takes its own flag when none was stored', () async {
        await repository.save(
          twoAddresses.copyWith(alternateUrl: null, alternateIsInternal: false),
        );
        await repository.save(twoAddresses);
        final row = (await database.serverDao.getRetainedServer())!;
        expect((row.alternateUrl, row.alternateIsInternal), (home, true));
      }, skip: !sqliteAvailable);

      test('compareRetainedServer never throws on bad addresses', () async {
        await repository.save(twoAddresses);
        final odd = twoAddresses.copyWith(
          url: home,
          alternateUrl: 'http://u:p@192.168.7.7:4533',
          alternateIsInternal: false,
        );
        expect(
          await repository.compareRetainedServer(odd),
          RetainedServerMatch.same,
        );
        expect(
          await repository.compareRetainedServer(
            odd.copyWith(url: 'http://u:p@10.8.8.8', alternateUrl: 'nope'),
          ),
          RetainedServerMatch.different,
        );
        // Saving validates.
        await expectLater(
          repository.save(odd.copyWith(url: outside)),
          throwsArgumentError,
        );
      }, skip: !sqliteAvailable);

      test('an alternate needs an http(s) scheme and a host', () async {
        for (final bad in ['home.lan:4533', 'ftp://home.lan', 'http://']) {
          await expectLater(
            repository.save(twoAddresses.copyWith(alternateUrl: bad)),
            throwsArgumentError,
            reason: bad,
          );
        }
        await repository.save(twoAddresses);
        await expectLater(
          repository.updateAlternateAddress(
            'home.lan:4533',
            serverId: 1,
            isInternal: true,
          ),
          throwsArgumentError,
        );
      }, skip: !sqliteAvailable);

      test('an address entered for a replaced server is not stored', () async {
        await repository.save(twoAddresses);
        await expectLater(
          repository.updateAlternateAddress(
            'http://192.168.1.9:4533',
            serverId: 2,
            isInternal: true,
          ),
          throwsStateError,
        );
        final row = (await database.serverDao.getRetainedServer())!;
        expect(row.id, 1);
        expect(row.alternateUrl, home);
      }, skip: !sqliteAvailable);

      test('updateAlternateAddress may change the role', () async {
        await repository.save(twoAddresses);
        await repository.updateAlternateAddress(
          home,
          serverId: 1,
          isInternal: false,
        );
        final row = (await database.serverDao.getRetainedServer())!;
        expect(row.alternateIsInternal, isFalse);
      }, skip: !sqliteAvailable);

      test('a third address is a different server', () async {
        await repository.save(twoAddresses);
        final other = twoAddresses.copyWith(
          url: 'https://elsewhere.example.net',
          alternateUrl: 'http://10.9.9.9:4533',
        );
        expect(
          await repository.compareRetainedServer(other),
          RetainedServerMatch.different,
        );
        await expectLater(
          repository.save(other),
          throwsA(isA<RetainedServerMismatchException>()),
        );
        expect(
          await repository.compareRetainedServer(
            twoAddresses.copyWith(username: 'bob'),
          ),
          RetainedServerMatch.different,
        );
      }, skip: !sqliteAvailable);

      test(
        'canonical comparison covers IPv6 literals, ports and slashes',
        () async {
          const v6 = ServerConfigModel(
            url: 'https://[2001:db8::1]:8443/music',
            alternateUrl: 'http://[fd00::5]:4533',
            alternateIsInternal: true,
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          );
          await repository.save(v6);
          for (final url in [
            'https://[2001:DB8::1]:8443/music/',
            'http://[fd00::5]:4533/',
          ]) {
            expect(
              await repository.compareRetainedServer(
                v6.copyWith(url: url, alternateUrl: null),
              ),
              RetainedServerMatch.same,
              reason: url,
            );
          }
          // Same host, different port is a different server.
          expect(
            await repository.compareRetainedServer(
              v6.copyWith(url: 'http://[fd00::5]:4534', alternateUrl: null),
            ),
            RetainedServerMatch.different,
          );
        },
        skip: !sqliteAvailable,
      );

      group('extensions at sign-in', () {
        const stored =
            '{"extensions":[{"name":"transcodeOffset","versions":["1"]}]}';

        Future<String> signInAgain(
          String probed, {
          Future<void> Function()? leave,
          ServerConfigModel? as,
        }) async {
          await repository.save(
            twoAddresses.copyWith(capabilitiesJson: stored),
          );
          await (leave ?? repository.signOutKeepData)();
          await repository.save(
            (as ?? twoAddresses).copyWith(capabilitiesJson: probed),
          );
          return (await database.serverDao.getActiveServer())!.capabilities!;
        }

        test("an unknown answer keeps the kept account's list", () async {
          expect(await signInAgain('{}'), contains('transcodeOffset'));
        }, skip: !sqliteAvailable);

        test('a real empty answer overwrites it', () async {
          expect(await signInAgain('{"extensions":[]}'), '{"extensions":[]}');
        }, skip: !sqliteAvailable);

        for (final (type, kept) in [
          ('navidrome', true), // An upgrade: only the version changed.
          ('airsonic', false),
          (null, false),
        ]) {
          test('from navidrome to type $type, list kept: $kept', () async {
            String on(String? type, String version, String json) =>
                withStoredServerFingerprint(json, (
                  type: type,
                  serverVersion: version,
                  openSubsonic: false,
                  version: null,
                  error: null,
                ));
            await repository.save(
              twoAddresses.copyWith(
                capabilitiesJson: on('navidrome', '1', stored),
              ),
            );
            await repository.signOutKeepData();
            await repository.save(
              twoAddresses.copyWith(capabilitiesJson: on(type, '2', '{}')),
            );
            final row = await database.serverDao.getActiveServer();
            expect(row!.capabilities!.contains('transcodeOffset'), kept);
          }, skip: !sqliteAvailable);
        }

        test('after Replace nothing is carried over', () async {
          expect(
            await signInAgain('{}', leave: repository.clear),
            isNot(contains('transcodeOffset')),
          );
        }, skip: !sqliteAvailable);

        test('another server is refused and gets nothing', () async {
          await expectLater(
            signInAgain(
              '{}',
              as: twoAddresses.copyWith(
                url: 'https://other.example.org',
                alternateUrl: null,
              ),
            ),
            throwsA(isA<RetainedServerMismatchException>()),
          );
          final row = (await database.serverDao.getRetainedServer())!;
          expect(row.url, outside);
          expect(row.isAuthenticated, isFalse);
        }, skip: !sqliteAvailable);
      });

      test(
        'keep-data sign-out keeps both addresses; either signs back in',
        () async {
          await repository.save(twoAddresses);
          await repository.signOutKeepData();

          expect(await repository.getActiveServer(), isNull);
          final retained = (await repository.getRetainedServer())!;
          expect(retained.url, outside);
          expect(retained.alternateUrl, home);
          expect(retained.alternateIsInternal, isTrue);
          expect(retained.password, isEmpty);

          for (final url in [outside, home]) {
            await repository.signOutKeepData();
            final again = twoAddresses.copyWith(url: url, alternateUrl: null);
            expect(
              await repository.compareRetainedServer(again),
              RetainedServerMatch.same,
            );
            await repository.save(again);
            final active = (await repository.getActiveServer())!;
            expect(active.url, outside, reason: url);
            expect(active.alternateUrl, home, reason: url);
          }
        },
        skip: !sqliteAvailable,
      );

      test('updateAlternateAddress sets, replaces and clears it', () async {
        await repository.save(
          twoAddresses.copyWith(alternateUrl: null, alternateIsInternal: false),
        );

        await repository.updateAlternateAddress(
          home,
          serverId: 1,
          isInternal: true,
        );
        var row = (await database.serverDao.getRetainedServer())!;
        expect(row.alternateUrl, home);
        expect(row.alternateIsInternal, isTrue);
        expect(row.url, outside);

        await repository.updateAlternateAddress(
          'http://192.168.1.9:4533/',
          serverId: 1,
          isInternal: true,
        );
        row = (await database.serverDao.getRetainedServer())!;
        expect(row.alternateUrl, 'http://192.168.1.9:4533');

        await repository.updateAlternateAddress(
          null,
          serverId: 1,
          isInternal: true,
        );
        row = (await database.serverDao.getRetainedServer())!;
        expect(row.alternateUrl, isNull);
        expect(row.alternateIsInternal, isFalse);
      }, skip: !sqliteAvailable);

      test(
        'updateAlternateAddress rejects user-info and the primary',
        () async {
          await repository.save(twoAddresses);
          await expectLater(
            repository.updateAlternateAddress(
              'http://u:p@192.168.1.5',
              serverId: 1,
              isInternal: true,
            ),
            throwsArgumentError,
          );
          await expectLater(
            repository.updateAlternateAddress(
              '$outside/',
              serverId: 1,
              isInternal: false,
            ),
            throwsArgumentError,
          );
          expect(
            (await database.serverDao.getRetainedServer())!.alternateUrl,
            home,
          );
        },
        skip: !sqliteAvailable,
      );
    });

    test('a stored URL that cannot be read still signs the row out', () async {
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.com',
          username: 'alice',
          apiVersion: '1.16.1',
        ),
      );
      // The writers parse the URL, so only damage can put this there.
      await database.customStatement(
        "UPDATE server_config SET url = 'http://[bad'",
      );
      await credentials.savePassword('secret');

      await expectLater(repository.signOutKeepData(), throwsFormatException);

      final row = await database.serverDao.getRetainedServer();
      expect(row!.isAuthenticated, isFalse);
      expect(await credentials.readPassword(), isNull);
    }, skip: !sqliteAvailable);

    test('save writes drift metadata and secure password', () async {
      await repository.save(
        const ServerConfigModel(
          name: 'example.com',
          url: 'https://example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
      );

      final row = await database.serverDao.getActiveServer();
      expect(row?.url, 'https://example.com');
      expect(row?.username, 'alice');
      expect(credentials.password, 'secret');
    }, skip: !sqliteAvailable);

    test('getActiveServer combines drift row with secure password', () async {
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          name: Value('example.com'),
          url: 'https://example.com',
          username: 'alice',
          apiVersion: '1.16.1',
        ),
      );
      credentials.password = 'secret';

      final config = await repository.getActiveServer();
      expect(config, isNotNull);
      expect(config?.password, 'secret');
      expect(config?.username, 'alice');
    }, skip: !sqliteAvailable);

    test(
      'missing secure password signs out without deleting retained profile',
      () async {
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            name: Value('example.com'),
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
        credentials.password = null;

        final config = await repository.getActiveServer();
        final activeAfter = await database.serverDao.getActiveServer();
        final retainedAfter = await database.serverDao.getRetainedServer();

        expect(config, isNull);
        expect(activeAfter, isNull);
        expect(retainedAfter, isNotNull);
        expect(retainedAfter?.username, 'alice');
        expect(retainedAfter?.isAuthenticated, isFalse);
      },
      skip: !sqliteAvailable,
    );

    test(
      'reading while signed out keeps a password saved for the next sign-in',
      () async {
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            name: Value('example.com'),
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
        await database.serverDao.markSignedOut(
          (await database.serverDao.getRetainedServer())!.id,
        );
        // save() stores the password before it marks the row authenticated.
        credentials.password = 'new-secret';

        final config = await repository.getActiveServer();

        expect(config, isNull);
        expect(credentials.password, 'new-secret');
        expect(credentials.clearCalls, 0);
      },
      skip: !sqliteAvailable,
    );

    test(
      'sign-in after a keep-data sign-out survives a concurrent read',
      () async {
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            name: Value('example.com'),
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
        await database.serverDao.markSignedOut(
          (await database.serverDao.getRetainedServer())!.id,
        );
        final racing = _ReadDuringSaveCredentialStore();
        repository = ServerConfigRepository(database, credentials: racing);
        racing.onSaved = repository.getActiveServer;

        await repository.save(
          const ServerConfigModel(
            name: 'example.com',
            url: 'https://example.com',
            username: 'alice',
            password: 'new-secret',
            apiVersion: '1.16.1',
          ),
        );
        final config = await repository.getActiveServer();

        expect(config?.password, 'new-secret');
        expect(racing.password, 'new-secret');
      },
      skip: !sqliteAvailable,
    );

    test('clear removes both drift row and secure password', () async {
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          name: Value('example.com'),
          url: 'https://example.com',
          username: 'alice',
          apiVersion: '1.16.1',
        ),
      );
      credentials.password = 'secret';

      await repository.clear();

      final row = await database.serverDao.getActiveServer();
      expect(row, isNull);
      expect(credentials.password, isNull);
      expect(credentials.clearCalls, 1);
    }, skip: !sqliteAvailable);

    test('getActiveServer without a server row leaves credentials', () async {
      credentials.password = 'secret';

      final config = await repository.getActiveServer();

      expect(config, isNull);
      expect(credentials.password, 'secret');
      expect(credentials.clearCalls, 0);
    }, skip: !sqliteAvailable);

    test(
      'getActiveServer preserves authentication when secure read fails',
      () async {
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            name: Value('example.com'),
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
        repository = ServerConfigRepository(
          database,
          credentials: _ThrowingCredentialStore(throwOnRead: true),
        );

        await expectLater(
          repository.getActiveServer(),
          throwsA(isA<CredentialReadException>()),
        );
        await expectLater(
          repository.watchActiveServer().first,
          throwsA(isA<CredentialReadException>()),
        );
        final rowAfter = await database.serverDao.getRetainedServer();
        expect(rowAfter, isNotNull);
        expect(rowAfter?.isAuthenticated, isTrue);
        expect(await database.serverDao.getActiveServer(), isNotNull);
      },
      skip: !sqliteAvailable,
    );

    test('saveServer refuses a second profile and keeps the first', () async {
      ServerConfigTableCompanion profile(String username) =>
          ServerConfigTableCompanion.insert(
            url: 'https://example.com',
            username: username,
            apiVersion: '1.16.1',
          );
      await database.serverDao.saveServer(profile('alice'));
      final server = (await database.serverDao.getRetainedServer())!;
      await database
          .into(database.librarySyncStateTable)
          .insert(
            LibrarySyncStateTableCompanion.insert(serverId: Value(server.id)),
          );
      final state = await database
          .select(database.librarySyncStateTable)
          .getSingle();

      await expectLater(
        database.serverDao.saveServer(profile('bob')),
        throwsStateError,
      );

      expect(await database.serverDao.getRetainedServer(), server);
      expect(
        await database.select(database.librarySyncStateTable).getSingle(),
        state,
      );
    });

    test('clear() that cannot delete the row signs it out', () async {
      await repository.save(
        const ServerConfigModel(
          url: 'https://user:pass@example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
      );
      await database.customStatement(
        'CREATE TRIGGER keep_server BEFORE DELETE ON server_config '
        "BEGIN SELECT RAISE(ABORT, 'keep_server'); END",
      );

      await expectLater(
        repository.clear(),
        throwsA(predicate((error) => '$error'.contains('keep_server'))),
      );

      expect(credentials.password, isNull);
      expect(credentials.userInfo, isNull);
      expect(
        (await database.serverDao.getRetainedServer())!.isAuthenticated,
        isFalse,
      );
    });

    test('updateLastSynced updates sync timestamp only', () async {
      await repository.save(
        const ServerConfigModel(
          name: 'example.com',
          url: 'https://example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
      );
      final before = await repository.getActiveServer();
      final syncedAt = DateTime.now();

      await repository.updateLastSynced(
        (await repository.getRetainedServer())!.id!,
        syncedAt,
      );
      final after = await repository.getActiveServer();

      expect(after, isNotNull);
      expect(after?.url, before?.url);
      expect(after?.username, before?.username);
      expect(after?.password, before?.password);
      final difference = after?.lastSynced?.difference(syncedAt);
      expect(difference, isNotNull);
      expect(difference!.inSeconds.abs(), lessThanOrEqualTo(1));
    }, skip: !sqliteAvailable);

    test('updateSyncTimestamps updates last full sync timestamp', () async {
      await repository.save(
        const ServerConfigModel(
          name: 'example.com',
          url: 'https://example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
      );
      final syncedAt = DateTime.now();
      final fullSyncedAt = syncedAt.subtract(const Duration(minutes: 1));

      await repository.updateSyncTimestamps(
        (await repository.getRetainedServer())!.id!,
        lastSynced: syncedAt,
        lastFullSyncedAt: fullSyncedAt,
      );
      final after = await repository.getActiveServer();

      expect(after, isNotNull);
      expect(after?.lastSynced, isNotNull);
      expect(after?.lastFullSyncedAt, isNotNull);
      expect(
        after?.lastFullSyncedAt?.difference(fullSyncedAt).inSeconds.abs(),
        lessThanOrEqualTo(1),
      );
    }, skip: !sqliteAvailable);

    test(
      'same-profile reauthentication preserves identity and sync state',
      () async {
        final syncedAt = DateTime(2026, 1, 2, 3, 4);
        await repository.save(
          ServerConfigModel(
            name: 'Old name',
            url: 'https://EXAMPLE.com/',
            username: 'alice',
            password: 'old-secret',
            apiVersion: '1.16.1',
            capabilitiesJson: '{"navis":{"plannerVersion":9},"scan":"old"}',
            lastSynced: syncedAt,
          ),
        );
        final before = await database.serverDao.getRetainedServer();
        await database.librarySyncDao.writeState(
          LibrarySyncStateTableCompanion(
            serverId: Value(before!.id),
            currentGeneration: const Value(7),
            safePageSize: const Value(321),
          ),
        );
        await repository.signOutKeepData();

        expect(
          await repository.compareRetainedServer(
            const ServerConfigModel(
              url: 'https://example.com:443',
              username: ' alice ',
              password: 'new-secret',
              apiVersion: '1.16.1',
            ),
          ),
          RetainedServerMatch.same,
        );
        await repository.save(
          const ServerConfigModel(
            name: 'Fresh name',
            url: 'https://example.com:443',
            username: ' alice ',
            password: 'new-secret',
            apiVersion: '1.16.1',
            capabilitiesJson: '{"navis":{"plannerVersion":1},"scan":"new"}',
          ),
        );

        final after = await database.serverDao.getActiveServer();
        final syncState = await database.librarySyncDao.getOrCreateState(
          after!.id,
        );
        expect(after.id, before.id);
        expect(after.lastSynced, syncedAt);
        expect(after.isAuthenticated, isTrue);
        expect(after.capabilities, contains('"plannerVersion":9'));
        expect(after.capabilities, contains('"scan":"new"'));
        expect(syncState.currentGeneration, 7);
        expect(syncState.safePageSize, 321);
        expect(credentials.password, 'new-secret');
      },
      skip: !sqliteAvailable,
    );

    test('keep-data re-sign-in keeps the stored fingerprint unless a fresh one comes', () async {
      const stored =
          '{"serverFingerprint":{"type":"navidrome","serverVersion":"1"}}';
      ServerConfigModel candidate(String? capabilities) => ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
        capabilitiesJson: capabilities,
      );
      await repository.save(candidate(stored));
      await repository.signOutKeepData();
      await repository.save(candidate('{"scan":"new"}'));
      var row = await database.serverDao.getActiveServer();
      expect(row!.capabilities, contains('"serverVersion":"1"'));
      expect(row.capabilities, contains('"scan":"new"'));

      await repository.signOutKeepData();
      await repository.save(
        candidate(
          '{"serverFingerprint":{"type":"navidrome","serverVersion":"2"}}',
        ),
      );
      row = await database.serverDao.getActiveServer();
      expect(row!.capabilities, contains('"serverVersion":"2"'));
    }, skip: !sqliteAvailable);

    test('different profile requires explicit deletion', () async {
      await repository.save(
        const ServerConfigModel(
          url: 'https://example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
      );
      await repository.signOutKeepData();
      const candidate = ServerConfigModel(
        url: 'https://example.com',
        username: 'bob',
        password: 'other-secret',
        apiVersion: '1.16.1',
      );

      expect(
        await repository.compareRetainedServer(candidate),
        RetainedServerMatch.different,
      );
      await expectLater(
        repository.save(candidate),
        throwsA(isA<RetainedServerMismatchException>()),
      );
      expect((await database.serverDao.getRetainedServer())?.username, 'alice');
      expect(credentials.password, isNull);

      await repository.clear();
      await repository.save(candidate);
      expect((await database.serverDao.getActiveServer())?.username, 'bob');
    }, skip: !sqliteAvailable);

    group('legacy authentication', () {
      const legacy = ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
        useLegacyAuth: true,
      );

      test('is stored and read back by get and watch', () async {
        await repository.save(legacy);

        expect(
          (await database.serverDao.getActiveServer())!.useLegacyAuth,
          isTrue,
        );
        expect((await repository.getActiveServer())!.useLegacyAuth, isTrue);
        expect(
          (await repository.watchActiveServer().first)!.useLegacyAuth,
          isTrue,
        );
      }, skip: !sqliteAvailable);

      test('survives sync writes on the watched stream', () async {
        await repository.save(legacy);
        final emitted = <bool?>[];
        final subscription = repository.watchActiveServer().listen(
          (config) => emitted.add(config?.useLegacyAuth),
        );
        addTearDown(subscription.cancel);
        await pumpEventQueue();

        await repository.updateCapabilitiesJson(
          (await repository.getRetainedServer())!.id!,
          '{"navis":{"lastChecked":1}}',
        );
        await repository.updateSyncTimestamps(
          (await repository.getRetainedServer())!.id!,
          lastSynced: DateTime.now(),
        );
        await pumpEventQueue();

        expect(emitted, isNotEmpty);
        expect(emitted, everyElement(isTrue));
        expect((await repository.getActiveServer())!.useLegacyAuth, isTrue);
      }, skip: !sqliteAvailable);

      test('keep-data sign-out then re-sign-in re-probes the flag', () async {
        await repository.save(legacy);
        final id = (await database.serverDao.getActiveServer())!.id;
        await repository.signOutKeepData();

        await repository.save(legacy.copyWith(useLegacyAuth: false));
        expect((await repository.getActiveServer())!.useLegacyAuth, isFalse);
        expect((await database.serverDao.getActiveServer())!.id, id);

        await repository.signOutKeepData();
        await repository.save(legacy);
        expect((await repository.getActiveServer())!.useLegacyAuth, isTrue);
        expect((await database.serverDao.getActiveServer())!.id, id);
      }, skip: !sqliteAvailable);

      test('is refused on remote plain http and nothing is stored', () async {
        await expectLater(
          repository.save(legacy.copyWith(url: 'http://example.com')),
          throwsA(isA<SubsonicInsecureLegacyAuthException>()),
        );

        expect(await database.serverDao.getRetainedServer(), isNull);
        expect(credentials.password, isNull);
      }, skip: !sqliteAvailable);

      for (final url in ['http://127.0.0.1:4533', 'http://localhost:4533']) {
        test('is allowed on loopback http ($url)', () async {
          await repository.save(legacy.copyWith(url: url));

          expect((await repository.getActiveServer())!.useLegacyAuth, isTrue);
        }, skip: !sqliteAvailable);
      }

      test('a stored flag never maps onto remote plain http', () async {
        await repository.save(legacy.copyWith(url: 'https://example.com'));
        final row = (await database.serverDao.getActiveServer())!;
        await database.serverDao.updateRetainedServer(
          row.id,
          const ServerConfigTableCompanion(url: Value('http://example.com')),
        );

        expect((await repository.getActiveServer())!.useLegacyAuth, isFalse);
      }, skip: !sqliteAvailable);
    });
  });

  group('one profile', () {
    late NavisDatabase database;
    late _FakeCredentialStore credentials;
    late ServerConfigRepository repository;

    setUp(() {
      database = createTestDatabase();
      credentials = _FakeCredentialStore();
      repository = ServerConfigRepository(database, credentials: credentials);
    });
    tearDown(() => database.close());

    ServerConfigModel account(String username, String password) =>
        ServerConfigModel(
          url: 'https://example.com',
          username: username,
          password: password,
          apiVersion: '1.16.1',
        );

    test(
      'an overlapping first sign-in keeps the winner and its password',
      () async {
        final first = repository.save(account('alice', 'alice-secret'));
        final second = expectLater(
          repository.save(account('bob', 'bob-secret')),
          throwsA(isA<RetainedServerMismatchException>()),
        );

        await first;
        await second;

        final active = await repository.getActiveServer();
        expect(active?.username, 'alice');
        expect(active?.password, 'alice-secret');
      },
      skip: !sqliteAvailable,
    );

    test('a failed sign-in does not block the next one', () async {
      await expectLater(
        repository.save(
          account('alice', 's').copyWith(alternateUrl: 'ftp://nope'),
        ),
        throwsArgumentError,
      );

      await repository.save(account('alice', 's'));

      expect((await repository.getActiveServer())!.username, 'alice');
    }, skip: !sqliteAvailable);

    test(
      'a fingerprint never lands on the profile that replaced its server',
      () async {
        await repository.save(account('alice', 's'));
        final old = (await repository.getActiveServer())!.id!;
        await repository.clear();
        await repository.save(account('bob', 's'));

        await repository.saveServerFingerprint(old, (
          type: 'navidrome',
          serverVersion: '0.53.3',
          openSubsonic: true,
          version: null,
          error: null,
        ));

        expect(
          (await database.serverDao.getActiveServer())!.capabilities,
          null,
        );
      },
      skip: !sqliteAvailable,
    );
  });
}
