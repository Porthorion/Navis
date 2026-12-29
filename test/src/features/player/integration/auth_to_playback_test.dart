import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/fake_playback_handler.dart';
import '../../../../helpers/test_database.dart';

class _RecordingPlaybackHandler extends InertPlaybackHandler
    implements PlaybackStartupObserver {
  SongsTableData? pendingSong;

  @override
  int beginPlaybackSelection(
    String songId, {
    required bool isExternal,
    SongsTableData? song,
  }) {
    pendingSong = song;
    return 1;
  }

  @override
  bool isPlaybackSelectionCurrent(int attempt) => true;

  int replacementNotes = 0;

  @override
  void notePlaybackReplacement() => replacementNotes += 1;

  @override
  void notePlaybackSelectionStage(int attempt, String stage) {}

  int replaceQueueCalls = 0;
  int replaceQueueWithDataCalls = 0;
  int playCalls = 0;
  List<String> lastQueue = const <String>[];
  int? lastStartIndex;
  bool? lastAutoPlay;
  bool? lastExpandMatchFlows;

  @override
  Future<void> replaceQueue(
    List<String> songIds, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async {
    replaceQueueCalls += 1;
    lastQueue = List<String>.from(songIds);
    lastStartIndex = startIndex;
    lastAutoPlay = autoPlay;
    lastExpandMatchFlows = expandMatchFlows;
  }

  @override
  Future<void> replaceQueueWithData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async {
    replaceQueueCalls += 1;
    replaceQueueWithDataCalls += 1;
    lastQueue = songs.map((s) => s.id).toList();
    lastStartIndex = startIndex;
    lastAutoPlay = autoPlay;
    lastExpandMatchFlows = expandMatchFlows;
  }

  @override
  Future<void> play() async {
    playCalls += 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('authenticated context can persist remote song fixture and trigger playback queue', () async {
    final db = createTestDatabase();
    addTearDown(db.close);

    final handler = _RecordingPlaybackHandler();
    final container = ProviderContainer(
      overrides: [
        ...withTestDatabase(db),
        networkTypeProvider.overrideWith((_) => NetworkType.wifi),
        audioHandlerProvider.overrideWithValue(handler),
        lyricsPrewarmProvider.overrideWithValue((_) async {}),
        serverConfigStateProvider.overrideWithValue(
          const AsyncData(
            ServerConfigModel(
              url: 'https://example.com',
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final api = container.read(subsonicApiProvider);
    expect(api, isNotNull);

    final fixtureSong = Song(
      id: 'remote-song-1',
      title: 'Fixture Song',
      album: 'Fixture Album',
      albumId: 'fixture-album-1',
      artist: 'Fixture Artist',
      artistId: 'fixture-artist-1',
      track: 1,
      duration: 180,
      coverArt: 'cover-1',
      bitRate: 320,
      suffix: 'mp3',
      contentType: 'audio/mpeg',
      size: 1,
      isExternal: true,
    );

    final queue = container.read(queueProvider.notifier);
    final playback = queue.replaceWithSongs(<Song>[
      fixtureSong,
    ], expandMatchFlows: false);
    // This is synchronous, before provisional persistence/readback completes.
    expect(handler.pendingSong?.id, fixtureSong.id);
    expect(handler.pendingSong?.title, fixtureSong.title);
    expect(handler.pendingSong?.artistName, fixtureSong.artist);
    expect(handler.pendingSong?.albumName, fixtureSong.album);
    expect(handler.pendingSong?.duration, fixtureSong.duration);
    expect(handler.pendingSong?.coverArt, fixtureSong.coverArt);
    await playback;

    expect(handler.replaceQueueCalls, 1);
    expect(handler.replaceQueueWithDataCalls, 1);
    expect(handler.replacementNotes, 0);
    expect(handler.playCalls, 0);
    expect(handler.lastQueue, <String>['remote-song-1']);
    expect(handler.lastExpandMatchFlows, isFalse);

    final persisted = await db.libraryDao.getSongsByIds(const <String>[
      'remote-song-1',
    ]);
    expect(persisted, isNotEmpty);
    expect(persisted.first.title, 'Fixture Song');
    expect(persisted.first.isExternal, isTrue);
    expect(persisted.first.isProvisional, isTrue);
    final album = await db.libraryDao.getAlbumById('fixture-album-1');
    final artist = await db.libraryDao.getArtistById('fixture-artist-1');
    expect(album?.isExternal, isTrue);
    expect(album?.isProvisional, isTrue);
    expect(artist?.isExternal, isTrue);
    expect(artist?.isProvisional, isTrue);
  });

  test('queue replacement forwards match-flow expansion opt-out', () async {
    final db = createTestDatabase();
    addTearDown(db.close);

    final handler = _RecordingPlaybackHandler();
    final container = ProviderContainer(
      overrides: [
        ...withTestDatabase(db),
        audioHandlerProvider.overrideWithValue(handler),
        lyricsPrewarmProvider.overrideWithValue((_) async {}),
      ],
    );
    addTearDown(container.dispose);

    final queue = container.read(queueProvider.notifier);
    await queue.replace(
      const <String>['song-1', 'song-2'],
      startIndex: 1,
      autoPlay: false,
      expandMatchFlows: false,
    );

    expect(handler.replaceQueueCalls, 1);
    expect(handler.lastQueue, const <String>['song-1', 'song-2']);
    expect(handler.lastStartIndex, 1);
    expect(handler.lastAutoPlay, isFalse);
    expect(handler.lastExpandMatchFlows, isFalse);
    expect(handler.replacementNotes, 1);

    // A mix putting the queue back is nobody's tap.
    await queue.replace(const <String>['song-1'], notifyMixSessionReset: false);
    expect(handler.replacementNotes, 1);
  });

  test(
    'table-data queue replacement forwards match-flow expansion opt-out',
    () async {
      final db = createTestDatabase();
      addTearDown(db.close);

      final handler = _RecordingPlaybackHandler();
      final container = ProviderContainer(
        overrides: [
          ...withTestDatabase(db),
          audioHandlerProvider.overrideWithValue(handler),
          lyricsPrewarmProvider.overrideWithValue((_) async {}),
        ],
      );
      addTearDown(container.dispose);

      final queue = container.read(queueProvider.notifier);
      await queue.replaceWithTableData(
        const <SongsTableData>[
          SongsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'song-1',
            title: 'Song 1',
            albumId: 'album-1',
            albumName: 'Album',
            artistName: 'Artist',
          ),
          SongsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'song-2',
            title: 'Song 2',
            albumId: 'album-1',
            albumName: 'Album',
            artistName: 'Artist',
          ),
        ],
        startIndex: 1,
        autoPlay: false,
        expandMatchFlows: false,
      );

      expect(handler.replaceQueueCalls, 1);
      expect(handler.lastQueue, const <String>['song-1', 'song-2']);
      expect(handler.lastStartIndex, 1);
      expect(handler.lastAutoPlay, isFalse);
      expect(handler.lastExpandMatchFlows, isFalse);
    },
  );
}
