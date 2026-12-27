import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/models/playlist.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/test_database.dart';
import '../../../../helpers/profile_keys.dart';

class _MockApi extends Mock with ProfileKeys implements SubsonicApiClient;

const _signedOut = PlaylistsTableData(
  isLocal: false,
  id: 'p~other',
  name: 'Theirs',
);
const _mine = PlaylistsTableData(isLocal: false, id: 'p', name: 'Mine');

class _Sync extends LibrarySyncController {
  new(this.requests, this.answer);

  final List<LibrarySyncTarget> requests;
  final LibrarySyncState answer;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async {
    requests.add(target);
    return answer;
  }
}

void main() {
  late _MockApi api;
  late NavisDatabase db;
  late ProviderContainer container;
  late List<LibrarySyncTarget> requests;
  late SourceFor sourceFor;
  var answer = const LibrarySyncState.idle();

  /// `~other` belongs to a signed-out profile.
  SubsonicApiClient? signedOut(String id) =>
      sourceOf(id, api: api..knownIdKeys = {'other'});

  PlaylistActions actions() => container.read(playlistActionsProvider);

  setUp(() {
    api = _MockApi();
    db = createTestDatabase();
    requests = [];
    sourceFor = signedOut;
    answer = const LibrarySyncState.idle();
    container = ProviderContainer(
      overrides: [
        ...withTestDatabase(db),
        subsonicApiProvider.overrideWithValue(api),
        sourceForProvider.overrideWithValue((id) => sourceFor(id)),
        librarySyncControllerProvider.overrideWith(
          () => _Sync(requests, answer),
        ),
        playlistSyncProvider.overrideWith((ref) async {}),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test("a signed-out profile's playlist gets no write", () async {
    final edits = <Future<void> Function()>[
      () => actions().rename(_signedOut, 'New'),
      () => actions().delete(_signedOut),
      () => actions().addSongs(_signedOut, ['a']),
      () =>
          actions().removeAt(_signedOut, songId: 'a', occurrence: 0, copies: 1),
      () => actions().reorder(_signedOut, ['a', 'b'], 0, 1),
    ];
    for (final edit in edits) {
      await expectLater(edit(), throwsStateError);
    }
    verifyZeroInteractions(api);
  });

  test('rename and delete go to the owner, with its id', () async {
    final owner = _MockApi();
    sourceFor = (_) => owner;
    when(() => owner.connectionIdentity).thenReturn('owner');
    when(() => owner.updatePlaylist(id: 'p', name: 'New'))
        .thenAnswer((_) async => const Playlist(id: 'p', name: 'New'));
    when(() => owner.deletePlaylist('p')).thenAnswer((_) async {});

    await actions().rename(_mine, 'New');
    await actions().delete(_mine);

    verify(() => owner.updatePlaylist(id: 'p', name: 'New')).called(1);
    verify(() => owner.deletePlaylist('p')).called(1);
    verifyZeroInteractions(api);
  });

  test('a new playlist leaves foreign songs out and counts them', () async {
    final other = _MockApi();
    sourceFor = (id) => id == 'b' ? other : signedOut(id);
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.createPlaylist('Mix', songIds: ['a']))
        .thenAnswer((_) async => const Playlist(id: 'n', name: 'Mix'));

    await expectLater(
      actions().create('Mix', ['a', 'b', 'c~other'], onServer: true),
      throwsA(
        isA<PlaylistPartlySavedException>()
            .having((e) => e.kept, 'kept', 1)
            .having((e) => e.total, 'total', 3),
      ),
    );
    verify(() => api.createPlaylist('Mix', songIds: ['a'])).called(1);
    verifyZeroInteractions(other);
  });

  test('adding counts foreign songs as failed', () async {
    var entries = <Song>[];
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylist('p')).thenAnswer(
      (_) async => Playlist(id: 'p', name: 'Mine', entries: entries),
    );
    when(() => api.updatePlaylist(id: 'p', songIdsToAdd: ['a']))
        .thenAnswer((_) async {
          entries = const [Song(id: 'a', title: 'A')];
          return const Playlist(id: 'p', name: 'Mine');
        });

    expect(await actions().addSongs(_mine, ['a', 'c~other']), (
      added: 1,
      alreadyThere: 0,
      failed: 1,
    ));
    verifyNever(() => api.updatePlaylist(id: 'p', songIdsToAdd: ['c~other']));
  });

  test('an owner lost during an edit is not asked for a refresh', () async {
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylist('p')).thenAnswer((_) async {
      sourceFor = (_) => null;
      return const Playlist(
        id: 'p',
        name: 'Mine',
        entries: [Song(id: 'a', title: 'A')],
      );
    });

    await expectLater(actions().addSongs(_mine, ['a']), completes);

    expect(requests, isEmpty);
  });

  test('an upload sends own songs and counts the others', () async {
    await db.libraryDao.upsertSongs([
      for (final id in ['a', 'c~other'])
        SongsTableCompanion.insert(id: id, title: id),
    ]);
    final localId = await actions().create('Mix', [
      'a',
      'c~other',
    ], onServer: false);
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylists()).thenAnswer((_) async => []);
    when(() => api.createPlaylist('Mix', songIds: ['a']))
        .thenAnswer((_) async => const Playlist(id: 'n', name: 'Mix'));
    when(() => api.getPlaylist('n')).thenAnswer(
      (_) async => const Playlist(
        id: 'n',
        name: 'Mix',
        entries: [Song(id: 'a', title: 'A')],
      ),
    );

    final result = await actions().uploadToServer(localId);

    expect((result.kept, result.total, result.deviceCopyKept), (1, 2, true));
    expect(
      (await db.playlistDao.watchPlaylistSongs(localId).first).map((s) => s.id),
      ['a', 'c~other'],
    );
    verify(() => api.createPlaylist('Mix', songIds: ['a'])).called(1);
  });

  test('only foreign songs: nothing is created or added', () async {
    await db.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 'c~other', title: 'c'),
    ]);
    final localId = await actions().create('Mix', ['c~other'], onServer: false);
    when(() => api.connectionIdentity).thenReturn('me');

    for (final save in <Future<Object?> Function()>[
      () => actions().create('Mix', ['c~other'], onServer: true),
      () => actions().uploadToServer(localId),
      () => actions().addSongs(_mine, ['c~other']),
    ]) {
      await expectLater(save(), throwsStateError);
    }
    verifyNever(
      () => api.createPlaylist(any(), songIds: any(named: 'songIds')),
    );
    expect(await db.playlistDao.watchPlaylistById(localId).first, isNotNull);
  });

  test('a signed-out profile: detail asks nothing, never "gone"', () async {
    answer = const LibrarySyncState.idle().copyWith(
      status: LibrarySyncStatus.failed,
    );
    container.listen(
      playlistDetailSyncProvider(_signedOut.id),
      (_, _) {},
      onError: (_, _) {},
    );

    await expectLater(
      container.read(playlistDetailSyncProvider(_signedOut.id).future),
      throwsStateError,
    );
    expect(requests, isEmpty);
    verifyZeroInteractions(api);
  });

  test('an owner lost during the sync is not "gone"', () async {
    answer = const LibrarySyncState.idle().copyWith(
      status: LibrarySyncStatus.failed,
    );
    var asked = 0;
    sourceFor = (id) => asked++ == 0 ? signedOut(id) : null;
    container.listen(
      playlistDetailSyncProvider('p'),
      (_, _) {},
      onError: (_, _) {},
    );

    await expectLater(
      container.read(playlistDetailSyncProvider('p').future),
      throwsStateError,
    );
    verifyZeroInteractions(api);
  });

  /// The connected profile is keyed `key`, so a full id differs from the raw.
  SubsonicApiClient? keyed(String id) => sourceOf(
    id,
    api: api
      ..idKey = 'key'
      ..knownIdKeys = {'key', 'other'},
  );

  test('a keyed profile is sent the full ids by every write', () async {
    sourceFor = keyed;
    const theirs = PlaylistsTableData(isLocal: false, id: '12~key', name: 'M');
    var entries = ['1~key'];
    Playlist stored(String id) => Playlist(
      id: id,
      name: 'M',
      entries: [for (final song in entries) Song(id: song, title: song)],
    );
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylists()).thenAnswer((_) async => []);
    when(() => api.getPlaylist(any())).thenAnswer(
      (call) async => stored(call.positionalArguments.first as String),
    );
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async => stored('n~key'));
    when(
      () => api.updatePlaylist(
        id: any(named: 'id'),
        name: any(named: 'name'),
        songIdsToAdd: any(named: 'songIdsToAdd'),
        songIndexesToRemove: any(named: 'songIndexesToRemove'),
      ),
    ).thenAnswer((call) async {
      entries = [
        ...entries,
        ...call.namedArguments[#songIdsToAdd] as List<String>,
      ];
      if ((call.namedArguments[#songIndexesToRemove] as List).isNotEmpty) {
        entries = entries.sublist(1);
      }
      return stored('12~key');
    });
    when(
      () => api.replacePlaylistSongs(
        playlistId: any(named: 'playlistId'),
        songIds: any(named: 'songIds'),
      ),
    ).thenAnswer((call) async {
      entries = [...call.namedArguments[#songIds] as List<String>];
    });
    when(() => api.deletePlaylist(any())).thenAnswer((_) async {});

    await actions().create('M', ['1~key', '2~key'], onServer: true);
    await actions().addSongs(theirs, ['2~key']);
    await actions().reorder(theirs, ['1~key', '2~key'], 0, 1);
    await actions().removeAt(theirs, songId: '2~key', occurrence: 0, copies: 1);
    await actions().rename(theirs, 'New');
    await actions().delete(theirs);

    verify(() => api.createPlaylist('M', songIds: ['1~key', '2~key']))
        .called(1);
    verify(() => api.updatePlaylist(id: '12~key', songIdsToAdd: ['2~key']))
        .called(1);
    verify(
      () => api.replacePlaylistSongs(
        playlistId: '12~key',
        songIds: ['2~key', '1~key'],
      ),
    ).called(1);
    verify(() => api.updatePlaylist(id: '12~key', songIndexesToRemove: [0]))
        .called(1);
    verify(() => api.updatePlaylist(id: '12~key', name: 'New')).called(1);
    verify(() => api.deletePlaylist('12~key')).called(1);
  });

  test('a keyed profile uploads its full song ids', () async {
    sourceFor = keyed;
    await db.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: '1~key', title: '1'),
    ]);
    final localId = await actions().create('M', ['1~key'], onServer: false);
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylists()).thenAnswer((_) async => []);
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async => const Playlist(id: 'n~key', name: 'M'));
    when(() => api.getPlaylist('n~key')).thenAnswer(
      (_) async => const Playlist(
        id: 'n~key',
        name: 'M',
        entries: [Song(id: '1~key', title: '1')],
      ),
    );

    await actions().uploadToServer(localId);

    verify(() => api.createPlaylist('M', songIds: ['1~key'])).called(1);
  });

  test("a keyed playlist's page asks for the full id", () async {
    sourceFor = keyed;
    answer = const LibrarySyncState.idle().copyWith(
      status: LibrarySyncStatus.failed,
    );
    when(
      () => api.getPlaylist(
        any(),
        maxResponseBytes: any(named: 'maxResponseBytes'),
      ),
    ).thenAnswer((_) async => const Playlist(id: '12~key', name: 'M'));
    container.listen(
      playlistDetailSyncProvider('12~key'),
      (_, _) {},
      onError: (_, _) {},
    );

    await expectLater(
      container.read(playlistDetailSyncProvider('12~key').future),
      throwsStateError,
    );
    verify(
      () => api.getPlaylist(
        '12~key',
        maxResponseBytes: any(named: 'maxResponseBytes'),
      ),
    ).called(1);
  });

  test('saving a mixed device playlist again leaves the first copy', () async {
    await db.libraryDao.upsertSongs([
      for (final id in ['a', 'c~other'])
        SongsTableCompanion.insert(id: id, title: id),
    ]);
    final localId = await actions().create('Mix', [
      'a',
      'c~other',
    ], onServer: false);
    final server = <String, List<String>>{};
    Playlist stored(String id) => Playlist(
      id: id,
      name: 'Mix',
      entries: [for (final song in server[id]!) Song(id: song, title: song)],
    );
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylists())
        .thenAnswer((_) async => [for (final id in server.keys) stored(id)]);
    when(() => api.createPlaylist('Mix', songIds: ['a'])).thenAnswer((_) async {
      final id = 'n${server.length}';
      server[id] = ['a'];
      return stored(id);
    });
    when(() => api.getPlaylist(any())).thenAnswer(
      (call) async => stored(call.positionalArguments.first as String),
    );
    when(
      () => api.replacePlaylistSongs(
        playlistId: any(named: 'playlistId'),
        songIds: any(named: 'songIds'),
      ),
    ).thenAnswer((call) async {
      server[call.namedArguments[#playlistId] as String] = ['a'];
    });

    await actions().uploadToServer(localId);
    server['n0']!.add('x');
    final second = await actions().uploadToServer(localId);

    verifyNever(
      () => api.replacePlaylistSongs(
        playlistId: any(named: 'playlistId'),
        songIds: any(named: 'songIds'),
      ),
    );
    expect(server['n0'], ['a', 'x']);
    expect((second.serverId, second.deviceCopyKept), ('n1', true));
  });

  test('a mixed playlist saved after a lost answer ends in one copy', () async {
    await db.libraryDao.upsertSongs([
      for (final id in ['a', 'd', 'c~other'])
        SongsTableCompanion.insert(id: id, title: id),
    ]);
    final localId = await actions().create('Mix', [
      'a',
      'c~other',
    ], onServer: false);
    final server = <String, List<String>>{};
    var answers = false;
    Playlist stored(String id) => Playlist(
      id: id,
      name: 'Mix',
      entries: [for (final song in server[id]!) Song(id: song, title: song)],
    );
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylists())
        .thenAnswer((_) async => [for (final id in server.keys) stored(id)]);
    when(() => api.createPlaylist('Mix', songIds: any(named: 'songIds')))
        .thenAnswer((call) async {
          final id = 'n${server.length}';
          server[id] = [...call.namedArguments[#songIds] as List<String>];
          return stored(id);
        });
    when(() => api.getPlaylist(any())).thenAnswer((call) async {
      if (!answers) throw const SubsonicConnectionException('gone');
      return stored(call.positionalArguments.first as String);
    });
    when(
      () => api.replacePlaylistSongs(
        playlistId: any(named: 'playlistId'),
        songIds: any(named: 'songIds'),
      ),
    ).thenAnswer((call) async {
      server[call.namedArguments[#playlistId] as String] = [
        ...call.namedArguments[#songIds] as List<String>,
      ];
    });

    await expectLater(actions().uploadToServer(localId), throwsA(anything));
    answers = true;
    final local = (await db.playlistDao.watchPlaylistById(localId).first)!;
    await actions().addSongs(local, ['d']);
    await actions().uploadToServer(localId);
    await actions().uploadToServer(localId);

    expect(server, {
      'n0': ['a', 'd'],
    });
  });

  test('removing one of two copies on a keyed profile asks once', () async {
    var entries = const [
      Song(id: '1~key', title: '1'),
      Song(id: '2~key', title: '2'),
      Song(id: '2~key', title: '2'),
    ];
    sourceFor = keyed;
    when(() => api.connectionIdentity).thenReturn('me');
    when(() => api.getPlaylists()).thenAnswer((_) async => []);
    when(() => api.getPlaylist('9~key')).thenAnswer(
      (_) async => Playlist(id: '9~key', name: 'Mine', entries: entries),
    );
    when(
      () => api.updatePlaylist(
        id: '9~key',
        songIndexesToRemove: any(named: 'songIndexesToRemove'),
      ),
    ).thenAnswer((call) async {
      final at =
          (call.namedArguments[#songIndexesToRemove] as List<int>).single;
      entries = [...entries]..removeAt(at);
      return const Playlist(id: '9~key', name: 'Mine');
    });

    await actions().removeAt(
      const PlaylistsTableData(isLocal: false, id: '9~key', name: 'Mine'),
      songId: '2~key',
      occurrence: 1,
      copies: 2,
    );

    expect([for (final song in entries) song.id], ['1~key', '2~key']);
  });

  test('a partial save of a long list counts the foreign songs', () async {
    final own = [for (var i = 0; i < 30; i++) 's$i'];
    final all = [...own, 'c~other'];
    await db.libraryDao.upsertSongs([
      for (final id in all) SongsTableCompanion.insert(id: id, title: id),
    ]);
    final localId = await actions().create('Mix', all, onServer: false);
    final entries = own.take(20).toList();
    when(() => api.connectionIdentity).thenReturn('me');
    var created = false;
    when(() => api.getPlaylists()).thenAnswer((_) async => []);
    when(() => api.createPlaylist('Mix', songIds: own))
        .thenThrow(const SubsonicRequestTooLongException());
    when(() => api.createPlaylist('Mix', songIds: entries))
        .thenAnswer((_) async {
          created = true;
          return const Playlist(id: 'n', name: 'Mix');
        });
    when(() => api.getPlaylist('n')).thenAnswer(
      (_) async => Playlist(
        id: 'n',
        name: 'Mix',
        entries: [for (final id in entries) Song(id: id, title: id)],
      ),
    );
    when(() => api.replacePlaylistSongs(playlistId: 'n', songIds: own))
        .thenThrow(const SubsonicRequestTooLongException());
    // Every further add is refused, and so is taking the playlist away.
    when(
      () => api.updatePlaylist(
        id: 'n',
        songIdsToAdd: any(named: 'songIdsToAdd'),
      ),
    ).thenThrow(const SubsonicConnectionException('refused'));
    when(() => api.deletePlaylist('n'))
        .thenThrow(const SubsonicConnectionException('refused'));

    for (final save in <Future<Object?> Function()>[
      () => actions().create('Mix', all, onServer: true),
      () => actions().uploadToServer(localId),
    ]) {
      created = false;
      await expectLater(
        save(),
        throwsA(
          isA<PlaylistPartlySavedException>()
              .having((e) => e.kept, 'kept', 20)
              .having((e) => e.total, 'total', 31),
        ),
      );
      expect(created, isTrue);
    }
  });
}
