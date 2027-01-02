import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/scrobble_service.dart';
import 'package:navis/src/features/player/data/lock_cache_follower_source.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/data/playback_transport_trace.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/utils/connectivity.dart';

import 'navis_audio_handler_navigation_harness.dart';

/// A resolver that can be told to build direct streams only, as a recovery
/// or offset reload does (`preferLockCaching: false`).
class DirectOnlyResolver extends GatedSourceResolver {
  new(super.delegate);
  bool forceDirect = false;

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) => delegate.resolveForSong(
    song,
    preferLockCaching: preferLockCaching && !forceDirect,
    allowStreaming: allowStreaming,
    transcodeOffset: transcodeOffset,
    fastSeekBridge: fastSeekBridge,
  );
}

// ignore: experimental_member_use, reason: a writer whose close fails (#720).
class ThrowingCloseSource extends RangeCacheSource {
  new(super.id, super.file);
  @override
  Future<void> close() async => throw StateError('close failed');
}

// ignore: experimental_member_use, reason: a writer that records its close (#720).
class ClosedProbeSource extends RangeCacheSource {
  new(super.id, super.file);
  bool closeCalled = false;
  @override
  Future<void> close() async => closeCalled = true;
}

/// A [RangeCacheResolver] that holds the [blockedSongId] resolve until released.
class HeldRangeResolver extends RangeCacheResolver {
  new(super.delegate, super.sources);
  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    if (song.id == blockedSongId) {
      entered?.complete();
      await release?.future;
    }
    return super.resolveForSong(
      song,
      preferLockCaching: preferLockCaching,
      allowStreaming: allowStreaming,
      transcodeOffset: transcodeOffset,
      fastSeekBridge: fastSeekBridge,
    );
  }
}

/// Issue #653: a cold remote song (Octo-Fiesta) answers only once the server
/// holds the whole file. While navigation waits for that first byte the old
/// song must be silent and pinned, the target must show as loading, and the
/// wait must be visible in the transport trace.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  const songCount = 6;
  const ids = ['song-0', 'song-1', 'song-2', 'song-3', 'song-4', 'song-5'];

  late HttpServer server;
  late NavisAudioHandler handler;
  late ControllableAudioPlayer player;
  late NavisDatabase database;
  late PlaybackTransportTrace trace;
  final requests = <String>[];

  /// The queue [setUpHandler] loaded, for tests that load it again.
  var queueRows = <SongsTableData>[];

  /// Origin requests that are not the Range 0-1 warm: the lock-cache
  /// source's own whole-file fetch.
  final fetches = <String>[];
  final gates = <String, Completer<void>>{};
  final silent = <String>{};
  final failing = <String>{};

  /// Ids whose answer stops after two bytes of four until the completer
  /// completes, so the cache file stays incomplete (the writer keeps running).
  final trickle = <String, Completer<void>>{};

  /// Ids answered with headers only: the body follows when [trickle] completes
  /// (or never), so the writer has answered with nothing received.
  final headOnly = <String>{};
  final closed = <String>[];
  var prefetchAllowed = false;
  var replayGainMode = 'off';

  Future<void> setUpHandler({
    Set<String> localIds = const {},
    NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
    bool crossfade = false,
    bool replayGainInPipeline = true,
    bool cacheSongs = false,
    Set<String>? hungLoadSongs,
    Set<String> uncached = const {},
    bool prefetch = false,
    Set<String> gated = const {},
    Set<String> failIds = const {},
    bool? desktop,
    bool? ios,
    bool positionStreams = false,
    bool sidecarStreams = false,
    BridgeSidecar? sidecar,
    NavisQueueWindow queueWindow = const NavisQueueWindow(),
    int startIndex = 0,
    PlaybackSourceResolver Function(PlaybackSourceResolver)? wrapResolver,
    bool Function()? readCrossfade,
    bool crossfadeAllowStreaming = true,
    bool Function()? readCrossfadeAllowStreaming,
    bool startAgain = false,
    Future<NetworkReconciliation> Function()? reconcileNetwork,
    Duration lockCacheFailureCooldown = const Duration(seconds: 30),
    ScrobbleService? scrobbleService,
  }) async {
    final previousHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    requests.clear();
    fetches.clear();
    gates.clear();
    silent.clear();
    failing
      ..clear()
      ..addAll(failIds);
    closed.clear();
    trickle.clear();
    headOnly.clear();
    prefetchAllowed = prefetch;
    for (final id in gated) {
      gates[id] = Completer<void>();
    }
    replayGainMode = 'off';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final id = request.uri.queryParameters['id'] ?? '';
      if (request.headers.value('range') == 'bytes=0-1') {
        requests.add(id);
      } else {
        fetches.add(id);
      }
      if (gates.containsKey(id) && !gates[id]!.isCompleted) {
        // A held request is answered on the raw socket, so a client that
        // hangs up while it waits is seen at once.
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.listen(
          (_) {},
          onDone: () => closed.add(id),
          onError: (Object _) => closed.add(id),
        );
        await gates[id]!.future;
        try {
          final tail = trickle[id];
          socket.add(
            failing.contains(id)
                ? 'HTTP/1.1 500 Error\r\ncontent-length: 0\r\n\r\n'.codeUnits
                : 'HTTP/1.1 200 OK\r\ncontent-length: ${tail == null ? 2 : 4}'
                              '\r\n\r\n'
                          .codeUnits +
                      (headOnly.contains(id) ? <int>[] : [1, 2]),
          );
          await socket.flush();
          if (tail != null && !failing.contains(id)) {
            await tail.future;
            socket.add(headOnly.contains(id) ? [1, 2, 3, 4] : [3, 4]);
            await socket.flush();
          }
          await socket.close();
        } on Object {
          // The client already hung up.
        }
        return;
      }
      try {
        if (silent.contains(id)) await Completer<void>().future;
        await gates[id]?.future;
        if (failing.contains(id)) {
          request.response.statusCode = 500;
        } else {
          request.response
            ..contentLength = 2
            ..add([1, 2]);
        }
        await request.response.close();
      } on HttpException {
        // The warm-up closes its probe as soon as the first byte arrives.
      }
    });
    final api = SubsonicApiClient(
      idKey: '',
      baseUrl: 'http://127.0.0.1:${server.port}',
      authConfig: const SubsonicAuthConfig(
        username: 'fixture',
        password: 'synthetic',
        apiVersion: '1.16.1',
      ),
      enableLogging: false,
    );
    final directory = await Directory.systemTemp.createTemp('navis-warm-');
    trace = PlaybackTransportTrace(enabled: true);
    final created = await createHandler(
      directory,
      songCount + 2,
      queueEndStartAgain: startAgain,
      cacheSongs: cacheSongs,
      hungLoadSongs: hungLoadSongs,
      rebuiltPlayers: hungLoadSongs == null
          ? null
          : <ControllableAudioPlayer>[],
      readApiClient: () => api,
      reconcileNetwork: reconcileNetwork,
      lockCacheFailureCooldown: lockCacheFailureCooldown,
      scrobbleService: scrobbleService,
      readNextSongPrefetchAllowed: () => prefetchAllowed,
      // Unset means Android on its direct-stream path: the host platform would
      // make these tests desktop, which does no warm (#681).
      desktopRuntimeOverride: desktop ?? false,
      iosRuntimeOverride: ios,
      positionStreams: positionStreams,
      sidecarStreams: sidecarStreams,
      sidecarDownloader: sidecar,
      transportTrace: trace,
      queueWindow: queueWindow,
      wrapResolver:
          wrapResolver ?? (desktop == null ? DirectStreamResolver.new : null),
      timeouts: timeouts,
      crossfade: crossfade,
      readCrossfade: readCrossfade,
      crossfadeAllowStreaming: crossfadeAllowStreaming,
      readCrossfadeAllowStreaming: readCrossfadeAllowStreaming,
      replayGainInPipeline: replayGainInPipeline,
      readReplayGainMode: () => replayGainMode,
      replayGainUntaggedDb: -6,
    );
    handler = created.$1;
    player = created.$2;
    database = created.$3;
    for (final id in uncached) {
      await database.cacheDao.removeCachedTrack(id);
    }
    player.simulateProgress = true;
    addTearDown(() async {
      for (final gate in [...gates.values, ...trickle.values]) {
        if (!gate.isCompleted) gate.complete();
      }
      await handler.disposeHandler();
      await server.close(force: true);
      await database.close();
      await directory.delete(recursive: true);
      HttpOverrides.global = previousHttp;
    });
    final rows = {
      for (final row in await database.libraryDao.getSongsByIds(ids))
        row.id: row,
    };
    queueRows = [
      for (final id in ids)
        rows[id]!.copyWith(isExternal: !localIds.contains(id)),
    ];
    await handler.replaceQueueWithData(
      queueRows,
      startIndex: startIndex,
      expandMatchFlows: false,
    );
    await settleQueue(handler);
    expect(handler.snapshot.currentSongId, ids[startIndex]);
    if (!prefetch) requests.clear();
  }

  List<Map<String, Object?>> records(String kind) => [
    for (final entry in trace.entries)
      if (entry['kind'] == kind) entry,
  ];

  Map<String, Object?> warmEnd(String songId) =>
      records('remoteWarm')
          .lastWhere((e) => e['phase'] == 'end' && e['songId'] == songId);

  /// Holds [id]'s first byte, starts navigating to it and waits until the
  /// warm-up request has reached the server.
  Future<(Future<void>,)> navigateGated(int index, {bool pump = true}) async {
    final id = ids[index];
    gates[id] = Completer<void>();
    final seen = requests.where((r) => r == id).length;
    final navigation = handler.playFromIndex(index);
    await until(
      () => requests.where((r) => r == id).length > seen,
      reason: 'warm-up request for $id',
    );
    if (pump) await pumpEventQueue();
    return (navigation,);
  }

  Future<void> release(String id, (Future<void>,) navigation) async {
    gates[id]!.complete();
    await navigation.$1;
    await settleQueue(handler);
  }

  group('remote warm-up trace', () {
    test('a cold navigation records navigateLaneStart and the warm start and '
        'answered end', () async {
      await setUpHandler();
      final navigation = await navigateGated(3);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await release('song-3', navigation);
      final kinds = [
        for (final e in trace.entries)
          if (const {
            'navigate',
            'navigateLaneStart',
            'remoteWarm',
          }.contains(e['kind']))
            '${e['kind']}${e['phase'] != null ? ':${e['phase']}' : ''}',
      ];
      expect(kinds.skipWhile((k) => k != 'navigate').take(4), [
        'navigate',
        'navigateLaneStart',
        'remoteWarm:start',
        'remoteWarm:end',
      ]);
      final lane = records('navigateLaneStart').last;
      expect(lane['targetSongId'], 'song-3');
      expect(lane['requestedIndex'], 3);
      expect(lane['waitedMs'], isA<int>());
      final start = records('remoteWarm')
          .lastWhere((e) => e['phase'] == 'start');
      expect(start['songId'], 'song-3');
      expect(start['trigger'], 'navigate');
      final end = warmEnd('song-3');
      expect(end['outcome'], 'answered');
      expect(end['trigger'], 'navigate');
      expect(end['elapsedMs'] as int, greaterThanOrEqualTo(200));
    });

    test('the queue load warm records trigger initial', () async {
      await setUpHandler();
      final initial = records('remoteWarm')
          .where((e) => e['phase'] == 'start')
          .first;
      expect(initial['trigger'], 'initial');
      expect(initial['songId'], 'song-0');
    });

    test('a cold warm superseded by a later navigation records superseded '
        'and the later one answers', () async {
      await setUpHandler();
      final first = await navigateGated(3);
      gates['song-4'] = Completer<void>()..complete();
      await handler.playFromIndex(4);
      await settleQueue(handler);
      await first.$1;
      expect(warmEnd('song-3')['outcome'], 'superseded');
      expect(warmEnd('song-4')['outcome'], 'answered');
      expect(handler.snapshot.currentSongId, 'song-4');
    });

    test('a silent origin records timeout and the navigation still lands, '
        'unmuted', () async {
      await setUpHandler(
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 300),
        ),
      );
      silent.add('song-3');
      await handler.playFromIndex(3);
      await settleQueue(handler);
      expect(warmEnd('song-3')['outcome'], 'timeout');
      expect(handler.snapshot.currentSongId, 'song-3');
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.off);
    });

    test('Repeat All is restored after a silent origin timeout', () async {
      await setUpHandler(
        startAgain: true,
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 300),
        ),
      );
      expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
      silent.add('song-3');
      await handler.playFromIndex(3);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-3');
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.all);
      expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
    });

    test('an origin error records error with the status', () async {
      await setUpHandler();
      failing.add('song-3');
      await handler.playFromIndex(3);
      await settleQueue(handler);
      final end = warmEnd('song-3');
      expect(end['outcome'], 'error');
      expect(end['httpStatus'], 500);
      expect(handler.snapshot.currentSongId, 'song-3');
      expect(player.volume, 1.0);
    });
  });

  group('cold remote warm: the old song is silent and the target loads', () {
    test(
      'the snapshot shows the target loading while the warm waits',
      () async {
        await setUpHandler();
        final navigation = await navigateGated(3);
        final snapshot = handler.snapshot;
        expect(snapshot.currentSongId, 'song-3');
        expect(snapshot.isLoading, isTrue);
        expect(snapshot.loadingSongId, 'song-3');
        expect(snapshot.processingState, AudioProcessingState.loading);
        expect(
          shouldShowRemotePlaybackLoading(
            playback: snapshot,
            currentIsExternal: true,
          ),
          isTrue,
        );
        await release('song-3', navigation);
      },
    );

    test(
      'Repeat All is pinned during the warm and restored after it',
      () async {
        await setUpHandler(startAgain: true);
        final navigation = await navigateGated(3);
        expect(player.volume, 0);
        expect(player.appliedLoopMode, LoopMode.one);
        expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
        await release('song-3', navigation);
        expect(handler.snapshot.currentSongId, 'song-3');
        expect(player.volume, 1.0);
        expect(player.appliedLoopMode, LoopMode.all);
        expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
      },
    );

    test('stop during the warm restores Repeat All', () async {
      await setUpHandler(startAgain: true);
      final navigation = await navigateGated(3);
      await handler.stop();
      await pumpEventQueue();
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.all);
      gates['song-3']!.complete();
      await navigation.$1;
      expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
    });

    test('the previous song is muted and not paused, then the target plays '
        'at the full volume', () async {
      await setUpHandler();
      final navigation = await navigateGated(3);
      expect(player.volume, 0);
      expect(player.playing, isTrue);
      expect(player.appliedLoopMode, LoopMode.one);
      await release('song-3', navigation);
      expect(handler.snapshot.currentSongId, 'song-3');
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.off);
      expect(player.playing, isTrue);
    });

    test('the repeat mode the user chose comes back after the pin', () async {
      await setUpHandler();
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      final navigation = await navigateGated(3);
      expect(player.appliedLoopMode, LoopMode.one);
      await release('song-3', navigation);
      expect(player.appliedLoopMode, LoopMode.all);
    });

    test('a repeat change during the warm keeps the pin and applies after '
        'the landing', () async {
      await setUpHandler();
      final navigation = await navigateGated(3);
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      expect(player.appliedLoopMode, LoopMode.one);
      await release('song-3', navigation);
      expect(player.appliedLoopMode, LoopMode.all);
    });

    test('a hung native load after a timed-out warm leaves the old deck '
        'audible and unpinned', () async {
      await setUpHandler(
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 300),
          load: Duration(milliseconds: 300),
          reset: Duration(milliseconds: 100),
          control: Duration(milliseconds: 100),
        ),
        hungLoadSongs: {'song-3'},
      );
      silent.add('song-3');
      await handler.playFromIndex(3);
      await until(
        () => !handler.snapshot.isLoading,
        reason: 'the navigation settles',
      );
      await settleQueue(handler);
      expect(warmEnd('song-3')['outcome'], 'timeout');
      expect(handler.debugActivePlayer.volume, greaterThan(0));
      expect(handler.debugActivePlayer.loopMode, isNot(LoopMode.one));
    });

    test('a user volume change during the warm stays silent and lands after '
        'the load', () async {
      await setUpHandler();
      final navigation = await navigateGated(3);
      await handler.setVolume(0.5);
      expect(player.volume, 0);
      await release('song-3', navigation);
      expect(player.volume, 0.5);
    });

    test('ducking begin and end during the warm stay silent', () async {
      await setUpHandler();
      final session = TestAudioSession();
      handler.debugWireAudioSession(session);
      final navigation = await navigateGated(3);
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await pumpEventQueue();
      expect(player.volume, 0);
      session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.duck),
      );
      await pumpEventQueue();
      expect(player.volume, 0);
      await release('song-3', navigation);
      expect(player.volume, 1.0);
    });

    test('a ReplayGain setting change during the warm stays silent and the '
        'target plays at its gain', () async {
      await setUpHandler(replayGainInPipeline: false);
      final navigation = await navigateGated(3);
      replayGainMode = 'track';
      await handler.applyRuntimeSettings();
      await pumpEventQueue();
      expect(player.volume, 0);
      await release('song-3', navigation);
      expect(player.volume, closeTo(0.501, 0.01));
    });

    test(
      'superseding a cold warm with a local song ends at full volume',
      () async {
        await setUpHandler(localIds: {'song-1'});
        final first = await navigateGated(3);
        expect(player.volume, 0);
        await handler.playFromIndex(1);
        await settleQueue(handler);
        await first.$1;
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(player.volume, 1.0);
        expect(player.appliedLoopMode, LoopMode.off);
      },
    );

    test('a second cold navigation inherits the mute: silent throughout, '
        'restored on load', () async {
      await setUpHandler();
      final first = await navigateGated(3);
      final second = await navigateGated(4);
      await pumpEventQueue();
      expect(player.appliedVolumes.skipWhile((v) => v != 0), everyElement(0));
      expect(player.volume, 0);
      await release('song-4', second);
      await first.$1;
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.off);
    });

    test('stop during the warm restores the volume, so a later play is '
        'audible', () async {
      await setUpHandler();
      final navigation = await navigateGated(3);
      await handler.stop();
      await pumpEventQueue();
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.off);
      gates['song-3']!.complete();
      await navigation.$1;
      await handler.play();
      await settleQueue(handler);
      expect(player.volume, 1.0);
    });

    test('pause during the warm keeps the mute and play resumes into the '
        'target', () async {
      await setUpHandler();
      final navigation = await navigateGated(3);
      await handler.pause();
      await pumpEventQueue();
      expect(player.volume, 0);
      await handler.play();
      expect(player.volume, 0);
      await release('song-3', navigation);
      expect(handler.snapshot.currentSongId, 'song-3');
      expect(player.volume, 1.0);
      expect(player.playing, isTrue);
    });

    test('no crossfade starts on the muted old deck during the warm', () async {
      await setUpHandler(crossfade: true);
      final navigation = await navigateGated(3);
      player.simulatedPosition =
          const Duration(minutes: 3) - const Duration(seconds: 8);
      handler.debugCheckCrossfadeTrigger(player.position);
      await pumpEventQueue();
      expect(fade(handler)['active'], isFalse);
      expect(player.volume, 0);
      expect(
        (handler.debugInactiveDeck! as ControllableAudioPlayer).playing,
        isFalse,
      );
      await release('song-3', navigation);
    });

    test(
      'a cold navigation started mid-crossfade silences both decks',
      () async {
        await setUpHandler(
          crossfade: true,
          cacheSongs: true,
          uncached: {'song-3'},
          localIds: {
            for (final id in ids)
              if (id != 'song-3') id,
          },
        );
        final incoming = handler.debugInactiveDeck! as ControllableAudioPlayer;
        player.simulatedPosition =
            const Duration(minutes: 3) - const Duration(seconds: 4);
        handler.debugCheckCrossfadeTrigger(player.position);
        await until(
          () => fade(handler)['active'] == true,
          reason: 'crossfade running',
        );
        final navigation = await navigateGated(3);
        await pumpEventQueue();
        expect(fade(handler)['active'], isFalse);
        expect(player.volume, 0);
        expect(incoming.volume, 0);
        await release('song-3', navigation);
      },
    );
  });

  group('the mute starts when the navigation is issued', () {
    test('a cold navigation queued behind a slow lane op mutes before the '
        'lane starts', () async {
      await setUpHandler(localIds: {'song-1'});
      final hold = Completer<void>();
      player
        ..seekGate = hold
        ..seekEntered = Completer<void>();
      final slow = handler.playFromIndex(1);
      await player.seekEntered!.future;
      gates['song-3'] = Completer<void>();
      final navigation = handler.playFromIndex(3);
      await pumpEventQueue();
      expect(requests.where((r) => r == 'song-3'), isEmpty);
      expect(handler.snapshot.currentSongId, 'song-3');
      expect(player.volume, 0);
      expect(player.appliedLoopMode, LoopMode.one);
      hold.complete();
      await until(
        () => requests.contains('song-3'),
        reason: 'warm-up request for song-3',
      );
      expect(player.volume, 0);
      gates['song-3']!.complete();
      await Future.wait([slow, navigation]);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-3');
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.off);
    });

    // Songs 2-4 are in the player, songs 0-1 are in the deferred head: a
    // logical index and the player's row differ by two.
    const headed = NavisQueueWindow(
      deferThreshold: 4,
      ahead: 1,
      behind: 1,
      lowWater: 0,
      page: 2,
      nearJump: 1,
    );

    test('with songs released from the front, the early mute reads the '
        "player's row of the target", () async {
      await setUpHandler(
        localIds: {'song-3'},
        queueWindow: headed,
        startIndex: 3,
      );
      expect(handler.collectPlaybackDiagnostics()['deferredHeadLength'], 2);
      final hold = Completer<void>();
      player
        ..seekGate = hold
        ..seekEntered = Completer<void>();
      final slow = handler.playFromIndex(3);
      await player.seekEntered!.future;
      gates['song-4'] = Completer<void>();
      final navigation = handler.playFromIndex(4);
      await pumpEventQueue();
      expect(requests.where((r) => r == 'song-4'), isEmpty);
      expect(player.volume, 0);
      hold.complete();
      await until(
        () => requests.contains('song-4'),
        reason: 'warm-up request for song-2',
      );
      gates['song-4']!.complete();
      await Future.wait([slow, navigation]);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-4');
      expect(player.volume, 1.0);
    });

    test('a navigation to a local song never mutes', () async {
      await setUpHandler(localIds: {'song-1'});
      final hold = Completer<void>();
      player
        ..seekGate = hold
        ..seekEntered = Completer<void>();
      final navigation = handler.playFromIndex(1);
      await player.seekEntered!.future;
      expect(player.appliedVolumes, everyElement(isNot(0)));
      expect(player.volume, 1.0);
      hold.complete();
      await navigation;
      expect(player.appliedVolumes, everyElement(isNot(0)));
    });

    test('a local navigation superseding a queued cold one restores the '
        'volume on its load', () async {
      await setUpHandler(localIds: {'song-1', 'song-2'});
      final hold = Completer<void>();
      player
        ..seekGate = hold
        ..seekEntered = Completer<void>();
      final slow = handler.playFromIndex(2);
      await player.seekEntered!.future;
      gates['song-3'] = Completer<void>();
      final cold = handler.playFromIndex(3);
      await pumpEventQueue();
      expect(player.volume, 0);
      final local = handler.playFromIndex(1);
      hold.complete();
      await Future.wait([slow, cold, local]);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, LoopMode.off);
    });
  });

  group('the warm pin and the anomaly detector', () {
    Future<List<Object?>> wrapAfter({required bool warm}) async {
      await setUpHandler(positionStreams: true);
      await handler.play();
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      (Future<void>,)? navigation;
      if (warm) navigation = await navigateGated(3);
      // The navigation's own position moves are explained for a while.
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      player.simulatedPosition = const Duration(seconds: 175);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      player.simulatedPosition = const Duration(milliseconds: 500);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      final found =
          handler.collectPlaybackDiagnostics()['anomalies']! as List<Object?>;
      if (navigation != null) await release('song-3', navigation);
      return found;
    }

    test('the old song wrapping under the pin is no anomaly', () async {
      expect(await wrapAfter(warm: true), isEmpty);
    });

    test('the same wrap outside a warm is still recorded', () async {
      expect(await wrapAfter(warm: false), hasLength(1));
    });
  });

  group('radio and disposal during a navigation warm', () {
    test('radio started during the warm ends it: unmuted, unpinned', () async {
      await setUpHandler();
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      final navigation = await navigateGated(3);
      expect(player.volume, 0);
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example/live',
      );
      await pumpEventQueue();
      expect(player.volume, 1.0);
      expect(player.appliedLoopMode, isNot(LoopMode.one));
      gates['song-3']!.complete();
      await navigation.$1;
      await pumpEventQueue();
      expect(player.volume, 1.0);
    });

    test('disposeHandler during the warm closes the connection and leaves '
        'no timer', () async {
      await setUpHandler();
      final navigation = await navigateGated(3);
      await handler.disposeHandler();
      await until(() => closed.contains('song-3'), reason: 'socket closed');
      expect(handler.debugRemoteSettlingCount, 0);
      gates['song-3']!.complete();
      await navigation.$1.catchError((Object _) {});
    });
  });

  group('the old song reaches its end during the wait', () {
    void expectPinned(String reason) {
      expect(player.index, isNotNull, reason: reason);
      expect(player.state, isNot(ProcessingState.completed), reason: reason);
      expect(handler.snapshot.isLoading, isTrue, reason: reason);
      expect(handler.playbackState.value.playing, isTrue, reason: reason);
      expect(player.volume, 0, reason: reason);
    }

    test('old next == target: no advance, no unmute', () async {
      await setUpHandler();
      final navigation = await navigateGated(1);
      player.finishCurrentTrack();
      await pumpEventQueue();
      expect(player.index, 0);
      expectPinned('old next is the target');
      await release('song-1', navigation);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.volume, 1.0);
    });

    test('old song last in the queue: no queue finish', () async {
      await setUpHandler();
      await handler.playFromIndex(5);
      await settleQueue(handler);
      final navigation = await navigateGated(2);
      player.finishCurrentTrack();
      await pumpEventQueue();
      expect(player.index, 5);
      expectPinned('old song is last');
      await release('song-2', navigation);
      expect(handler.snapshot.currentSongId, 'song-2');
      expect(handler.playbackState.value.playing, isTrue);
    });

    test(
      'old next is another cold remote song: no advance, no recovery',
      () async {
        await setUpHandler();
        final navigation = await navigateGated(3);
        player.finishCurrentTrack();
        await pumpEventQueue();
        expect(player.index, 0);
        expectPinned('old next is another cold song');
        expect(
          trace.entries.where((e) => '${e['kind']}'.contains('stall')),
          isEmpty,
        );
        await release('song-3', navigation);
        expect(handler.snapshot.currentSongId, 'song-3');
      },
    );
  });

  group('next-song prefetch', () {
    int count(String id) => requests.where((r) => r == id).length;
    Future<void> quiet() =>
        Future<void>.delayed(const Duration(milliseconds: 500));
    Future<void> prefetchAnswered(String id) => until(
      () => records('remoteWarm').any(
        (e) =>
            e['phase'] == 'end' &&
            e['songId'] == id &&
            e['trigger'] == 'prefetch',
      ),
      reason: 'prefetch of $id ended',
    );

    test('the next cold remote song gets one Range 0-1 GET, not one per '
        'position tick', () async {
      await setUpHandler(prefetch: true);
      await prefetchAnswered('song-1');
      await quiet();
      expect(count('song-1'), 1);
      expect(count('song-2'), 0);
      final starts = records('remoteWarm')
          .where((e) => e['phase'] == 'start' && e['songId'] == 'song-1');
      expect(starts.map((e) => e['trigger']), ['prefetch']);
    });

    test(
      'navigating to the song whose prefetch is in flight joins it',
      () async {
        await setUpHandler(prefetch: true, gated: {'song-1'});
        await until(() => count('song-1') == 1, reason: 'prefetch request');
        final navigation = handler.playFromIndex(1);
        await quiet();
        expect(handler.snapshot.isLoading, isTrue);
        expect(player.volume, 0);
        gates['song-1']!.complete();
        await navigation;
        await settleQueue(handler);
        expect(count('song-1'), 1);
        final join = records('remoteWarm')
            .singleWhere((e) => e['phase'] == 'join');
        expect(join['songId'], 'song-1');
        expect(join['trigger'], 'navigate');
        expect(join['startedBy'], 'prefetch');
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(player.volume, 1.0);
      },
    );

    test(
      'navigating to an answered prefetched song waits at most one poll',
      () async {
        await setUpHandler(prefetch: true);
        await prefetchAnswered('song-1');
        final started = DateTime.now();
        await handler.playFromIndex(1);
        expect(
          DateTime.now().difference(started).inMilliseconds,
          lessThan(400),
        );
        await settleQueue(handler);
        final join = records(
          'remoteWarm',
        ).singleWhere((e) => e['phase'] == 'join' && e['songId'] == 'song-1');
        expect(join['trigger'], 'navigate');
        expect(join['outcome'], 'answered');
        expect(count('song-1'), 1, reason: 'no second request for the song');
        expect(player.volume, 1.0);
      },
    );

    test('a queue edit that changes the next song leaves the in-flight '
        'prefetch open; the new next song starts after it ends', () async {
      await setUpHandler(prefetch: true, gated: {'song-1'});
      await until(() => count('song-1') == 1, reason: 'prefetch request');
      await handler.removeQueueItemAt(1);
      await settleQueue(handler);
      await quiet();
      expect(closed, isNot(contains('song-1')));
      expect(count('song-2'), 0);
      gates['song-1']!.complete();
      await until(() => count('song-2') == 1, reason: 'next prefetch');
      expect(count('song-1'), 1);
    });

    test('no prefetch starts while paused, gated off or navigating', () async {
      await setUpHandler(prefetch: true);
      await prefetchAnswered('song-1');
      await handler.pause();
      await handler.removeQueueItemAt(1);
      await settleQueue(handler);
      await quiet();
      expect(count('song-2'), 0, reason: 'paused');
      prefetchAllowed = false;
      await handler.play();
      await quiet();
      expect(count('song-2'), 0, reason: 'setting off');
      prefetchAllowed = true;
      gates['song-3'] = Completer<void>();
      final navigation = handler.playFromIndex(2);
      await until(() => handler.snapshot.isLoading, reason: 'loading');
      expect(count('song-4'), 0, reason: 'navigation pending');
      gates['song-3']!.complete();
      await navigation;
      await settleQueue(handler);
      await until(() => count('song-4') == 1, reason: 'prefetch after load');
    });

    test('local and downloaded next songs get no prefetch', () async {
      await setUpHandler(prefetch: true, localIds: {'song-1'});
      await quiet();
      expect(count('song-1'), 0);
      await handler.disposeHandler();
    });

    test('downloaded next songs get no prefetch', () async {
      await setUpHandler(prefetch: true, cacheSongs: true);
      await quiet();
      expect(count('song-1'), 0);
    });

    test(
      'the full download waits for the prefetch and the settle delay',
      () async {
        final previous = remoteSettleDelay;
        remoteSettleDelay = const Duration(seconds: 1);
        addTearDown(() => remoteSettleDelay = previous);
        await setUpHandler(prefetch: true, gated: {'song-1'});
        await until(() => count('song-1') == 1, reason: 'prefetch request');
        expect(handler.debugRemoteFullDownloadHeld('song-1'), isTrue);
        expect(handler.debugLockCacheWarmSongId, isNull);
        gates['song-1']!.complete();
        await prefetchAnswered('song-1');
        expect(handler.debugRemoteFullDownloadHeld('song-1'), isTrue);
        expect(handler.debugRemoteSettlingCount, 1);
        await until(
          () => !handler.debugRemoteFullDownloadHeld('song-1'),
          reason: 'settle delay over',
        );
        expect(handler.debugRemoteSettlingCount, 0);
      },
    );

    int fetched(String id) => fetches.where((r) => r == id).length;

    /// Android with a local current song, so the next cold remote song's own
    /// lock-cache source is the only thing that asks the origin for it.
    Future<void> setUpAndroid({
      bool prefetch = true,
      bool crossfade = false,
      bool positionStreams = false,
      bool Function()? readCrossfade,
      bool crossfadeAllowStreaming = true,
      bool Function()? readCrossfadeAllowStreaming,
      Set<String> localIds = const {'song-0'},
      Set<String> gated = const {'song-1'},
      Set<String>? hungLoadSongs,
      Set<String> failIds = const {},
      PlaybackSourceResolver Function(PlaybackSourceResolver)? wrapResolver,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      Future<NetworkReconciliation> Function()? reconcileNetwork,
      Duration lockCacheFailureCooldown = const Duration(seconds: 30),
      bool? ios,
    }) => setUpHandler(
      ios: ios,
      lockCacheFailureCooldown: lockCacheFailureCooldown,
      timeouts: timeouts,
      reconcileNetwork: reconcileNetwork,
      hungLoadSongs: hungLoadSongs,
      failIds: failIds,
      prefetch: prefetch,
      crossfade: crossfade,
      readCrossfade: readCrossfade,
      crossfadeAllowStreaming: crossfadeAllowStreaming,
      readCrossfadeAllowStreaming: readCrossfadeAllowStreaming,
      positionStreams: positionStreams,
      desktop: false,
      gated: gated,
      wrapResolver: wrapResolver,
      localIds: localIds,
      cacheSongs: true,
      uncached: {
        for (final id in [
          'song-1',
          'song-2',
          'song-3',
          'song-4',
          'song-5',
          'song-6',
          'song-7',
        ])
          if (!localIds.contains(id)) id,
      },
    );

    test('Android: the next cold song is fetched once, by its own lock-cache '
        'source, with no Range 0-1 warm (#653)', () async {
      await setUpAndroid();
      await until(() => fetched('song-1') == 1, reason: 'lock-cache fetch');
      expect(handler.debugLockCacheWarmSongId, 'song-1');
      expect(handler.debugRemoteFullDownloadHeld('song-1'), isFalse);
      await quiet();
      expect(count('song-1'), 0, reason: 'no separate warm request');
      expect(fetched('song-1'), 1);
      expect(
        records('remoteWarm').where((e) => e['songId'] == 'song-1'),
        isEmpty,
      );
      gates['song-1']!.complete();
      await quiet();
      expect(fetched('song-1'), 1);
    });

    test('Android: Next onto a song whose fetch is in flight joins it: one '
        'fetch, silent until the origin answers (#653)', () async {
      await setUpAndroid();
      await until(() => fetched('song-1') == 1, reason: 'lock-cache fetch');
      final navigation = handler.playFromIndex(1);
      await quiet();
      expect(handler.snapshot.isLoading, isTrue);
      expect(player.volume, 0);
      gates['song-1']!.complete();
      await navigation;
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.volume, 1.0);
      expect(fetched('song-1'), 1);
      expect(count('song-1'), 0);
      final join = records('remoteWarm')
          .singleWhere((e) => e['phase'] == 'join');
      expect(join['trigger'], 'navigate');
      expect(join['startedBy'], 'lockCache');
      expect(warmEnd('song-1')['outcome'], 'answered');
    });

    test('Android: Next onto a cold song nobody fetched starts the source '
        'fetch, not a two-byte warm (#653)', () async {
      await setUpAndroid(prefetch: false);
      await quiet();
      expect(fetched('song-1'), 0);
      final navigation = handler.playFromIndex(1);
      await until(() => fetched('song-1') == 1, reason: 'lock-cache fetch');
      await pumpEventQueue();
      expect(handler.snapshot.isLoading, isTrue);
      expect(player.volume, 0);
      gates['song-1']!.complete();
      await navigation;
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.volume, 1.0);
      expect(fetched('song-1'), 1);
      expect(count('song-1'), 0);
      final start = records('remoteWarm')
          .singleWhere((e) => e['phase'] == 'start');
      expect(start['startedBy'], 'lockCache');
    });

    test('Android: an edit while Next waits on its target keeps that fetch '
        '(#1702)', () async {
      await setUpAndroid();
      await until(() => fetched('song-1') == 1, reason: 'lock-cache fetch');
      final writer = handler.debugRegisteredLockCacheSource('song-1')!;
      final navigation = handler.playFromIndex(1);
      await until(() => handler.snapshot.isLoading, reason: 'waiting');
      final edit = handler.playNext(['song-3']);
      await quiet();
      // The edit landed while the target is still opening.
      expect(handler.queue.value.map((item) => item.id), contains('song-3'));
      expect(handler.snapshot.isLoading, isTrue);
      expect(writer.isDownloading, isTrue);
      expect(closed, isNot(contains('song-1')));
      gates['song-1']!.complete();
      await navigation;
      await edit;
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(fetched('song-1'), 1);
    });

    test('Android: a navigation superseded while waiting leaves the source '
        'fetch running (#653)', () async {
      await setUpAndroid(prefetch: false);
      final first = handler.playFromIndex(1);
      await until(() => fetched('song-1') == 1, reason: 'lock-cache fetch');
      await quiet();
      // Back to the current song: song-1 stays its next song.
      await handler.playFromIndex(0);
      await first;
      await settleQueue(handler);
      expect(warmEnd('song-1')['outcome'], 'superseded');
      expect(closed, isNot(contains('song-1')));
      expect(fetched('song-1'), 1);
      expect(count('song-1'), 0);
    });

    test('Android: a fetch the player started two songs ahead survives a '
        'track change (#653)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-3'});
      // The player's own preload of a song further ahead than the next one.
      unawaited(
        handler
            .debugRegisteredLockCacheSource('song-3')!
            .prefetch()
            .catchError((Object _) {}),
      );
      await until(() => fetched('song-3') == 1, reason: 'player fetch');
      gates['song-1'] = Completer<void>()..complete();
      await handler.playFromIndex(1);
      await settleQueue(handler);
      await quiet();
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(closed, isNot(contains('song-3')));
      expect(fetched('song-3'), 1);
    });

    test('Android: a writer left over from lock caching does not stand for a '
        'next song that streams directly now (#1702)', () async {
      late DirectOnlyResolver resolver;
      await setUpAndroid(
        wrapResolver: (base) => resolver = DirectOnlyResolver(base),
      );
      await until(() => fetched('song-1') == 1, reason: 'lock-cache fetch');
      final old = handler.debugRegisteredLockCacheSource('song-1')!;
      resolver.forceDirect = true;
      requests.clear();
      await handler.replaceQueueWithData(queueRows, startIndex: 0);
      await settleQueue(handler);
      await handler.play();
      await until(() => count('song-1') == 1, reason: 'the warm request');
      // The entry names no cache file, so the old warm is not its download.
      expect(old.isDownloading, isFalse);
    });

    /// The player's own preload of [id]: its lock-cache source fetches the
    /// origin without any navigation asking for it.
    Future<void> playerFetches(String id) async {
      unawaited(
        handler
            .debugRegisteredLockCacheSource(id)!
            .prefetch()
            .catchError((Object _) {}),
      );
      await until(() => fetched(id) == 1, reason: 'player fetch of $id');
    }

    test('navigating to a failing cold song stops at two origin hits through '
        'its writer (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {}, failIds: {'song-2'});
      await handler.playFromIndex(2);
      await settleQueue(handler);
      await quiet();
      expect(
        records('remoteWarm').where((e) => e['outcome'] == 'error'),
        isNotEmpty,
        reason: 'the warm ends in error',
      );
      // ExoPlayer's seek request and its 500 retries reach the same writer.
      // The fake player never calls request() itself, so these three stand in
      // for them. A first 500 is not remembered (a transient one must heal), so
      // the warm is hit 1 and the first request is hit 2, which starts the
      // cooldown: the later requests stay on the loopback. The origin still
      // answers 500 here (the real Octo-Fiesta failure), so the test covers
      // the 5xx rule, not just a 4xx. Recovery's direct retry is not fetched by
      // the fake player, so it is not counted.
      final writer = handler.debugRegisteredLockCacheSource('song-2')!;
      for (var i = 0; i < 3; i++) {
        await writer.request(0).then<void>((_) {}, onError: (Object _) {});
      }
      expect(fetched('song-2'), 2);
    });

    test('Android: the initial play of a cold remote song is one origin '
        'request and waits for its headers (#653)', () async {
      final release = Timer(const Duration(milliseconds: 700), () {
        gates['song-2']!.complete();
      });
      addTearDown(release.cancel);
      final watch = Stopwatch()..start();
      await setUpHandler(
        prefetch: true,
        desktop: false,
        gated: {'song-2'},
        localIds: {'song-0'},
        cacheSongs: true,
        uncached: {'song-1', 'song-2', 'song-3', 'song-4', 'song-5'},
        startIndex: 2,
      );
      expect(watch.elapsedMilliseconds, greaterThan(600));
      expect(count('song-2'), 0, reason: 'no Range 0-1 warm');
      expect(fetched('song-2'), 1);
      final start = records(
        'remoteWarm',
      ).firstWhere((e) => e['phase'] == 'start' && e['trigger'] == 'initial');
      expect(start['startedBy'], 'lockCache');
    });

    test('Android: a direct-stream reload keeps the two-byte warm and does '
        'not fetch through the unused registered source (#653)', () async {
      late DirectOnlyResolver resolver;
      await setUpAndroid(
        prefetch: false,
        gated: {},
        wrapResolver: (base) => resolver = DirectOnlyResolver(base),
      );
      expect(handler.debugRegisteredLockCacheSource('song-1'), isNotNull);
      resolver.forceDirect = true;
      requests.clear();
      fetches.clear();
      await handler.replaceQueueWithData(queueRows, startIndex: 1);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(count('song-1'), 1, reason: 'the two-byte warm');
      expect(fetched('song-1'), 0, reason: 'no whole-file fetch');
    });

    test('Android: dispose cancels a registered download still running '
        '(#653)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-3'});
      await playerFetches('song-3');
      await handler.disposeHandler();
      await until(
        () => closed.contains('song-3'),
        reason: 'origin connection of song-3 closed',
      );
    });

    test('Android: a prefetch still starting when dispose begins never '
        'reaches the origin or the cache folder (#720)', () async {
      await setUpAndroid(prefetch: false, gated: {});
      final source = handler.debugRegisteredLockCacheSource('song-3')!;
      final folder = (await source.cacheFile).parent;
      List<String> listing() =>
          folder.listSync().map((e) => e.path).toList()..sort();
      final before = listing();
      unawaited(source.prefetch().catchError((Object _) {}));
      await handler.disposeHandler();
      await quiet();
      expect(fetched('song-3'), 0);
      expect(listing(), before);
      // The player retrying after our cancel error must not restart it.
      await expectLater(source.request(), throwsA(isA<StateError>()));
      await quiet();
      expect(fetched('song-3'), 0);
      expect(listing(), before);
    });

    test(
      'Android: a writer whose close fails does not stop dispose (#720)',
      () async {
        final directory = await Directory.systemTemp.createTemp('navis-r720-');
        addTearDown(() => directory.delete(recursive: true));
        final sources = {
          for (final id in ids)
            id: id == 'song-2'
                ? ThrowingCloseSource(id, File('${directory.path}/$id.mp3'))
                : RangeCacheSource(id, File('${directory.path}/$id.mp3')),
        };
        await setUpAndroid(
          prefetch: false,
          gated: {},
          wrapResolver: (base) => RangeCacheResolver(base, sources),
        );
        addTearDown(() async {
          for (final source in sources.values) {
            await source.progress.close();
          }
        });
        await handler.disposeHandler().timeout(const Duration(seconds: 10));
        expect(player.disposed, isTrue);
        // The cached future resolves for a later caller too.
        await handler.disposeHandler();
      },
    );

    test('Android: a queue load whose source resolves after dispose began '
        'closes it instead of handing it to the player (#720)', () async {
      final directory = await Directory.systemTemp.createTemp('navis-r720-');
      addTearDown(() => directory.delete(recursive: true));
      final sources = {
        for (final id in ids)
          id: RangeCacheSource(id, File('${directory.path}/$id.mp3')),
      };
      late HeldRangeResolver resolver;
      await setUpAndroid(
        prefetch: false,
        gated: {},
        wrapResolver: (base) => resolver = HeldRangeResolver(base, sources),
      );
      addTearDown(() async {
        for (final source in sources.values) {
          await source.progress.close();
        }
      });
      // The start song's new source resolves only after dispose began.
      final late = ClosedProbeSource(
        'song-1',
        File('${directory.path}/song-1-late.mp3'),
      );
      sources['song-1'] = late;
      resolver
        ..blockedSongId = 'song-1'
        ..entered = Completer<void>()
        ..release = Completer<void>();
      final load = handler
          .replaceQueueWithData(queueRows, startIndex: 1)
          .catchError((Object _) {});
      await resolver.entered!.future;
      final disposed = handler.disposeHandler();
      resolver.release!.complete();
      await disposed;
      await load;
      await late.progress.close();
      expect(late.closeCalled, isTrue);
    });

    // Regression guard: it passed before the dispose guards too (the warm
    // chain already stopped on a disposed handler).
    test('Android: a download finishing as dispose begins starts no next-song '
        'warm (#720)', () async {
      await setUpAndroid();
      await until(() => fetched('song-1') == 1, reason: 'lock-cache fetch');
      gates['song-1']!.complete();
      await handler.disposeHandler();
      await quiet();
      expect(fetched('song-2'), 0);
    });

    test('Android: re-publishing the old current song during a far '
        'navigation keeps the target fetch (#653)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-5'});
      final navigation = handler.playFromIndex(5);
      await until(() => fetched('song-5') == 1, reason: 'target fetch');
      await pumpEventQueue();
      // The player reports its index again and the like state re-publishes
      // the current item, as on any state change during the wait.
      player.emitIndexAgain();
      await handler.toggleLike();
      await quiet();
      expect(closed, isNot(contains('song-5')));
      gates['song-5']!.complete();
      await navigation;
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-5');
      expect(fetched('song-5'), 1);
    });

    test('Android: Repeat All keeps the downloads wrapped past the end '
        '(#653)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      await playerFetches('song-1');
      await handler.playFromIndex(4);
      await settleQueue(handler);
      await quiet();
      expect(handler.snapshot.currentSongId, 'song-4');
      expect(closed, isNot(contains('song-1')));
      expect(fetched('song-1'), 1);
    });

    test('Android: user Repeat One keeps only the current song download '
        '(#653)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-3'});
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      await playerFetches('song-3');
      await handler.playFromIndex(1);
      await settleQueue(handler);
      await until(
        () => closed.contains('song-3'),
        reason: 'song-3 download cancelled',
      );
    });

    test('Android: a source whose fetch outlasts the wait times out without '
        'a second request (#653)', () async {
      await setUpHandler(
        prefetch: false,
        desktop: false,
        gated: {'song-1'},
        localIds: {'song-0'},
        cacheSongs: true,
        uncached: {'song-1', 'song-2', 'song-3', 'song-4', 'song-5'},
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 300),
        ),
      );
      await handler.playFromIndex(1);
      await settleQueue(handler);
      expect(warmEnd('song-1')['outcome'], 'timeout');
      expect(fetched('song-1'), 1);
      expect(count('song-1'), 0);
    });

    test('an errored prefetch does not wait the settle delay', () async {
      await setUpHandler(prefetch: true, failIds: {'song-1'});
      await prefetchAnswered('song-1');
      await until(
        () => !handler.debugRemoteFullDownloadHeld('song-1'),
        cap: const Duration(seconds: 2),
        reason: 'no settle wait after an error',
      );
      await quiet();
      expect(count('song-1'), 1, reason: 'one attempt per song');
    });

    test('a timed-out prefetch holds the full download and the navigation '
        'sends no second request', () async {
      final previous = remoteSettleDelay;
      remoteSettleDelay = const Duration(seconds: 30);
      addTearDown(() => remoteSettleDelay = previous);
      await setUpHandler(
        prefetch: true,
        gated: {'song-1'},
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 300),
        ),
      );
      await prefetchAnswered('song-1');
      expect(warmEnd('song-1')['outcome'], 'timeout');
      expect(handler.debugRemoteFullDownloadHeld('song-1'), isTrue);
      expect(handler.debugRemoteSettlingCount, 1);
      await handler.playFromIndex(1);
      await settleQueue(handler);
      expect(count('song-1'), 1, reason: 'no parallel request');
    });

    test(
      'disposeHandler closes the prefetch connection and settle timers',
      () async {
        await setUpHandler(prefetch: true, gated: {'song-1'});
        await until(() => count('song-1') == 1, reason: 'prefetch request');
        await handler.disposeHandler();
        await until(() => closed.contains('song-1'), reason: 'socket closed');
        expect(handler.debugRemoteSettlingCount, 0);
      },
    );

    test('no prefetch starts in radio mode', () async {
      await setUpHandler(prefetch: true);
      await prefetchAnswered('song-1');
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example/live',
      );
      await handler.removeQueueItemAt(1);
      await pumpEventQueue();
      await quiet();
      expect(count('song-2'), 0);
    });

    test('desktop: no warm request, the next song\'s sidecar download '
        'starts at once (#681)', () async {
      final sidecar = BridgeSidecar();
      await setUpHandler(
        prefetch: true,
        desktop: true,
        sidecarStreams: true,
        sidecar: sidecar,
      );
      expect(sidecar.song, 'song-0');
      await sidecar.finish();
      // The fake clears `song` after the completion callback, which already
      // started the next download: two starts, no settle delay in between.
      await until(
        () => sidecar.starts == 2,
        reason: 'download of the next song, not held',
      );
      await quiet();
      expect(requests, isEmpty);
      expect(
        records('remoteWarm').where((e) => e['trigger'] == 'prefetch'),
        isEmpty,
      );
    });

    // #653 crossfade: after a swap the active deck must keep the lock-cache
    // followers, so navigation warms join the one writer's download. The fake
    // player cannot show just_audio's removal-time range-fetch cancel (the
    // vendored retain flag and the real-player tests cover it).
    Future<ControllableAudioPlayer> swap() async {
      final deck = handler.debugInactiveDeck! as ControllableAudioPlayer;
      await handler.debugStartCrossfade();
      await until(() => deck.playing, reason: 'incoming deck started');
      await handler.debugCompleteCrossfade();
      await settleQueue(handler);
      expect(handler.debugActivePlayer, same(deck));
      return deck;
    }

    // ignore: experimental_member_use, reason: as above.
    LockCachingAudioSource? writerOf(AudioSource? source) => switch (source) {
      // ignore: experimental_member_use, reason: as above.
      final LockCachingAudioSource writer => writer,
      LockCacheFollowerSource(:final leader) => leader,
      _ => null,
    };

    /// At most one writer per song across both decks, and every follower
    /// reads that writer, which is the song its row plays.
    void expectOneWriterPerSong() {
      // ignore: experimental_member_use, reason: as above.
      final writers = <String, Set<LockCachingAudioSource>>{};
      for (final deck in [
        handler.debugActivePlayer,
        handler.debugInactiveDeck!,
      ]) {
        for (final source in deck.sequence) {
          final writer = writerOf(source);
          if (writer == null) continue;
          final id = writer.uri.queryParameters['id']!;
          expect(navisNativeSourceSongId(source), id, reason: 'row of $id');
          (writers[id] ??= Set.identity()).add(writer);
        }
      }
      for (final entry in writers.entries) {
        expect(entry.value, hasLength(1), reason: 'writers of ${entry.key}');
      }
    }

    void expectLockCacheStart(String id) {
      expect(count(id), 0, reason: 'no Range 0-1 warm');
      expect(fetched(id), 1, reason: 'one origin fetch');
      final start = records('remoteWarm').lastWhere(
        (e) =>
            e['songId'] == id &&
            (e['phase'] == 'start' || e['phase'] == 'join'),
      );
      expect(start['startedBy'], 'lockCache');
    }

    // #670 Phase B: a stall (or player error) on a cold lock-cached song whose
    // origin has not answered joins the writer's fetch instead of rebuilding
    // the song as a direct stream (a second origin request).
    String? currentKind() =>
        handler.mediaItem.value?.extras?['sourceKind'] as String?;

    List<Map<String, Object?>> decisions(String decision) => [
      for (final e in records('recovery'))
        if (e['decision'] == decision) e,
    ];

    /// A natural advance onto the cold song-1 (no load warm), the player
    /// buffering and the writer's fetch held at the origin, as ExoPlayer's
    /// request would hold it (the fake player never calls request itself).
    // ignore: experimental_member_use, reason: as above.
    Future<LockCachingAudioSource> coldAdvance({bool whole = false}) async {
      if (!whole) trickle['song-1'] = Completer<void>();
      final writer = handler.debugRegisteredLockCacheSource('song-1')!;
      player.simulateProgress = false;
      player.finishCurrentTrack(endPosition: Duration.zero);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(currentKind(), 'lockCachedStream');
      player
        ..simulatedPosition = Duration.zero
        ..state = ProcessingState.buffering;
      unawaited(writer.request(0).then<void>((_) {}, onError: (Object _) {}));
      await until(() => fetched('song-1') == 1, reason: 'writer fetch');
      return writer;
    }

    Future<void> joined() => until(
      () => decisions('joinColdWriter').isNotEmpty,
      reason: 'recovery joined the writer',
    );

    AudioSource? rowOf(String id) => [
      for (final s in handler.debugActivePlayer.sequence)
        if (navisNativeSourceSongId(s) == id) s,
    ].firstOrNull;

    test('a stall while the origin has not answered joins the writer, no '
        'second request (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      final writer = await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      await quiet();
      expect(fetched('song-1'), 1);
      expect(currentKind(), 'lockCachedStream');
      expect(decisions('recoverRemoteSong'), hasLength(1));
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(fetched('song-1'), 1);
      expect(count('song-1'), 0);
      expect(currentKind(), 'lockCachedStream');
      expect(writerOf(rowOf('song-1')), same(writer));
      expect(decisions('skipPastFailedSong'), isEmpty);
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    // #670 Phase C2: an answered join rebuilds only when the player is idle.
    test('an answered join on a player that is still loading does not '
        'rebuild (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      final writer = await coldAdvance();
      player.state = ProcessingState.loading;
      final before = rowOf('song-1');
      final loads = player.setAudioSourcesCounts.length;
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      gates['song-1']!.complete();
      // After the join's 100 ms poll sees the answer: the check that follows
      // finds the player still loading.
      Timer(const Duration(milliseconds: 250), () {
        player.state = ProcessingState.ready;
      });
      await recovery;
      await settleQueue(handler);
      expect(player.setAudioSourcesCounts, hasLength(loads));
      expect(rowOf('song-1'), same(before));
      expect(writerOf(rowOf('song-1')), same(writer));
      expect(fetched('song-1'), 1);
      expect(decisions('skipPastFailedSong'), isEmpty);
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('a join answered while the player stays loading is not repeated: '
        'the next stall gets the direct-stream retry (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      // A real stall: the fake player must not recover by itself on a slow
      // machine (that is the "plays again" path, not a second stall).
      player.simulateProgress = false;
      player.state = ProcessingState.loading;
      final loads = player.setAudioSourcesCounts.length;
      final first = handler.debugRecoverCurrentSong();
      await joined();
      gates['song-1']!.complete();
      await first;
      await settleQueue(handler);
      expect(player.setAudioSourcesCounts, hasLength(loads));
      player.state = ProcessingState.loading;
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('joinColdWriter'), hasLength(1));
      expect(decisions('skipPastFailedSong'), isEmpty);
      expect(currentKind(), 'directStream');
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('an answered join on a player that went idle rebuilds once '
        '(#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      final writer = await coldAdvance();
      final loads = player.setAudioSourcesCounts.length;
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      player.state = ProcessingState.idle;
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(player.setAudioSourcesCounts, hasLength(loads + 1));
      expect(currentKind(), 'lockCachedStream');
      expect(writerOf(rowOf('song-1')), same(writer));
      expect(fetched('song-1'), 1);
    });

    // #670 Phase C3: a loading player is silent; pausing it waits for the load.
    test(
      'a queue rebuild on a loading player does not pause it (#670)',
      () async {
        await setUpAndroid(prefetch: false, gated: {'song-1'});
        await coldAdvance();
        player.state = ProcessingState.loading;
        player.pauseGate = Completer<void>();
        addTearDown(() {
          if (!(player.pauseGate?.isCompleted ?? true)) {
            player.pauseGate!.complete();
          }
        });
        await handler.replaceQueueWithData(
          queueRows,
          startIndex: 2,
          expandMatchFlows: false,
        );
        await settleQueue(handler);
        expect(decisions('playerOperationTimedOut'), isEmpty);
        expect(player.pauseGate, isNotNull, reason: 'pause was never called');
      },
    );

    test('iOS: a stall while the origin has not answered joins the writer '
        '(#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'}, ios: true);
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      expect(fetched('song-1'), 1);
      expect(decisions('joinColdWriter'), isNotEmpty);
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(fetched('song-1'), 1);
      expect(decisions('skipPastFailedSong'), isEmpty);
    });

    test('a cold writer whose fetch errors still gets the direct-stream '
        'retry (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      failing.add('song-1');
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(
        records('remoteWarm').singleWhere(
          (e) => e['phase'] == 'end' && e['trigger'] == 'recovery',
        )['outcome'],
        'error',
      );
      expect(currentKind(), 'directStream');
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('a cold writer that outlasts the wait still gets the direct-stream '
        'retry (#670)', () async {
      await setUpAndroid(
        prefetch: false,
        gated: {'song-1'},
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 300),
        ),
      );
      await coldAdvance();
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(warmEnd('song-1')['outcome'], 'timeout');
      expect(currentKind(), 'directStream');
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('a stall at a non-zero position keeps the direct-stream rebuild '
        '(#670)', () async {
      await setUpAndroid(
        prefetch: false,
        gated: {'song-1'},
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 300),
        ),
      );
      await coldAdvance();
      player.simulatedPosition = const Duration(seconds: 30);
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('joinColdWriter'), isEmpty);
      expect(currentKind(), 'directStream');
    });

    test('a writer that already answered is not joined (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {});
      final writer = await coldAdvance();
      await until(() => !writer.isDownloading, reason: 'download done');
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('joinColdWriter'), isEmpty);
    });

    test('a player error during the join does not start a second recovery '
        '(#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      player.playbackEvents.addError(StateError('Source error'));
      await pumpEventQueue(times: 20);
      expect(decisions('recoverRemoteSong'), hasLength(1));
      expect(fetched('song-1'), 1);
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(decisions('recoverRemoteSong'), hasLength(1));
      expect(fetched('song-1'), 1);
    });

    test('the player becoming ready during the join leaves the song alone '
        '(#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final before = rowOf('song-1');
      final loads = player.setAudioSourcesCounts.length;
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      player.state = ProcessingState.ready;
      player.playbackEvents.add(player.playbackEvent);
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(rowOf('song-1'), same(before));
      expect(player.setAudioSourcesCounts, hasLength(loads));
      expect(currentKind(), 'lockCachedStream');
      expect(fetched('song-1'), 1);
    });

    test('a seek during the join is applied once, at a non-zero position the '
        'rebuild is a direct stream (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      unawaited(handler.seek(const Duration(seconds: 5)));
      await pumpEventQueue(times: 20);
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(decisions('recoverRemoteSong'), hasLength(1));
      expect(currentKind(), 'directStream');
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(fetched('song-1'), 1);
      expect(player.seekCalls, lessThanOrEqualTo(1));
      expect(player.position, const Duration(seconds: 5));
    });

    test('an answered join that stalls again gets the direct-stream retry, '
        'not a skip (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final first = handler.debugRecoverCurrentSong();
      await joined();
      gates['song-1']!.complete();
      await first;
      await settleQueue(handler);
      expect(currentKind(), 'lockCachedStream');
      player.state = ProcessingState.buffering;
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('joinColdWriter'), hasLength(1));
      expect(decisions('skipPastFailedSong'), isEmpty);
      expect(currentKind(), isNot('lockCachedStream'));
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(fetched('song-1'), 1);
    });

    test('losing the network during the join keeps the song and schedules '
        'the network retry (#670)', () async {
      var online = true;
      await setUpAndroid(
        prefetch: false,
        gated: {'song-1'},
        reconcileNetwork: () async =>
            (connected: online, serverReachable: online),
      );
      await coldAdvance();
      final loads = player.setAudioSourcesCounts.length;
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      online = false;
      failing.add('song-1');
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(currentKind(), 'lockCachedStream');
      expect(player.setAudioSourcesCounts, hasLength(loads));
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('a recovery after the writer died is not joined (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {}, failIds: {'song-1'});
      final writer = handler.debugRegisteredLockCacheSource('song-1')!;
      for (var i = 0; i < 2; i++) {
        await writer.request(0).then<void>((_) {}, onError: (Object _) {});
      }
      expect(fetched('song-1'), 2);
      expect(writer.isDownloading, isFalse);
      player.simulateProgress = false;
      player.finishCurrentTrack(endPosition: Duration.zero);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(currentKind(), 'lockCachedStream');
      player
        ..simulatedPosition = Duration.zero
        ..state = ProcessingState.buffering;
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('recoverRemoteSong'), isNotEmpty);
      expect(decisions('joinColdWriter'), isEmpty);
      expect(fetched('song-1'), 2, reason: 'the cooldown stays on loopback');
    });

    // #670 Phase C1: a song whose writer is in failure cooldown is skipped,
    // never retried as a direct stream (ExoPlayer would hit the origin again).
    // ignore: experimental_member_use, reason: as above.
    Future<LockCachingAudioSource> cooledAdvance() async {
      final writer = handler.debugRegisteredLockCacheSource('song-1')!;
      for (var i = 0; i < 2; i++) {
        await writer.request(0).then<void>((_) {}, onError: (Object _) {});
      }
      expect(fetched('song-1'), 2);
      player.simulateProgress = false;
      player.finishCurrentTrack(endPosition: Duration.zero);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(currentKind(), 'lockCachedStream');
      player
        ..simulatedPosition = Duration.zero
        ..state = ProcessingState.buffering;
      return writer;
    }

    test('a failed song whose writer is in cooldown is skipped, no '
        'direct-stream retry (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {}, failIds: {'song-1'});
      final writer = await cooledAdvance();
      expect(writer.inFailureCooldown, isTrue);
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('skipInCooldown'), hasLength(1));
      expect(decisions('skipPastFailedSong'), hasLength(1));
      expect(
        records('sourceResolved').where(
          (e) => e['songId'] == 'song-1' && e['sourceKind'] == 'directStream',
        ),
        isEmpty,
      );
      expect(fetched('song-1'), 2);
      expect(handler.snapshot.currentSongId, 'song-2');
    });

    test('a failed song whose cooldown expired still gets the direct-stream '
        'retry (#670)', () async {
      await setUpAndroid(
        prefetch: false,
        gated: {},
        failIds: {'song-1'},
        lockCacheFailureCooldown: const Duration(milliseconds: 200),
      );
      final writer = await cooledAdvance();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(writer.inFailureCooldown, isFalse);
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('skipInCooldown'), isEmpty);
      expect(currentKind(), 'directStream');
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('the stall watchdog does not re-arm during the join (#670)', () async {
      await setUpAndroid(
        prefetch: false,
        gated: {'song-1'},
        timeouts: const NavisPlaybackTimeouts(
          remoteStall: Duration(milliseconds: 200),
        ),
      );
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      for (var i = 0; i < 6; i++) {
        player.playbackEvents.add(player.playbackEvent);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(decisions('stallWatchdogFired'), hasLength(lessThanOrEqualTo(1)));
      final fired = decisions('stallWatchdogFired').length;
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(fired, 0, reason: 'the join absorbed the stall');
    });

    test('a writer that answered without a body is joined once: the next '
        'stall gets the direct-stream retry, no join loop (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      headOnly.add('song-1');
      trickle['song-1'] = Completer<void>();
      final writer = await coldAdvance(whole: true);
      final first = handler.debugRecoverCurrentSong();
      await joined();
      gates['song-1']!.complete();
      await first;
      await settleQueue(handler);
      expect(writer.downloadedBytes, 0);
      expect(writer.isDownloading, isTrue);
      expect(currentKind(), 'lockCachedStream');
      player.state = ProcessingState.buffering;
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('joinColdWriter'), hasLength(1));
      expect(decisions('skipPastFailedSong'), isEmpty);
      expect(currentKind(), 'directStream');
      expect(fetched('song-1'), 1);
    });

    test(
      'a writer that is downloading with bytes is not joined (#670)',
      () async {
        await setUpAndroid(prefetch: false, gated: {'song-1'});
        final writer = await coldAdvance();
        gates['song-1']!.complete();
        await until(() => writer.downloadedBytes > 0, reason: 'first bytes');
        expect(writer.isDownloading, isTrue);
        await handler.debugRecoverCurrentSong();
        await settleQueue(handler);
        expect(decisions('joinColdWriter'), isEmpty);
        expect(currentKind(), 'directStream');
      },
    );

    test('a current row of another song is not joined (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1', 'song-2'});
      await coldAdvance();
      // Song-2's writer is cold and downloading too, and its row is the one
      // the player reports as current while the handler recovers song-1.
      final other = handler.debugRegisteredLockCacheSource('song-2')!;
      unawaited(other.request(0).then<void>((_) {}, onError: (Object _) {}));
      await until(() => fetched('song-2') == 1, reason: 'song-2 fetch');
      final sources = player.queuedSources;
      final at = sources.indexOf(rowOf('song-1')!);
      final to = sources.indexOf(rowOf('song-2')!);
      sources.insert(at, sources.removeAt(to));
      addTearDown(() => sources.insert(to, sources.removeAt(at)));
      expect(navisNativeSourceSongId(player.sequence[at]), 'song-2');
      // Not awaited: the recovery of a scrambled player may never settle.
      unawaited(handler.debugRecoverCurrentSong());
      await quiet();
      expect(decisions('recoverRemoteSong').first['songId'], 'song-1');
      expect(decisions('joinColdWriter'), isEmpty);
    });

    test('disposing during the join rebuilds nothing and does not throw '
        '(#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final loads = player.setAudioSourcesCounts.length;
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      final disposed = handler.disposeHandler();
      gates['song-1']!.complete();
      await recovery;
      await disposed;
      expect(player.setAudioSourcesCounts, hasLength(loads));
      expect(decisions('skipPastFailedSong'), isEmpty);
    });

    test('a skip during the join ends the wait (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      await handler.skipToNext();
      await recovery.timeout(const Duration(seconds: 5));
      expect(gates['song-1']!.isCompleted, isFalse);
      expect(handler.snapshot.currentSongId, 'song-2');
    });

    test('a pause during the join ends the wait (#670)', () async {
      await setUpAndroid(prefetch: false, gated: {'song-1'});
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      await handler.pause();
      await recovery.timeout(const Duration(seconds: 5));
      expect(gates['song-1']!.isCompleted, isFalse);
      expect(
        records('remoteWarm').singleWhere(
          (e) => e['phase'] == 'end' && e['trigger'] == 'recovery',
        )['outcome'],
        'superseded',
      );
    });

    test('the stall watchdog is re-armed after a recovery that ended offline '
        '(#670)', () async {
      var probes = 0;
      var online = true;
      final slowProbe = Completer<void>();
      await setUpAndroid(
        prefetch: false,
        gated: {'song-1'},
        timeouts: const NavisPlaybackTimeouts(
          remoteStall: Duration(milliseconds: 300),
        ),
        reconcileNetwork: () async {
          // The second probe (after the failed join) is slow and offline.
          if (++probes == 2) {
            await slowProbe.future;
            online = false;
          }
          return (connected: online, serverReachable: online);
        },
      );
      addTearDown(() {
        if (!slowProbe.isCompleted) slowProbe.complete();
      });
      await coldAdvance();
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      failing.add('song-1');
      gates['song-1']!.complete();
      await until(() => probes == 2, reason: 'second probe');
      // Events during the probe find the watchdog held off.
      player.playbackEvents.add(player.playbackEvent);
      await pumpEventQueue(times: 20);
      slowProbe.complete();
      await recovery;
      // No event after the recovery: only its end can re-arm the watchdog.
      await until(
        () => decisions('stallWatchdogFired').isNotEmpty,
        reason: 'the watchdog fired after the recovery',
      );
    });

    test('after a swap the join reuses the leader on the parked deck '
        '(#670)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {'song-1'});
      await swap();
      trickle['song-1'] = Completer<void>();
      final writer = handler.debugRegisteredLockCacheSource('song-1')!;
      expect(rowOf('song-1'), isA<LockCacheFollowerSource>());
      player.simulateProgress = false;
      handler.debugActivePlayer as ControllableAudioPlayer
        ..simulatedPosition = Duration.zero
        ..state = ProcessingState.buffering;
      unawaited(writer.request(0).then<void>((_) {}, onError: (Object _) {}));
      await until(() => fetched('song-1') == 1, reason: 'writer fetch');
      final recovery = handler.debugRecoverCurrentSong();
      await joined();
      gates['song-1']!.complete();
      await recovery;
      await settleQueue(handler);
      expect(fetched('song-1'), 1);
      expect(writerOf(rowOf('song-1')), same(writer));
      expect(currentKind(), 'lockCachedStream');
    });

    test('desktop: recovery never joins a writer (#670)', () async {
      await setUpHandler(prefetch: false, desktop: true);
      player.state = ProcessingState.buffering;
      await handler.debugRecoverCurrentSong();
      await settleQueue(handler);
      expect(decisions('joinColdWriter'), isEmpty);
    });

    test('Android crossfade: Next after one swap is a lock-cache start with '
        'one fetch (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      await swap();
      expectOneWriterPerSong();
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-2');
      expectLockCacheStart('song-2');
      expectOneWriterPerSong();
    });

    test('Android crossfade: a far jump after one swap is a lock-cache '
        'start with one fetch (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      await swap();
      await handler.playFromIndex(4);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-4');
      expectLockCacheStart('song-4');
    });

    test(
      'Android crossfade: the swaps alternate decks without reloading the '
      'parked deck and the follower deck keeps the lock cache (#653)',
      () async {
        await setUpAndroid(prefetch: false, crossfade: true, gated: {});
        final first = await swap();
        expectOneWriterPerSong();
        final loadsBeforeSecond = player.setAudioSourcesCounts.length;
        await swap();
        expect(
          player.setAudioSourcesCounts,
          hasLength(loadsBeforeSecond),
          reason: 'the parked deck already matches the queue',
        );
        expectOneWriterPerSong();
        final loadsBeforeThird = first.setAudioSourcesCounts.length;
        expect(await swap(), same(first));
        expect(first.setAudioSourcesCounts, hasLength(loadsBeforeThird));
        expect(handler.snapshot.currentSongId, 'song-3');
        expectOneWriterPerSong();
        await handler.skipToNext();
        await settleQueue(handler);
        expect(handler.snapshot.currentSongId, 'song-4');
        expectLockCacheStart('song-4');
      },
    );

    // #672: the cellular (local-only) hand-over fills the incoming deck from
    // the outgoing deck's writers, never with plain direct streams.
    Future<void> setUpLocalOnly(
      Set<String> localIds, {
      bool Function()? wifi,
    }) => setUpAndroid(
      prefetch: false,
      crossfade: true,
      gated: {},
      localIds: localIds,
      crossfadeAllowStreaming: false,
      readCrossfadeAllowStreaming: wifi,
    );

    test('Android local-only crossfade: the hand-over fills the incoming deck '
        'with followers of the outgoing deck\'s writers (#672)', () async {
      await setUpLocalOnly({'song-0', 'song-1'});
      final before = handler.debugActivePlayer;
      final writers = [for (final source in before.sequence) writerOf(source)];
      await swap();
      expect(fade(handler)['activeDeckSources'], {
        'writer': 0,
        'follower': ids.length - 2,
        'copy': 0,
        'other': 2,
      });
      final parked = handler.debugInactiveDeck!;
      for (var i = 2; i < ids.length; i++) {
        final row = handler.debugActivePlayer.sequence[i];
        expect(row, isA<LockCacheFollowerSource>(), reason: ids[i]);
        expect(writerOf(row), same(writers[i]), reason: ids[i]);
        expect(writerOf(parked.sequence[i]), same(writers[i]));
        expect(writers[i]!.retainDownloadForFollowers, isTrue);
      }
      expectOneWriterPerSong();
    });

    test('Android local-only crossfade: Next after one swap is a lock-cache '
        'start with one fetch (#672)', () async {
      await setUpLocalOnly({'song-0', 'song-1'});
      await swap();
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-2');
      expectLockCacheStart('song-2');
    });

    test('Android local-only crossfade: two swaps keep one writer per song '
        '(#672)', () async {
      await setUpLocalOnly({'song-0', 'song-1', 'song-2'});
      final writers = [
        for (final source in handler.debugActivePlayer.sequence)
          writerOf(source),
      ];
      await swap();
      await swap();
      expect(handler.snapshot.currentSongId, 'song-2');
      expectOneWriterPerSong();
      for (var i = 3; i < ids.length; i++) {
        final row = handler.debugActivePlayer.sequence[i];
        expect(row, isA<LockCacheFollowerSource>(), reason: ids[i]);
        expect(writerOf(row), same(writers[i]), reason: ids[i]);
      }
    });

    test('Android crossfade: Wi-Fi after two local-only swaps still reads '
        'writers (#672)', () async {
      var wifi = false;
      await setUpLocalOnly({'song-0', 'song-1', 'song-2'}, wifi: () => wifi);
      await swap();
      await swap();
      wifi = true;
      await swap();
      final sources = fade(handler)['activeDeckSources']! as Map;
      expect(sources['copy'], 0);
      for (var i = 4; i < ids.length; i++) {
        expect(
          writerOf(handler.debugActivePlayer.sequence[i]),
          isNotNull,
          reason: ids[i],
        );
      }
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-4');
      expectLockCacheStart('song-4');
    });

    test('Android local-only crossfade: crossfade turned off after two swaps '
        'keeps Next a lock-cache start (#672)', () async {
      var crossfadeOn = true;
      await setUpAndroid(
        prefetch: false,
        crossfade: true,
        gated: {},
        localIds: {'song-0', 'song-1', 'song-2'},
        crossfadeAllowStreaming: false,
        readCrossfade: () => crossfadeOn,
      );
      await swap();
      await swap();
      crossfadeOn = false;
      await handler.applyRuntimeSettings();
      await settleQueue(handler);
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-3');
      expectLockCacheStart('song-3');
    });

    Future<List<SongsTableData>> externalSongs(List<String> songIds) async => [
      for (final row in await database.libraryDao.getSongsByIds(songIds))
        row.copyWith(isExternal: true),
    ];

    test('Android crossfade: a song inserted after a swap reaches the parked '
        'deck as a follower of the active writer (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      final first = await swap();
      final parked = handler.debugInactiveDeck! as ControllableAudioPlayer;
      await handler.insertQueueRuns([
        QueueInsertRun(6, await externalSongs(['song-6'])),
      ]);
      await settleQueue(handler);
      final active = handler.debugActivePlayer.sequence[6];
      final mirrored = parked.sequence[6];
      // ignore: experimental_member_use, reason: as above.
      expect(active, isA<LockCachingAudioSource>());
      expect(mirrored, isA<LockCacheFollowerSource>());
      expect(writerOf(mirrored), same(active));
      expect(writerOf(active)!.retainDownloadForFollowers, isTrue);
      expectOneWriterPerSong();
      await swap();
      expect(handler.debugActivePlayer, isNot(same(first)));
      await handler.playFromIndex(6);
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-6');
      expectLockCacheStart('song-6');
      expectOneWriterPerSong();
    });

    test('Android crossfade: a repeat inserted after a swap never puts the '
        'parked deck writer on the active deck (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      await swap();
      await handler.insertQueueRuns([
        QueueInsertRun(2, await externalSongs(['song-4'])),
      ]);
      await settleQueue(handler);
      expectOneWriterPerSong();
      final active = handler.debugActivePlayer.sequence;
      expect(active[2], isA<LockCacheFollowerSource>());
      expect(writerOf(active[2]), same(writerOf(active[5])));
    });

    test('Android crossfade: a parked deck rebuilt after a failed mirror '
        'keeps following the live writer (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {'song-3'});
      await swap();
      await playerFetches('song-3');
      final parked = handler.debugInactiveDeck! as ControllableAudioPlayer;
      parked.failAppendSongId = 'song-6';
      await handler.insertQueueRuns([
        QueueInsertRun(6, await externalSongs(['song-6'])),
      ]);
      await settleQueue(handler);
      parked.failAppendSongId = null;
      final writer = handler.debugRegisteredLockCacheSource('song-3')!;
      expect(writerOf(handler.debugActivePlayer.sequence[3]), same(writer));
      await handler.debugStartCrossfade();
      await settleQueue(handler);
      expect(parked.sequence, hasLength(7), reason: 'the deck was rebuilt');
      expect(parked.sequence[3], isA<LockCacheFollowerSource>());
      expect(writerOf(parked.sequence[3]), same(writer));
      expect(handler.debugRegisteredLockCacheSource('song-3'), same(writer));
      expect(fetched('song-3'), 1);
      expectOneWriterPerSong();
    });

    test('Android crossfade: the diagnostics count the sources of each deck '
        '(#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      await swap();
      final crossfade = fade(handler);
      expect(crossfade['activeDeckSources'], {
        'writer': 0,
        'follower': 5,
        'copy': 0,
        'other': 1,
      });
      expect(crossfade['inactiveDeckSources'], {
        'writer': 5,
        'follower': 0,
        'copy': 0,
        'other': 1,
      });
      // Every writer that followers read is flagged.
      for (final source in handler.debugInactiveDeck!.sequence) {
        final writer = writerOf(source);
        // ignore: experimental_member_use, reason: as above.
        if (writer != null) expect(writer.retainDownloadForFollowers, isTrue);
      }
    });

    test('Android crossfade: a plain copy of a lock-cached song is counted '
        'as a copy, not as another source (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      await swap();
      final parked = handler.debugInactiveDeck! as ControllableAudioPlayer;
      await parked.setAudioSources([
        for (final item in handler.queue.value)
          AudioSource.uri(
            Uri.parse(
              'http://127.0.0.1:${server.port}/rest/stream?id=${item.id}',
            ),
            tag: item,
          ),
      ]);
      expect(fade(handler)['inactiveDeckSources'], {
        'writer': 0,
        'follower': 0,
        'copy': ids.length - 1,
        'other': 1,
      });
    });

    // ignore: experimental_member_use, reason: as above.
    Set<LockCachingAudioSource> heldWriters() => {
      for (final deck in [
        handler.debugActivePlayer,
        handler.debugInactiveDeck!,
      ])
        for (final source in deck.sequence)
          if (writerOf(source) case final writer?) writer,
    };

    test('Android crossfade: timeout recovery clears the retain flag of every '
        'writer, a follower being the retired current row (#653)', () async {
      await setUpAndroid(
        prefetch: false,
        crossfade: true,
        gated: {'song-1'},
        hungLoadSongs: {},
      );
      await swap();
      await playerFetches('song-1');
      final active = handler.debugActivePlayer;
      expect(
        active.sequence[active.currentIndex!],
        isA<LockCacheFollowerSource>(),
      );
      final writers = heldWriters();
      expect(writers, isNotEmpty);
      // ignore: experimental_member_use, reason: as above.
      expect(writers.every((w) => w.retainDownloadForFollowers), isTrue);
      await handler.debugRecoverPlayersFromTimeout();
      // ignore: experimental_member_use, reason: as above.
      expect(writers.any((w) => w.retainDownloadForFollowers), isFalse);
      await until(() => closed.contains('song-1'), reason: 'retired download');
      expect(handler.debugRegisteredLockCacheSource('song-1'), isNull);
    });

    test('Android crossfade: disposing the handler clears the retain flag of '
        'every writer (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      await swap();
      final writers = heldWriters();
      expect(writers, isNotEmpty);
      // ignore: experimental_member_use, reason: as above.
      expect(writers.every((w) => w.retainDownloadForFollowers), isTrue);
      await handler.disposeHandler();
      // ignore: experimental_member_use, reason: as above.
      expect(writers.any((w) => w.retainDownloadForFollowers), isFalse);
    });

    test('Android crossfade: range priority follows a follower to its '
        'writer (#653)', () async {
      final directory = await Directory.systemTemp.createTemp('navis-r653-');
      addTearDown(() => directory.delete(recursive: true));
      final sources = {
        for (final id in ids)
          id: RangeCacheSource(id, File('${directory.path}/$id.mp3')),
      };
      await setUpAndroid(
        prefetch: false,
        crossfade: true,
        positionStreams: true,
        gated: {},
        wrapResolver: (base) => RangeCacheResolver(base, sources),
      );
      addTearDown(() async {
        for (final source in sources.values) {
          await source.progress.close();
        }
      });
      final deck = await swap();
      sources['song-1']!.activeRange = true;
      deck.emitBuffered(const Duration(seconds: 2));
      await pumpEventQueue();
      for (final id in ['song-1', 'song-2', 'song-3']) {
        expect(sources[id]!.paused, isTrue, reason: id);
      }
    });

    test('Android crossfade: the download window after a swap keeps the '
        'current and next three songs (#653)', () async {
      await setUpAndroid(
        prefetch: false,
        crossfade: true,
        gated: {'song-2', 'song-5'},
      );
      await playerFetches('song-2');
      await playerFetches('song-5');
      await swap();
      await until(() => closed.contains('song-5'), reason: 'song-5 dropped');
      expect(closed, isNot(contains('song-2')));
    });

    test('Android crossfade: crossfade turned off after a swap keeps Next a '
        'lock-cache start (#653)', () async {
      var crossfadeOn = true;
      await setUpAndroid(
        prefetch: false,
        crossfade: true,
        gated: {},
        readCrossfade: () => crossfadeOn,
      );
      await swap();
      crossfadeOn = false;
      await handler.applyRuntimeSettings();
      await settleQueue(handler);
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-2');
      expectLockCacheStart('song-2');
    });

    test('Android crossfade: a queue replace after a swap rebuilds one '
        'writer per song that the active deck reads (#653)', () async {
      await setUpAndroid(prefetch: false, crossfade: true, gated: {});
      await swap();
      await handler.replaceQueueWithData(queueRows, startIndex: 0);
      await settleQueue(handler);
      expectOneWriterPerSong();
      for (final id in ['song-2', 'song-3']) {
        final index = ids.indexOf(id);
        expect(
          writerOf(handler.debugActivePlayer.sequence[index]),
          same(handler.debugRegisteredLockCacheSource(id)),
          reason: id,
        );
      }
      expect(fetched('song-1'), 0);
    });

    test('Android without crossfade: Next is a lock-cache start and the '
        'player holds no follower (#653)', () async {
      await setUpAndroid(prefetch: false, gated: {});
      await handler.skipToNext();
      await settleQueue(handler);
      expectLockCacheStart('song-1');
      expect(player.sequence.whereType<LockCacheFollowerSource>(), isEmpty);
    });

    test('desktop crossfade: the deck holds direct streams, no lock-cache '
        'sources (#653)', () async {
      await setUpHandler(
        desktop: true,
        crossfade: true,
        sidecarStreams: true,
        sidecar: BridgeSidecar(),
        localIds: {'song-0'},
        cacheSongs: true,
        uncached: {'song-1', 'song-2', 'song-3', 'song-4', 'song-5'},
      );
      final deck = await swap();
      for (final source in [
        ...deck.sequence,
        ...handler.debugInactiveDeck!.sequence,
      ]) {
        expect(writerOf(source), isNull);
      }
    });
  });

  group(
    'desktop without a sidecar path keeps the immediate switch (#681, #692)',
    () {
      test('the queue load sends no warm request', () async {
        await setUpHandler(desktop: true);
        expect(records('remoteWarm'), isEmpty);
        expect(requests, isEmpty);
      });

      test(
        'Next to a cold remote song switches at once: no warm, no mute',
        () async {
          await setUpHandler(desktop: true);
          final navigation = handler.skipToNext();
          await pumpEventQueue();
          expect(player.volume, 1.0);
          await navigation;
          await settleQueue(handler);
          expect(handler.snapshot.currentSongId, 'song-1');
          expect(requests, isEmpty);
          expect(records('remoteWarm'), isEmpty);
          expect(player.volume, 1.0);
        },
      );

      test(
        'a jump to a cold remote song is not muted and sends no warm',
        () async {
          await setUpHandler(desktop: true);
          final navigation = handler.playFromIndex(3);
          await pumpEventQueue();
          expect(player.volume, 1.0);
          await navigation;
          await settleQueue(handler);
          expect(handler.snapshot.currentSongId, 'song-3');
          expect(requests, isEmpty);
          expect(records('remoteWarm'), isEmpty);
        },
      );
    },
  );

  group('Android keeps the remote warm (#681)', () {
    test('the queue load and a navigation still warm', () async {
      await setUpHandler(desktop: false);
      expect(
        records('remoteWarm')
            .where((e) => e['phase'] == 'start' && e['trigger'] == 'initial'),
        isNotEmpty,
      );
      await handler.playFromIndex(3);
      await settleQueue(handler);
      expect(warmEnd('song-3')['trigger'], 'navigate');
    });
  });

  group('desktop: a finished sidecar replaces the queued stream (#685)', () {
    late BridgeSidecar sidecar;
    late SwapProbeResolver probe;

    Future<void> setUpDesktop({
      bool crossfade = false,
      Set<String> localIds = const {},
      Future<NetworkReconciliation> Function()? reconcileNetwork,
      ScrobbleService? scrobbles,
    }) async {
      sidecar = BridgeSidecar();
      await setUpHandler(
        localIds: localIds,
        reconcileNetwork: reconcileNetwork,
        scrobbleService: scrobbles,
        prefetch: true,
        desktop: true,
        crossfade: crossfade,
        sidecarStreams: true,
        sidecar: sidecar,
        wrapResolver: (base) => probe = SwapProbeResolver(base),
      );
      await settleQueue(handler);
    }

    /// Lets the chain reach [id], then finishes its download.
    Future<void> finishSidecarOf(String id) async {
      // The fake clears `song` after each completion, so count the starts.
      final start = ids.indexOf(id) + 1;
      await until(() => sidecar.starts >= start, reason: 'sidecar on $id');
      expect(sidecar.downloadUri!.queryParameters['id'], id);
      await sidecar.finish();
    }

    bool isFile(int index) {
      final source = player.sequence[index];
      return source is UriAudioSource && source.uri.scheme == 'file';
    }

    int resolves(String id) => probe.calls.where((c) => c == id).length;

    int starved() => [
      for (final e in trace.entries)
        if (e['decision'] == 'starvedWithFile') e,
    ].length;

    void expectNoStreamTraffic() {
      expect(fetches, isEmpty);
      expect(requests, isEmpty);
    }

    // Row 0's swap is held at its native insert until row 2 has been refused,
    // and the network check until the swap is done.
    Future<void> refusedJumpDuringSwap({required bool sidecarDone}) async {
      final answer = Completer<void>();
      sidecar = BridgeSidecar();
      await setUpHandler(
        prefetch: true,
        desktop: true,
        sidecarStreams: true,
        localIds: ids.toSet(),
        sidecar: sidecar,
        wrapResolver: (base) => probe = SwapProbeResolver(base),
        reconcileNetwork: () async {
          await answer.future;
          return (connected: true, serverReachable: true);
        },
      );
      await settleQueue(handler);
      if (sidecarDone) await finishSidecarOf('song-0');
      final loads = player.sourceLoads;
      final gate = Completer<void>();
      player
        ..insertGate = gate
        ..insertEntered = Completer<void>()
        ..staleIndexOnRemove = true;
      await handler.playFromIndex(2);
      await until(() => player.index == 2, reason: 'landed');
      if (sidecarDone) await player.insertEntered!.future;
      player
        ..state = ProcessingState.idle
        ..errorCode = 1;
      player.playbackEvents.add(player.playbackEvent);
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();
      await settleQueue(handler);
      expect(isFile(0), sidecarDone);
      answer.complete();
      await pumpEventQueue();
      await settleQueue(handler);
      expect(player.sourceLoads, loads + 1);
      expect(player.state, ProcessingState.ready);
      expect(handler.snapshot.currentSongId, 'song-2');
    }

    test(
      'a refused jump target recovers while the song left is swapped for '
      'its file (#1851)',
      () => refusedJumpDuringSwap(sidecarDone: true),
    );

    test(
      'a refused jump target recovers with no finished sidecar behind it',
      () => refusedJumpDuringSwap(sidecarDone: false),
    );

    test('the swap of an earlier row never names another song', () async {
      await setUpDesktop();
      final gate = Completer<void>();
      player
        ..insertGate = gate
        ..insertEntered = Completer<void>();
      await finishSidecarOf('song-0');
      await handler.playFromIndex(2);
      await until(() => player.index == 2, reason: 'landed');
      await player.insertEntered!.future;
      final named = <String?>[];
      final items = handler.mediaItem.listen((item) => named.add(item?.id));
      addTearDown(items.cancel);
      player.staleIndexOnRemove = true;
      gate.complete();
      await pumpEventQueue();
      await settleQueue(handler);
      expect(isFile(0), isTrue);
      expect(player.sequence, hasLength(ids.length));
      expect(named.toSet(), {'song-2'});
    });

    test('a swap whose index follows late names and writes no other song '
        '(#1898)', () async {
      final scrobbles = NoopScrobbleService();
      await setUpDesktop(scrobbles: scrobbles);
      await finishSidecarOf('song-0');
      final named = <String?>[];
      final items = handler.mediaItem.listen((item) => named.add(item?.id));
      addTearDown(items.cancel);
      player.indexFollowsLate = true;
      await handler.playFromIndex(2);
      await settleQueue(handler);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(isFile(0), isTrue);
      expect(player.index, 2);
      final history = await database.select(database.playHistoryTable).get();
      expect(named, isNot(contains('song-3')));
      expect(history.map((row) => row.songId), ['song-2']);
      expect(scrobbles.nowPlaying, ['song-2']);
    });

    // Row 2 plays; row 0's swap is held at its native insert.
    Future<Completer<void>> holdSwapBehindSong2() async {
      final gate = Completer<void>();
      player
        ..insertGate = gate
        ..insertEntered = Completer<void>();
      await finishSidecarOf('song-0');
      await handler.playFromIndex(2);
      await until(() => player.index == 2, reason: 'landed');
      await player.insertEntered!.future;
      return gate;
    }

    /// Runs the held swap; the player reports [reports] while row 0 leaves.
    Future<void> swapReporting(Completer<void> gate, List<int> reports) async {
      player.removalReports = reports;
      gate.complete();
      await pumpEventQueue();
      await settleQueue(handler);
      expect(player.removalReports, isNull);
      expect(player.sequence, hasLength(ids.length));
    }

    void expectShown(String id, int row) {
      expect(handler.mediaItem.value?.id, id);
      expect(handler.snapshot.currentSongId, id);
      expect(handler.playbackState.value.queueIndex, row);
    }

    test('a song that ends while an earlier row is swapped gives way to the '
        'next (#1851)', () async {
      await setUpDesktop();
      final gate = await holdSwapBehindSong2();
      // The removal and the advance in one report: the index stays where the
      // insert put it.
      await swapReporting(gate, [3]);
      expectShown('song-3', 3);
    });

    // 3 is the next row; 0 and 4 are Repeat All and shuffle.
    for (final next in [3, 0, 4]) {
      test('a submitted song that ends during the swap is not counted again, '
          'row $next after it is (#1851)', () async {
        final scrobbles = NoopScrobbleService();
        await setUpDesktop(scrobbles: scrobbles);
        final gate = await holdSwapBehindSong2();
        player.simulatedPosition =
            player.simulatedDuration - const Duration(seconds: 1);
        player.playbackEvents.add(player.playbackEvent);
        await until(
          () => scrobbles.submissions.contains('song-2'),
          reason: 'song-2 submitted',
        );
        // A slow removal: the next song is past the second that tells a replay.
        player.removalReportPosition = const Duration(seconds: 2);
        await swapReporting(gate, [next]);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final history = await database.select(database.playHistoryTable).get();
        bool counted(String id) => id == 'song-2' || id == 'song-$next';
        expect(
          [
            scrobbles.nowPlaying.where(counted).toList(),
            history.map((row) => row.songId).where(counted).toList(),
          ],
          [
            ['song-2', 'song-$next'],
            ['song-2', 'song-$next'],
          ],
        );
      });
    }

    test('an advance reported before the removal never names the song after '
        'next (#1851)', () async {
      final scrobbles = NoopScrobbleService();
      await setUpDesktop(scrobbles: scrobbles);
      final gate = await holdSwapBehindSong2();
      final named = <String?>[];
      final items = handler.mediaItem.listen((item) => named.add(item?.id));
      addTearDown(items.cancel);
      // The advance over the old rows first, then the removal.
      await swapReporting(gate, [4, 3]);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final history = await database.select(database.playHistoryTable).get();
      expect(named.toSet(), {'song-2', 'song-3'});
      expect(history.map((row) => row.songId), isNot(contains('song-4')));
      expect(scrobbles.nowPlaying, isNot(contains('song-4')));
      expectShown('song-3', 3);
    });

    // The song ends (to row 3), or the player goes straight to row 4, while
    // the insert is held: the index is then two or more past the old one.
    for (final row in [3, 4]) {
      test('a player that reaches row $row during the insert names no song '
          'after it (#1898)', () async {
        final scrobbles = NoopScrobbleService();
        await setUpDesktop(scrobbles: scrobbles);
        final gate = await holdSwapBehindSong2();
        final named = <String?>[];
        final items = handler.mediaItem.listen((item) => named.add(item?.id));
        addTearDown(items.cancel);
        row == 3 ? player.finishCurrentTrack() : player.moveTo(row);
        await pumpEventQueue();
        // The old index during the removal, then the followed one.
        await swapReporting(gate, [row + 1, row]);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final history = await database.select(database.playHistoryTable).get();
        final after = 'song-${row + 1}';
        expect(named, isNot(contains(after)));
        expect(history.map((entry) => entry.songId), isNot(contains(after)));
        expect(scrobbles.nowPlaying, isNot(contains(after)));
        expect(scrobbles.nowPlaying.where((id) => id == 'song-$row'), [
          'song-$row',
        ]);
        expectShown('song-$row', row);
      });
    }

    test('a player that goes back during the insert keeps naming its own '
        'song (#1898)', () async {
      await setUpDesktop();
      final gate = await holdSwapBehindSong2();
      player.moveTo(1);
      await pumpEventQueue();
      await swapReporting(gate, [2, 1]);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expectShown('song-1', 1);
    });

    test('a later row tapped during the insert waits for it (#1898)', () async {
      await setUpDesktop();
      final gate = await holdSwapBehindSong2();
      final tap = handler.playFromIndex(4);
      await pumpEventQueue();
      expect(player.index, 2);
      gate.complete();
      await tap;
      await pumpEventQueue();
      await settleQueue(handler);
      expectShown('song-4', 4);
    });

    for (final interruption in ['a removal that fails', 'a Stop']) {
      test('$interruption during the swap leaves no flag or pin for the next '
          'jump (#1898)', () async {
        final scrobbles = NoopScrobbleService();
        await setUpDesktop(scrobbles: scrobbles);
        final gate = await holdSwapBehindSong2();
        if (interruption == 'a Stop') {
          Future<void>? stopped;
          // Stop arrives while the repair waits for the index.
          player.afterInsertSources = () => stopped = handler.stop();
          gate.complete();
          await pumpEventQueue();
          await stopped!;
          player.afterInsertSources = null;
        } else {
          final removal = Completer<void>();
          player
            ..removeGate = removal
            ..removeEntered = Completer<void>();
          gate.complete();
          await player.removeEntered!.future;
          removal.completeError(StateError('native remove failed'));
        }
        await pumpEventQueue();
        await handler.playFromIndex(3);
        await handler.play();
        await settleQueue(handler);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        player.playbackEvents.add(player.playbackEvent);
        await pumpEventQueue();
        expect(handler.mediaItem.value?.id, 'song-3');
        expect(handler.snapshot.currentSongId, 'song-3');
        expect(scrobbles.nowPlaying.last, 'song-3');
        final history = await database.select(database.playHistoryTable).get();
        expect(history.last.songId, 'song-3');
        // A swap flag left behind would hold back every submission.
        player.simulatedPosition =
            player.simulatedDuration - const Duration(seconds: 1);
        player.playbackEvents.add(player.playbackEvent);
        await until(
          () => scrobbles.submissions.contains('song-3'),
          reason: 'song-3 submitted',
        );
      });
    }

    test('a song that ends while a late-index removal runs gives way to the '
        'next, written once (#1898)', () async {
      final scrobbles = NoopScrobbleService();
      await setUpDesktop(scrobbles: scrobbles);
      final gate = await holdSwapBehindSong2();
      final named = <String?>[];
      final items = handler.mediaItem.listen((item) => named.add(item?.id));
      addTearDown(items.cancel);
      final removal = Completer<void>();
      player
        ..indexFollowsLate = true
        ..removeGate = removal
        ..removeEntered = Completer<void>();
      gate.complete();
      await player.removeEntered!.future;
      await pumpEventQueue();
      player.finishCurrentTrack();
      await pumpEventQueue();
      removal.complete();
      await pumpEventQueue();
      await settleQueue(handler);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final history = await database.select(database.playHistoryTable).get();
      expect(named.toSet(), {'song-2', 'song-3'});
      expect(history.map((row) => row.songId), ['song-2', 'song-3']);
      expect(scrobbles.nowPlaying, ['song-2', 'song-3']);
      expectShown('song-3', 3);
    });

    test('a player that fails during the swap keeps its song and its recovery '
        '(#1851)', () async {
      final answer = Completer<void>();
      await setUpDesktop(
        localIds: ids.toSet(),
        reconcileNetwork: () async {
          await answer.future;
          return (connected: true, serverReachable: true);
        },
      );
      addTearDown(() {
        if (!answer.isCompleted) answer.complete();
      });
      final gate = await holdSwapBehindSong2();
      final removal = Completer<void>();
      player
        ..removeGate = removal
        ..removeEntered = Completer<void>();
      gate.complete();
      await player.removeEntered!.future;
      player
        ..state = ProcessingState.idle
        ..errorCode = 1;
      // The index never follows the removal.
      await swapReporting(removal, [3]);
      // Not queueIndex: it is the player's own index, here the stale one.
      expect(handler.mediaItem.value?.id, 'song-2');
      expect(handler.snapshot.currentSongId, 'song-2');
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.buffering,
      );
    });

    test('the finished next song is a file; Next plays it with no rebuild '
        'and no stream request', () async {
      await setUpDesktop();
      await finishSidecarOf('song-0');
      await finishSidecarOf('song-1');
      await settleQueue(handler);
      expect(player.sourceIds.take(2), ['song-0', 'song-1']);
      expect(isFile(1), isTrue);
      final loads = player.sourceLoads;
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(isFile(1), isTrue);
      expect(player.sourceLoads, loads);
      expect(starved(), 0);
      expectNoStreamTraffic();
    });

    test('Next while the swap is still queued lands on the file', () async {
      await setUpDesktop();
      await finishSidecarOf('song-0');
      await finishSidecarOf('song-1');
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(isFile(1), isTrue);
      expectNoStreamTraffic();
    });

    test(
      'a quality mismatch resolves once and is dropped, no swap loop',
      () async {
        await setUpDesktop();
        probe.streamOnly.add('song-1');
        await finishSidecarOf('song-0');
        final base = resolves('song-1');
        await finishSidecarOf('song-1');
        await settleQueue(handler);
        expect(resolves('song-1'), base + 1);
        expect(isFile(1), isFalse);
        // Another trigger finds nothing pending for it.
        await handler.skipToNext();
        await handler.skipToNext();
        await settleQueue(handler);
        expect(resolves('song-1'), base + 1);
      },
    );

    test('a song that became current during the swap insert keeps its stream '
        'and stays pending', () async {
      await setUpDesktop();
      await finishSidecarOf('song-0');
      final stream = player.audioSources[1];
      final gate = Completer<void>();
      player.insertGate = gate;
      player.insertEntered = Completer<void>();
      await finishSidecarOf('song-1');
      await player.insertEntered!.future;
      player.index = 1;
      player.indexEvents.add(1);
      gate.complete();
      await settleQueue(handler);
      expect(player.sequence.length, 6);
      expect(player.audioSources[1], same(stream));
      expect(isFile(1), isFalse);
      expect(handler.debugFileSwapPending, contains('song-1'));
      expect([
        for (final s in player.sequence) navisNativeSourceSongId(s),
      ], ids.take(6).toList());
    });

    test('crossfade on, not fading: the deck mirror gets the file', () async {
      await setUpDesktop(crossfade: true);
      // One completed fade leaves both decks holding the whole queue.
      final deck = handler.debugInactiveDeck! as ControllableAudioPlayer;
      await handler.debugStartCrossfade();
      await until(() => deck.playing, reason: 'incoming deck started');
      await handler.debugCompleteCrossfade();
      await settleQueue(handler);
      final other = handler.debugInactiveDeck! as ControllableAudioPlayer;
      expect(other.sequence.length, 6);
      // Each finish starts the next download; walk to song-2's.
      for (var i = 0; i < 4; i++) {
        if (sidecar.downloadUri!.queryParameters['id'] == 'song-2') break;
        await sidecar.finish();
        await pumpEventQueue();
      }
      expect(sidecar.downloadUri!.queryParameters['id'], 'song-2');
      await sidecar.finish();
      await settleQueue(handler);
      for (final p in [deck, other]) {
        final source = p.sequence[2];
        expect(source is UriAudioSource && source.uri.scheme == 'file', isTrue);
      }
    });

    test('the current song re-published before the edit does not lose the '
        'swap', () async {
      await setUpDesktop();
      await finishSidecarOf('song-0');
      await finishSidecarOf('song-1');
      // Removing a later song re-publishes the current media item.
      await handler.removeQueueItemAt(5);
      await settleQueue(handler);
      expect(isFile(1), isTrue);
    });

    test('a sidecar finishing while a crossfade onto it runs is skipped, '
        'with no deck removal and no cut', () async {
      await setUpDesktop(crossfade: true);
      await finishSidecarOf('song-0');
      final deck = handler.debugInactiveDeck! as ControllableAudioPlayer;
      player.simulatedPosition =
          const Duration(minutes: 3) - const Duration(seconds: 4);
      handler.debugCheckCrossfadeTrigger(player.position);
      await until(() => fade(handler)['active'] == true, reason: 'fading');
      await until(() => deck.sequence.isNotEmpty, reason: 'deck loaded');
      await settleQueue(handler);
      final removedBefore = deck.sequence.length;
      final targetBefore = deck.sequence[1];
      final loads = deck.sourceLoads + player.sourceLoads;
      final base = resolves('song-1');
      await finishSidecarOf('song-1');
      await settleQueue(handler);
      expect(deck.sequence.length, removedBefore);
      expect(deck.sequence[1], same(targetBefore));
      expect(deck.sourceLoads + player.sourceLoads, loads);
      expect(resolves('song-1'), base);
      expect(fade(handler)['active'], isTrue);
    });

    test('a crossfade starting during the swap insert keeps the deck entry, '
        'and the id stays pending', () async {
      await setUpDesktop(crossfade: true);
      final first = handler.debugInactiveDeck! as ControllableAudioPlayer;
      await handler.debugStartCrossfade();
      await until(() => first.playing, reason: 'incoming deck started');
      await handler.debugCompleteCrossfade();
      await settleQueue(handler);
      final active = handler.debugActivePlayer as ControllableAudioPlayer;
      final deck = handler.debugInactiveDeck! as ControllableAudioPlayer;
      for (var i = 0; i < 4; i++) {
        if (sidecar.downloadUri!.queryParameters['id'] == 'song-2') break;
        await sidecar.finish();
        await pumpEventQueue();
      }
      expect(sidecar.downloadUri!.queryParameters['id'], 'song-2');
      await settleQueue(handler);
      final deckBefore = deck.sequence[2];
      final mainBefore = active.sequence[2];
      final gate = Completer<void>();
      active.insertGate = gate;
      active.insertEntered = Completer<void>();
      await sidecar.finish();
      await active.insertEntered!.future;
      active.simulatedPosition =
          const Duration(minutes: 3) - const Duration(seconds: 4);
      handler.debugCheckCrossfadeTrigger(active.position);
      await until(() => fade(handler)['active'] == true, reason: 'fading');
      gate.complete();
      await settleQueue(handler);
      expect(deck.sequence[2], same(deckBefore));
      expect(active.sequence[2], same(mainBefore));
      expect(active.sequence.length, 6);
      expect(handler.debugFileSwapPending, contains('song-2'));
    });

    test('a queue replacement clears the pending swaps', () async {
      await setUpDesktop();
      await finishSidecarOf('song-0');
      probe.blockedSongId = 'song-1';
      probe.failure = StateError('unavailable');
      await finishSidecarOf('song-1');
      await settleQueue(handler);
      expect(handler.debugFileSwapPending, contains('song-1'));
      await handler.replaceQueueWithData(queueRows, startIndex: 0);
      await settleQueue(handler);
      expect(handler.debugFileSwapPending, isEmpty);
    });

    test(
      'an aborted queue replacement keeps the pending swaps (#692)',
      () async {
        await setUpDesktop();
        await finishSidecarOf('song-0');
        probe.blockedSongId = 'song-1';
        probe.failure = StateError('unavailable');
        await finishSidecarOf('song-1');
        await settleQueue(handler);
        expect(handler.debugFileSwapPending, contains('song-1'));
        probe.blockedSongId = 'song-0';
        probe.failure = null;
        probe.entered = Completer<void>();
        probe.release = Completer<void>();
        final replace = handler
            .replaceQueueWithData(queueRows, startIndex: 0)
            .then<void>((_) {}, onError: (Object _) {});
        await probe.entered!.future;
        await handler.stop();
        probe.release!.complete();
        await replace;
        await settleQueue(handler);
        expect(handler.debugFileSwapPending, contains('song-1'));
        probe.blockedSongId = null;
        await handler.skipToNext();
        await handler.skipToNext();
        await settleQueue(handler);
        await until(() => isFile(1), reason: 'pending swap survived');
        expectNoStreamTraffic();
      },
    );

    test('a crossfade handoff during the repair insert rolls the twin back '
        'on the old deck (#692)', () async {
      await setUpDesktop(crossfade: true);
      final first = handler.debugInactiveDeck! as ControllableAudioPlayer;
      await handler.debugStartCrossfade();
      await until(() => first.playing, reason: 'incoming deck started');
      await handler.debugCompleteCrossfade();
      await settleQueue(handler);
      final old = handler.debugActivePlayer as ControllableAudioPlayer;
      for (var i = 0; i < 4; i++) {
        if (sidecar.downloadUri!.queryParameters['id'] == 'song-2') break;
        await sidecar.finish();
        await pumpEventQueue();
      }
      await settleQueue(handler);
      final queueLength = handler.queue.value.length;
      final gate = Completer<void>();
      old.insertGate = gate;
      old.insertEntered = Completer<void>();
      await sidecar.finish();
      await old.insertEntered!.future;
      final incoming = handler.debugInactiveDeck! as ControllableAudioPlayer;
      await handler.debugStartCrossfade();
      await until(() => incoming.playing, reason: 'incoming deck started');
      await handler.debugCompleteCrossfade();
      expect(identical(handler.debugActivePlayer, old), isFalse);
      final lengthBefore = incoming.sequence.length;
      gate.complete();
      await settleQueue(handler);
      expect(incoming.sequence.length, lengthBefore);
      expect(old.sequence.length, lengthBefore);
      expect(handler.queue.value.length, queueLength);
      expect(handler.debugFileSwapPending, contains('song-2'));
    });

    test('the previous song is protected from eviction (#692)', () async {
      await setUpDesktop();
      await handler.skipToNext();
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-2');
      expect(handler.rollingCacheProtectedSongIds, {
        'song-1',
        'song-2',
        'song-3',
      });
    });

    test('a queued file entry whose file was deleted still plays on Next '
        '(#692)', () async {
      await setUpDesktop();
      await finishSidecarOf('song-0');
      await finishSidecarOf('song-1');
      await settleQueue(handler);
      expect(isFile(1), isTrue);
      final source = player.sequence[1] as UriAudioSource;
      File.fromUri(source.uri).deleteSync();
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(handler.snapshot.playing, isTrue);
      final now = player.sequence[player.currentIndex!];
      expect(navisNativeSourceSongId(now), 'song-1');
      expect(
        now is UriAudioSource &&
            now.uri.scheme == 'file' &&
            File.fromUri(now.uri).existsSync(),
        isFalse,
        reason: 'a missing file must not be the source the player opened',
      );
    });

    test('Android lock-cache completion makes no queue edit', () async {
      final directory = await Directory.systemTemp.createTemp('navis-lock-');
      addTearDown(() => directory.delete(recursive: true));
      final created = <WarmRangeSource>[];
      await setUpHandler(
        desktop: false,
        wrapResolver: (base) => FreshRangeResolver(base, directory, created),
      );
      final lock = created.firstWhere(
        (s) => s.uri.queryParameters['id'] == 'song-1',
      );
      File('${directory.path}/song-1.mp3').writeAsBytesSync(List.filled(64, 1));
      final loads = player.sourceLoads;
      lock.progress.add(1);
      await pumpEventQueue(times: 50);
      await settleQueue(handler);
      expect(handler.debugLockCacheCompleted('song-1'), isTrue);
      expect(handler.debugFileSwapPending, isEmpty);
      expect(player.sourceLoads, loads);
    });

    test('an unavailable prepared source keeps the id pending; a later '
        'trigger swaps', () async {
      await setUpDesktop();
      await finishSidecarOf('song-0');
      probe.blockedSongId = 'song-1';
      probe.failure = StateError('unavailable');
      await finishSidecarOf('song-1');
      await settleQueue(handler);
      expect(isFile(1), isFalse);
      probe.blockedSongId = null;
      probe.failure = null;
      // Moving two songs ahead leaves song-1 behind: navigation repairs it.
      await handler.skipToNext();
      await handler.skipToNext();
      await settleQueue(handler);
      await until(() => isFile(1), reason: 'later trigger swaps');
    });
  });
  group('desktop: a cold remote song waits on its sidecar (#692)', () {
    late BridgeSidecar sidecar;
    late SwapProbeResolver probe;
    const guard = Duration(milliseconds: 300);

    /// [cold] makes every download start with no bytes received.
    Future<void> setUpCold({
      bool prefetch = false,
      bool crossfade = false,
      bool cold = true,
      int startIndex = 0,
      Duration remoteLoad = const Duration(milliseconds: 1500),
      NavisPlaybackTimeouts? timeouts,
      Set<String> plain = const {},
      Set<String> bridged = const {},
      Set<String>? hungLoadSongs,
      ScrobbleService? scrobbles,
    }) async {
      sidecar = BridgeSidecar();
      final previous = desktopRefetchGuard;
      desktopRefetchGuard = guard;
      addTearDown(() => desktopRefetchGuard = previous);
      await setUpHandler(
        prefetch: prefetch,
        desktop: true,
        crossfade: crossfade,
        sidecarStreams: true,
        sidecar: sidecar,
        startIndex: startIndex,
        timeouts: timeouts ?? NavisPlaybackTimeouts(remoteLoad: remoteLoad),
        scrobbleService: scrobbles,
        hungLoadSongs: hungLoadSongs,
        wrapResolver: (base) => probe = SwapProbeResolver(base)
          ..bridge.addAll(bridged)
          ..plain.addAll(plain),
      );
      await settleQueue(handler);
      if (cold) sidecar.bytes = 0;
    }

    bool isFile(int index) {
      final source = player.sequence[index];
      return source is UriAudioSource && source.uri.scheme == 'file';
    }

    bool? likedOf(String id) =>
        handler.queue.value.firstWhere((i) => i.id == id).extras?['liked']
            as bool?;

    Future<void> onSidecar(String id) =>
        until(() => sidecar.song == id, reason: 'sidecar on $id');

    /// The navigation call returns when queued: wait for the load to end.
    Future<void> landed(Future<void> navigation) async {
      await navigation;
      await settleQueue(handler);
    }

    Future<void> idle([int ms = 150]) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    test('Next onto a cold song: the sidecar starts first, the old song is '
        'silent, no warm request, then the player opens the file', () async {
      await setUpCold();
      final starts = sidecar.starts;
      final seeks = player.seekCalls;
      final inserts = player.batchMutationCount;
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      await pumpEventQueue();
      expect(player.volume, 0);
      expect(player.index, 0);
      expect(player.seekCalls, seeks);
      expect(requests, isEmpty);
      expect(fetches, isEmpty);
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(isFile(1), isTrue);
      expect(player.seekCalls, seeks + 1);
      expect(player.batchMutationCount, inserts + 1);
      expect(player.sequence.length, 6);
      expect(player.volume, 1.0);
      expect(sidecar.starts, starts + 1);
      expect(warmEnd('song-1')['outcome'], 'complete');
      expect(
        records('remoteWarm').every((e) => e['startedBy'] == 'sidecar'),
        isTrue,
      );
      expect(requests, isEmpty);
      expect(fetches, isEmpty);
    });

    test(
      'the target entry is replaced during the wait (a like): the swap '
      'finds the live entry and the file still replaces the stream',
      () async {
        await setUpCold();
        final inserts = player.batchMutationCount;
        final navigation = handler.skipToNext();
        await onSidecar('song-1');
        await handler.syncSongLikedState('song-1', liked: true);
        sidecar.bytes = 4096;
        await sidecar.finish();
        await landed(navigation);
        expect(warmEnd('song-1')['outcome'], 'complete');
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(isFile(1), isTrue);
        expect(requests, isEmpty);
        expect(fetches, isEmpty);
        expect(player.batchMutationCount, inserts + 1);
        expect(player.sequence.length, 6);
        expect(likedOf('song-1'), isTrue);
      },
    );

    test('the target entry is replaced while the repair itself is blocked: '
        'the swap re-finds it by song id', () async {
      await setUpCold();
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      probe
        ..blockedSongId = 'song-1'
        ..entered = Completer<void>()
        ..release = Completer<void>();
      sidecar.bytes = 4096;
      await sidecar.finish();
      await probe.entered!.future;
      await handler.syncSongLikedState('song-1', liked: true);
      probe.release!.complete();
      await landed(navigation);
      expect(warmEnd('song-1')['outcome'], 'complete');
      expect(isFile(1), isTrue);
      expect(requests, isEmpty);
      expect(fetches, isEmpty);
      expect(player.sequence.length, 6);
      expect(likedOf('song-1'), isTrue);
    });

    test('Next while the chain already warms the target joins it: no '
        'restart, the first poll counts as the first chunk', () async {
      await setUpCold(prefetch: true, cold: false);
      await until(() => sidecar.song == 'song-0', reason: 'song-0 sidecar');
      await sidecar.finish();
      await onSidecar('song-1');
      final starts = sidecar.starts;
      final navigation = handler.skipToNext();
      await pumpEventQueue();
      expect(player.volume, 0);
      await landed(navigation);
      expect(sidecar.starts, starts);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(warmEnd('song-1')['outcome'], 'answered');
      expect(
        records('remoteWarm')
            .any((e) => e['phase'] == 'join' && e['startedBy'] == 'sidecar'),
        isTrue,
      );
    });

    test('Next does not join a download of the target into another file '
        '(#1702)', () async {
      await setUpCold();
      final target = handler.queue.value[1].extras!['sidecarCacheFilePath'];
      // As left over by another streaming quality.
      sidecar
        ..song = 'song-1'
        ..path = '$target.other';
      final navigation = handler.skipToNext();
      await landed(navigation);
      expect(sidecar.path, target);
      expect(records('remoteWarm').where((e) => e['phase'] == 'join'), isEmpty);
    });

    for (final transcoded in [false, true]) {
      test(
        'first chunk ${transcoded ? 'of a transcode (no total)' : 'of a big '
                  'file at a low rate'}: the URL opens only after the refetch '
        'guard',
        () async {
          await setUpCold();
          sidecar
            ..total = transcoded ? null : 100 << 20
            ..rate = transcoded ? null : 1000;
          final seeks = player.seekCalls;
          final navigation = handler.skipToNext();
          await onSidecar('song-1');
          sidecar.bytes = 2000;
          final chunk = Stopwatch()..start();
          await idle();
          expect(player.seekCalls, seeks);
          expect(player.volume, 0);
          await landed(navigation);
          expect(chunk.elapsed, greaterThanOrEqualTo(guard));
          await settleQueue(handler);
          expect(warmEnd('song-1')['outcome'], 'answered');
          expect(handler.snapshot.currentSongId, 'song-1');
          expect(isFile(1), isFalse);
        },
      );
    }

    test('a first chunk just before the load cap still waits the guard, '
        'not a timeout', () async {
      await setUpCold();
      final seeks = player.seekCalls;
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      await idle(1350);
      sidecar.bytes = 2000;
      final chunk = Stopwatch()..start();
      await idle(150);
      expect(player.seekCalls, seeks);
      await landed(navigation);
      expect(chunk.elapsed, greaterThanOrEqualTo(guard));
      expect(warmEnd('song-1')['outcome'], 'answered');
    });

    test('the sidecar terminates during the wait: error, the URL opens at '
        'once and the sidecar is not restarted in a loop', () async {
      await setUpCold();
      final starts = sidecar.starts;
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      await sidecar.cancel();
      await landed(navigation);
      expect(warmEnd('song-1')['outcome'], 'error');
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(sidecar.starts, lessThanOrEqualTo(starts + 2));
    });

    test('no first chunk within the load cap: timeout, and the stall '
        'watchdog allowance is spent', () async {
      await setUpCold();
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      await landed(navigation);
      expect(warmEnd('song-1')['outcome'], 'timeout');
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(
        handler.debugFirstByteAllowanceUsed.where((k) => k.endsWith(':song-1')),
        hasLength(1),
      );
    });

    test('another navigation during the wait supersedes it: the new target '
        'replaces the sidecar and the first target is never opened', () async {
      await setUpCold();
      final indexes = <int?>[];
      final sub = player.indexEvents.stream.listen(indexes.add);
      addTearDown(sub.cancel);
      final first = handler.skipToNext();
      await onSidecar('song-1');
      final second = handler.playFromIndex(2);
      await onSidecar('song-2');
      sidecar.bytes = 4096;
      await sidecar.finish();
      await first;
      await second;
      await settleQueue(handler);
      expect(warmEnd('song-1')['outcome'], 'superseded');
      expect(handler.snapshot.currentSongId, 'song-2');
      expect(indexes, isNot(contains(1)));
    });

    test('a seek during the wait is applied once the target lands', () async {
      await setUpCold();
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      unawaited(handler.seek(const Duration(seconds: 5)));
      await pumpEventQueue(times: 20);
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.position.inSeconds, 5);
    });

    test('the old song reaching its end under the mute does not advance '
        'or unmute', () async {
      await setUpCold();
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      player.finishCurrentTrack();
      await pumpEventQueue();
      expect(player.index, 0);
      expect(player.state, isNot(ProcessingState.completed));
      expect(handler.snapshot.isLoading, isTrue);
      expect(player.volume, 0);
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(player.volume, 1.0);
    });

    test('Back onto a cold song and a queue tap wait the same way', () async {
      await setUpCold(startIndex: 3);
      for (final (go, id) in <(Future<void> Function(), String)>[
        (handler.skipToPrevious, 'song-2'),
        (() => handler.playFromIndex(5), 'song-5'),
      ]) {
        final navigation = go();
        await onSidecar(id);
        await pumpEventQueue();
        expect(player.volume, 0, reason: id);
        sidecar.bytes = 4096;
        await sidecar.finish();
        await landed(navigation);
        expect(handler.snapshot.currentSongId, id);
        expect(warmEnd(id)['outcome'], 'complete');
        sidecar.bytes = 0;
      }
    });

    test('Back onto a song whose swap runs inside the jump, with an index that '
        'follows late, names and writes no other song (#1898)', () async {
      final scrobbles = NoopScrobbleService();
      await setUpCold(startIndex: 3, scrobbles: scrobbles);
      final named = <String?>[];
      final items = handler.mediaItem.listen((item) => named.add(item?.id));
      addTearDown(items.cancel);
      player.indexFollowsLate = true;
      final navigation = handler.skipToPrevious();
      await onSidecar('song-2');
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      await idle(500);
      expect(warmEnd('song-2')['outcome'], 'complete');
      expect(isFile(2), isTrue);
      final history = await database.select(database.playHistoryTable).get();
      expect(named, isNot(contains('song-4')));
      expect(history.map((row) => row.songId), isNot(contains('song-4')));
      expect(scrobbles.nowPlaying, isNot(contains('song-4')));
      expect(handler.mediaItem.value?.id, 'song-2');
      expect(handler.snapshot.currentSongId, 'song-2');
      expect(player.index, 2);
    });

    test('the sidecar ends without a pending swap but with a file on disk: '
        'answered after the guard, not an error', () async {
      await setUpCold();
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      File(sidecar.path!).writeAsBytesSync(List.filled(64, 1));
      final ended = Stopwatch()..start();
      await sidecar.cancel();
      await landed(navigation);
      expect(ended.elapsed, greaterThanOrEqualTo(guard));
      expect(warmEnd('song-1')['outcome'], 'answered');
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('a finished download whose swap does not happen still waits the '
        'guard before the URL opens', () async {
      await setUpCold();
      probe.streamOnly.add('song-1');
      final seeks = player.seekCalls;
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      sidecar.bytes = 4096;
      final finished = Stopwatch()..start();
      await sidecar.finish();
      await idle(150);
      expect(player.seekCalls, seeks);
      await landed(navigation);
      expect(finished.elapsed, greaterThanOrEqualTo(guard));
      await settleQueue(handler);
      expect(warmEnd('song-1')['outcome'], 'answered');
      expect(isFile(1), isFalse);
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('a failing inline repair does not fail the navigation', () async {
      await setUpCold(
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 1500),
          reset: Duration(milliseconds: 200),
          control: Duration(milliseconds: 200),
        ),
      );
      player.hang.add('insertAudioSources');
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      sidecar.bytes = 4096;
      await sidecar.finish();
      player.hang.clear();
      await landed(navigation);
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(handler.snapshot.isLoading, isFalse);
    });

    test('the entry the player is on never waits: a queue tap on the current '
        'row while its own sidecar runs mutes nothing and seeks at once '
        '(#692)', () async {
      await setUpCold(cold: false);
      await onSidecar('song-0');
      final seeks = player.seekCalls;
      final navigation = handler.skipToQueueItem(0);
      await pumpEventQueue();
      expect(player.volume, 1.0);
      final tapped = Stopwatch()..start();
      await landed(navigation);
      expect(tapped.elapsed, lessThan(guard));
      expect(player.seekCalls, seeks + 1);
      expect(
        records('remoteWarm').where((e) => e['songId'] == 'song-0'),
        isEmpty,
      );
      expect(handler.snapshot.currentSongId, 'song-0');
    });

    test('a native timeout inside the inline swap does not reload the queue '
        'onto the provisional target before the seek (#692)', () async {
      await setUpCold(
        hungLoadSongs: {},
        timeouts: const NavisPlaybackTimeouts(
          remoteLoad: Duration(milliseconds: 1500),
          load: Duration(milliseconds: 200),
          reset: Duration(milliseconds: 200),
          control: Duration(milliseconds: 200),
        ),
      );
      player.hang.add('insertAudioSources');
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      sidecar.bytes = 4096;
      await sidecar.finish();
      await until(
        () =>
            records('recovery')
                .any((e) => e['decision'] == 'playerOperationTimedOut'),
        reason: 'the insert timed out',
      );
      // The player rebuilt by the timeout is reloaded on the old song; the
      // navigation's own seek, not a reload, moves it to the target. The
      // timeout is traced before the recovery's awaits, so wait for the swap.
      await until(
        () => !identical(handler.debugActivePlayer, player),
        reason: 'the player was rebuilt',
      );
      final active = handler.debugActivePlayer as ControllableAudioPlayer;
      await until(() => active.sourceLoads == 1, reason: 'queue reload');
      expect(active.index, 0);
      expect(active.seekCalls, 0);
      player.hang.clear();
      await landed(navigation);
      expect(active.sourceLoads, 1);
      expect(active.seekCalls, 1);
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('the timeout allowance is marked under the live generation after a '
        'seek during the wait (#692)', () async {
      await setUpCold();
      final before = handler.debugTransportGeneration;
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      unawaited(handler.seek(const Duration(seconds: 5)));
      await pumpEventQueue(times: 20);
      final live = handler.debugTransportGeneration;
      expect(live, greaterThan(before + 1), reason: 'the seek moved it');
      await landed(navigation);
      expect(warmEnd('song-1')['outcome'], 'timeout');
      expect(handler.debugFirstByteAllowanceUsed, contains('$live:song-1'));
    });

    test('the old song re-published mid-wait (a premature departure) never '
        'refills over the target download (#692)', () async {
      await setUpCold();
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      final starts = sidecar.starts;
      handler.debugRepublishQueueItem(0);
      await pumpEventQueue();
      expect(sidecar.song, 'song-1');
      expect(sidecar.starts, starts);
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      expect(warmEnd('song-1')['outcome'], 'complete');
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('an old song without a sidecar path, re-published mid-wait, does '
        'not cancel the target download unless it warms the next song '
        '(#692)', () async {
      await setUpCold(plain: {'song-0'});
      final navigation = handler.playFromIndex(3);
      await onSidecar('song-3');
      final starts = sidecar.starts;
      handler.debugRepublishQueueItem(0);
      await pumpEventQueue();
      expect(sidecar.song, 'song-3');
      expect(sidecar.starts, starts);
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      expect(warmEnd('song-3')['outcome'], 'complete');
      expect(handler.snapshot.currentSongId, 'song-3');
    });

    test('a buffering bridge target under the mute never pauses its own '
        'download (#692)', () async {
      await setUpCold(bridged: {'song-1'});
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      player.state = ProcessingState.buffering;
      handler.debugRepublishQueueItem(1);
      await pumpEventQueue();
      expect(sidecar.paused, isFalse);
      player.state = ProcessingState.ready;
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('crossfade on: the old song reaching its fade point under the mute '
        'starts no fade', () async {
      await setUpCold(crossfade: true);
      final deck = handler.debugInactiveDeck! as ControllableAudioPlayer;
      final navigation = handler.skipToNext();
      await onSidecar('song-1');
      player.simulatedPosition = const Duration(hours: 1);
      await idle(250);
      expect(deck.playing, isFalse);
      sidecar.bytes = 4096;
      await sidecar.finish();
      await landed(navigation);
      expect(handler.snapshot.currentSongId, 'song-1');
    });
  });
}

/// Counts resolves and can answer a stream where a finished file would be.
class SwapProbeResolver extends GatedSourceResolver {
  new(super.delegate);
  final calls = <String>[];
  final streamOnly = <String>{};

  /// Ids resolved as a transcode bridge (a stream with a `bridgeFormat`).
  final bridge = <String>{};

  /// Ids resolved as a stream with no sidecar path (a non-external song).
  final plain = <String>{};

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    final resolved = await super.resolveForSong(
      song,
      preferLockCaching: preferLockCaching,
      allowStreaming: allowStreaming,
      transcodeOffset: transcodeOffset,
      fastSeekBridge: fastSeekBridge,
    );
    calls.add(song.id);
    if (resolved.kind == PlaybackSourceKind.file &&
        streamOnly.contains(song.id)) {
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: Uri.parse('https://fixture.invalid/stream?id=${song.id}'),
        metadata: const ResolvedPlaybackMetadata(isTranscoded: false),
      );
    }
    if (resolved.kind == PlaybackSourceKind.directStream &&
        plain.contains(song.id)) {
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: resolved.uri,
        metadata: resolved.metadata,
      );
    }
    if (resolved.kind == PlaybackSourceKind.directStream &&
        bridge.contains(song.id)) {
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: resolved.uri,
        metadata: resolved.metadata,
        sidecarCacheFilePath: resolved.sidecarCacheFilePath,
        sidecarStreamUri: resolved.sidecarStreamUri,
        positionOffset: resolved.positionOffset,
        bridgeFormat: 'opus',
        cachedFilePath: resolved.cachedFilePath,
      );
    }
    return resolved;
  }
}
