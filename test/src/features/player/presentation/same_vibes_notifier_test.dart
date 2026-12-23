import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/api/lastfm_api_client.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/domain/same_vibes_ranking.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/recommendation_session_coordinator.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/smart_queue_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/recommendation_test_harness.dart';
import '../../../../helpers/test_database.dart';

class _MockSubsonicApiClient extends Mock implements SubsonicApiClient;

class _MockLastFmApiClient extends Mock implements LastFmApiClient;

/// A container for the park and retry tests: [now] drives the backoff and
/// the playing song follows the snapshots the test emits.
ProviderContainer _parkContainer({
  required SubsonicApiClient api,
  required LastFmApiClient lastFm,
  required DateTime Function() now,
  bool resolveQueueKeys = false,
}) {
  final container = createRecommendationContainer(
    overrides: [
      queueProvider.overrideWith(RecordingRecommendationQueue.new),
      sameVibesProvider.overrideWith(() => SameVibesNotifier(now: now)),
      subsonicApiProvider.overrideWithValue(api),
      lastFmApiClientProvider.overrideWithValue(lastFm),
      integrationPolicyProvider.overrideWithValue(
        const IntegrationPolicy(lastFmVerified: true),
      ),
      currentMediaItemProvider.overrideWith(
        (ref) => Stream<MediaItem?>.value(
          const MediaItem(id: 'seed-a', title: 'Seed', artist: 'Artist'),
        ),
      ),
      downloadedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
      cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
      sameVibesAlbumSongCountLookupProvider.overrideWithValue(
        (albumIds) async => const <String, int?>{},
      ),
      sameVibesQueueSongKeyLookupProvider.overrideWithValue(
        (songIds) async => {
          if (resolveQueueKeys)
            // Test ids `id-X` belong to `ArtistX` / `SongX`.
            for (final id in songIds)
              if (id.startsWith('id-'))
                sameVibesCanonicalSongKey(
                  'Artist${id.substring(3)}',
                  'Song${id.substring(3)}',
                )!,
        },
      ),
    ],
  );
  container.listen(currentMediaItemProvider, (_, _) {});
  return container;
}

/// Queue that records every step in [events] and scripts the answers a real
/// queue gives while a mix streams in (#759).
class _ScriptedQueue extends RecordingRecommendationQueue {
  new({
    this.loadable = true,
    this.seedGates = const <String, Completer<bool>>{},
    this.appendInserts = const <bool>[],
    this.appendGates = const <int, Completer<void>>{},
    super.onRetain,
  });

  final bool loadable;

  /// Holds [ensureSeedLoadable] for a seed id until the completer answers.
  final Map<String, Completer<bool>> seedGates;

  /// Whether the n-th append inserts its songs (default true).
  final List<bool> appendInserts;

  /// Holds the n-th append in flight (after it recorded its songs) until the
  /// completer answers.
  final Map<int, Completer<void>> appendGates;
  final events = <String>[];
  int replaces = 0;

  @override
  Future<bool> ensureSeedLoadable(
    PlaybackSnapshot snapshot,
    String seedId,
    Future<Song?> Function() fetch,
  ) async {
    events.add('ensure:$seedId');
    final gate = seedGates[seedId];
    return gate == null ? loadable : await gate.future;
  }

  @override
  Future<void> retainCurrentAsQueue(String id) async {
    events.add('retain:$id');
    await super.retainCurrentAsQueue(id);
  }

  @override
  Future<RecommendationQueueResult> appendRecommendationTracks(
    List<Song> songs, {
    bool expandMatchFlows = false,
    bool Function()? isCurrent,
    bool onlyOntoQueue = false,
  }) async {
    if (isCurrent != null && !isCurrent()) {
      return const RecommendationQueueResult(<String>[]);
    }
    final index = appendedSongBatches.length;
    appendedSongBatches.add(List<Song>.from(songs));
    events.add('append');
    await appendGates[index]?.future;
    final inserts = index >= appendInserts.length || appendInserts[index];
    return RecommendationQueueResult(
      inserts ? songs.map((song) => song.id).toList() : const <String>[],
    );
  }

  @override
  Future<void> replace(
    List<String> ids, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    replaces += 1;
  }
}

List<(String, String)> _liveTracks(String letters) => [
  for (final l in letters.split('')) ('Artist$l', 'Song$l'),
];

/// Streaming-append rig (#759): Last.fm answers [answers] one call after the
/// other (the last repeats), search3 resolves each track to the library song
/// `Artist-Title`, and [gate] holds the search3 answers of the tracks from
/// index `gateFrom` on of the first answer.
class _LiveRig {
  new({
    List<List<(String, String)>>? answers,
    int? gateFrom,
    this.missTitles = const <String>{},
    this.fill,
    bool loadable = true,
    Map<String, Completer<bool>> seedGates = const <String, Completer<bool>>{},
    List<bool> appendInserts = const <bool>[],
    Map<int, Completer<void>> appendGates = const <int, Completer<void>>{},
    this.initialQueue = const <String>['seed'],
    // The player's mix button reads the mix choice from the stored settings.
    bool storedSettings = false,
  }) : answers = answers ?? [_liveTracks('ABCDEFGHIJ')] {
    final first = this.answers.first;
    final gated = {
      if (gateFrom != null)
        for (final t in first.skip(gateFrom)) '${t.$1} ${t.$2}',
    };
    when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
        .thenAnswer(
          (call) async => Song(
            id: call.positionalArguments.first as String,
            title: 'Seed Song',
            artist: 'Seed Artist',
          ),
        );
    when(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer((_) async {
      final tracks =
          this.answers[math.min(lastFmCalls, this.answers.length - 1)];
      lastFmCalls += 1;
      return LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.success,
        tracks: [
          for (var i = 0; i < tracks.length; i++)
            LastFmTrackRecommendation(
              artist: tracks[i].$1,
              title: tracks[i].$2,
              match: 1 - i * 0.01,
            ),
        ],
      );
    });
    when(
      () => api.search3(
        query: any(named: 'query'),
        artistCount: any(named: 'artistCount'),
        albumCount: any(named: 'albumCount'),
        songCount: any(named: 'songCount'),
        artistOffset: any(named: 'artistOffset'),
        albumOffset: any(named: 'albumOffset'),
        songOffset: any(named: 'songOffset'),
      ),
    ).thenAnswer((call) async {
      final query = call.namedArguments[#query] as String;
      search3Calls += 1;
      if (gated.contains(query)) await gate.future;
      if (missTitles.any(query.contains)) {
        return const SearchResult3(songs: <Song>[]);
      }
      for (final tracks in this.answers) {
        for (final t in tracks) {
          if (query == '${t.$1} ${t.$2}') {
            return SearchResult3(
              songs: [Song(id: '${t.$1}-${t.$2}', title: t.$2, artist: t.$1)],
            );
          }
        }
      }
      return const SearchResult3(songs: <Song>[]);
    });
    when(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) async => await fill?.call() ?? const <Song>[]);
    final database = storedSettings ? createTestDatabase() : null;
    if (database != null) addTearDown(database.close);
    container = createRecommendationContainer(
      overrides: [
        if (database != null) ...withTestDatabase(database),
        sameVibesProvider.overrideWith(() => SameVibesNotifier(now: () => now)),
        queueProvider.overrideWith(
          () => _ScriptedQueue(
            loadable: loadable,
            seedGates: seedGates,
            appendInserts: appendInserts,
            appendGates: appendGates,
            onRetain: (id) => emit(<String>[id], id),
          ),
        ),
        audioHandlerProvider.overrideWithValue(null),
        subsonicApiProvider.overrideWithValue(api),
        lastFmApiClientProvider.overrideWithValue(lastFm),
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy(lastFmVerified: true),
        ),
        currentMediaItemProvider.overrideWith(
          (ref) => Stream<MediaItem?>.value(
            const MediaItem(
              id: 'seed',
              title: 'Seed Song',
              artist: 'Seed Artist',
            ),
          ),
        ),
        downloadedSongIdsProvider.overrideWithValue(
          const AsyncData(<String>{}),
        ),
        cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
        sameVibesAlbumSongCountLookupProvider.overrideWithValue(
          (albumIds) async => const <String, int?>{},
        ),
        sameVibesQueueSongKeyLookupProvider.overrideWithValue(
          (songIds) async => const <String>{},
        ),
      ],
    );
    container.listen(sameVibesProvider, (_, _) {});
  }

  final List<List<(String, String)>> answers;
  final Set<String> missTitles;
  final Future<List<Song>> Function()? fill;
  final List<String> initialQueue;
  final api = _MockSubsonicApiClient();
  final lastFm = _MockLastFmApiClient();
  final gate = Completer<void>();
  late final ProviderContainer container;
  DateTime now = DateTime.utc(2026);
  int lastFmCalls = 0;
  int search3Calls = 0;

  _ScriptedQueue get queue =>
      container.read(queueProvider.notifier) as _ScriptedQueue;
  SameVibesNotifier get notifier => container.read(sameVibesProvider.notifier);
  SameVibesState get state => container.read(sameVibesProvider);

  void emit(List<String> ids, String? current) => container
      .read(recommendationSnapshotProvider.notifier)
      .emitSnapshot(
        recommendationSnapshot(
          queueSongIds: ids,
          currentSongId: current,
          currentIndex: current == null ? null : ids.indexOf(current),
        ),
      );

  /// Starts the mix on [seed]; the future ends with the whole streamed run.
  Future<void> start([String seed = 'seed']) {
    emit(seed == 'seed' ? initialQueue : <String>[seed], seed);
    return notifier.activate(seed);
  }

  List<String> ids(int batch) => [
    for (final s in queue.appendedSongBatches[batch]) s.id,
  ];

  /// Lets the run reach the held search3 answers.
  Future<void> reachGate() => pumpEventQueue(times: 200);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const snapshot = recommendationSnapshot;

  test('queue identity keeps Japanese and English editions distinct', () {
    final jp = sameVibesCanonicalSongKey(
      'ONE OK ROCK',
      'Wonder (Japanese Version)',
    );
    final en = sameVibesCanonicalSongKey(
      'ONE OK ROCK',
      'Wonder (English Version)',
    );
    expect(jp, isNot(en));
    expect(
      sameVibesCanonicalSongKey(
        'ONE OK ROCK',
        'Wonder (Japanese Version) [Remastered]',
      ),
      jp,
    );
  });

  group('integration policy gate', () {
    for (final entry in <String, IntegrationPolicy>{
      'the Same Vibes switch is off': const IntegrationPolicy(
        lastFmVerified: true,
        disabledKeys: {'lastfm.sameVibes'},
      ),
      'the Last.fm service is off': const IntegrationPolicy(
        lastFmVerified: true,
        disabledKeys: {'lastfm'},
      ),
      'the master switch is off': const IntegrationPolicy(
        lastFmVerified: true,
        masterEnabled: false,
      ),
      'no Last.fm key is verified': const IntegrationPolicy(),
    }.entries) {
      test('never calls Last.fm when ${entry.key}', () async {
        final api = _MockSubsonicApiClient();
        final lastFm = _MockLastFmApiClient();
        when(
          () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
        ).thenAnswer(
          (_) async =>
              const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
        );
        when(
          () => api.getSimilarSongs(
            any(),
            count: any(named: 'count'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) async => const <Song>[]);
        final container = createRecommendationContainer(
          overrides: [
            queueProvider.overrideWith(
              () => RecordingRecommendationQueue(insertedCount: 1),
            ),
            subsonicApiProvider.overrideWithValue(api),
            lastFmApiClientProvider.overrideWithValue(lastFm),
            integrationPolicyProvider.overrideWithValue(entry.value),
            currentMediaItemProvider.overrideWith(
              (ref) => Stream<MediaItem?>.value(
                const MediaItem(
                  id: 'seed',
                  title: 'Seed Song',
                  artist: 'Seed Artist',
                ),
              ),
            ),
            downloadedSongIdsProvider.overrideWithValue(
              const AsyncData(<String>{}),
            ),
            cachedSongIdsProvider.overrideWithValue(
              const AsyncData(<String>{}),
            ),
            sameVibesAlbumSongCountLookupProvider.overrideWithValue(
              (albumIds) async => const <String, int?>{},
            ),
            sameVibesQueueSongKeyLookupProvider.overrideWithValue(
              (songIds) async => const <String>{},
            ),
          ],
        );
        container
            .read(recommendationSnapshotProvider.notifier)
            .emitSnapshot(
              snapshot(
                queueSongIds: const <String>['seed'],
                currentSongId: 'seed',
                currentIndex: 0,
              ),
            );

        await container.read(sameVibesProvider.notifier).activate('seed');

        verifyNever(
          () => lastFm.getSimilarTracksResult(
            artist: any(named: 'artist'),
            track: any(named: 'track'),
            limit: any(named: 'limit'),
          ),
        );
      });
    }
  });

  test('deactivates when a regular queue replacement starts', () async {
    late final ProviderContainer container;
    container = createRecommendationContainer(
      overrides: [
        queueProvider.overrideWith(
          () => RecordingRecommendationQueue(
            onRetain: (id) {
              container
                  .read(recommendationSnapshotProvider.notifier)
                  .emitSnapshot(
                    snapshot(
                      queueSongIds: <String>[id],
                      currentSongId: id,
                      currentIndex: 0,
                    ),
                  );
            },
          ),
        ),
        subsonicApiProvider.overrideWith((_) => null),
        lastFmApiClientProvider.overrideWith((_) => null),
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy(lastFmVerified: true),
        ),
      ],
    );

    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>['seed'],
            currentSongId: 'seed',
            currentIndex: 0,
          ),
        );
    await container.read(sameVibesProvider.notifier).activate('seed');
    expect(container.read(sameVibesProvider).active, isTrue);

    container.read(regularQueueReplacementEpochProvider.notifier).bump();
    await Future<void>.delayed(Duration.zero);

    expect(container.read(sameVibesProvider).active, isFalse);
  });

  test(
    'activation maps Last.fm recommendations and queues mapped songs',
    () async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );

      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(
              artist: 'ArtistA',
              title: 'SongA',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistB',
              title: 'SongB',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistC',
              title: 'SongC',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistD',
              title: 'SongD',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistE',
              title: 'SongE',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistF',
              title: 'SongF',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistG',
              title: 'SongG',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistH',
              title: 'SongH',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistI',
              title: 'SongI',
              match: 1,
            ),
            LastFmTrackRecommendation(
              artist: 'ArtistJ',
              title: 'SongJ',
              match: 1,
            ),
          ],
        ),
      );

      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer((invocation) async {
        final query = invocation.namedArguments[#query] as String;
        final parts = query.split(' ');
        final artist = parts.first;
        final title = parts.last;
        return SearchResult3(
          songs: <Song>[
            Song(id: '$artist-$title', title: title, artist: artist),
          ],
        );
      });

      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[]);

      late final ProviderContainer container;
      container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(
            () => RecordingRecommendationQueue(
              onRetain: (id) {
                container
                    .read(recommendationSnapshotProvider.notifier)
                    .emitSnapshot(
                      snapshot(
                        queueSongIds: <String>[id],
                        currentSongId: id,
                        currentIndex: 0,
                      ),
                    );
              },
            ),
          ),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed', 'a', 'b', 'c'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');

      final queued = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      final state = container.read(sameVibesProvider);
      expect(queued.retainedSongIds, <String>['seed']);
      expect(queued.queuedSongs, hasLength(10));
      expect(queued.queuedSongs.map((song) => song.id), <String>[
        'ArtistA-SongA',
        'ArtistB-SongB',
        'ArtistC-SongC',
        'ArtistD-SongD',
        'ArtistE-SongE',
        'ArtistF-SongF',
        'ArtistG-SongG',
        'ArtistH-SongH',
        'ArtistI-SongI',
        'ArtistJ-SongJ',
      ]);
      expect(state.active, isTrue);
      expect(state.pendingSnackbar, '10');
      verify(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: 20,
        ),
      ).called(1);
      verifyNever(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
    },
  );

  test('activation treats partial queue insertion as success', () async {
    final api = _MockSubsonicApiClient();
    final lastFm = _MockLastFmApiClient();
    when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
        .thenAnswer(
          (_) async =>
              const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
        );
    when(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.success,
        tracks: <LastFmTrackRecommendation>[
          LastFmTrackRecommendation(
            artist: 'ArtistA',
            title: 'SongA',
            match: 1,
          ),
          LastFmTrackRecommendation(
            artist: 'ArtistB',
            title: 'SongB',
            match: 0.9,
          ),
          LastFmTrackRecommendation(
            artist: 'ArtistC',
            title: 'SongC',
            match: 0.8,
          ),
        ],
      ),
    );
    when(
      () => api.search3(
        query: any(named: 'query'),
        artistCount: any(named: 'artistCount'),
        albumCount: any(named: 'albumCount'),
        songCount: any(named: 'songCount'),
        artistOffset: any(named: 'artistOffset'),
        albumOffset: any(named: 'albumOffset'),
        songOffset: any(named: 'songOffset'),
      ),
    ).thenAnswer(
      (_) async => const SearchResult3(
        songs: <Song>[
          Song(id: 'mapped-1', title: 'SongA', artist: 'ArtistA'),
          Song(id: 'mapped-2', title: 'SongB', artist: 'ArtistB'),
          Song(id: 'mapped-3', title: 'SongC', artist: 'ArtistC'),
        ],
      ),
    );
    when(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) async => const <Song>[]);

    final container = createRecommendationContainer(
      overrides: [
        queueProvider.overrideWith(
          () => RecordingRecommendationQueue(insertedCount: 1),
        ),
        subsonicApiProvider.overrideWithValue(api),
        lastFmApiClientProvider.overrideWithValue(lastFm),
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy(lastFmVerified: true),
        ),
        currentMediaItemProvider.overrideWith(
          (ref) => Stream<MediaItem?>.value(
            const MediaItem(
              id: 'seed',
              title: 'Seed Song',
              artist: 'Seed Artist',
            ),
          ),
        ),
        downloadedSongIdsProvider.overrideWithValue(
          const AsyncData(<String>{}),
        ),
        cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
        sameVibesAlbumSongCountLookupProvider.overrideWithValue(
          (albumIds) async => const <String, int?>{},
        ),
        sameVibesQueueSongKeyLookupProvider.overrideWithValue(
          (songIds) async => const <String>{},
        ),
      ],
    );

    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>['seed'],
            currentSongId: 'seed',
            currentIndex: 0,
          ),
        );

    await container.read(sameVibesProvider.notifier).activate('seed');
    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>['seed', 'mapped-1'],
            currentSongId: 'seed',
            currentIndex: 0,
          ),
        );
    await Future<void>.delayed(Duration.zero);

    final queued =
        container.read(queueProvider.notifier) as RecordingRecommendationQueue;
    final state = container.read(sameVibesProvider);
    expect(queued.retainedSongIds, <String>['seed']);
    // Three songs were offered but only one was inserted: that still counts
    // as success, and the reported count is the inserted one.
    expect(queued.appendedSongBatches, hasLength(1));
    expect(queued.appendedSongBatches.single.length, greaterThan(1));
    expect(state.active, isTrue);
    expect(state.error, isNull);
    expect(state.pendingSnackbar, '1');
    final session = container.read(recommendationSessionProvider);
    expect(session.stage, 'active');
    expect(session.insertedCount, 1);
    expect(session.candidateCount, queued.appendedSongBatches.single.length);
  });

  test(
    'activation with zero inserted tracks fails once and deactivates',
    () async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(
              artist: 'ArtistA',
              title: 'SongA',
              match: 1,
            ),
          ],
        ),
      );
      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer(
        (_) async => const SearchResult3(
          songs: <Song>[
            Song(id: 'mapped-1', title: 'SongA', artist: 'ArtistA'),
          ],
        ),
      );
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[]);

      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(
            () => RecordingRecommendationQueue(insertedCount: 0),
          ),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );
      await Future<void>.delayed(Duration.zero);

      final queued = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      final state = container.read(sameVibesProvider);
      expect(queued.appendedSongBatches, hasLength(1));
      expect(state.active, isFalse);
      expect(state.error, SameVibesError.networkError);
      // The session ends instead of reading "preparing" forever.
      final session = container.read(recommendationSessionProvider);
      expect(session.stage, 'failed');
      expect(session.insertedCount, 0);
    },
  );

  for (final (bundled, serverUnsupported) in [
    (true, false),
    (false, false),
    (true, true),
    (false, true),
  ]) {
    test(
      'a rejected Last.fm key ${bundled ? 'stays silent when bundled' : 'is reported when it is the user\'s own'}'
      '${serverUnsupported ? ' even when the server lacks similar songs (#717)' : ' (#694)'}',
      () async {
        final api = _MockSubsonicApiClient();
        final lastFm = _MockLastFmApiClient();
        when(
          () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
        ).thenAnswer(
          (_) async =>
              const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
        );
        when(
          () => lastFm.getSimilarTracksResult(
            artist: any(named: 'artist'),
            track: any(named: 'track'),
            limit: any(named: 'limit'),
          ),
        ).thenAnswer(
          (_) async => const LastFmTrackFetchResult(
            outcome: LastFmFetchOutcome.apiError,
            tracks: <LastFmTrackRecommendation>[],
            apiErrorCode: 10,
          ),
        );
        when(
          () => api.getSimilarSongs(
            any(),
            count: any(named: 'count'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer(
          (_) async => serverUnsupported
              ? throw SubsonicNotFoundException(message: 'Unsupported endpoint')
              : const <Song>[],
        );

        final container = createRecommendationContainer(
          overrides: [
            queueProvider.overrideWith(
              () => RecordingRecommendationQueue(insertedCount: 0),
            ),
            subsonicApiProvider.overrideWithValue(api),
            lastFmApiClientProvider.overrideWithValue(lastFm),
            lastFmBundledKeyProvider.overrideWithValue(bundled),
            integrationPolicyProvider.overrideWithValue(
              const IntegrationPolicy(
                lastFmVerified: true,
                disabledKeys: {'deezer.sameVibes'},
              ),
            ),
            currentMediaItemProvider.overrideWith(
              (ref) => Stream<MediaItem?>.value(
                const MediaItem(
                  id: 'seed',
                  title: 'Seed Song',
                  artist: 'Seed Artist',
                ),
              ),
            ),
            downloadedSongIdsProvider.overrideWithValue(
              const AsyncData(<String>{}),
            ),
            cachedSongIdsProvider.overrideWithValue(
              const AsyncData(<String>{}),
            ),
            sameVibesAlbumSongCountLookupProvider.overrideWithValue(
              (albumIds) async => const <String, int?>{},
            ),
            sameVibesQueueSongKeyLookupProvider.overrideWithValue(
              (songIds) async => const <String>{},
            ),
          ],
        );
        container
            .read(recommendationSnapshotProvider.notifier)
            .emitSnapshot(
              snapshot(
                queueSongIds: const <String>['seed'],
                currentSongId: 'seed',
                currentIndex: 0,
              ),
            );

        await container.read(sameVibesProvider.notifier).activate('seed');
        await Future<void>.delayed(Duration.zero);

        final error = container.read(sameVibesProvider).error;
        if (bundled) {
          expect(error, isNot(SameVibesError.invalidKey));
          if (serverUnsupported) expect(error, SameVibesError.unsupported);
        } else {
          expect(error, SameVibesError.invalidKey);
        }
      },
    );
  }

  test('activation caps Last.fm mapping at ten queued songs', () async {
    final api = _MockSubsonicApiClient();
    final lastFm = _MockLastFmApiClient();
    when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
        .thenAnswer(
          (_) async =>
              const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
        );

    when(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.success,
        tracks: List<LastFmTrackRecommendation>.generate(
          15,
          (index) => LastFmTrackRecommendation(
            artist: 'Artist$index',
            title: 'Song$index',
            match: 1,
          ),
          growable: false,
        ),
      ),
    );

    when(
      () => api.search3(
        query: any(named: 'query'),
        artistCount: any(named: 'artistCount'),
        albumCount: any(named: 'albumCount'),
        songCount: any(named: 'songCount'),
        artistOffset: any(named: 'artistOffset'),
        albumOffset: any(named: 'albumOffset'),
        songOffset: any(named: 'songOffset'),
      ),
    ).thenAnswer((invocation) async {
      final query = invocation.namedArguments[#query] as String;
      final parts = query.split(' ');
      final artist = parts.first;
      final title = parts.last;
      return SearchResult3(
        songs: <Song>[Song(id: '$artist-$title', title: title, artist: artist)],
      );
    });

    when(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) async => const <Song>[]);

    final container = createRecommendationContainer(
      overrides: [
        queueProvider.overrideWith(RecordingRecommendationQueue.new),
        subsonicApiProvider.overrideWithValue(api),
        lastFmApiClientProvider.overrideWithValue(lastFm),
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy(lastFmVerified: true),
        ),
        currentMediaItemProvider.overrideWith(
          (ref) => Stream<MediaItem?>.value(
            const MediaItem(
              id: 'seed',
              title: 'Seed Song',
              artist: 'Seed Artist',
            ),
          ),
        ),
        downloadedSongIdsProvider.overrideWithValue(
          const AsyncData(<String>{}),
        ),
        cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
        sameVibesAlbumSongCountLookupProvider.overrideWithValue(
          (albumIds) async => const <String, int?>{},
        ),
        sameVibesQueueSongKeyLookupProvider.overrideWithValue(
          (songIds) async => const <String>{},
        ),
      ],
    );

    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>['seed', 'a', 'b', 'c'],
            currentSongId: 'seed',
            currentIndex: 0,
          ),
        );

    await container.read(sameVibesProvider.notifier).activate('seed');

    final queued =
        container.read(queueProvider.notifier) as RecordingRecommendationQueue;
    expect(queued.queuedSongs, hasLength(10));
    verify(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: 20,
      ),
    ).called(1);
  });

  test(
    'falls back to Subsonic similar songs when Last.fm mapping is weak',
    () async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );

      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(artist: 'Unknown', title: 'Unknown Song'),
          ],
        ),
      );
      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer((_) async => const SearchResult3());
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[
          Song(id: 'fallback-1', title: 'Fallback 1', artist: 'Artist 1'),
          Song(id: 'fallback-2', title: 'Fallback 2', artist: 'Artist 2'),
        ],
      );

      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed', 'a', 'b'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');

      final queued = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      expect(queued.appendedSongBatches, hasLength(1));
      expect(queued.queuedSongs.map((song) => song.id), contains('fallback-1'));
      expect(queued.queuedSongs.map((song) => song.id), contains('fallback-2'));
      verify(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).called(1);
    },
  );

  test(
    'falls back to Subsonic when Last.fm has transient network failure',
    () async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.networkError,
          tracks: <LastFmTrackRecommendation>[],
        ),
      );
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[
          Song(id: 'fallback-1', title: 'Fallback 1', artist: 'Artist 1'),
          Song(id: 'fallback-2', title: 'Fallback 2', artist: 'Artist 2'),
          Song(id: 'fallback-3', title: 'Fallback 3', artist: 'Artist 3'),
        ],
      );

      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed', 'a', 'b'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');

      final state = container.read(sameVibesProvider);
      final queued = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      expect(state.active, isTrue);
      expect(state.refilling, isFalse);
      expect(state.error, isNull);
      expect(queued.queuedSongs.map((song) => song.id), <String>[
        'fallback-1',
        'fallback-2',
        'fallback-3',
      ]);
      verify(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).called(1);
    },
  );

  test(
    'broadens Last.fm mapping before filling remaining slots with fallback',
    () async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(
              artist: 'Local Artist',
              title: 'Deep Cut',
              match: 1,
            ),
          ],
        ),
      );
      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer((invocation) async {
        final query = invocation.namedArguments[#query] as String;
        if (query == 'Deep Cut') {
          return const SearchResult3(
            songs: <Song>[
              Song(
                id: 'mapped-broad',
                title: 'Deep Cut',
                artist: 'Local Artist',
              ),
            ],
          );
        }
        return const SearchResult3();
      });
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[
          Song(id: 'fallback-1', title: 'Fallback 1', artist: 'Artist 1'),
          Song(id: 'fallback-2', title: 'Fallback 2', artist: 'Artist 2'),
          Song(id: 'fallback-3', title: 'Fallback 3', artist: 'Artist 3'),
          Song(id: 'fallback-4', title: 'Fallback 4', artist: 'Artist 4'),
        ],
      );

      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed', 'a', 'b'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');

      final queued = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      expect(queued.queuedSongs.map((song) => song.id), <String>[
        'mapped-broad',
        'fallback-1',
        'fallback-2',
        'fallback-3',
        'fallback-4',
      ]);
      verify(
        () => api.search3(
          query: 'Deep Cut',
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).called(1);
    },
  );

  test('skips Subsonic fallback for external seed ids when no server-like seed is available', () async {
    final api = _MockSubsonicApiClient();
    final lastFm = _MockLastFmApiClient();
    when(
      () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
    ).thenAnswer(
      (_) async =>
          const Song(id: 'ext-seed', title: 'Seed Song', artist: 'Seed Artist'),
    );
    when(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.noResults,
        tracks: <LastFmTrackRecommendation>[],
      ),
    );
    when(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) async => const <Song>[]);

    final container = createRecommendationContainer(
      overrides: [
        queueProvider.overrideWith(RecordingRecommendationQueue.new),
        subsonicApiProvider.overrideWithValue(api),
        lastFmApiClientProvider.overrideWithValue(lastFm),
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy(lastFmVerified: true),
        ),
        currentMediaItemProvider.overrideWith(
          (ref) => Stream<MediaItem?>.value(
            const MediaItem(
              id: 'ext-seed',
              title: 'Seed Song',
              artist: 'Seed Artist',
            ),
          ),
        ),
        downloadedSongIdsProvider.overrideWithValue(
          const AsyncData(<String>{}),
        ),
        cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
        sameVibesAlbumSongCountLookupProvider.overrideWithValue(
          (albumIds) async => const <String, int?>{},
        ),
        sameVibesQueueSongKeyLookupProvider.overrideWithValue(
          (songIds) async => const <String>{},
        ),
      ],
    );

    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>[
              'ext-seed',
              'ext-other-1',
              'ext-other-2',
            ],
            currentSongId: 'ext-seed',
            currentIndex: 0,
          ),
        );

    await container.read(sameVibesProvider.notifier).activate('ext-seed');

    final state = container.read(sameVibesProvider);
    expect(state.active, isFalse);
    expect(state.refilling, isFalse);
    expect(state.error, SameVibesError.networkError);
    verifyNever(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    );
  });

  test(
    'prefers album-backed candidate over single-style duplicate match',
    () async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );

      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(
              artist: 'ArtistA',
              title: 'SongA',
              match: 1,
            ),
          ],
        ),
      );

      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer(
        (_) async => const SearchResult3(
          songs: <Song>[
            Song(
              id: 'single-candidate',
              title: 'SongA',
              artist: 'ArtistA',
              albumId: 'single-album',
              album: 'SongA',
            ),
            Song(
              id: 'album-candidate',
              title: 'SongA',
              artist: 'ArtistA',
              albumId: 'full-album',
              album: 'The Full Album',
            ),
          ],
        ),
      );

      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[]);

      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed', 'a', 'b', 'c'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');

      final queued = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      expect(queued.queuedSongs, hasLength(1));
      expect(queued.queuedSongs.single.id, 'album-candidate');
    },
  );

  group('removing songs from the queue', () {
    // Activates a mix whose first batch is rec-0-0..4 behind 'seed'.
    Future<
      (
        RecordingRecommendationQueue,
        RecommendationSnapshotController,
        void Function(),
      )
    >
    activeMix() async {
      final api = _MockSubsonicApiClient();
      var now = DateTime.utc(2026);
      var batch = 0;
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer(
            (call) async => Song(
              id: call.positionalArguments.first as String,
              title: 'Seed',
              artist: 'Seed Artist',
            ),
          );
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async {
        final prefix = 'rec-${batch++}';
        return [
          for (var i = 0; i < 5; i++)
            Song(
              id: '$prefix-$i',
              title: 'Track $prefix $i',
              artist: 'Artist $i',
            ),
        ];
      });
      final container = createRecommendationContainer(
        overrides: [
          sameVibesProvider.overrideWith(
            () => SameVibesNotifier(now: () => now),
          ),
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          audioHandlerProvider.overrideWithValue(null),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(null),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream.value(
              const MediaItem(id: 'seed', title: 'Seed', artist: 'Seed Artist'),
            ),
          ),
        ],
      );
      container.listen(sameVibesProvider, (_, _) {});
      final snapshots = container.read(recommendationSnapshotProvider.notifier);
      snapshots.emitSnapshot(
        snapshot(
          queueSongIds: ['seed'],
          currentSongId: 'seed',
          currentIndex: 0,
        ),
      );
      await container.read(sameVibesProvider.notifier).activate('seed');
      final queue = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      expect(queue.appendedSongBatches, hasLength(1));
      return (
        queue,
        snapshots,
        () => now = now.add(const Duration(minutes: 1)),
      );
    }

    test('a removed mix tail brings the refill back (#659)', () async {
      final (queue, snapshots, tick) = await activeMix();
      tick();
      final ids = ['seed', 'rec-0-0', 'rec-0-1'];
      snapshots.emitSnapshot(
        snapshot(queueSongIds: ids, currentSongId: 'seed', currentIndex: 0),
      );
      await pumpEventQueue();
      expect(queue.appendedSongBatches, hasLength(2));
    });

    test(
      'songs removed between the current one and the mix end count',
      () async {
        final (queue, snapshots, tick) = await activeMix();
        tick();
        final ids = ['seed', 'rec-0-1', 'rec-0-2', 'rec-0-4'];
        snapshots.emitSnapshot(
          snapshot(queueSongIds: ids, currentSongId: 'seed', currentIndex: 0),
        );
        await pumpEventQueue();
        expect(queue.appendedSongBatches, hasLength(2));
      },
    );

    test('songs added after the mix are not mix songs', () async {
      final (queue, snapshots, tick) = await activeMix();
      tick();
      // Four mix songs remain behind six the user queued afterwards.
      final ids = [
        'seed',
        ...List.generate(4, (i) => 'rec-0-$i'),
        ...List.generate(6, (i) => 'mine-$i'),
      ];
      snapshots.emitSnapshot(
        snapshot(queueSongIds: ids, currentSongId: 'seed', currentIndex: 0),
      );
      await pumpEventQueue();
      expect(queue.appendedSongBatches, hasLength(2));
    });
  });

  test(
    'auto-refill starts at four remaining mix tracks, but not five',
    () async {
      final api = _MockSubsonicApiClient();
      var now = DateTime.utc(2026);
      var batch = 0;
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer(
            (call) async => Song(
              id: call.positionalArguments.first as String,
              title: 'Seed',
              artist: 'Seed Artist',
            ),
          );
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async {
        final prefix = 'rec-${batch++}';
        return [
          for (var i = 0; i < 5; i++)
            Song(
              id: '$prefix-$i',
              title: 'Track $prefix $i',
              artist: 'Artist $i',
            ),
        ];
      });
      final container = createRecommendationContainer(
        overrides: [
          sameVibesProvider.overrideWith(
            () => SameVibesNotifier(now: () => now),
          ),
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          audioHandlerProvider.overrideWithValue(null),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(null),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream.value(
              const MediaItem(id: 'seed', title: 'Seed', artist: 'Seed Artist'),
            ),
          ),
        ],
      );
      container.listen(sameVibesProvider, (_, _) {});
      final snapshots = container.read(recommendationSnapshotProvider.notifier);
      final original = ['seed'];
      snapshots.emitSnapshot(
        snapshot(
          queueSongIds: original,
          currentSongId: 'seed',
          currentIndex: 0,
        ),
      );
      await container.read(sameVibesProvider.notifier).activate('seed');
      final queue = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      expect(queue.appendedSongBatches, hasLength(1));
      now = now.add(const Duration(minutes: 1));
      final ids = [...original, ...List.generate(5, (i) => 'rec-0-$i')];
      // A fresh mix with a 5-song first batch holds 5 after the current song:
      // no top-up yet.
      snapshots.emitSnapshot(
        snapshot(queueSongIds: ids, currentSongId: 'seed', currentIndex: 0),
      );
      await pumpEventQueue();
      expect(queue.appendedSongBatches, hasLength(1));

      snapshots.emitSnapshot(
        snapshot(queueSongIds: ids, currentSongId: ids[1], currentIndex: 1),
      );
      await pumpEventQueue();
      expect(queue.appendedSongBatches, hasLength(2));
    },
  );

  test('does not auto-refill while radio mode is active', () async {
    final api = _MockSubsonicApiClient();
    final lastFm = _MockLastFmApiClient();
    when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
        .thenAnswer(
          (_) async =>
              const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
        );

    when(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.noResults,
        tracks: <LastFmTrackRecommendation>[],
      ),
    );
    when(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((_) async => const <Song>[]);

    final container = createRecommendationContainer(
      overrides: [
        queueProvider.overrideWith(RecordingRecommendationQueue.new),
        subsonicApiProvider.overrideWithValue(api),
        lastFmApiClientProvider.overrideWithValue(lastFm),
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy(lastFmVerified: true),
        ),
        currentMediaItemProvider.overrideWith(
          (ref) => Stream<MediaItem?>.value(
            const MediaItem(
              id: 'seed',
              title: 'Seed Song',
              artist: 'Seed Artist',
            ),
          ),
        ),
        downloadedSongIdsProvider.overrideWithValue(
          const AsyncData(<String>{}),
        ),
        cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
        sameVibesAlbumSongCountLookupProvider.overrideWithValue(
          (albumIds) async => const <String, int?>{},
        ),
        sameVibesQueueSongKeyLookupProvider.overrideWithValue(
          (songIds) async => const <String>{},
        ),
      ],
    );

    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>['seed', 'a', 'b', 'c'],
            currentSongId: 'seed',
            currentIndex: 0,
          ),
        );

    await container.read(sameVibesProvider.notifier).activate('seed');

    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>['seed', 'a', 'b', 'c'],
            currentSongId: 'seed-radio',
            currentIndex: 0,
            radioMode: true,
          ),
        );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    verify(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).called(1);
  });

  test(
    'prefers downloaded match when duplicate candidates are otherwise equal',
    () async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );

      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(
              artist: 'Artist A',
              title: 'Track A',
              match: 1,
            ),
          ],
        ),
      );

      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer(
        (_) async => const SearchResult3(
          songs: <Song>[
            Song(id: 'remote-variant', title: 'Track A', artist: 'Artist A'),
            Song(
              id: 'downloaded-variant',
              title: 'Track A',
              artist: 'Artist A',
            ),
          ],
        ),
      );
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[]);

      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{'downloaded-variant'}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed', 'a', 'b', 'c'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');

      final queued = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      expect(
        queued.queuedSongs.any((song) => song.id == 'downloaded-variant'),
        isTrue,
      );
      expect(
        queued.queuedSongs.any((song) => song.id == 'remote-variant'),
        isFalse,
      );
    },
  );

  test('queues mapped songs before fallback songs', () async {
    final api = _MockSubsonicApiClient();
    final lastFm = _MockLastFmApiClient();
    when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
        .thenAnswer(
          (_) async =>
              const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
        );

    when(
      () => lastFm.getSimilarTracksResult(
        artist: any(named: 'artist'),
        track: any(named: 'track'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.success,
        tracks: <LastFmTrackRecommendation>[
          LastFmTrackRecommendation(
            artist: 'Mapped Artist',
            title: 'Mapped Song',
            match: 1,
          ),
        ],
      ),
    );
    when(
      () => api.search3(
        query: any(named: 'query'),
        artistCount: any(named: 'artistCount'),
        albumCount: any(named: 'albumCount'),
        songCount: any(named: 'songCount'),
        artistOffset: any(named: 'artistOffset'),
        albumOffset: any(named: 'albumOffset'),
        songOffset: any(named: 'songOffset'),
      ),
    ).thenAnswer(
      (_) async => const SearchResult3(
        songs: <Song>[
          Song(id: 'mapped-1', title: 'Mapped Song', artist: 'Mapped Artist'),
        ],
      ),
    );
    when(
      () => api.getSimilarSongs(
        any(),
        count: any(named: 'count'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer(
      (_) async => const <Song>[
        Song(id: 'mapped-1', title: 'Mapped Song', artist: 'Mapped Artist'),
        Song(id: 'fallback-1', title: 'Fallback 1', artist: 'Artist 1'),
        Song(id: 'fallback-2', title: 'Fallback 2', artist: 'Artist 2'),
      ],
    );

    final container = createRecommendationContainer(
      overrides: [
        queueProvider.overrideWith(RecordingRecommendationQueue.new),
        subsonicApiProvider.overrideWithValue(api),
        lastFmApiClientProvider.overrideWithValue(lastFm),
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy(lastFmVerified: true),
        ),
        currentMediaItemProvider.overrideWith(
          (ref) => Stream<MediaItem?>.value(
            const MediaItem(
              id: 'seed',
              title: 'Seed Song',
              artist: 'Seed Artist',
            ),
          ),
        ),
        downloadedSongIdsProvider.overrideWithValue(
          const AsyncData(<String>{}),
        ),
        cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
        sameVibesAlbumSongCountLookupProvider.overrideWithValue(
          (albumIds) async => const <String, int?>{},
        ),
        sameVibesQueueSongKeyLookupProvider.overrideWithValue(
          (songIds) async => const <String>{},
        ),
      ],
    );

    container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: const <String>['seed', 'a', 'b'],
            currentSongId: 'seed',
            currentIndex: 0,
          ),
        );

    await container.read(sameVibesProvider.notifier).activate('seed');

    final queued =
        container.read(queueProvider.notifier) as RecordingRecommendationQueue;
    expect(queued.queuedSongs.map((song) => song.id), <String>[
      'mapped-1',
      'fallback-1',
      'fallback-2',
    ]);
  });

  group('language versions', () {
    Future<List<String>> mapRecommendation({
      required String title,
      required List<Song> searchResults,
    }) async {
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(
              artist: 'ONE OK ROCK',
              title: title,
              match: 1,
            ),
          ],
        ),
      );
      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer((_) async => SearchResult3(songs: searchResults));
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[]);

      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );

      await container.read(sameVibesProvider.notifier).activate('seed');
      final queue = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      return queue.queuedSongs.map((song) => song.id).toList();
    }

    const plain = Song(id: 'plain', title: 'Wonder', artist: 'ONE OK ROCK');
    const japanese = Song(
      id: 'jp',
      title: 'Wonder (Japanese Version)',
      artist: 'ONE OK ROCK',
    );

    test(
      'a Japanese-version recommendation maps to the Japanese song',
      () async {
        expect(
          await mapRecommendation(
            title: 'Wonder (Japanese Version)',
            searchResults: const <Song>[plain, japanese],
          ),
          <String>['jp'],
        );
      },
    );

    test(
      'a below-threshold same-edition tie cannot displace a passing match',
      () async {
        expect(
          await mapRecommendation(
            title: 'Wonder (Japanese Version)',
            searchResults: const [
              Song(
                id: 'passing',
                title: 'Wonder',
                artist: 'ONE FOUR FIVE SIX SEVEN EIGHT NINE',
              ),
              Song(
                id: 'weak',
                title: 'Wonder (Japanese Version)',
                artist: 'ONE FOUR FIVE SIX SEVEN EIGHT NINE TEN',
              ),
            ],
          ),
          ['passing'],
        );
      },
    );

    test('a plain recommendation maps to the plain song', () async {
      expect(
        await mapRecommendation(
          title: 'Wonder',
          searchResults: const <Song>[japanese, plain],
        ),
        <String>['plain'],
      );
    });
  });

  group('the requested seed', () {
    late _MockSubsonicApiClient api;
    late _MockLastFmApiClient lastFm;

    const playingSong = Song(
      id: 'local-1',
      title: 'Local Song',
      artist: 'Local Artist',
    );
    const remoteSeed = Song(
      id: 'ext-deezer-song-1',
      title: 'Dystopia',
      artist: 'ONE OK ROCK',
    );

    setUp(() {
      api = _MockSubsonicApiClient();
      lastFm = _MockLastFmApiClient();
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer((invocation) async {
            final id = invocation.positionalArguments.first as String;
            return id == remoteSeed.id ? remoteSeed : playingSong;
          });
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.noResults,
          tracks: <LastFmTrackRecommendation>[],
        ),
      );
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[]);
    });

    /// A container whose player is on [queue]'s [current] song.
    ProviderContainer playing({
      required List<String> queue,
      required String current,
      String currentTitle = 'Local Song',
      String currentArtist = 'Local Artist',
    }) {
      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              MediaItem(
                id: current,
                title: currentTitle,
                artist: currentArtist,
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );
      container.listen(currentMediaItemProvider, (_, _) {});
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: queue,
              currentSongId: current,
              currentIndex: queue.indexOf(current),
            ),
          );
      return container;
    }

    RecordingRecommendationQueue queueOf(ProviderContainer container) =>
        container.read(queueProvider.notifier) as RecordingRecommendationQueue;

    test(
      'the merged queue retains both Japanese and English editions',
      () async {
        when(
          () => api.getSimilarSongs(
            any(),
            count: any(named: 'count'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer(
          (_) async => const [
            Song(
              id: 'jp',
              title: 'Wonder (Japanese Version)',
              artist: 'ONE OK ROCK',
            ),
            Song(
              id: 'en',
              title: 'Wonder (English Version)',
              artist: 'ONE OK ROCK',
            ),
            Song(
              id: 'jp-remaster',
              title: 'Wonder (Japanese Version) [Remastered]',
              artist: 'ONE OK ROCK',
            ),
          ],
        );
        final container = playing(queue: const ['local-1'], current: 'local-1');
        await container.read(sameVibesProvider.notifier).activate('local-1');
        expect(queueOf(container).queuedSongs.map((song) => song.id), [
          'jp',
          'en',
        ]);
      },
    );

    test('starts from the requested song while another song plays', () async {
      when(
        () => lastFm.getSimilarTracksResult(
          artist: 'ONE OK ROCK',
          track: 'Dystopia',
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(
              artist: 'Coldrain',
              title: 'Gone',
              match: 1,
            ),
          ],
        ),
      );
      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer(
        (_) async => const SearchResult3(
          songs: <Song>[Song(id: 'gone', title: 'Gone', artist: 'Coldrain')],
        ),
      );
      final container = playing(
        queue: const <String>['local-1', 'mix-a', 'mix-b'],
        current: 'local-1',
      );

      await container.read(sameVibesProvider.notifier).activate(remoteSeed.id);

      verify(
        () => lastFm.getSimilarTracksResult(
          artist: 'ONE OK ROCK',
          track: 'Dystopia',
          limit: any(named: 'limit'),
        ),
      ).called(1);
      verifyNever(
        () => lastFm.getSimilarTracksResult(
          artist: 'Local Artist',
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      );
      final queue = queueOf(container);
      expect(queue.retainedSongIds, <String>[remoteSeed.id]);
      expect(queue.queuedSongs.map((song) => song.id), <String>['gone']);
      final session = container.read(recommendationSessionProvider);
      expect(session.seedId, remoteSeed.id);
      expect(session.stage, 'active');
      expect(session.insertedCount, 1);
    });

    test('starting again from the same song queues its mix again', () async {
      // The previous mix from this seed is still queued behind it; starting
      // over keeps only the seed, so those songs are not duplicates.
      final previousMix = List<Song>.generate(
        5,
        (index) => Song(id: 'sim-$index', title: 'Similar $index'),
      );
      when(
        () => api.getSimilarSongs(
          'local-1',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => previousMix);
      final container = playing(
        queue: <String>['local-1', ...previousMix.map((song) => song.id)],
        current: 'local-1',
      );

      await container.read(sameVibesProvider.notifier).activate('local-1');

      expect(
        queueOf(container).queuedSongs.map((song) => song.id),
        previousMix.map((song) => song.id),
      );
      final session = container.read(recommendationSessionProvider);
      expect(session.stage, 'active');
      expect(session.insertedCount, 5);
    });

    test('a remote seed asks the server about its library copy', () async {
      when(
        () =>
            api.getSong(remoteSeed.id, cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async => const Song(
          id: 'lib-copy',
          title: 'Dystopia',
          artist: 'ONE OK ROCK',
        ),
      );
      when(
        () => api.getSimilarSongs(
          'lib-copy',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[Song(id: 'sim-copy', title: 'Copy Mix')],
      );
      when(
        () => api.getSimilarSongs(
          'local-1',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[Song(id: 'sim-local', title: 'Unrelated')],
      );
      final container = playing(
        queue: const <String>['local-1', 'mix-a'],
        current: 'local-1',
      );

      await container.read(sameVibesProvider.notifier).activate(remoteSeed.id);

      expect(queueOf(container).retainedSongIds, <String>[remoteSeed.id]);
      expect(queueOf(container).queuedSongs.map((song) => song.id), <String>[
        'sim-copy',
      ]);
      verifyNever(
        () => api.getSimilarSongs(
          'local-1',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
    });

    test('activating again while a refill runs inserts for the second seed '
        'and the first never lands in it', () async {
      final firstFetch = Completer<LastFmTrackFetchResult>();
      var lastFmCalls = 0;
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer((_) {
        lastFmCalls++;
        return lastFmCalls == 1
            ? firstFetch.future
            : Future<LastFmTrackFetchResult>.value(
                const LastFmTrackFetchResult(
                  outcome: LastFmFetchOutcome.noResults,
                  tracks: <LastFmTrackRecommendation>[],
                ),
              );
      });
      when(
        () => api.getSimilarSongs(
          'seed-a',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[Song(id: 'a-0', title: 'A')]);
      when(
        () => api.getSimilarSongs(
          'seed-b',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[Song(id: 'b-0', title: 'B')]);
      final container = playing(
        queue: const <String>['seed-a', 'seed-b'],
        current: 'seed-a',
      );
      final notifier = container.read(sameVibesProvider.notifier);

      unawaited(notifier.activate('seed-a'));
      await pumpEventQueue();
      await notifier.activate('seed-b');

      void expectSecondMixActive() {
        final queue = queueOf(container);
        expect(queue.retainedSongIds, <String>['seed-b']);
        expect(queue.queuedSongs.map((song) => song.id), <String>['b-0']);
        final session = container.read(recommendationSessionProvider);
        expect(session.seedId, 'seed-b');
        expect(session.stage, 'active');
        expect(session.insertedCount, 1);
        final state = container.read(sameVibesProvider);
        expect(state.active, isTrue);
        expect(state.error, isNull);
      }

      expectSecondMixActive();
      // The superseded refill fails afterwards; its failure is dropped.
      firstFetch.completeError(StateError('first fetch failed'));
      await pumpEventQueue();
      expectSecondMixActive();
    });

    test('a superseded first refill whose server fallback finishes late '
        "leaves the new mix's queue alone", () async {
      // Without Last.fm the server fallback is the main path.
      final firstFallback = Completer<List<Song>>();
      when(
        () => api.getSimilarSongs(
          'seed-a',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) => firstFallback.future);
      when(
        () => api.getSimilarSongs(
          'seed-b',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[Song(id: 'b-0', title: 'B')]);
      final container = playing(
        queue: const <String>['seed-a', 'seed-b'],
        current: 'seed-a',
      );
      final notifier = container.read(sameVibesProvider.notifier);

      unawaited(notifier.activate('seed-a'));
      await pumpEventQueue();
      await notifier.activate('seed-b');
      firstFallback.complete(const <Song>[Song(id: 'a-0', title: 'A')]);
      await pumpEventQueue();

      final queue = queueOf(container);
      expect(queue.retainedSongIds, <String>['seed-b']);
      expect(queue.queuedSongs.map((song) => song.id), <String>['b-0']);
      final session = container.read(recommendationSessionProvider);
      expect(session.seedId, 'seed-b');
      expect(session.stage, 'active');
      expect(session.insertedCount, 1);
      expect(container.read(sameVibesProvider).active, isTrue);
    });

    test('a playing remote seed mixes from its library copy, never queueing '
        'the copy itself', () async {
      // The main UI case: a remote search result plays and Same Vibes starts
      // from it, so title and artist come from the media item.
      when(
        () =>
            api.getSong(remoteSeed.id, cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async => const Song(
          id: 'lib-copy',
          title: 'Dystopia',
          artist: 'ONE OK ROCK',
        ),
      );
      when(
        () => api.getSimilarSongs(
          'lib-copy',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[
          Song(id: 'lib-copy', title: 'Dystopia (library)'),
          Song(id: 'sim-copy', title: 'Copy Mix'),
        ],
      );
      final container = playing(
        queue: <String>[remoteSeed.id, 'mix-a'],
        current: remoteSeed.id,
        currentTitle: 'Dystopia',
        currentArtist: 'ONE OK ROCK',
      );

      await container.read(sameVibesProvider.notifier).activate(remoteSeed.id);

      verify(
        () => lastFm.getSimilarTracksResult(
          artist: 'ONE OK ROCK',
          track: 'Dystopia',
          limit: any(named: 'limit'),
        ),
      ).called(1);
      expect(queueOf(container).queuedSongs.map((song) => song.id), <String>[
        'sim-copy',
      ]);
      expect(container.read(recommendationSessionProvider).stage, 'active');
    });

    test('a remote seed without a library copy does not borrow the playing '
        "song's server mix", () async {
      when(
        () => api.getSimilarSongs(
          'local-1',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[Song(id: 'sim-local', title: 'Unrelated')],
      );
      final container = playing(
        queue: const <String>['local-1', 'mix-a'],
        current: 'local-1',
      );

      await container.read(sameVibesProvider.notifier).activate(remoteSeed.id);

      verifyNever(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
      expect(queueOf(container).queuedSongs, isEmpty);
      expect(
        container.read(sameVibesProvider).error,
        SameVibesError.networkError,
      );
      expect(container.read(recommendationSessionProvider).stage, 'failed');
    });

    test('a playing remote seed without a library copy does not borrow a queue '
        "neighbour's server mix", () async {
      when(
        () => api.getSimilarSongs(
          'local-neighbor',
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[Song(id: 'sim-local', title: 'Unrelated')],
      );
      final container = playing(
        queue: <String>[remoteSeed.id, 'local-neighbor'],
        current: remoteSeed.id,
      );

      await container.read(sameVibesProvider.notifier).activate(remoteSeed.id);

      verifyNever(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
      expect(queueOf(container).queuedSongs, isEmpty);
    });
  });

  group('retry exhaustion', () {
    late _MockSubsonicApiClient api;
    late _MockLastFmApiClient lastFm;
    var similarCalls = 0;
    var failing = true;
    var fakeNow = DateTime(2026, 10, 9, 12);

    setUp(() {
      similarCalls = 0;
      failing = true;
      fakeNow = DateTime(2026, 10, 9, 12);
      api = _MockSubsonicApiClient();
      lastFm = _MockLastFmApiClient();
      // Last.fm is unreachable while [failing], and has nothing otherwise.
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => LastFmTrackFetchResult(
          outcome: failing
              ? LastFmFetchOutcome.networkError
              : LastFmFetchOutcome.noResults,
          tracks: const <LastFmTrackRecommendation>[],
        ),
      );
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer(
            (_) async => const Song(id: 'q', title: 'Seed', artist: 'Artist'),
          );
      // The first (initial) refill succeeds; later ones fail with a
      // connection error while [failing].
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async {
        similarCalls++;
        if (similarCalls > 1 && failing) {
          throw const SubsonicConnectionException('offline');
        }
        // Fresh songs after the first batch: a played song is never queued
        // again in the same mix (#721).
        final prefix = similarCalls == 1 ? 'rec' : 'rec-$similarCalls';
        return List<Song>.generate(
          5,
          (index) => Song(id: '$prefix-$index', title: '$prefix title $index'),
        );
      });
    });

    test('a retry timer that fires before the backoff deadline is rearmed '
        '(#377 side risk)', () async {
      final container = _parkContainer(
        api: api,
        lastFm: lastFm,
        now: () => fakeNow,
      );
      var tick = 0;
      void emit(int length) => container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: List<String>.generate(length, (i) => 'q-$i'),
              currentSongId: 'q-${length - 1}',
              currentIndex: length - 1,
            ).copyWith(position: Duration(seconds: tick++)),
          );
      emit(1);
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      emit(6);
      await pumpEventQueue();
      while (container.read(sameVibesProvider).refilling) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(similarCalls, 3, reason: 'the failed refill schedules a retry');

      // The injected clock never moves, so it lags the real retry timer
      // (3 s plus up to 0.6 s jitter): the timer fires while `now` is still
      // before the backoff deadline, and the retry must still run.
      await Future<void>.delayed(const Duration(milliseconds: 3800));
      expect(similarCalls, greaterThan(3));
    });

    test('five failed refills wait for the next song, then retry', () async {
      final container = _parkContainer(
        api: api,
        lastFm: lastFm,
        now: () => fakeNow,
      );
      final notifier = container.read(sameVibesProvider.notifier);
      var tick = 0;
      void emit(int length) => container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: List<String>.generate(length, (i) => 'q-$i'),
              currentSongId: 'q-${length - 1}',
              currentIndex: length - 1,
            ).copyWith(position: Duration(seconds: tick++)),
          );
      // Each step plays the last queued song, so a refill is due, and moves
      // the clock past any backoff.
      Future<void> playToEnd(int length) async {
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        emit(length);
        await pumpEventQueue();
        while (container.read(sameVibesProvider).refilling) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      String stage() => container.read(recommendationSessionProvider).stage;

      emit(1);
      await notifier.activate('seed-a');
      expect(similarCalls, 1);

      await playToEnd(6);
      expect(similarCalls, 3);
      expect(
        stage(),
        'retryPending',
        reason: 'a failed refill must not overwrite its retry stage',
      );
      for (var length = 7; length <= 9; length++) {
        await playToEnd(length);
      }
      expect(similarCalls, 9);
      expect(stage(), 'retryPending');
      await playToEnd(10);
      expect(similarCalls, 11);
      expect(stage(), 'retryExhausted');
      expect(container.read(recommendationSessionProvider).retryCount, 5);

      // Further snapshots of the same song make no fetch.
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      for (var i = 0; i < 3; i++) {
        container
            .read(recommendationSnapshotProvider.notifier)
            .emitSnapshot(
              snapshot(
                // Not the last song, so the mix is not running out.
                queueSongIds: List<String>.generate(15, (i) => 'q-$i'),
                currentSongId: 'q-9',
                currentIndex: 9,
              ).copyWith(position: Duration(seconds: 1000 + i)),
            );
        await pumpEventQueue();
      }
      expect(similarCalls, 11);
      expect(stage(), 'retryExhausted');

      // The next song re-arms the mix with a fresh failure count.
      await playToEnd(11);
      expect(similarCalls, 13);
      expect(stage(), 'retryPending');
      expect(container.read(recommendationSessionProvider).retryCount, 1);

      // Once the connection is back the mix queues songs again.
      failing = false;
      await playToEnd(12);
      expect(similarCalls, 14);
      expect(stage(), 'active');
      expect(
        container.read(queueProvider.notifier),
        isA<RecordingRecommendationQueue>().having(
          (queue) => queue.queuedSongs.length,
          'queued songs',
          greaterThan(5),
        ),
      );
      final state = container.read(sameVibesProvider);
      expect(state.active, isTrue);
      expect(state.error, isNull, reason: 'the mix heals without a notice');

      // Starting the mix again re-arms it too.
      await notifier.activate('seed-a');
      expect(similarCalls, 15);
    });
  });

  group('seed with no new songs (#377)', () {
    late _MockSubsonicApiClient api;
    late _MockLastFmApiClient lastFm;
    var fakeNow = DateTime(2026, 11, 8, 12);
    // False until the test moves to a new current song.
    var freshSongsAvailable = false;
    const seedQueue = <String>[
      'seed',
      'rec-0',
      'rec-1',
      'rec-2',
      'rec-3',
      'rec-4',
    ];

    setUp(() {
      fakeNow = DateTime(2026, 11, 8, 12);
      freshSongsAvailable = false;
      api = _MockSubsonicApiClient();
      lastFm = _MockLastFmApiClient();
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.noResults,
          tracks: <LastFmTrackRecommendation>[],
        ),
      );
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer(
            (_) async => const Song(id: 'q', title: 'Seed', artist: 'Artist'),
          );
      // Every call returns the same five songs; five more appear only once
      // the test flips [freshSongsAvailable] (the current song changed).
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => List<Song>.generate(
          freshSongsAvailable ? 10 : 5,
          (index) => Song(id: 'rec-$index', title: 'Rec $index'),
        ),
      );
    });

    /// Starts the mix, then replays [times] snapshots of the still-playing
    /// seed with the clock moved past the whole retry backoff each time.
    Future<(ProviderContainer, RecordingRecommendationQueue)>
    startAndStayOnSeed(int times) async {
      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(RecordingRecommendationQueue.new),
          sameVibesProvider.overrideWith(
            () => SameVibesNotifier(now: () => fakeNow),
          ),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(id: 'seed', title: 'Seed', artist: 'Artist'),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );
      container.listen(currentMediaItemProvider, (_, _) {});
      // Plays [index] of the six-song queue; [tick] makes each snapshot
      // differ so the listener fires again.
      void play(int index, int tick) => container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: seedQueue,
              currentSongId: seedQueue[index],
              currentIndex: index,
            ).copyWith(position: Duration(seconds: tick)),
          );
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );
      await container.read(sameVibesProvider.notifier).activate('seed');
      Future<void> settle() async {
        await pumpEventQueue();
        while (container.read(sameVibesProvider).refilling) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      for (var i = 1; i <= times; i++) {
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        play(0, i);
        await settle();
      }
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      freshSongsAvailable = true;
      play(1, 1000);
      await settle();
      return (
        container,
        container.read(queueProvider.notifier) as RecordingRecommendationQueue,
      );
    }

    test('refills when the current song changes after the retries ran out '
        'on the same seed', () async {
      final (container, queue) = await startAndStayOnSeed(8);

      expect(
        queue.queuedSongs.map((s) => s.id).toList(),
        containsAll(<String>['rec-5', 'rec-6', 'rec-7', 'rec-8', 'rec-9']),
        reason: 'the mix must extend once the current song moved on',
      );
      expect(
        container.read(recommendationSessionProvider).stage,
        isNot('retryExhausted'),
        reason: 'no new songs from an unchanged seed is not a failure',
      );
    });

    test(
      '0 new songs from an unchanged seed do not count toward exhaustion',
      () async {
        final (container, _) = await startAndStayOnSeed(8);
        // Exposed state: the session stage and retry count the existing
        // exhaustion test asserts on.
        final session = container.read(recommendationSessionProvider);
        expect(session.stage, isNot('retryExhausted'));
        expect(session.retryCount, lessThan(5));
      },
    );
  });

  group('spent seeds (#377)', () {
    late _MockSubsonicApiClient api;
    late _MockLastFmApiClient lastFm;
    var fakeNow = DateTime(2026, 11, 8, 12);
    var similarCalls = 0;
    var lastFmResult = const LastFmTrackFetchResult(
      outcome: LastFmFetchOutcome.noResults,
      tracks: <LastFmTrackRecommendation>[],
    );
    Completer<List<Song>>? gate;
    Exception? fallbackError;
    final fallbackSeeds = <String>[];
    const queue = <String>['q-0', 'q-1', 'q-2', 'q-3', 'q-4', 'q-5'];

    setUp(() {
      fakeNow = DateTime(2026, 11, 8, 12);
      similarCalls = 0;
      gate = null;
      fallbackError = null;
      fallbackSeeds.clear();
      lastFmResult = const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.noResults,
        tracks: <LastFmTrackRecommendation>[],
      );
      api = _MockSubsonicApiClient();
      lastFm = _MockLastFmApiClient();
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer((_) async => lastFmResult);
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer(
            (_) async => const Song(id: 'q', title: 'Seed', artist: 'Artist'),
          );
      // The initial refill finds five songs; the seed has nothing else.
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((invocation) async {
        similarCalls++;
        fallbackSeeds.add(invocation.positionalArguments.first as String);
        if (similarCalls == 1) {
          return List<Song>.generate(
            5,
            (index) => Song(id: 'rec-$index', title: 'Rec $index'),
          );
        }
        final error = fallbackError;
        if (error != null) throw error;
        final pending = gate;
        if (pending != null) return pending.future;
        return const <Song>[];
      });
    });

    /// Starts the mix, then plays [index] + 1 of [queue] on each call (the
    /// first refill leaves five songs after q-0, so q-1 is the first song at
    /// the four-left refill mark); every
    /// call differs by [position] so the snapshot listener fires.
    Future<
      ({
        ProviderContainer container,
        Future<void> Function(int, int, {bool wait}) play,
      })
    >
    start() async {
      final container = _parkContainer(
        api: api,
        lastFm: lastFm,
        now: () => fakeNow,
      );
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed-a'],
              currentSongId: 'seed-a',
              currentIndex: 0,
            ),
          );
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      Future<void> play(int index, int position, {bool wait = true}) async {
        fakeNow = fakeNow.add(const Duration(minutes: 5));
        container
            .read(recommendationSnapshotProvider.notifier)
            .emitSnapshot(
              snapshot(
                queueSongIds: queue,
                currentSongId: queue[index + 1],
                currentIndex: index + 1,
              ).copyWith(position: Duration(seconds: position)),
            );
        await pumpEventQueue();
        while (wait && container.read(sameVibesProvider).refilling) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      return (container: container, play: play);
    }

    for (final entry in <String, LastFmTrackFetchResult>{
      'Last.fm has no results': const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.noResults,
        tracks: <LastFmTrackRecommendation>[],
      ),
      'Last.fm answers track not found': const LastFmTrackFetchResult(
        outcome: LastFmFetchOutcome.apiError,
        tracks: <LastFmTrackRecommendation>[],
        apiErrorCode: 6,
      ),
    }.entries) {
      test('a refill that finds nothing waits for the next song without '
          'failing (${entry.key})', () async {
        lastFmResult = entry.value;
        final (:container, :play) = await start();
        expect(similarCalls, 1);

        final stages = <String>[];
        container.listen(
          recommendationSessionProvider,
          (_, next) => stages.add(next.stage),
        );
        for (var tick = 1; tick <= 6; tick++) {
          await play(0, tick);
        }
        expect(similarCalls, 3, reason: 'anchor and trigger once, then parked');
        expect(container.read(recommendationSessionProvider).retryCount, 0);
        expect(stages, isNot(contains('retryPending')));
        expect(stages, isNot(contains('retryExhausted')));

        await play(1, 100);
        expect(similarCalls, 5, reason: 'a new song gets its own try');
        expect(fallbackSeeds.last, 'q-2');
        expect(container.read(sameVibesProvider).active, isTrue);
        expect(container.read(sameVibesProvider).error, isNull);
      });
    }

    for (final entry
        in <String, ({LastFmTrackFetchResult? lastFm, Exception? error})>{
          'Last.fm answers with a parse error': (
            lastFm: const LastFmTrackFetchResult(
              outcome: LastFmFetchOutcome.parseError,
              tracks: <LastFmTrackRecommendation>[],
            ),
            error: null,
          ),
          'the server fallback answers with an API error': (
            lastFm: null,
            error: const SubsonicGenericException(message: 'boom', code: 0),
          ),
        }.entries) {
      test(
        'a real failure retries instead of parking (${entry.key})',
        () async {
          lastFmResult = entry.value.lastFm ?? lastFmResult;
          final (:container, :play) = await start();
          fallbackError = entry.value.error;
          await play(0, 1);
          final session = container.read(recommendationSessionProvider);
          expect(session.stage, 'retryPending');
          expect(session.retryCount, 1);
          // Not parked: another snapshot on the same song asks again.
          await play(0, 2);
          expect(similarCalls, 5);
        },
      );
    }

    test(
      'a refill that parks clears the retry state of earlier failures',
      () async {
        final (:container, :play) = await start();
        fallbackError = const SubsonicConnectionException('offline');
        await play(0, 1);
        expect(
          container.read(recommendationSessionProvider).stage,
          'retryPending',
        );
        fallbackError = null;
        await play(0, 2);
        final session = container.read(recommendationSessionProvider);
        expect(similarCalls, 5);
        expect(session.stage, 'active');
        expect(session.retryCount, 0);
      },
    );

    test('a skip during a refill gives the new song its own try', () async {
      final (:container, :play) = await start();
      gate = Completer<List<Song>>();
      unawaited(play(0, 1, wait: false));
      // Reading the provider is what delivers the snapshot to the notifier.
      while (similarCalls < 2) {
        container.read(sameVibesProvider);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(container.read(sameVibesProvider).refilling, isTrue);
      // The user skips while the refill for song 0 is still running.
      await play(1, 2, wait: false);
      expect(similarCalls, 2, reason: 'no overlapping refill');
      gate!.complete(const <Song>[]);
      gate = null;
      while (container.read(sameVibesProvider).refilling) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      await play(1, 3);
      expect(similarCalls, 5);
      expect(fallbackSeeds, ['seed-a', 'seed-a', 'q-1', 'seed-a', 'q-2']);
    });

    test('a skip during a parking refill still gives the new song its try without another snapshot', () async {
      final (:container, :play) = await start();
      gate = Completer<List<Song>>();
      unawaited(play(0, 1, wait: false));
      while (similarCalls < 2) {
        container.read(sameVibesProvider);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await play(1, 2, wait: false);
      gate!.complete(const <Song>[]);
      gate = null;
      while (container.read(sameVibesProvider).refilling) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Steady playback of q-2: no further snapshot. Old code had a 3 s retry
      // timer that re-read the current song.
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      await Future<void>.delayed(const Duration(seconds: 4));
      container.read(sameVibesProvider);
      await pumpEventQueue();
      expect(similarCalls, 5, reason: 'q-2 got its refill once, no more');
    });

    test('a skip within the minimum refill interval of a park still gets its refill', () async {
      final (:container, :play) = await start();
      await play(0, 1);
      expect(similarCalls, 3);
      // Skip to q-2 without the clock moving past the minimum interval.
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: queue,
              currentSongId: queue[2],
              currentIndex: 2,
            ).copyWith(position: const Duration(seconds: 2)),
          );
      container.read(sameVibesProvider);
      await pumpEventQueue();
      while (container.read(sameVibesProvider).refilling) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      await Future<void>.delayed(const Duration(seconds: 4));
      container.read(sameVibesProvider);
      await pumpEventQueue();
      expect(
        similarCalls,
        5,
        reason: 'q-2 refill was dropped by the 1.2 s gate',
      );
    });

    for (final repeatMode in <AudioServiceRepeatMode>[
      AudioServiceRepeatMode.none,
      AudioServiceRepeatMode.all,
    ]) {
      test('the last song finding nothing new ends the mix only when repeat is '
          'off (${repeatMode.name})', () async {
        final (:container, :play) = await start();
        void playLast(int position) {
          fakeNow = fakeNow.add(const Duration(minutes: 5));
          container
              .read(recommendationSnapshotProvider.notifier)
              .emitSnapshot(
                snapshot(
                  queueSongIds: queue,
                  currentSongId: queue.last,
                  currentIndex: queue.length - 1,
                ).copyWith(
                  position: Duration(seconds: position),
                  repeatMode: repeatMode,
                ),
              );
        }

        playLast(1);
        await pumpEventQueue();
        while (container.read(sameVibesProvider).refilling) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(similarCalls, 3);
        // The park on the last song ends the mix at once when repeat is off.
        expect(
          container.read(sameVibesProvider).active,
          repeatMode != AudioServiceRepeatMode.none,
        );

        playLast(2);
        await pumpEventQueue();
        expect(similarCalls, 3);
        final state = container.read(sameVibesProvider);
        expect(state.error, isNull, reason: 'running out is not an error');
        expect(state.active, repeatMode != AudioServiceRepeatMode.none);
      });
    }
  });

  group('Last.fm similar-track fallbacks', () {
    // Runs one first refill for seed "seed" and returns the queue recorder.
    Future<RecordingRecommendationQueue> activate({
      required _MockSubsonicApiClient api,
      required LastFmApiClient lastFm,
    }) async {
      when(
        () => api.getSong(any(), cancelToken: any(named: 'cancelToken')),
      ).thenAnswer(
        (_) async =>
            const Song(id: 'seed', title: 'Seed Song', artist: 'Seed Artist'),
      );
      final container = createRecommendationContainer(
        overrides: [
          queueProvider.overrideWith(() => RecordingRecommendationQueue()),
          subsonicApiProvider.overrideWithValue(api),
          lastFmApiClientProvider.overrideWithValue(lastFm),
          integrationPolicyProvider.overrideWithValue(
            const IntegrationPolicy(lastFmVerified: true),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(
              const MediaItem(
                id: 'seed',
                title: 'Seed Song',
                artist: 'Seed Artist',
              ),
            ),
          ),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{}),
          ),
          cachedSongIdsProvider.overrideWithValue(const AsyncData(<String>{})),
          sameVibesAlbumSongCountLookupProvider.overrideWithValue(
            (albumIds) async => const <String, int?>{},
          ),
          sameVibesQueueSongKeyLookupProvider.overrideWithValue(
            (songIds) async => const <String>{},
          ),
        ],
      );
      container.listen(currentMediaItemProvider, (_, _) {});
      await container.read(currentMediaItemProvider.future);
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed'],
              currentSongId: 'seed',
              currentIndex: 0,
            ),
          );
      await container.read(sameVibesProvider.notifier).activate('seed');
      return container.read(queueProvider.notifier)
          as RecordingRecommendationQueue;
    }

    void stubSearch(_MockSubsonicApiClient api, List<Song> library) {
      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer((_) async => SearchResult3(songs: library));
    }

    test('a song Last.fm has no similar tracks for still mixes from Last.fm '
        'through similar artists', () async {
      final dio = Dio();
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final params = options.queryParameters;
            final method = (params['method'] as String).toLowerCase();
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: switch (method) {
                  'track.getsimilar' => {
                    'similartracks': {'track': <dynamic>[]},
                  },
                  'artist.getsimilar' => {
                    'similarartists': {
                      'artist': [
                        for (final name in [
                          'Alpha',
                          'Beta',
                          'Gamma',
                          'Delta',
                          'Epsilon',
                        ])
                          {'name': name, 'match': 0.9},
                      ],
                    },
                  },
                  _ => {
                    'toptracks': {
                      '@attr': {'artist': params['artist']},
                      'track': [
                        {
                          'name': '${params['artist']} hit',
                          'artist': {'name': params['artist']},
                          '@attr': {'rank': '1'},
                        },
                      ],
                    },
                  },
                },
              ),
            );
          },
        ),
      );
      final api = _MockSubsonicApiClient();
      stubSearch(api, const <Song>[
        Song(id: 'a', title: 'Alpha hit', artist: 'Alpha'),
        Song(id: 'b', title: 'Beta hit', artist: 'Beta'),
        Song(id: 'c', title: 'Gamma hit', artist: 'Gamma'),
        Song(id: 'd', title: 'Delta hit', artist: 'Delta'),
        Song(id: 'e', title: 'Epsilon hit', artist: 'Epsilon'),
      ]);
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async => const <Song>[]);

      final queue = await activate(
        api: api,
        lastFm: LastFmApiClient(apiKey: 'key', dio: dio),
      );

      expect(queue.queuedSongs.map((song) => song.id).toSet(), {
        'a',
        'b',
        'c',
        'd',
        'e',
      });
      // Five songs are below the batch size, so the server is asked once to
      // top up (it has nothing here).
      verify(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).called(1);
    });

    test('Last.fm songs below the batch size are kept and topped up from '
        'the server', () async {
      final lastFm = _MockLastFmApiClient();
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: <LastFmTrackRecommendation>[
            LastFmTrackRecommendation(artist: 'A', title: 'One', match: 1),
            LastFmTrackRecommendation(artist: 'B', title: 'Two', match: 0.9),
            LastFmTrackRecommendation(artist: 'C', title: 'Three', match: 0.8),
          ],
        ),
      );
      final api = _MockSubsonicApiClient();
      stubSearch(api, const <Song>[
        Song(id: 'l1', title: 'One', artist: 'A'),
        Song(id: 'l2', title: 'Two', artist: 'B'),
        Song(id: 'l3', title: 'Three', artist: 'C'),
      ]);
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const <Song>[
          Song(id: 's1', title: 'Server One', artist: 'X'),
          Song(id: 's2', title: 'Server Two', artist: 'Y'),
          Song(id: 's3', title: 'Server Three', artist: 'Z'),
        ],
      );

      final queue = await activate(api: api, lastFm: lastFm);

      expect(queue.queuedSongs.map((song) => song.id).toList(), [
        'l1',
        'l2',
        'l3',
        's1',
        's2',
        's3',
      ]);
    });

    test(
      'a capped artist\'s deferred songs hold one version of each song',
      () async {
        final lastFm = _MockLastFmApiClient();
        when(
          () => lastFm.getSimilarTracksResult(
            artist: any(named: 'artist'),
            track: any(named: 'track'),
            limit: any(named: 'limit'),
          ),
        ).thenAnswer(
          (_) async => const LastFmTrackFetchResult(
            outcome: LastFmFetchOutcome.success,
            tracks: <LastFmTrackRecommendation>[
              LastFmTrackRecommendation(artist: 'X', title: 'One', match: 1),
              LastFmTrackRecommendation(
                artist: 'X & A',
                title: 'Two',
                match: 0.9,
              ),
              LastFmTrackRecommendation(
                artist: 'X & B',
                title: 'Three',
                match: 0.8,
              ),
              LastFmTrackRecommendation(
                artist: 'X & C',
                title: 'Three (Japanese Version)',
                match: 0.7,
              ),
            ],
          ),
        );
        final api = _MockSubsonicApiClient();
        // Two library songs share a key: "Three" and "Three (Live)".
        const library = <Song>[
          Song(id: 'x1', title: 'One', artist: 'X'),
          Song(id: 'x2', title: 'Two', artist: 'X'),
          Song(id: 'x3a', title: 'Three', artist: 'X'),
          Song(id: 'x3b', title: 'Three (Live)', artist: 'X'),
        ];
        when(
          () => api.search3(
            query: any(named: 'query'),
            artistCount: any(named: 'artistCount'),
            albumCount: any(named: 'albumCount'),
            songCount: any(named: 'songCount'),
            artistOffset: any(named: 'artistOffset'),
            albumOffset: any(named: 'albumOffset'),
            songOffset: any(named: 'songOffset'),
          ),
        ).thenAnswer((invocation) async {
          final query = invocation.namedArguments[#query] as String;
          return SearchResult3(
            songs: query.contains('Japanese')
                ? [library[3]]
                : library.where((song) => song.id != 'x3b').toList(),
          );
        });
        when(
          () => api.getSimilarSongs(
            any(),
            count: any(named: 'count'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) async => const <Song>[]);

        final queue = await activate(api: api, lastFm: lastFm);

        final keys = queue.queuedSongs
            .map(
              (song) =>
                  sameVibesCanonicalSongKey(song.artist ?? '', song.title),
            )
            .toList();
        expect(keys.toSet().length, keys.length, reason: '$keys');
      },
    );
  });

  group('overlapping candidate lists (#377 recurrence)', () {
    // The owner's queue: one Last.fm list shared by every seed (the
    // artist-level fallback for one artist, or overlapping neighbours). Its
    // fifteen best matches are the ten songs the mix already queued plus five
    // the catalogue cannot place; five new songs sit below them.
    final ranked = <(String, double)>[
      for (final (i, name) in [
        'A',
        'B',
        'C',
        'D',
        'E',
        'F',
        'G',
        'H',
        'I',
        'J',
      ].indexed)
        (name, 1.0 - i * 0.02),
      for (final (i, name) in ['K', 'L', 'M', 'N', 'O'].indexed)
        (name, 0.75 - i * 0.02),
      for (final (i, name) in ['P', 'Q', 'R', 'S', 'T'].indexed)
        (name, 0.5 - i * 0.02),
    ];
    const unplaceable = {'K', 'L', 'M', 'N', 'O'};

    // Plays the mix through four song changes and returns the number of
    // `search3` calls made.
    // With [userQueued] the mix's own first batch is ten unrelated songs and
    // the ranked ones are queued by the user, so the mix's session memory
    // knows none of them and only the queue keys can drop them.
    Future<int> playMix({
      bool resolveQueueKeys = false,
      bool userQueued = false,
    }) async {
      var searchCalls = 0;
      var lastFmCalls = 0;
      const ownBatch = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
      final api = _MockSubsonicApiClient();
      final lastFm = _MockLastFmApiClient();
      var fakeNow = DateTime(2026, 11, 10, 8);
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.success,
          tracks: [
            if (userQueued && lastFmCalls++ == 0)
              for (final name in ownBatch)
                LastFmTrackRecommendation(
                  artist: 'Artist$name',
                  title: 'Song$name',
                  match: 1,
                )
            else
              for (final (name, match) in ranked)
                LastFmTrackRecommendation(
                  artist: 'Artist$name',
                  title: 'Song$name',
                  match: match,
                ),
          ],
          source: LastFmSimilarSource.artistSimilar,
        ),
      );
      when(
        () => api.search3(
          query: any(named: 'query'),
          artistCount: any(named: 'artistCount'),
          albumCount: any(named: 'albumCount'),
          songCount: any(named: 'songCount'),
          artistOffset: any(named: 'artistOffset'),
          albumOffset: any(named: 'albumOffset'),
          songOffset: any(named: 'songOffset'),
        ),
      ).thenAnswer((invocation) async {
        searchCalls++;
        final query = invocation.namedArguments[#query] as String;
        final match =
            RegExp(r'Artist(\w)').firstMatch(query) ??
            RegExp(r'Song(\w)').firstMatch(query);
        final name = match?.group(1);
        if (name == null || unplaceable.contains(name)) {
          return const SearchResult3();
        }
        return SearchResult3(
          songs: [
            Song(id: 'id-$name', title: 'Song$name', artist: 'Artist$name'),
          ],
        );
      });
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer(
            (invocation) async => Song(
              id: invocation.positionalArguments.first as String,
              title: 'Seed',
              artist: 'Artist',
            ),
          );
      // A small library: the server's similar songs are already queued.
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer(
        (_) async => const [
          Song(id: 'id-A', title: 'SongA', artist: 'ArtistA'),
        ],
      );

      final container = _parkContainer(
        api: api,
        lastFm: lastFm,
        now: () => fakeNow,
        resolveQueueKeys: resolveQueueKeys,
      );
      final notifier = container.read(recommendationSnapshotProvider.notifier);
      notifier.emitSnapshot(
        snapshot(
          queueSongIds: const ['seed-a'],
          currentSongId: 'seed-a',
          currentIndex: 0,
        ),
      );
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      final queue = container.read(
        queueProvider.notifier,
      ) as RecordingRecommendationQueue;
      final firstBatch = userQueued
          ? ownBatch
          : ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J'];
      expect(queue.queuedSongs.map((s) => s.id), [
        for (final name in firstBatch) 'id-$name',
      ], reason: 'the first batch is the ten best matches');

      // Play through the mix: every song is a new seed.
      final mixQueue = [
        'seed-a',
        for (final name in firstBatch) 'id-$name',
        if (userQueued)
          for (final name in ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J'])
            'id-$name',
      ];
      // The refill mark is four songs left: index 6 of the 11-song queue.
      for (var index = 6; index < 10; index++) {
        fakeNow = fakeNow.add(const Duration(minutes: 4));
        notifier.emitSnapshot(
          snapshot(
            queueSongIds: mixQueue,
            currentSongId: mixQueue[index],
            currentIndex: index,
          ),
        );
        await pumpEventQueue();
        while (container.read(sameVibesProvider).refilling) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      expect(
        queue.queuedSongs.map((s) => s.id),
        containsAll(<String>['id-P', 'id-Q', 'id-R', 'id-S', 'id-T']),
        reason:
            'Last.fm offered five new songs; the mix must not stop because '
            'its search attempts went to songs it had already queued',
      );
      return searchCalls;
    }

    test('a refill reaches new songs ranked below already-queued ones '
        'instead of parking every seed', () async {
      await playMix();
    });

    test('known queued keys are dropped before searching', () async {
      // The ranked songs were queued by the user, not by the mix, so its
      // session memory (#721) does not know them.
      final withoutKeys = await playMix(userQueued: true);
      final withKeys = await playMix(userQueued: true, resolveQueueKeys: true);
      expect(withKeys, lessThan(withoutKeys));
    });
  });

  // The server fill asks the mix's anchor (activation seed) first and the
  // song that fired the refill second (#743); that also keeps a mix whose
  // songs are all remote (Deezer, no library copy) from parking for good
  // (#377, i377c). One snapshot per song change, as the real handler
  // broadcasts.
  group('anchor-first server fill (#377, #743)', () {
    late _MockSubsonicApiClient api;
    late _MockLastFmApiClient lastFm;
    late DateTime fakeNow;
    late List<String> serverSeeds;
    // Songs getSimilarSongs returns per seed id, in call order.
    late List<Song> Function(String seed, int call) similar;
    // getSong answer per id; default is the id itself (no library copy).
    late Map<String, String> libraryCopyOf;

    setUp(() {
      api = _MockSubsonicApiClient();
      lastFm = _MockLastFmApiClient();
      fakeNow = DateTime(2026, 11, 14, 17, 55);
      serverSeeds = <String>[];
      libraryCopyOf = <String, String>{};
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer(
        (_) async => const LastFmTrackFetchResult(
          outcome: LastFmFetchOutcome.noResults,
          tracks: <LastFmTrackRecommendation>[],
        ),
      );
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer((invocation) async {
            final id = invocation.positionalArguments.first as String;
            return Song(
              id: libraryCopyOf[id] ?? id,
              title: 'Title $id',
              artist: 'Artist $id',
            );
          });
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((invocation) async {
        final seed = invocation.positionalArguments.first as String;
        serverSeeds.add(seed);
        return similar(seed, serverSeeds.length - 1);
      });
    });

    List<Song> remoteBatch(String prefix) => List<Song>.generate(
      5,
      (i) => Song(id: '$prefix${i + 1}', title: 'Mix ${i + 1}'),
    );

    ProviderContainer start() {
      final container = _parkContainer(
        api: api,
        lastFm: lastFm,
        now: () => fakeNow,
      );
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>['seed-a'],
              currentSongId: 'seed-a',
              currentIndex: 0,
            ),
          );
      return container;
    }

    Future<void> playAt(
      ProviderContainer container,
      List<String> queue,
      int index, {
      AudioServiceRepeatMode repeatMode = AudioServiceRepeatMode.none,
    }) async {
      fakeNow = fakeNow.add(const Duration(minutes: 4));
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: queue,
              currentSongId: queue[index],
              currentIndex: index,
            ).copyWith(repeatMode: repeatMode),
          );
      await pumpEventQueue();
      while (container.read(sameVibesProvider).refilling) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    List<Song> queued(ProviderContainer c) => (c.read(
      queueProvider.notifier,
    ) as RecordingRecommendationQueue).queuedSongs;

    Future<ProviderContainer> playThrough(
      String prefix, {
      bool repeatAll = false,
    }) async {
      similar = (seed, call) =>
          call == 0 ? remoteBatch(prefix) : remoteBatch('new-$call-');
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      final queue = <String>[
        'seed-a',
        for (var i = 1; i <= 5; i++) '$prefix$i',
      ];
      for (var index = 1; index <= 5; index++) {
        await playAt(
          container,
          queue,
          index,
          repeatMode: repeatAll
              ? AudioServiceRepeatMode.all
              : AudioServiceRepeatMode.none,
        );
      }
      return container;
    }

    test('control: library mix songs keep the mix growing', () async {
      final container = await playThrough('lib-');
      expect(queued(container).length, greaterThan(5));
    });

    test('remote mix songs keep the mix growing through the anchor', () async {
      final container = await playThrough('ext-deezer-song-');
      expect(queued(container).length, greaterThan(5));
      expect(serverSeeds.skip(1).toSet(), <String>{'seed-a'});
      final last = container.read(sameVibesProvider.notifier).lastRefill!;
      expect(last.isInitial, isFalse);
      expect(last.inserted, 5);
    });

    test('remote mix songs keep the mix growing with repeat all', () async {
      final container = await playThrough('ext-deezer-song-', repeatAll: true);
      expect(queued(container).length, greaterThan(5));
      expect(container.read(sameVibesProvider).active, isTrue);
    });

    test('a dry anchor and an unaddressable trigger park; the last item ends '
        'the mix', () async {
      // Every ask returns the same five songs: the anchor's are all queued.
      similar = (seed, call) => remoteBatch('ext-deezer-song-');
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      final queue = <String>[
        'seed-a',
        for (var i = 1; i <= 5; i++) 'ext-deezer-song-$i',
      ];
      await playAt(container, queue, 1);
      expect(queued(container).length, 5);
      expect(container.read(sameVibesProvider).active, isTrue);
      expect(container.read(sameVibesProvider).error, isNull);
      expect(container.read(recommendationSessionProvider).retryCount, 0);
      await playAt(container, queue, 5);
      expect(queued(container).length, 5);
      expect(container.read(sameVibesProvider).active, isFalse);
      expect(container.read(sameVibesProvider).error, isNull);
    });

    test('a replaced mix never uses the old anchor; a remote seed anchors '
        'on its library copy', () async {
      libraryCopyOf['ext-deezer-song-seed'] = 'lib-copy';
      similar = (seed, call) => switch (seed) {
        'seed-a' => remoteBatch('old-'),
        _ => remoteBatch('n$call-'),
      };
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      await container
          .read(sameVibesProvider.notifier)
          .activate('ext-deezer-song-seed');
      serverSeeds.clear();
      final queue = <String>[
        'ext-deezer-song-seed',
        for (var i = 1; i <= 5; i++) 'ext-deezer-song-$i',
      ];
      for (var index = 1; index <= 3; index++) {
        await playAt(container, queue, index);
      }
      expect(serverSeeds, isNotEmpty);
      expect(serverSeeds.toSet(), <String>{'lib-copy'});
    });

    test('a library mix replaced by another one uses the new anchor', () async {
      similar = (seed, call) => switch (seed) {
        'seed-a' => remoteBatch('old-'),
        _ =>
          call == 1 ? remoteBatch('ext-deezer-song-') : remoteBatch('n$call-'),
      };
      final container = start();
      final notifier = container.read(sameVibesProvider.notifier);
      await notifier.activate('seed-a');
      await notifier.activate('seed-b');
      serverSeeds.clear();
      final queue = <String>[
        'seed-b',
        for (var i = 1; i <= 5; i++) 'ext-deezer-song-$i',
      ];
      for (var index = 1; index <= 5; index++) {
        await playAt(container, queue, index);
      }
      expect(serverSeeds, isNotEmpty);
      expect(serverSeeds.toSet(), <String>{'seed-b'});
    });

    // Library songs as the mix's later songs: each is its own fill seed.
    List<String> libQueue() => <String>[
      'seed-a',
      for (var i = 1; i <= 5; i++) 'lib-$i',
    ];

    test('a refill fills from the anchor first', () async {
      similar = (seed, call) =>
          call == 0 ? remoteBatch('lib-') : remoteBatch('new-$call-');
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      await playAt(container, libQueue(), 1);
      expect(serverSeeds, <String>['seed-a', 'seed-a']);
      expect(queued(container).length, 10);
    });

    test('the initial refill asks the server once', () async {
      similar = (seed, call) => remoteBatch('lib-');
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      expect(serverSeeds, <String>['seed-a']);
      expect(queued(container).length, 5);
    });

    test('a dry anchor fills from the trigger and the mix continues over two '
        'refills', () async {
      // The anchor's similar songs are all queued after the first batch.
      similar = (seed, call) =>
          seed == 'seed-a' ? remoteBatch('lib-') : remoteBatch('$seed-n-');
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      await playAt(container, libQueue(), 1);
      expect(serverSeeds, <String>['seed-a', 'seed-a', 'lib-1']);
      expect(queued(container).length, 10);
      await playAt(container, libQueue(), 2);
      expect(serverSeeds.skip(3), <String>['seed-a', 'lib-2']);
      expect(queued(container).length, 15);
      expect(container.read(sameVibesProvider).active, isTrue);
    });

    test('an anchor the server no longer has fills from the trigger', () async {
      similar = (seed, call) => switch (seed) {
        'seed-a' when call > 0 => throw SubsonicNotFoundException(
          message: 'gone',
        ),
        'seed-a' => remoteBatch('lib-'),
        _ => remoteBatch('t-'),
      };
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      await playAt(container, libQueue(), 1);
      expect(serverSeeds, <String>['seed-a', 'seed-a', 'lib-1']);
      expect(queued(container).length, 10);
    });

    test('an anchor the server no longer has and an empty trigger park, no '
        'retry', () async {
      similar = (seed, call) => switch (seed) {
        'seed-a' when call > 0 => throw SubsonicNotFoundException(
          message: 'gone',
        ),
        'seed-a' => remoteBatch('lib-'),
        _ => const <Song>[],
      };
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      await playAt(container, libQueue(), 1);
      expect(serverSeeds, <String>['seed-a', 'seed-a', 'lib-1']);
      final session = container.read(recommendationSessionProvider);
      expect(session.retryCount, 0);
      expect(session.stage, 'active');
      expect(container.read(sameVibesProvider).active, isTrue);
      // Parked on the trigger: the same song asks nothing more.
      await playAt(container, libQueue(), 1);
      expect(serverSeeds.length, 3);
    });

    test('an anchor transport error and a clean empty trigger schedule a '
        'retry on the trigger', () async {
      similar = (seed, call) => switch (seed) {
        'seed-a' when call > 0 => throw const SubsonicConnectionException(
          'offline',
        ),
        'seed-a' => remoteBatch('lib-'),
        _ => const <Song>[],
      };
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      await playAt(container, libQueue(), 1);
      expect(serverSeeds, <String>['seed-a', 'seed-a', 'lib-1']);
      final session = container.read(recommendationSessionProvider);
      expect(session.stage, 'retryPending');
      expect(session.retryCount, 1);
    });

    test(
      'a remote anchor without a library copy fills from the trigger',
      () async {
        // The initial refill maps Last.fm songs; the anchor is remote with no
        // library copy, so it has no fill id of its own.
        var lastFmCalls = 0;
        when(
          () => lastFm.getSimilarTracksResult(
            artist: any(named: 'artist'),
            track: any(named: 'track'),
            limit: any(named: 'limit'),
          ),
        ).thenAnswer((_) async {
          if (++lastFmCalls > 1) {
            return const LastFmTrackFetchResult(
              outcome: LastFmFetchOutcome.noResults,
              tracks: <LastFmTrackRecommendation>[],
            );
          }
          return const LastFmTrackFetchResult(
            outcome: LastFmFetchOutcome.success,
            tracks: <LastFmTrackRecommendation>[
              LastFmTrackRecommendation(
                artist: 'ArtistA',
                title: 'SongA',
                match: 1,
              ),
            ],
          );
        });
        when(
          () => api.search3(
            query: any(named: 'query'),
            artistCount: any(named: 'artistCount'),
            albumCount: any(named: 'albumCount'),
            songCount: any(named: 'songCount'),
            artistOffset: any(named: 'artistOffset'),
            albumOffset: any(named: 'albumOffset'),
            songOffset: any(named: 'songOffset'),
          ),
        ).thenAnswer(
          (_) async => const SearchResult3(
            songs: <Song>[Song(id: 'm-1', title: 'SongA', artist: 'ArtistA')],
          ),
        );
        similar = (seed, call) => remoteBatch('t-');
        final container = start();
        await container
            .read(sameVibesProvider.notifier)
            .activate('ext-deezer-song-seed');
        expect(queued(container).map((s) => s.id), <String>['m-1']);
        expect(serverSeeds, isEmpty, reason: 'no addressable id to ask');
        await playAt(container, <String>[
          'ext-deezer-song-seed',
          'm-1',
          'lib-2',
        ], 2);
        expect(serverSeeds, <String>['lib-2']);
        expect(queued(container).length, 6);
      },
    );

    test('a refill that parks after a skip onto the last item does not end the '
        'mix', () async {
      final gate = Completer<List<Song>>();
      var anchorAsks = 0;
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((invocation) async {
        final seed = invocation.positionalArguments.first as String;
        serverSeeds.add(seed);
        if (seed == 'seed-a') {
          return ++anchorAsks == 1
              ? remoteBatch('ext-deezer-song-')
              : gate.future;
        }
        return remoteBatch('y-');
      });
      final container = start();
      final notifier = container.read(sameVibesProvider.notifier);
      await notifier.activate('seed-a');
      final queue = <String>['seed-a', 'ext-deezer-song-1', 'lib-y'];
      fakeNow = fakeNow.add(const Duration(minutes: 4));
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: queue,
              currentSongId: queue[1],
              currentIndex: 1,
            ),
          );
      while (!container.read(sameVibesProvider).refilling) {
        await pumpEventQueue();
      }
      // The user skips onto the last item while the anchor is being asked.
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: queue,
              currentSongId: queue[2],
              currentIndex: 2,
            ),
          );
      gate.complete(const <Song>[]);
      await pumpEventQueue();
      while (container.read(sameVibesProvider).refilling) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await pumpEventQueue();
      expect(serverSeeds, contains('lib-y'));
      expect(container.read(sameVibesProvider).active, isTrue);
    });

    test('growth dedupes against the real queue', () async {
      // Each ask offers the first batch again plus five new songs.
      similar = (seed, call) => <Song>[
        ...remoteBatch('ext-deezer-song-'),
        ...remoteBatch('new-$call-'),
      ];
      final container = start();
      await container.read(sameVibesProvider.notifier).activate('seed-a');
      for (var index = 1; index <= 8; index++) {
        final queue = <String>[
          'seed-a',
          ...queued(container).map((song) => song.id),
        ];
        if (index >= queue.length) break;
        await playAt(container, queue, index);
      }
      final ids = queued(container).map((song) => song.id).toList();
      expect(ids.length, greaterThan(5));
      expect(ids.toSet().length, ids.length, reason: 'no id queued twice');
    });

    test('the refill record holds no address or credentials', () async {
      final container = await playThrough('ext-deezer-song-');
      final json = container
          .read(sameVibesProvider.notifier)
          .lastRefill!
          .toJson();
      expect(json.keys.toSet(), <String>{
        'at',
        'mixSource',
        'seedId',
        'triggerId',
        'isInitial',
        'lastFmOutcome',
        'lastFmSource',
        'deezer',
        'mapped',
        'fallbackReason',
        'inserted',
        'parkedSeedId',
        'chunks',
        'firstAppendMs',
      });
    });
  });

  group('anchor and trigger (#743)', () {
    late _MockSubsonicApiClient api;
    late _MockLastFmApiClient lastFm;
    late ProviderContainer container;
    var fakeNow = DateTime(2026, 11, 21, 12);
    var tick = 0;
    var lastFmCalls = 0;
    // The Last.fm answer for the call after the initial one.
    var laterOutcome = LastFmFetchOutcome.noResults;
    final asked = <String>[];
    Completer<void>? holdSeedA;
    final queue20 = List<String>.generate(20, (i) => 'q-$i');

    setUp(() {
      fakeNow = DateTime(2026, 11, 21, 12);
      tick = 0;
      lastFmCalls = 0;
      laterOutcome = LastFmFetchOutcome.noResults;
      asked.clear();
      holdSeedA = null;
      api = _MockSubsonicApiClient();
      lastFm = _MockLastFmApiClient();
      // Every song is its own artist, so the seed a leg asks for is visible.
      when(() => api.getSong(any(), cancelToken: any(named: 'cancelToken')))
          .thenAnswer((invocation) async {
            final id = invocation.positionalArguments.first as String;
            return Song(id: id, title: 'T-$id', artist: 'Artist-$id');
          });
      when(
        () => lastFm.getSimilarTracksResult(
          artist: any(named: 'artist'),
          track: any(named: 'track'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer((invocation) async {
        final artist = invocation.namedArguments[#artist] as String;
        asked.add(artist);
        // The first call (mix A's initial refill) waits when a test holds it.
        final call = lastFmCalls++;
        final hold = call == 0 ? holdSeedA : null;
        if (hold != null) await hold.future;
        return LastFmTrackFetchResult(
          outcome: call == 0 ? LastFmFetchOutcome.noResults : laterOutcome,
          tracks: const <LastFmTrackRecommendation>[],
        );
      });
      // Only the initial refill gets songs, so the mix starts and later
      // refills have nothing from the server.
      var similarCalls = 0;
      when(
        () => api.getSimilarSongs(
          any(),
          count: any(named: 'count'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).thenAnswer((_) async {
        if (similarCalls++ == 0) {
          return [
            for (var i = 0; i < 5; i++) Song(id: 'rec-$i', title: 'Rec $i'),
          ];
        }
        return const <Song>[];
      });
      container = _parkContainer(api: api, lastFm: lastFm, now: () => fakeNow);
    });

    SameVibesNotifier notifier() => container.read(sameVibesProvider.notifier);

    void emitOn(int index) => container
        .read(recommendationSnapshotProvider.notifier)
        .emitSnapshot(
          snapshot(
            queueSongIds: queue20,
            currentSongId: queue20[index],
            currentIndex: index,
          ).copyWith(position: Duration(seconds: tick++)),
        );

    Future<void> settle() async {
      await pumpEventQueue();
      while (container.read(sameVibesProvider).refilling) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    /// Plays song [index] of the queue with the clock past every backoff.
    Future<void> playSong(int index) async {
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      emitOn(index);
      await settle();
    }

    Future<void> start([String seed = 'seed-a']) async {
      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: [seed],
              currentSongId: seed,
              currentIndex: 0,
            ),
          );
      await notifier().activate(seed);
    }

    test('Last.fm refills still ask for the trigger; the record names the '
        'anchor, the trigger and the unchanged activation seed', () async {
      await start();
      await playSong(3);
      await playSong(4);

      // The initial refill's seed comes from the playing media item.
      expect(asked, ['Artist', 'Artist-q-3', 'Artist-q-4']);
      final record = notifier().lastRefill!;
      expect(record.seedId, 'seed-a');
      expect(record.triggerId, 'q-4');
      expect(container.read(sameVibesProvider).seedSongId, 'seed-a');
      expect(record.toJson()['triggerId'], 'q-4');
    });

    test('an empty refill parks on the trigger: the same song asks nothing, '
        'the next song re-arms', () async {
      await start();
      await playSong(3);
      expect(notifier().lastRefill!.parkedSeedId, 'q-3');
      expect(asked, hasLength(2));

      await playSong(3);
      expect(asked, hasLength(2), reason: 'parked on q-3, not on the anchor');

      await playSong(4);
      expect(asked, hasLength(3));
      expect(notifier().lastRefill!.parkedSeedId, 'q-4');
    });

    test('five transient failures on triggers other than the anchor exhaust '
        'the retries on the trigger; the next song re-arms', () async {
      await start();
      laterOutcome = LastFmFetchOutcome.networkError;
      String stage() => container.read(recommendationSessionProvider).stage;
      for (var i = 1; i <= 5; i++) {
        await playSong(i);
      }
      expect(asked, hasLength(6));
      expect(stage(), 'retryExhausted');

      await playSong(5);
      expect(asked, hasLength(6), reason: 'parked on q-5');

      await playSong(6);
      expect(asked, hasLength(7), reason: 'another song re-arms');
      expect(asked.last, 'Artist-q-6');
      expect(stage(), 'retryPending');
    });

    test('starting mix B while mix A refills keeps B\'s anchor', () async {
      holdSeedA = Completer<void>();
      final aStart = start();
      await pumpEventQueue();
      await start('seed-b');
      holdSeedA!.complete();
      await aStart;
      await settle();

      await playSong(3);
      final record = notifier().lastRefill!;
      expect(record.seedId, 'seed-b');
      expect(record.triggerId, 'q-3');
      expect(container.read(sameVibesProvider).seedSongId, 'seed-b');
    });

    group('refill dropped by the post-refill block (#747)', () {
      /// Jumps near the queue end while the 1.2 s block after the initial
      /// refill is still up (the clock is 1.15 s on: 50 ms of block left).
      Future<void> jumpInsideBlock() async {
        await start();
        expect(asked, hasLength(1));
        fakeNow = fakeNow.add(const Duration(milliseconds: 1150));
        emitOn(15);
        await settle();
        expect(asked, hasLength(1), reason: 'blocked, nothing runs yet');
      }

      test('one refill runs when the block ends, without another '
          'snapshot', () async {
        await jumpInsideBlock();
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await settle();
        expect(asked, hasLength(2));
        expect(asked.last, 'Artist-q-15');
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(asked, hasLength(2), reason: 'exactly one re-check');
      });

      test('a re-check that is still blocked does not loop', () async {
        await jumpInsideBlock();
        // The clock stands still: the re-check skips again and gives up.
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await settle();
        expect(asked, hasLength(1));
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(asked, hasLength(1), reason: 'no timer left to spin');
      });

      test('deactivating inside the block cancels the re-check', () async {
        await jumpInsideBlock();
        notifier().deactivate();
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await settle();
        expect(asked, hasLength(1));
        expect(container.read(sameVibesProvider).active, isFalse);
      });
    });

    test('an emptied queue ends the mix and stops its session', () async {
      await start();
      expect(
        container.read(recommendationSessionProvider).mode,
        RecommendationMode.sameVibes,
      );

      container
          .read(recommendationSnapshotProvider.notifier)
          .emitSnapshot(
            snapshot(
              queueSongIds: const <String>[],
              currentSongId: null,
              currentIndex: null,
            ),
          );
      await pumpEventQueue();

      expect(container.read(sameVibesProvider).active, isFalse);
      expect(container.read(recommendationSessionProvider).mode, isNull);
    });
  });

  group('streaming append (#759)', () {
    const firstFive = [
      'ArtistA-SongA',
      'ArtistB-SongB',
      'ArtistC-SongC',
      'ArtistD-SongD',
      'ArtistE-SongE',
    ];

    test(
      'appends each group of mapped songs while the rest still maps',
      () async {
        final rig = _LiveRig(gateFrom: 5);
        var done = false;
        final run = rig.start().whenComplete(() => done = true);
        await rig.reachGate();
        expect(rig.queue.appendedSongBatches, hasLength(1));
        expect(rig.ids(0), firstFive);
        expect(rig.queue.retainedSongIds, ['seed']);
        expect(done, isFalse);
        expect(rig.state.refilling, isTrue);

        rig.gate.complete();
        await run;
        expect(rig.queue.appendedSongBatches, hasLength(2));
        expect(rig.queue.queuedSongs, hasLength(10));
        expect(rig.queue.retainedSongIds, ['seed']);
        expect(rig.state.pendingSnackbar, '10');
        expect(rig.state.refilling, isFalse);
        expect(rig.state.active, isTrue);
        expect(rig.lastFmCalls, 1);
        final record = rig.notifier.lastRefill!;
        expect(record.chunks, 2);
        expect(record.firstAppendMs, isNotNull);
      },
    );

    test('a mapping failure after the first append ends the run as a '
        'success', () async {
      final rig = _LiveRig(gateFrom: 5);
      final run = rig.start();
      await rig.reachGate();
      rig.gate.completeError(StateError('boom'));
      await run;
      expect(rig.queue.appendedSongBatches, hasLength(1));
      expect(rig.queue.replaces, 0, reason: 'a live mix is never rolled back');
      expect(rig.state.active, isTrue);
      expect(rig.state.error, isNull);
      expect(rig.state.refilling, isFalse);
      expect(rig.state.pendingSnackbar, '5');
      expect(rig.notifier.lastRefill!.chunks, 1);
    });

    test('a mix switched off mid-run appends nothing more', () async {
      final rig = _LiveRig(gateFrom: 5);
      final run = rig.start();
      await rig.reachGate();
      rig.notifier.deactivate();
      rig.gate.complete();
      await run;
      expect(rig.queue.appendedSongBatches, hasLength(1));
      expect(rig.state.active, isFalse);
    });

    test('a newer mix owns the queue: the old run appends nothing', () async {
      final rig = _LiveRig(
        gateFrom: 5,
        answers: [_liveTracks('ABCDEFGHIJ'), _liveTracks('KLMNO')],
      );
      final run = rig.start();
      await rig.reachGate();
      await rig.start('other');
      rig.gate.complete();
      await run;
      final ids = rig.queue.queuedSongs.map((s) => s.id).toList();
      expect(ids, [
        ...firstFive,
        for (final l in 'KLMNO'.split('')) 'Artist$l-Song$l',
      ]);
      expect(rig.queue.retainedSongIds, ['seed', 'other']);
      expect(rig.state.seedSongId, 'other');
    });

    for (final loadable in [true, false]) {
      test('a newer mix while the old seed is checked: no retain, no error '
          '(loadable=$loadable)', () async {
        final seedGate = Completer<bool>();
        final rig = _LiveRig(
          answers: [_liveTracks('ABCDE'), _liveTracks('KLMNO')],
          seedGates: {'seed': seedGate},
        );
        final run = rig.start();
        await rig.reachGate();
        expect(rig.queue.events, ['ensure:seed']);
        await rig.start('other');
        seedGate.complete(loadable);
        await run;
        expect(rig.queue.retainedSongIds, ['other']);
        expect(rig.state.error, isNull);
        expect(rig.state.active, isTrue);
        expect(rig.state.seedSongId, 'other');
        expect(rig.queue.queuedSongs.map((s) => s.id), [
          for (final l in 'KLMNO'.split('')) 'Artist$l-Song$l',
        ]);
      });
    }

    test(
      'no song is appended twice, nor one the user queued meanwhile',
      () async {
        final rig = _LiveRig(
          answers: [_liveTracks('ABCDEFGH')],
          gateFrom: 5,
          fill: () async => const [
            Song(id: 'ArtistA-SongA', title: 'SongA', artist: 'ArtistA'),
            Song(id: 'copy-b', title: 'SongB', artist: 'ArtistB'),
            Song(id: 'fill-1', title: 'Fill One', artist: 'Fill Artist 1'),
            Song(id: 'fill-2', title: 'Fill Two', artist: 'Fill Artist 2'),
          ],
        );
        final run = rig.start();
        await rig.reachGate();
        rig.emit(['seed', 'ArtistF-SongF'], 'seed');
        rig.gate.complete();
        await run;
        final ids = rig.queue.queuedSongs.map((s) => s.id).toList();
        expect(ids.toSet(), hasLength(ids.length), reason: '$ids');
        expect(ids, isNot(contains('ArtistF-SongF')));
        expect(ids, isNot(contains('copy-b')));
        expect(ids, containsAll(['fill-1', 'fill-2', 'ArtistG-SongG']));
      },
    );

    test(
      'a song of the previous mix, still queued, is inserted again',
      () async {
        final rig = _LiveRig(
          initialQueue: const [
            'seed',
            'ArtistA-SongA',
            'ArtistB-SongB',
            'ArtistG-SongG',
          ],
        );
        await rig.start();
        final ids = rig.queue.queuedSongs.map((s) => s.id).toList();
        expect(ids, containsAll(['ArtistA-SongA', 'ArtistB-SongB']));
        expect(
          ids,
          contains('ArtistG-SongG'),
          reason: 'retain emptied the rest',
        );
        expect(ids.toSet(), hasLength(10));
      },
    );

    test('a first group that finds nothing retains nothing yet', () async {
      final rig = _LiveRig(
        gateFrom: 5,
        missTitles: {'SongA', 'SongB', 'SongC', 'SongD', 'SongE'},
      );
      final run = rig.start();
      await rig.reachGate();
      expect(rig.queue.events, isEmpty);
      rig.gate.complete();
      await run;
      expect(rig.queue.events, ['ensure:seed', 'retain:seed', 'append']);
      expect(rig.ids(0), [
        for (final l in 'FGHIJ'.split('')) 'Artist$l-Song$l',
      ]);
    });

    test(
      'the next group does not start with the artist the last one ended on',
      () async {
        final rig = _LiveRig(
          answers: [
            [
              ('ArtistB', 'SongB'),
              ('ArtistC', 'SongC'),
              ('ArtistD', 'SongD'),
              ('ArtistE', 'SongE'),
              ('ArtistA', 'SongA'),
              ('ArtistA', 'SongAx'),
              ('ArtistF', 'SongF'),
              ('ArtistG', 'SongG'),
              ('ArtistH', 'SongH'),
              ('ArtistI', 'SongI'),
            ],
          ],
        );
        await rig.start();
        expect(rig.queue.appendedSongBatches, hasLength(2));
        expect(rig.queue.appendedSongBatches[0].last.artist, 'ArtistA');
        expect(rig.queue.appendedSongBatches[1].first.artist, isNot('ArtistA'));
      },
    );

    for (final boom in <Exception>[
      const SubsonicApiException(code: 0, message: 'down'),
      Exception('boom'),
    ]) {
      test(
        'a failure after the first append ends the run as a success ($boom)',
        () async {
          final rig = _LiveRig(
            answers: [_liveTracks('ABCDEFGH')],
            fill: () async => throw boom,
          );
          await rig.start();
          expect(rig.queue.appendedSongBatches, hasLength(2));
          expect(
            rig.queue.replaces,
            0,
            reason: 'a live mix is never rolled back',
          );
          expect(rig.state.active, isTrue);
          expect(rig.state.error, isNull);
          expect(rig.state.refilling, isFalse);
          expect(rig.state.pendingSnackbar, '8');
          final record = rig.notifier.lastRefill!;
          expect(record.inserted, 8);
          expect(record.chunks, 2);
        },
      );
    }

    // 1.5 announces a started and a stopped mix (#1035).
    for (final (name, automatic, end, quiet) in <(String, bool, String, bool)>[
      ('by a tap, then replaced', true, 'replace', true),
      ('by a tap, then stopped by hand', true, 'hand', false),
      ('by hand, then replaced', false, 'replace', false),
    ]) {
      test(
        'a mix started $name ${quiet ? 'says nothing' : 'says so'}',
        () async {
          final live = _LiveRig();
          final notifier = live.container.read(sameVibesProvider.notifier);
          final quietStops = <bool>[];
          live.container.listen(sameVibesProvider, (previous, next) {
            if ((previous?.active ?? false) && !next.active) {
              quietStops.add(notifier.quietStop);
            }
          });

          live.emit(<String>['seed'], 'seed');
          await notifier.activate('seed', automatic: automatic);
          expect(live.state.active, isTrue);
          expect(live.state.pendingSnackbar, automatic ? isNull : isNotNull);

          if (end == 'replace') {
            live.container
                .read(regularQueueReplacementEpochProvider.notifier)
                .bump();
          } else {
            notifier.deactivate();
          }
          expect(quietStops, [quiet]);
        },
      );
    }

    // The button is lit while a tap's mix still loads (#1035).
    for (final (phase, rig) in <(String, _LiveRig Function(Completer<bool>))>[
      (
        'the lookup',
        (seed) => _LiveRig(seedGates: {'seed': seed}, storedSettings: true),
      ),
      ('streaming', (_) => _LiveRig(gateFrom: 2, storedSettings: true)),
    ]) {
      for (final (end, quiet) in <(String, bool)>[
        ('toggle', false),
        ('button', false),
        ('replace', true),
        ('tap', true),
      ]) {
        test('a tap\'s mix ended during $phase by $end', () async {
          final seed = Completer<bool>();
          final live = rig(seed);
          final notifier = live.container.read(sameVibesProvider.notifier);
          final quietStops = <bool>[];
          live.container.listen(sameVibesProvider, (previous, next) {
            if ((previous?.active ?? false) && !next.active) {
              quietStops.add(notifier.quietStop);
            }
          });
          live.emit(<String>['seed'], 'seed');
          final run = notifier.activate('seed', automatic: true);
          await live.reachGate();
          expect(live.state.active, isTrue);

          Future<void>? next;
          switch (end) {
            case 'toggle':
              await notifier.toggle('seed');
            case 'button':
              await togglePreferredMixModeFromContainer(
                live.container,
                seedSongId: 'seed',
              );
            case 'replace':
              live.container
                  .read(regularQueueReplacementEpochProvider.notifier)
                  .bump();
            default:
              next = notifier.activate('other', automatic: true);
          }
          expect(quietStops, [quiet]);

          seed.complete(true);
          live.gate.complete();
          await run;
          await next;
        });
      }
    }

    group('a mix started by a Search tap fails quietly (#1035)', () {
      for (final (name, rig) in <(String, _LiveRig Function())>[
        ('nothing found', () => _LiveRig(answers: [const []])),
        ('an unloadable seed', () => _LiveRig(loadable: false)),
        (
          'songs that do not insert',
          () => _LiveRig(appendInserts: List<bool>.filled(20, false)),
        ),
      ]) {
        test('$name: off, no error, the queue left alone', () async {
          final live = rig();
          final notifier = live.container.read(sameVibesProvider.notifier);
          final quietStops = <bool>[];
          live.container.listen(sameVibesProvider, (previous, next) {
            if ((previous?.active ?? false) && !next.active) {
              quietStops.add(notifier.quietStop);
            }
          });
          await notifier.activate('seed', automatic: true);
          expect(quietStops, [true], reason: 'no "stopped" notice');
          expect(live.state.active, isFalse);
          expect(live.state.error, isNull);
          expect(live.queue.replaces, 0);
        });
      }

      // The lookup takes a while: what the user did meanwhile stays (#1035).
      for (final (current, automatic) in <(String, bool)>[
        ('seed', true),
        ('ArtistA-SongA', true),
        ('seed', false),
      ]) {
        test('a song queued during the lookup, $current playing, '
            '${automatic ? 'stays' : 'is replaced by hand'}', () async {
          final gate = Completer<bool>();
          final live = _LiveRig(seedGates: {'seed': gate});
          live.emit(<String>['seed'], 'seed');
          final started = live.notifier.activate('seed', automatic: automatic);
          await pumpEventQueue();
          live.emit(<String>['seed', 'ArtistA-SongA'], current);
          gate.complete(true);
          await started;
          final queued = live.queue.queuedSongs.map((song) => song.id);
          expect(live.queue.retainedSongIds, automatic ? isEmpty : ['seed']);
          expect(queued, contains('ArtistB-SongB'));
          expect(queued.contains('ArtistA-SongA'), !automatic);
        });
      }

      for (final (name, queued, automatic) in <(String, List<String>, bool)>[
        ('only the seed', <String>['seed'], true),
        ('a station', <String>['station'], true),
        ('an emptied queue', <String>[], true),
      ]) {
        // The handler may be ahead of the session's own stop.
        test('$name by the time the songs arrive', () async {
          final live = _LiveRig();
          live.container
              .read(recommendationSnapshotProvider.notifier)
              .emitSnapshot(
                recommendationSnapshot(
                  queueSongIds: queued,
                  currentSongId: queued.firstOrNull,
                  currentIndex: queued.isEmpty ? null : 0,
                  radioMode: name == 'a station',
                ),
              );

          await live.notifier.activate('seed', automatic: automatic);

          final appends = name == 'only the seed';
          expect(live.state.active, appends);
          expect(live.queue.queuedSongs.isNotEmpty, appends);
          expect(live.queue.retainedSongIds, isEmpty);
        });
      }

      test('a mix started by hand still reports and restores', () async {
        final live = _LiveRig(appendInserts: List<bool>.filled(20, false));
        await live.container.read(sameVibesProvider.notifier).activate('seed');
        expect(live.state.error, SameVibesError.networkError);
        expect(live.queue.replaces, 1);
      });
    });

    test(
      'a seed that cannot be loaded stops the run after the first group',
      () async {
        final rig = _LiveRig(loadable: false);
        await rig.start();
        expect(rig.queue.queuedSongs, isEmpty);
        expect(rig.queue.retainedSongIds, isEmpty);
        expect(rig.state.error, SameVibesError.networkError);
        expect(rig.search3Calls, 5);
      },
    );

    test(
      'an unloadable seed with the server fill as the first flush',
      () async {
        final rig = _LiveRig(
          answers: [const <(String, String)>[]],
          loadable: false,
          fill: () async => const [
            Song(id: 'fill-1', title: 'Fill One', artist: 'Fill Artist 1'),
          ],
        );
        await rig.start();
        expect(rig.queue.queuedSongs, isEmpty);
        expect(rig.queue.retainedSongIds, isEmpty);
        expect(rig.queue.replaces, 0);
        expect(rig.state.error, SameVibesError.networkError);
      },
    );

    test('an append that inserts nothing is no reason to stop', () async {
      final rig = _LiveRig(appendInserts: const [false, true]);
      await rig.start();
      expect(rig.queue.appendedSongBatches, hasLength(2));
      expect(rig.queue.retainedSongIds, ['seed']);
      expect(rig.queue.replaces, 0);
      expect(rig.state.error, isNull);
      expect(rig.notifier.lastRefill!.inserted, 5);
    });

    test(
      'when every append inserts nothing the old queue comes back once',
      () async {
        final rig = _LiveRig(appendInserts: const [false, false, false]);
        await rig.start();
        expect(rig.queue.replaces, 1);
        expect(rig.state.error, SameVibesError.networkError);
      },
    );

    test('a queue the user cleared mid-run gets nothing appended', () async {
      final rig = _LiveRig(gateFrom: 5);
      final run = rig.start();
      await rig.reachGate();
      rig.emit(const <String>[], null);
      rig.gate.complete();
      await run;
      expect(rig.queue.appendedSongBatches, hasLength(1));
      expect(rig.state.active, isFalse);
    });

    test(
      'a refill due mid-run starts once the run ends, and only once',
      () async {
        final rig = _LiveRig(
          gateFrom: 5,
          answers: [_liveTracks('ABCDEFGHIJ'), _liveTracks('KLMNO')],
        );
        final run = rig.start();
        await rig.reachGate();
        final ids = ['seed', ...firstFive];
        rig.emit(ids, ids.last);
        await pumpEventQueue();
        expect(rig.lastFmCalls, 1, reason: 'no second runner during the run');
        rig.gate.complete();
        await run;
        expect(rig.lastFmCalls, 1, reason: 'the refill interval still blocks');

        rig.now = rig.now.add(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 1400));
        await pumpEventQueue();
        expect(rig.lastFmCalls, 2);
        expect(rig.queue.appendedSongBatches, hasLength(3));

        // The refill queued songs; nothing moved, so no refill chain starts.
        rig.now = rig.now.add(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 1400));
        await pumpEventQueue();
        expect(rig.lastFmCalls, 2);
      },
    );

    test('a mix superseded while its append is in flight writes nothing into '
        'the newer mix', () async {
      final appendGate = Completer<void>();
      final rig = _LiveRig(
        answers: [_liveTracks('ABCDE'), _liveTracks('KLMNO')],
        appendGates: {0: appendGate},
      );
      final run = rig.start();
      await rig.reachGate();
      expect(rig.queue.appendedSongBatches, hasLength(1));
      await rig.start('other');
      appendGate.complete();
      await run;
      expect(rig.queue.appendedSongBatches, hasLength(2));
      expect(rig.state.seedSongId, 'other');
      expect(rig.state.refilling, isFalse);
      expect(rig.notifier.lastRefill!.seedId, 'other');
      expect(rig.notifier.lastRefill!.inserted, 5);

      // The old songs are no mix songs of the newer mix: with only them after
      // the current one, the mix is low and refills.
      rig.now = rig.now.add(const Duration(seconds: 2));
      rig.emit(['other', ...firstFive], 'other');
      await pumpEventQueue();
      expect(rig.lastFmCalls, 3);
    });

    group(
      'a refill that queued songs looks again only when the song moved on',
      () {
        for (final skipped in [true, false]) {
          test('skipped=$skipped', () async {
            final gate = Completer<void>();
            final rig = _LiveRig(
              answers: [
                _liveTracks('ABCDEFGHIJ'),
                _liveTracks('KLMNO'),
                _liveTracks('PQRST'),
              ],
              appendGates: {2: gate},
            );
            await rig.start();
            expect(rig.lastFmCalls, 1);
            final ids = ['seed', ...firstFive];
            rig.now = rig.now.add(const Duration(seconds: 2));
            rig.emit(ids, ids.last);
            await rig.reachGate();
            expect(rig.lastFmCalls, 2);
            expect(rig.state.refilling, isTrue);
            // Snapshots are ignored while the refill runs.
            if (skipped) rig.emit(ids, 'ArtistB-SongB');
            gate.complete();
            await pumpEventQueue();
            expect(rig.state.refilling, isFalse);
            expect(rig.lastFmCalls, 2, reason: 'the refill interval blocks');

            rig.now = rig.now.add(const Duration(seconds: 2));
            await Future<void>.delayed(const Duration(milliseconds: 1400));
            await pumpEventQueue();
            expect(rig.lastFmCalls, skipped ? 3 : 2);
          });
        }
      },
    );
  });
}
