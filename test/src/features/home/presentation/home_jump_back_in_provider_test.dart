import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/test_database.dart';

/// The effective Jump Back In album over an in-memory database: the welcome
/// back rule (nothing playing, an hour since the last activity, never the
/// album already loaded in the player).
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const filters = (likedOnly: false, downloadedOnly: false);
  late NavisDatabase database;
  late DateTime now;
  late Stream<PlaybackSnapshot> snapshots;

  PlaybackSnapshot snap({
    bool playing = false,
    List<String> queue = const <String>[],
    String? current,
  }) => PlaybackSnapshot(
    queueSongIds: queue,
    currentSongId: current,
    currentIndex: current == null ? null : 0,
    playing: playing,
    processingState: AudioProcessingState.ready,
    position: Duration.zero,
    duration: Duration.zero,
    bufferedPosition: Duration.zero,
    shuffleMode: AudioServiceShuffleMode.none,
    repeatMode: AudioServiceRepeatMode.none,
  );

  Future<void> play(String songId, Duration ago) => database
      .into(database.playHistoryTable)
      .insert(
        PlayHistoryTableCompanion.insert(
          songId: songId,
          playedAt: now.subtract(ago),
        ),
      );

  ProviderContainer containerWith({List<Override> overrides = const []}) {
    final created = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          nowProvider.overrideWithValue(() => now),
          playbackSnapshotProvider.overrideWith((ref) => snapshots),
          ...overrides,
        ],
      ),
    );
    addTearDown(created.dispose);
    return created;
  }

  /// The card's album id after the streams settle; null when hidden.
  Future<String?> cardId(ProviderContainer container) async {
    final provider = homeJumpBackInAlbumProvider(filters);
    container.listen(provider, (_, _) {});
    await pumpEventQueue();
    return container.read(provider).asData?.value?.id;
  }

  setUp(() async {
    database = createTestDatabase();
    now = DateTime(2026, 12, 11, 12);
    snapshots = Stream<PlaybackSnapshot>.value(snap());
    await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
      AlbumsTableCompanion.insert(id: 'A', name: 'Album A'),
      AlbumsTableCompanion.insert(id: 'B', name: 'Album B'),
    ]);
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'a1',
        title: 'a1',
        albumId: const Value('A'),
      ),
      SongsTableCompanion.insert(
        id: 'b1',
        title: 'b1',
        albumId: const Value('B'),
      ),
    ]);
  });
  tearDown(() => database.close());

  group('Jump Back In welcome-back card', () {
    test('last play 3 h ago shows the newest album', () async {
      await play('a1', const Duration(hours: 3));
      expect(await cardId(containerWith()), 'A');
    });

    test('last play 10 min ago stays hidden', () async {
      await play('a1', const Duration(minutes: 10));
      expect(await cardId(containerWith()), isNull);
    });

    test('playing hides it', () async {
      await play('a1', const Duration(hours: 3));
      snapshots = Stream<PlaybackSnapshot>.value(
        snap(playing: true, queue: <String>['b1'], current: 'b1'),
      );
      expect(await cardId(containerWith()), isNull);
    });

    test(
      'a paused restored queue of the newest album offers the next',
      () async {
        await play('b1', const Duration(hours: 5));
        await play('a1', const Duration(hours: 3));
        await database.playQueueDao.saveQueue(
          currentIndex: 0,
          songIds: <String>['a1'],
        );
        expect(await cardId(containerWith()), 'B');
      },
    );

    test('the handler queue, once loaded, wins over the saved one', () async {
      await play('b1', const Duration(hours: 5));
      await play('a1', const Duration(hours: 3));
      await database.playQueueDao.saveQueue(
        currentIndex: 0,
        songIds: <String>['b1'],
      );
      snapshots = Stream<PlaybackSnapshot>.value(
        snap(queue: <String>['a1'], current: 'a1'),
      );
      expect(await cardId(containerWith()), 'B');
    });

    test('only the loaded album ever played hides it', () async {
      await play('a1', const Duration(hours: 3));
      await database.playQueueDao.saveQueue(
        currentIndex: 0,
        songIds: <String>['a1'],
      );
      expect(await cardId(containerWith()), isNull);
    });

    test('hidden while the saved queue is still loading', () async {
      await play('a1', const Duration(hours: 3));
      final container = containerWith(
        overrides: <Override>[
          homePersistedQueueStateProvider.overrideWith(
            (ref) => const Stream<PlayQueueTableData?>.empty(),
          ),
        ],
      );
      expect(await cardId(container), isNull);
    });

    test('last play exactly 1 h ago shows it', () async {
      await play('a1', const Duration(hours: 1));
      expect(await cardId(containerWith()), 'A');
    });

    test('hidden while the saved queue items are still loading', () async {
      await play('a1', const Duration(hours: 3));
      final container = containerWith(
        overrides: <Override>[
          homePersistedQueueItemsProvider.overrideWith(
            (ref) => const Stream<List<SongsTableData>>.empty(),
          ),
        ],
      );
      expect(await cardId(container), isNull);
    });

    test('hidden while the playback snapshot is still loading', () async {
      await play('a1', const Duration(hours: 3));
      snapshots = const Stream<PlaybackSnapshot>.empty();
      expect(await cardId(containerWith()), isNull);
    });

    test('resume after an hour away shows it', () async {
      await play('a1', const Duration(minutes: 30));
      final container = containerWith();
      expect(await cardId(container), isNull);

      now = now.add(const Duration(hours: 2));
      // The platform steps through every state between resumed and paused.
      for (final state in <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      await pumpEventQueue();
      expect(await cardId(container), 'A');
    });

    test('dismissing hides it until an hour after the dismissal', () async {
      await play('a1', const Duration(hours: 3));
      final container = containerWith();
      expect(await cardId(container), 'A');

      container.read(homeJumpBackInDismissedAtProvider.notifier).dismiss();
      expect(await cardId(container), isNull);

      now = now.add(const Duration(minutes: 59));
      container.invalidate(homeJumpBackInAlbumProvider(filters));
      expect(await cardId(container), isNull);

      now = now.add(const Duration(minutes: 2));
      container.invalidate(homeJumpBackInAlbumProvider(filters));
      expect(await cardId(container), 'A');
    });
  });
}
