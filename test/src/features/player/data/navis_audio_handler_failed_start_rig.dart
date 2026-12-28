// A start that fails must not cut the queue down to its one song.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

List<String> ids(int n) => List<String>.generate(n, (i) => 'song-$i');

/// The server, shared by every player the handler builds.
class Outage {
  /// Loads answer with an error at once.
  bool refuse = false;

  /// Only this song is refused (a 404).
  String? refuseId;

  /// Holds the refused load of [refuseId] until completed, so a newer command
  /// can be issued while it is in flight.
  Completer<void>? refusalGate;
  final refusalEntered = Completer<void>();

  /// Loads never answer.
  bool hang = false;

  /// The native seek of a jump to a song whose data cannot come never returns.
  bool seekHangs = false;

  /// This song's source cannot be prepared (the lists are not yet cut).
  String? noSourceId;

  /// Holds the preparation of [prepGateId] until completed.
  Completer<void>? prepGate;
  String? prepGateId;

  /// These songs cannot be prepared for now.
  Set<String> away = {};

  /// This song cannot be prepared for now (offline).
  String? prepFailId;

  /// Every load the player was asked for: `song@seconds`.
  final loads = <String>[];

  /// Holds the native stop of a player that holds song-3 alone.
  Completer<void>? stopGate;
  final stopEntered = Completer<void>();

  /// The error of a refused load comes this long after it as well.
  Duration? lateError;

  void clear() {
    prepFailId = null;
    refuse = false;
    hang = false;
    seekHangs = false;
    refuseId = null;
    noSourceId = null;
  }
}

class Player extends ControllableAudioPlayer {
  new(this.outage);
  final Outage outage;
  int _load = 0;

  /// How often the player was emptied.
  int emptied = 0;

  @override
  Future<void> stop() async {
    final gate = outage.stopGate;
    if (gate != null && sourceIds.length == 1 && sourceIds.single == 'song-3') {
      if (!outage.stopEntered.isCompleted) outage.stopEntered.complete();
      await gate.future;
    }
    return super.stop();
  }

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    final load = ++_load;
    if (sources.isEmpty) emptied++;
    if (sources.isNotEmpty) {
      if (outage.hang) return Completer<Duration?>().future;
      final source = sources[initialIndex ?? 0] as IndexedAudioSource;
      final id = navisNativeSourceSongId(source)!;
      outage.loads.add('$id@${initialPosition?.inSeconds ?? 0}');
      final gate = outage.refusalGate;
      if (gate != null && outage.refuseId == id) {
        if (!outage.refusalEntered.isCompleted) {
          outage.refusalEntered.complete();
        }
        await gate.future;
        // As in just_audio, a newer load interrupts this one.
        if (load != _load) throw PlayerInterruptedException('superseded');
      }
      if (outage.refuse || outage.refuseId == id) {
        // A real load first reports loading, without the old error.
        errorCode = null;
        state = ProcessingState.loading;
        playbackEvents.add(playbackEvent);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        state = ProcessingState.idle;
        // just_audio keeps the new playlist after a load that failed.
        queuedSources = List<AudioSource>.of(sources);
        index = initialIndex ?? 0;
        // Android reports the failure as an event too.
        errorCode = 0;
        playbackEvents.add(playbackEvent);
        if (outage.lateError case final wait?) {
          errorCode = null;
          playbackEvents.add(playbackEvent);
          Timer(wait, () {
            errorCode = 1;
            playbackEvents.add(playbackEvent);
            errorCode = null;
          });
        }
        throw PlayerException(0, 'Source error', index);
      }
    }
    return super.setAudioSources(
      sources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      shuffleOrder: shuffleOrder,
    );
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (outage.seekHangs) return Completer<void>().future;
    // A native seek on an idle player does nothing.
    if (state == ProcessingState.idle) return;
    return super.seek(position, index: index);
  }
}

class Resolver extends GatedSourceResolver {
  new(super.delegate, this.outage);
  final Outage outage;

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    if (song.id == outage.prepGateId) await outage.prepGate?.future;
    if (outage.away.contains(song.id) || song.id == outage.prepFailId) {
      throw const PlaybackSourceTemporarilyUnavailableException('away');
    }
    if (song.id == outage.noSourceId) {
      throw const PlaybackSourceUnavailableException('gone');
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

typedef Rig = ({
  NavisAudioHandler handler,
  Outage outage,
  NavisDatabase db,
  List<Player> players,
});

Future<Rig> rig({
  required bool desktop,
  int count = 12,
  NoopScrobbleService? scrobbles,
  bool crossfade = false,
}) async {
  final directory = await Directory.systemTemp.createTemp('navis-failed-');
  final outage = Outage();
  final players = <Player>[];
  final (handler, _, db) = await createHandler(
    directory,
    count,
    desktopRuntimeOverride: desktop,
    sidecarStreams: desktop,
    cacheSongs: false,
    positionStreams: scrobbles != null || crossfade,
    crossfade: crossfade,
    scrobbleService: scrobbles,
    readApiClient: desktop
        ? null
        : () => SubsonicApiClient(
            idKey: '',
            baseUrl: 'https://example.com',
            authConfig: const SubsonicAuthConfig(
              username: 'a',
              password: 'b',
              apiVersion: '1.16.1',
            ),
            enableLogging: false,
          ),
    wrapResolver: (delegate) =>
        Resolver(desktop ? delegate : TranscodedLockResolver(delegate), outage),
    timeouts: const NavisPlaybackTimeouts(
      remoteStall: Duration(milliseconds: 300),
      load: Duration(milliseconds: 300),
      control: Duration(milliseconds: 150),
      reset: Duration(milliseconds: 150),
      remoteLoad: Duration(milliseconds: 600),
      retryDroppedSelection: false,
    ),
    deckFactory: () {
      final player = Player(outage);
      if (scrobbles != null || crossfade) {
        player.positionPlayer = HandlerPositionPlayer(player);
      }
      players.add(player);
      return player;
    },
  );
  addTearDown(() async {
    await handler.disposeHandler();
    await db.close();
    await directory.delete(recursive: true);
  });
  return (handler: handler, outage: outage, db: db, players: players);
}

Future<void> settleRig(Rig r) async {
  await Future<void>.delayed(const Duration(milliseconds: 100));
  await until(() => !r.handler.snapshot.isLoading);
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  await until(() => !r.handler.snapshot.isLoading);
}

Future<void> start(
  Rig r,
  List<String> songs,
  int at, {
  bool settle = true,
}) async {
  try {
    await r.handler.replaceQueue(
      songs,
      startIndex: at,
      expandMatchFlows: false,
    );
  } on Object {
    // A refused start throws; the queue is what is asserted.
  }
  if (settle) await settleRig(r);
}

Future<void> expectQueue(Rig r, List<String> queue, int row) async {
  final snapshot = r.handler.snapshot;
  expect(snapshot.queueSongIds, queue, reason: 'shown');
  expect(snapshot.currentIndex, row, reason: 'shown row');
  expect(snapshot.currentSongId, queue[row], reason: 'shown song');
  await r.handler.debugFlushQueuePersistence();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  await r.handler.debugFlushQueuePersistence();
  expect(await r.db.playQueueDao.getQueueSongIds(), queue, reason: 'saved');
  final state = await r.db.playQueueDao.getQueueState();
  expect(state?.currentIndex, row, reason: 'saved row');
}

/// Taps song-3 with its refused load held; [during] runs, then it fails.
Future<void> failWhileLoading(Rig r, Future<void> Function() during) async {
  final gate = Completer<void>();
  r.outage
    ..refuseId = 'song-3'
    ..refusalGate = gate;
  final first = start(r, ['song-3'], 0, settle: false);
  await r.outage.refusalEntered.future;
  final other = during();
  await Future<void>.delayed(const Duration(milliseconds: 30));
  gate.complete();
  await other;
  await first;
  await settleRig(r);
}

/// Nothing plays or says it plays, and the player holds nothing.
void expectNotPlaying(Rig r) {
  expect(r.handler.snapshot.playing, isFalse, reason: 'snapshot');
  expect(r.handler.playbackState.value.playing, isFalse, reason: 'session');
  expect(r.players.last.isPlaying, isFalse, reason: 'player');
  expect(r.players.last.sourceIds, isEmpty, reason: 'player sources');
}

Future<void> playAfterReconnect(Rig r, List<String> queue, int row) async {
  r.outage.clear();
  await r.handler.play();
  await settleRig(r);
  expect(r.handler.snapshot.playing, isTrue);
  await expectQueue(r, queue, row);
}

Future<void> editAndExpect(Rig r, List<String> queue, int row) async {
  await r.handler.addToQueue(['song-0'], expandMatchFlows: false);
  await settleRig(r);
  await expectQueue(r, [...queue, 'song-0'], row);
}

/// Next with a hung seek and a refused reload: the reported outage.
Future<void> refusedNext(Rig r) async {
  r.outage
    ..seekHangs = true
    ..refuse = true;
  unawaited(r.handler.skipToNext());
  await settleRig(r);
}

/// Starts song-4 of a new queue and returns while its refused load is in
/// flight; calling [release] lets it fail.
Future<(Future<void> old, void Function() release)> inFlightRefusal(
  Rig r,
) async {
  final gate = Completer<void>();
  r.outage
    ..refuseId = 'song-4'
    ..refusalGate = gate;
  final old = start(r, ids(12), 4, settle: false);
  await r.outage.refusalEntered.future;
  return (old, gate.complete);
}

/// The rows of cause.md: each leaves the queue listed with [row] current.
final rows =
    <String, ({int row, bool playing, Future<void> Function(Rig) fail})>{
      'first song of a new queue refused': (
        row: 4,
        playing: false,
        fail: (r) async {
          r.outage.refuse = true;
          await start(r, ids(12), 4);
        },
      ),
      'Next with a hung seek and a refused reload': (
        row: 6,
        playing: false,
        fail: (r) async {
          await start(r, ids(12), 5);
          await refusedNext(r);
        },
      ),
      'jump during the fill, target refused': (
        row: 8,
        // The player already holds song 8 and plays it without a load, so nothing
        // is refused here; a target it does not hold is test 7's large queue.
        playing: true,
        fail: (r) async {
          final gate = Completer<void>();
          final entered = Completer<void>();
          r.players.first
            ..appendGate = gate
            ..appendEntered = entered;
          unawaited(start(r, ids(12), 5, settle: false));
          await entered.future;
          r.outage.refuse = true;
          unawaited(r.handler.playFromIndex(8));
          gate.complete();
          await settleRig(r);
        },
      ),
    };

Future<Rig> seeded(
  bool desktop, {
  NoopScrobbleService? scrobbles,
  int at = 7,
}) async {
  final r = await rig(desktop: desktop, scrobbles: scrobbles);
  await start(r, ids(12), 5);
  await r.handler.pause();
  if (at > 0) await r.handler.debugActivePlayer.seek(Duration(seconds: at));
  await settleRig(r);
  return r;
}

/// Taps song-3, which is refused, and runs [act] while the player is still
/// being emptied of it: natively slow, or never ([hung]).
Future<void> during(
  Rig r,
  Future<void> Function() act, {
  bool hung = false,
}) async {
  final gate = r.outage.stopGate = Completer<void>();
  r.outage.refuseId = 'song-3';
  final first = start(r, ['song-3'], 0, settle: false);
  await r.outage.stopEntered.future;
  await Future<void>.delayed(const Duration(milliseconds: 5));
  // Not the outage any more, unless [act] makes one.
  r.outage
    ..clear()
    ..loads.clear();
  final acted = act().then((_) {}, onError: (Object _) {});
  await Future<void>.delayed(const Duration(milliseconds: 20));
  if (!hung) gate.complete();
  await acted;
  await first;
  await settleRig(r);
}

int nativeSeconds(Rig r) => r.handler.debugActivePlayer.position.inSeconds;

Future<Rig> seededAs(bool desktop, List<String> queue, int row, int at) async {
  final r = await rig(desktop: desktop, count: queue.length);
  await start(r, queue, row);
  await r.handler.pause();
  if (at > 0) await r.handler.debugActivePlayer.seek(Duration(seconds: at));
  await settleRig(r);
  return r;
}

Player native(Rig r) => r.handler.debugActivePlayer as Player;

String? nativeSong(Rig r) {
  final p = native(r);
  final at = p.currentIndex ?? 0;
  return at < 0 ? null : p.sourceIds.elementAtOrNull(at);
}

/// The old queue is in the player at its place.
void expectHeld(Rig r, String song, int at, {required bool playing}) {
  expect(nativeSong(r), song, reason: 'native song');
  expect(nativeSeconds(r), at, reason: 'native place');
  expect(native(r).isPlaying, playing, reason: 'native playing');
  expect(r.handler.snapshot.playing, playing, reason: 'snapshot playing');
  expect(r.handler.playbackState.value.playing, playing, reason: 'session');
  expect(r.handler.snapshot.position.inSeconds, at, reason: 'shown place');
}
