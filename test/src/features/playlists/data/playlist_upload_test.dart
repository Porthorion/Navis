import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/models/playlist.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/domain/playlist_ownership.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/profile_keys.dart';
import '../../../../helpers/test_database.dart';

class _MockApi extends Mock with ProfileKeys implements SubsonicApiClient;

void main() {
  late _MockApi api;
  late NavisDatabase database;
  late ProviderContainer container;
  late PlaylistActions actions;
  late String localId;

  setUp(() async {
    api = _MockApi();
    when(() => api.serverFingerprint())
        .thenAnswer((_) async => serverFingerprintFromEnvelope(const {}));
    when(() => api.getPlaylists()).thenAnswer((_) async => []);
    when(() => api.getPlaylist(any())).thenAnswer(
      (call) async => Playlist(
        id: call.positionalArguments.single as String,
        name: call.positionalArguments.single == 'srv2' ? 'Empty' : 'Mix',
        owner: 'me',
        entries: call.positionalArguments.single == 'srv2'
            ? []
            : const [
                Song(id: 'b', title: 'B'),
                Song(id: 'a', title: 'A'),
                Song(id: 'b', title: 'B'),
              ],
      ),
    );
    database = createTestDatabase();
    container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: [
          subsonicApiProvider.overrideWithValue(api),
          playlistSyncProvider.overrideWith((ref) async {}),
        ],
      ),
    );
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 'a', title: 'A', duration: const Value(5)),
      SongsTableCompanion.insert(
        id: 'b',
        title: 'B',
        duration: const Value(10),
      ),
    ]);
    actions = container.read(playlistActionsProvider);
    localId = await actions.create('Mix', ['b', 'a', 'b'], onServer: false);
  });
  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<List<String>> songIds(String id) async =>
      (await database.playlistDao.watchPlaylistSongs(id).first)
          .map((s) => s.id)
          .toList();

  Future<PlaylistsTableData?> row(String id) =>
      database.playlistDao.watchPlaylistById(id).first;

  for (final edit in ['rename', 'add', 'reorder']) {
    test('delayed create preserves device $edit during upload', () async {
      final started = Completer<void>();
      final gate = Completer<Playlist>();
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenAnswer((_) {
            started.complete();
            return gate.future;
          });
      final pending = actions.uploadToServer(localId);
      await started.future;
      if (edit == 'rename') {
        await database.playlistDao.renamePlaylist(localId, 'Edited');
      } else {
        await database.playlistDao.setLocalPlaylistSongs(
          localId,
          edit == 'add' ? ['b', 'a', 'b', 'a'] : ['a', 'b', 'b'],
        );
      }
      gate.complete(const Playlist(id: 'srv1', name: 'Mix'));
      final result = await pending;
      expect(result.deviceCopyKept, isTrue);
      expect((await row(localId))?.name, edit == 'rename' ? 'Edited' : 'Mix');
      expect(await songIds(localId), switch (edit) {
        'add' => ['b', 'a', 'b', 'a'],
        'reorder' => ['a', 'b', 'b'],
        _ => ['b', 'a', 'b'],
      });
      expect(await songIds('srv1'), ['b', 'a', 'b']);
      expect(container.read(playlistMovedToServerProvider), isEmpty);
    });
  }

  test('saving a kept device copy updates the same server playlist', () async {
    var server = const Playlist(
      id: 'srv1',
      name: 'Mix',
      entries: [
        Song(id: 'b', title: 'B'),
        Song(id: 'a', title: 'A'),
        Song(id: 'b', title: 'B'),
      ],
    );
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async {
          await database.playlistDao.renamePlaylist(localId, 'Edited');
          await database.playlistDao.setLocalPlaylistSongs(localId, [
            'a',
            'b',
            'a',
          ]);
          return server;
        });
    when(() => api.getPlaylist('srv1')).thenAnswer((_) async => server);
    // Navidrome 0.64.2: createPlaylist(playlistId, songId...) replaces the
    // songs exactly; updatePlaylist with several indexes silently does nothing.
    when(
      () => api.replacePlaylistSongs(
        playlistId: 'srv1',
        songIds: ['a', 'b', 'a'],
      ),
    ).thenAnswer((_) async {
      server = Playlist(
        id: 'srv1',
        name: server.name,
        entries: const [
          Song(id: 'a', title: 'A'),
          Song(id: 'b', title: 'B'),
          Song(id: 'a', title: 'A'),
        ],
      );
    });
    when(() => api.updatePlaylist(id: 'srv1', name: 'Edited'))
        .thenAnswer((_) async {
          return server = Playlist(
            id: 'srv1',
            name: 'Edited',
            entries: server.entries,
          );
        });
    expect((await actions.uploadToServer(localId)).deviceCopyKept, isTrue);
    final result = await actions.uploadToServer(localId);
    verify(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .called(1);
    expect(result.deviceCopyKept, isFalse);
    expect(server.name, 'Edited');
    expect(server.entries.map((song) => song.id), ['a', 'b', 'a']);
    expect(await row(localId), isNull);
    expect((await row('srv1'))?.name, 'Edited');
    expect(await songIds('srv1'), ['a', 'b', 'a']);
    verifyNever(
      () => api.updatePlaylist(
        id: any(named: 'id'),
        songIndexesToRemove: any(named: 'songIndexesToRemove'),
      ),
    );
  });

  test('a kept device copy emptied on the device clears the server', () async {
    var server = const Playlist(
      id: 'srv1',
      name: 'Mix',
      entries: [
        Song(id: 'b', title: 'B'),
        Song(id: 'a', title: 'A'),
        Song(id: 'b', title: 'B'),
      ],
    );
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async {
          await database.playlistDao.setLocalPlaylistSongs(localId, []);
          return server;
        });
    when(() => api.getPlaylist('srv1')).thenAnswer((_) async => server);
    // An empty createPlaylist(playlistId) is a no-op on 0.64.2, so the clear
    // must be single-index removals, last first.
    when(
      () => api.updatePlaylist(
        id: 'srv1',
        songIndexesToRemove: any(named: 'songIndexesToRemove'),
      ),
    ).thenAnswer((call) async {
      final removal = call.namedArguments[#songIndexesToRemove] as List<int>;
      expect(removal, hasLength(1));
      final entries = server.entries.toList()..removeAt(removal.single);
      return server = Playlist(id: 'srv1', name: 'Mix', entries: entries);
    });
    when(() => api.updatePlaylist(id: 'srv1', name: 'Mix'))
        .thenAnswer((_) async => server);
    expect((await actions.uploadToServer(localId)).deviceCopyKept, isTrue);
    await actions.uploadToServer(localId);
    expect(server.entries, isEmpty);
    verifyNever(
      () => api.replacePlaylistSongs(
        playlistId: any(named: 'playlistId'),
        songIds: any(named: 'songIds'),
      ),
    );
  });

  group('a create the server never got', () {
    late Map<String, Playlist> server;
    late int creates;

    Playlist playlist(String id, List<String> songs, {int? count}) => Playlist(
      id: id,
      name: 'Mix',
      songCount: count ?? songs.length,
      entries: [for (final song in songs) Song(id: song, title: song)],
    );

    Future<void> loseCreate() async {
      await expectLater(actions.uploadToServer(localId), throwsStateError);
      expect(creates, 1);
    }

    setUp(() {
      server = {};
      creates = 0;
      when(() => api.getPlaylists())
          .thenAnswer((_) async => server.values.toList());
      when(() => api.getPlaylist(any())).thenAnswer(
        (call) async =>
            server[call.positionalArguments.single] ??
            (throw const SubsonicNotFoundException(message: 'Gone')),
      );
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenAnswer((call) async {
            if (creates++ == 0) {
              throw const SubsonicConnectionException('offline');
            }
            return server['srv'] = playlist(
              'srv',
              call.namedArguments[#songIds] as List<String>,
            );
          });
    });

    test('is created again on the next save', () async {
      await loseCreate();
      await actions.uploadToServer(localId);
      expect(creates, 2);
      expect(await row(localId), isNull);
      expect(await songIds('srv'), ['b', 'a', 'b']);
    });

    for (final (label, other) in [
      ('other songs', ['a', 'z']),
      ('no songs', <String>[]),
    ]) {
      test('never adopts a same-named playlist with $label', () async {
        await loseCreate();
        server['web'] = playlist('web', other);
        await actions.uploadToServer(localId);
        expect(await row('web'), isNull);
        expect(await songIds('srv'), ['b', 'a', 'b']);
      });
    }

    for (final error in <SubsonicException>[
      const SubsonicNotFoundException(message: 'Gone'),
      const SubsonicIncompleteResponseException('truncated'),
    ]) {
      test(
        'a same-named one it cannot read (${error.runtimeType}) is no match',
        () async {
          await loseCreate();
          server['web'] = playlist('web', ['a']);
          when(() => api.getPlaylist('web')).thenThrow(error);
          await actions.uploadToServer(localId);
          expect(creates, 2);
          expect(await songIds('srv'), ['b', 'a', 'b']);
        },
      );
    }

    test('never adopts one that hides songs', () async {
      await loseCreate();
      server['hidden'] = playlist('hidden', ['a'], count: 3);
      await actions.uploadToServer(localId);
      expect(await row('hidden'), isNull);
      expect(await songIds('srv'), ['b', 'a', 'b']);
    });

    test("never adopts another user's playlist", () async {
      final mine = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            subsonicApiProvider.overrideWithValue(api),
            playlistSyncProvider.overrideWith((ref) async {}),
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(
                ServerConfigModel(
                  url: 'https://example.com',
                  username: 'Alice',
                  password: 'secret',
                  apiVersion: '1.16.1',
                ),
              ),
            ),
          ],
        ),
      );
      addTearDown(mine.dispose);
      final signedIn = mine.read(playlistActionsProvider);
      await expectLater(signedIn.uploadToServer(localId), throwsStateError);
      server['theirs'] = playlist('theirs', ['a']).copyWith(owner: 'bob');
      await signedIn.uploadToServer(localId);
      expect(creates, 2);
      expect(await row('theirs'), isNull);
    });

    test('adopts its own partial save', () async {
      await loseCreate();
      server['late'] = playlist('late', ['b']);
      final result = await actions.uploadToServer(localId);
      expect(result.kept, 1);
      expect(creates, 1);
      expect(await row(localId), isNull);
    });

    test('adopts its own save after a later device edit', () async {
      // The create landed, the answer was lost, then the check failed too.
      var offline = true;
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenAnswer((call) async {
            creates++;
            server['srv'] = playlist(
              'srv',
              call.namedArguments[#songIds] as List<String>,
            );
            when(() => api.getPlaylists()).thenAnswer((_) async {
              if (offline) throw const SubsonicConnectionException('offline');
              return server.values.toList();
            });
            throw const SubsonicConnectionException('timeout');
          });
      await expectLater(
        actions.uploadToServer(localId),
        throwsA(isA<SubsonicConnectionException>()),
      );
      offline = false;
      await database.playlistDao.setLocalPlaylistSongs(localId, ['a']);
      final result = await actions.uploadToServer(localId);
      expect(creates, 1);
      expect(result.deviceCopyKept, isTrue);
      expect(await songIds(localId), ['a']);
    });

    test('a playlist deleted on the server is created again', () async {
      creates = 1;
      when(() => api.getPlaylist('srv'))
          .thenThrow(const SubsonicNotFoundException(message: 'Gone'));
      await expectLater(
        actions.uploadToServer(localId),
        throwsA(isA<SubsonicNotFoundException>()),
      );
      expect(await row(localId), isNotNull);
      when(() => api.getPlaylist('srv'))
          .thenAnswer((_) async => server['srv']!);
      await actions.uploadToServer(localId);
      expect(creates, 3);
      expect(await row(localId), isNull);
    });
  });

  for (final emptied in [false, true]) {
    test('a kept copy asks before dropping unavailable songs '
        '(emptied: $emptied)', () async {
      var writes = 0;
      var hidden = 0;
      var server = const Playlist(
        id: 'srv1',
        name: 'Mix',
        entries: [Song(id: 'b', title: 'B')],
      );
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenAnswer((_) async {
            await database.playlistDao.setLocalPlaylistSongs(
              localId,
              emptied ? [] : ['a'],
            );
            return server;
          });
      when(() => api.getPlaylists()).thenAnswer(
        (_) async => [
          if (hidden > 0)
            Playlist(
              id: 'srv1',
              name: 'Mix',
              songCount: server.entries.length + hidden,
            ),
        ],
      );
      when(() => api.getPlaylist('srv1')).thenAnswer((_) async => server);
      when(() => api.replacePlaylistSongs(playlistId: 'srv1', songIds: ['a']))
          .thenAnswer((_) async {
            writes++;
            server = const Playlist(
              id: 'srv1',
              name: 'Mix',
              entries: [Song(id: 'a', title: 'A')],
            );
          });
      when(() => api.replacePlaylistSongs(playlistId: 'srv1', songIds: ['b']))
          .thenAnswer((_) async => writes++);
      when(() => api.updatePlaylist(id: 'srv1', songIndexesToRemove: [0]))
          .thenAnswer((_) async {
            writes++;
            return server = const Playlist(id: 'srv1', name: 'Mix');
          });
      when(() => api.updatePlaylist(id: 'srv1', name: 'Mix'))
          .thenAnswer((_) async => server);
      expect((await actions.uploadToServer(localId)).deviceCopyKept, isTrue);
      hidden = 2;
      await expectLater(
        actions.uploadToServer(localId),
        throwsA(
          isA<PlaylistUnavailableSongsException>().having(
            (e) => e.count,
            'count',
            2,
          ),
        ),
      );
      expect(writes, 0);
      await actions.uploadToServer(localId, dropUnavailable: true);
      expect(writes, emptied ? 2 : 1);
      expect(await row(localId), isNull);
    });
  }

  test('clearing a kept copy removes every song once agreed', () async {
    // Navidrome 0.64: the index counts the unlisted row, the listing omits it.
    final rows = ['usb', 'a', 'b'];
    Playlist listed() => Playlist(
      id: 'srv1',
      name: 'Mix',
      entries: [
        for (final id in rows)
          if (id != 'usb') Song(id: id, title: id),
      ],
    );
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async {
          await database.playlistDao.setLocalPlaylistSongs(localId, []);
          return listed();
        });
    when(() => api.getPlaylists()).thenAnswer(
      (_) async => [Playlist(id: 'srv1', name: 'Mix', songCount: rows.length)],
    );
    when(() => api.getPlaylist('srv1')).thenAnswer((_) async => listed());
    when(
      () => api.replacePlaylistSongs(
        playlistId: 'srv1',
        songIds: any(named: 'songIds'),
      ),
    ).thenAnswer((call) async {
      final ids = call.namedArguments[#songIds] as List<String>;
      if (ids.isEmpty) return;
      rows
        ..clear()
        ..addAll(ids);
    });
    when(
      () => api.updatePlaylist(
        id: 'srv1',
        songIndexesToRemove: any(named: 'songIndexesToRemove'),
      ),
    ).thenAnswer((call) async {
      rows.removeAt(
        (call.namedArguments[#songIndexesToRemove] as List<int>).single,
      );
      return listed();
    });
    when(() => api.updatePlaylist(id: 'srv1', name: 'Mix'))
        .thenAnswer((_) async => listed());
    expect((await actions.uploadToServer(localId)).deviceCopyKept, isTrue);
    await actions.uploadToServer(localId, dropUnavailable: true);
    expect(rows, isEmpty);
  });

  test('bodyless success resolves only a new matching id', () async {
    var reads = 0;
    when(() => api.getPlaylists()).thenAnswer(
      (_) async => [
        const Playlist(id: 'existing', name: 'Mix'),
        if (reads++ > 0) const Playlist(id: 'srv1', name: 'Mix'),
      ],
    );
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async => const Playlist(id: 'created', name: 'Mix'));
    await actions.uploadToServer(localId);
    expect(await row('srv1'), isNotNull);
    expect(await row(localId), isNull);
    expect(container.read(playlistMovedToServerProvider)[localId], 'srv1');
  });

  test(
    'commit then timeout resolves on retry without another create',
    () async {
      var committed = false;
      var failRead = true;
      when(() => api.getPlaylists()).thenAnswer((_) async {
        if (committed && failRead) {
          failRead = false;
          throw const SubsonicConnectionException('offline');
        }
        return [if (committed) const Playlist(id: 'srv1', name: 'Mix')];
      });
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenAnswer((_) async {
            committed = true;
            throw const SubsonicConnectionException('timeout');
          });
      await expectLater(
        actions.uploadToServer(localId),
        throwsA(isA<SubsonicConnectionException>()),
      );
      expect(await row(localId), isNotNull);
      await actions.uploadToServer(localId);
      expect(await row(localId), isNull);
      verify(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .called(1);
    },
  );

  test('ambiguous bodyless result keeps device copy on retry', () async {
    var reads = 0;
    when(() => api.getPlaylists()).thenAnswer(
      (_) async => [
        if (reads++ > 0) ...const [
          Playlist(id: 'x', name: 'Mix'),
          Playlist(id: 'y', name: 'Mix'),
        ],
      ],
    );
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async => const Playlist(id: 'created', name: 'Mix'));
    await expectLater(actions.uploadToServer(localId), throwsStateError);
    await expectLater(actions.uploadToServer(localId), throwsStateError);
    expect(await row(localId), isNotNull);
    verify(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .called(1);
  });

  test(
    'a definite Subsonic rejection does not infer success by name',
    () async {
      when(() => api.getPlaylists())
          .thenAnswer((_) async => const [Playlist(id: 'old', name: 'Mix')]);
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenThrow(const SubsonicForbiddenException(message: 'Denied'));
      await expectLater(
        actions.uploadToServer(localId),
        throwsA(isA<SubsonicForbiddenException>()),
      );
      expect(await row(localId), isNotNull);
      verify(() => api.getPlaylists()).called(1);
    },
  );

  test(
    'readback failure retries the resolved id without another create',
    () async {
      var reads = 0;
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenAnswer((_) async => const Playlist(id: 'srv1', name: 'Mix'));
      when(() => api.getPlaylist('srv1')).thenAnswer((_) async {
        if (reads++ == 0) throw const SubsonicConnectionException('offline');
        return const Playlist(
          id: 'srv1',
          name: 'Mix',
          entries: [Song(id: 'a', title: 'A')],
        );
      });
      await expectLater(
        actions.uploadToServer(localId),
        throwsA(isA<SubsonicConnectionException>()),
      );
      expect(await row(localId), isNotNull);
      await actions.uploadToServer(localId);
      expect(await row(localId), isNull);
      verify(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .called(1);
    },
  );

  test(
    'an upload replacement survives reconciliation of an older fetch',
    () async {
      final version = await database.playlistDao.getMutationVersion();
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenAnswer((_) async => const Playlist(id: 'srv1', name: 'Mix'));
      await actions.uploadToServer(localId);
      await database.playlistDao.reconcileServerPlaylists(
        [],
        [],
        mutationVersion: version,
        serverId: 1,
      );
      expect(await row('srv1'), isNotNull);
      expect(await songIds('srv1'), ['b', 'a', 'b']);
    },
  );

  test('partial acceptance caches actual server entries', () async {
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async => const Playlist(id: 'srv1', name: 'Mix'));
    when(() => api.getPlaylist('srv1')).thenAnswer(
      (_) async => const Playlist(
        id: 'srv1',
        name: 'Mix',
        entries: [Song(id: 'a', title: 'A')],
      ),
    );
    final result = await actions.uploadToServer(localId);
    expect((result.kept, result.total), (1, 3));
    expect(await songIds('srv1'), ['a']);
    expect((await row('srv1'))?.songCount, 1);
    expect(await row(localId), isNull);
  });

  test(
    'upload creates the server playlist and replaces the device row',
    () async {
      when(() => api.createPlaylist('Mix', songIds: ['b', 'a', 'b']))
          .thenAnswer(
            (_) async => const Playlist(id: 'srv1', name: 'Mix', owner: 'me'),
          );

      final newId = await actions.uploadToServer(localId);

      expect(newId.serverId, 'srv1');
      expect(newId.deviceCopyKept, isFalse);
      expect((newId.kept, newId.total), (3, 3));
      verify(() => api.createPlaylist('Mix', songIds: ['b', 'a', 'b']))
          .called(1);
      expect(await row(localId), isNull);
      expect(await songIds(localId), isEmpty);
      final server = (await row('srv1'))!;
      expect(
        (server.name, server.isLocal, server.songCount),
        ('Mix', false, 3),
      );
      expect(await songIds('srv1'), ['b', 'a', 'b']);
      expect((await database.libraryDao.getSongById('a'))?.duration, 5);
      expect(isOwnPlaylist(server, 'me'), isTrue);
      expect(container.read(playlistMovedToServerProvider)[localId], 'srv1');
    },
  );

  test(
    'upload keeps the device playlist when the server create fails',
    () async {
      when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
          .thenThrow(StateError('boom'));

      await expectLater(actions.uploadToServer(localId), throwsStateError);

      expect((await row(localId))?.isLocal, isTrue);
      expect(await songIds(localId), ['b', 'a', 'b']);
      expect(container.read(playlistMovedToServerProvider), isEmpty);
    },
  );

  test('a double submit makes one create call', () async {
    final gate = Completer<Playlist>();
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) => gate.future);

    final first = actions.uploadToServer(localId);
    final second = actions.uploadToServer(localId);
    gate.complete(const Playlist(id: 'srv1', name: 'Mix'));

    expect((await first).serverId, 'srv1');
    expect((await second).serverId, 'srv1');
    verify(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .called(1);
  });

  test(
    'an empty device playlist uploads as an empty server playlist',
    () async {
      final empty = await actions.create('Empty', [], onServer: false);
      when(() => api.createPlaylist('Empty', songIds: []))
          .thenAnswer((_) async => const Playlist(id: 'srv2', name: 'Empty'));

      expect((await actions.uploadToServer(empty)).serverId, 'srv2');
      expect(await row(empty), isNull);
      expect((await row('srv2'))?.songCount, 0);
    },
  );

  test('upload refuses server playlists and an unavailable server', () async {
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async => const Playlist(id: 'srv1', name: 'Mix'));
    final newId = await actions.uploadToServer(localId);
    await expectLater(actions.uploadToServer(newId.serverId), throwsStateError);

    final offline = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: [subsonicApiProvider.overrideWithValue(null)],
      ),
    );
    addTearDown(offline.dispose);
    final other = await actions.create('Other', [], onServer: false);
    await expectLater(
      offline.read(playlistActionsProvider).uploadToServer(other),
      throwsStateError,
    );
    expect((await row(other))?.isLocal, isTrue);
  });
}
