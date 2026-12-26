import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/models/playlist.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/test_database.dart';

class _MockApi extends Mock implements SubsonicApiClient;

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
  Source? signedOut(String id) =>
      sourceOf(id, api: api, knownIdKeys: {'other'});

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
    sourceFor = (_) => (api: owner, rawId: 'raw');
    when(() => owner.connectionIdentity).thenReturn('owner');
    when(() => owner.updatePlaylist(id: 'raw', name: 'New'))
        .thenAnswer((_) async => const Playlist(id: 'raw', name: 'New'));
    when(() => owner.deletePlaylist('raw')).thenAnswer((_) async {});

    await actions().rename(_mine, 'New');
    await actions().delete(_mine);

    verify(() => owner.updatePlaylist(id: 'raw', name: 'New')).called(1);
    verify(() => owner.deletePlaylist('raw')).called(1);
    verifyZeroInteractions(api);
  });

  test('a new playlist leaves foreign songs out and counts them', () async {
    final other = _MockApi();
    sourceFor = (id) => id == 'b' ? (api: other, rawId: 'b') : signedOut(id);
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
}
