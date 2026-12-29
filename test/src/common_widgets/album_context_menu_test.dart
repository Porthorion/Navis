import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/common_widgets/album_context_menu.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../helpers/phone_sheet.dart';
import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

class _MockPlaylistActions extends Mock implements PlaylistActions {}

const _mine = PlaylistsTableData(
  isLocal: false,
  id: 'mine',
  name: 'My Mix',
  owner: 'me',
  songCount: 0,
);

const _album = AlbumsTableData(
  isProvisional: false,
  isExternal: false,
  id: 'album-1',
  name: 'Night Album',
  songsHydrated: true,
  artists: [],
);

SongsTableData _song(String id) =>
    SongsTableData(id: id, title: id, isProvisional: false, isExternal: false);

Future<_MockPlaylistActions> _pump(
  WidgetTester tester, {
  required bool desktop,
  List<SongsTableData> songs = const [],
  List<Override> extra = const <Override>[],
}) async {
  final actions = _MockPlaylistActions();
  when(() => actions.addSongs(any(), any()))
      .thenAnswer((_) async => (added: 1, alreadyThere: 0, failed: 0));
  final database = createTestDatabase();
  addTearDown(database.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          ...extra,
          subsonicApiProvider.overrideWithValue(null),
          playlistViewerProvider.overrideWithValue('me'),
          playlistActionsProvider.overrideWithValue(actions),
          playlistListProvider.overrideWithValue(
            const AsyncData(<PlaylistsTableData>[_mine]),
          ),
          albumProvider.overrideWith(
            (ref, id) =>
                Stream.value(AlbumWithSongs(album: _album, songs: songs)),
          ),
        ],
      ),
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: Consumer(
              builder: (context, ref, _) => FilledButton(
                onPressed: () => showAlbumContextMenu(
                  context,
                  ref,
                  'album-1',
                  anchor: desktop ? const Offset(400, 200) : null,
                ),
                child: const Text('Open menu'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open menu'));
  await tester.pumpAndSettle();
  return actions;
}

void main() {
  setUpAll(() {
    registerFallbackValue(_mine);
    registerFallbackValue(<String>[]);
  });

  for (final desktop in <bool>[false, true]) {
    final kind = desktop ? 'desktop' : 'mobile';

    testWidgets('$kind album menu warns about your own files', (tester) async {
      final service = _OwnFileDownloads();
      await _pump(
        tester,
        desktop: desktop,
        songs: [_song('a'), _song('b')],
        extra: [
          downloadServiceProvider.overrideWithValue(service),
          for (final id in ['a', 'b'])
            songDownloadStateProvider(id).overrideWithValue(
              const SongDownloadState(status: SongDownloadStatus.downloaded),
            ),
        ],
      );
      await tester.ensureVisible(find.text('Delete Download'));
      await tester.tap(find.text('Delete Download'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Downloaded files will be permanently deleted.\n\n'
          '1 of these files is in a folder you can add',
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Remove Download'));
      await tester.pumpAndSettle();
      expect(service.confirmed, {'a': '/music/a.mp3'});
    });

    testWidgets('$kind album menu adds the album songs to a playlist', (
      tester,
    ) async {
      final actions = await _pump(
        tester,
        desktop: desktop,
        songs: [_song('s1'), _song('s2')],
      );

      await tester.tap(find.text('Add to Playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My Mix'));
      await tester.pumpAndSettle();

      verify(() => actions.addSongs(_mine, const <String>['s1', 's2']))
          .called(1);
    });

    testWidgets('$kind album menu disables Add to Playlist with no songs', (
      tester,
    ) async {
      final actions = await _pump(tester, desktop: desktop);

      await tester.tap(find.text('Add to Playlist'));
      await tester.pumpAndSettle();

      expect(find.text('My Mix'), findsNothing);
      verifyNever(() => actions.addSongs(any(), any()));
    });
  }

  for (final size in tightPhones) {
    testWidgets('every album menu row can be reached at $size', (tester) async {
      usePhone(tester, size);
      _QueueSpy.calls.clear();
      await _pumpDownloaded(tester);

      Future<void> tapRow(String label) async {
        if (find.byType(BottomSheet).evaluate().isEmpty) {
          await tester.tap(find.text('Open menu'));
          await tester.pumpAndSettle();
        }
        await tapReachable(tester, find.widgetWithText(ListTile, label));
      }

      await tapRow('Play Album');
      await tapRow('Add to Queue');
      expect(_QueueSpy.calls, ['play a b', 'add a', 'add b']);
      await tapRow('Add to Playlist');
      expect(find.text('My Mix'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tapRow('Like');
      expect(find.byType(BottomSheet), findsNothing);
      final database = ProviderScope.containerOf(
        tester.element(find.text('Open menu')),
      ).read(navisDatabaseProvider);
      final queued = await database.starSyncDao.getPendingActions();
      expect(queued.map((a) => (a.itemId, a.action)), [('album-1', 'star')]);
      await tapRow('Delete Download');
      expect(
        find.widgetWithText(FilledButton, 'Remove Download'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open menu'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ListTile, 'Open Album').hitTestable(),
        findsOneWidget,
      );
    });
  }

  testWidgets('an upright phone shows the album menu as before', (
    tester,
  ) async {
    usePhone(tester, const Size(412, 915));
    await _pumpDownloaded(tester);
    expect(tester.getSize(find.byType(BottomSheet)).height, 385);
    await tester.drag(find.text('Add to Queue'), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });
}

Future<_MockPlaylistActions> _pumpDownloaded(WidgetTester tester) => _pump(
  tester,
  desktop: false,
  songs: [_song('a'), _song('b')],
  extra: [
    downloadServiceProvider.overrideWithValue(_OwnFileDownloads()),
    queueProvider.overrideWith(_QueueSpy.new),
    for (final id in ['a', 'b'])
      songDownloadStateProvider(id).overrideWithValue(
        const SongDownloadState(status: SongDownloadStatus.downloaded),
      ),
  ],
);

class _QueueSpy extends QueueController {
  static final calls = <String>[];

  @override
  List<String> build() => const <String>[];

  @override
  Future<void> replaceWithTableData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async => calls.add('play ${songs.map((s) => s.id).join(' ')}');

  @override
  Future<void> add(String songId) async => calls.add('add $songId');
}

class _OwnFileDownloads extends Fake implements DownloadService {
  Map<String, String>? confirmed;

  @override
  Future<Map<String, String>> ownDownloads(Iterable<String> songIds) async => {
    'a': '/music/a.mp3',
  };

  @override
  Future<int> removeDownloadedTracks(
    Iterable<String> songIds, {
    Map<String, String> confirmed = const <String, String>{},
  }) async {
    this.confirmed = confirmed;
    return 0;
  }
}
