// Starts that fail (#1708), part 5 of 5. The rig is shared.
//
// The five parts have the same line count, padded below, so that
// tool/test_shards.sh ranks them together and puts each on its own shard.
//
//
//
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'navis_audio_handler_failed_start_rig.dart';
import 'navis_audio_handler_navigation_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AudioServicePlatform.instance = NoOpAudioService());

  for (final desktop in [false, true]) {
    final where = desktop ? 'desktop' : 'android';
    for (final MapEntry(key: name, value: (:row, :playing, :fail))
        in rows.entries) {
      test('1 $where: $name keeps the queue', () async {
        final r = await rig(desktop: desktop);
        await fail(r);
        await expectQueue(r, ids(12), row);
        expect(r.handler.snapshot.playing, playing);
        final state = await r.db.playQueueDao.getQueueState();
        expect(state?.positionMs, 0);
        await playAfterReconnect(r, ids(12), row);
        await editAndExpect(r, ids(12), row);
      });

      test('1 $where: $name, edit while still away', () async {
        final r = await rig(desktop: desktop);
        await fail(r);
        await editAndExpect(r, ids(12), row);
      });
    }

    test('11 $where: sign-out during a failing start keeps nothing', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      await failWhileLoading(r, r.handler.resetSession);

      expect(r.handler.snapshot.queueSongIds, isEmpty);
      await r.handler.debugFlushQueuePersistence();
      expect(await r.db.playQueueDao.getQueueSongIds(), isEmpty);
    });

    test('7 $where: a shuffled old queue comes back shuffled', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      await r.handler.setShuffleMode(AudioServiceShuffleMode.all);
      await settleRig(r);
      final shuffled = r.handler.snapshot.queueSongIds;
      final row = r.handler.snapshot.currentIndex!;
      r.outage.refuse = true;
      await start(r, ['song-3'], 0);
      await expectQueue(r, shuffled, row);
      expect((await r.db.playQueueDao.getQueueState())?.positionMs, 0);
      expect(
        r.handler.playbackState.value.shuffleMode,
        AudioServiceShuffleMode.all,
      );
      await r.handler.setShuffleMode(AudioServiceShuffleMode.none);
      await settleRig(r);
      expect(r.handler.snapshot.queueSongIds, ids(12));
    });

    test('7 $where: an edit during a failing start stays with the new queue, '
        'not the old one', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      final gate = Completer<void>();
      r.outage
        ..refuseId = 'song-3'
        ..refusalGate = gate;
      final tap = start(r, ['song-3'], 0, settle: false);
      await r.outage.refusalEntered.future;
      final edit = r.handler.addToQueue(['song-4'], expandMatchFlows: false);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      gate.complete();
      await tap;
      await edit;
      await settleRig(r);
      await expectQueue(r, ['song-3', 'song-4'], 0);
    });

    for (final (name, act) in <(String, Future<void> Function(Rig))>[
      ('Play', (r) => r.handler.play()),
      ('Stop', (r) => r.handler.stop()),
      (
        'a tap that cannot be prepared',
        (r) {
          r.outage.prepFailId = 'song-7';
          return start(r, ['song-7'], 0, settle: false);
        },
      ),
      (
        'a refused tap',
        (r) {
          r.outage.refuseId = 'song-7';
          return start(r, ['song-7'], 0, settle: false);
        },
      ),
    ]) {
      test(
        '17 $where: $name during the unload: the song counts once',
        () async {
          final scrobbles = NoopScrobbleService();
          final r = await rig(desktop: desktop, scrobbles: scrobbles);
          await r.db.customStatement('UPDATE songs SET duration = 600');
          await start(r, ids(12), 5);
          Future<void> tickAt(int seconds) async {
            (r.handler.debugActivePlayer as ControllableAudioPlayer)
              ..simulatedDuration = const Duration(minutes: 10)
              ..simulatedPosition = Duration(seconds: seconds);
            await Future<void>.delayed(const Duration(milliseconds: 420));
          }

          await r.handler.play();
          await settleRig(r);
          await tickAt(100);
          await tickAt(250);
          await during(r, () => act(r));
          r.outage.clear();
          await r.handler.play();
          await settleRig(r);
          await tickAt(260);
          await tickAt(420);
          await Future<void>.delayed(const Duration(seconds: 3));
          await tickAt(590);
          final rows = await r.db
              .customSelect(
                "SELECT * FROM play_history WHERE song_id = 'song-5'",
              )
              .get();
          expect(scrobbles.submissions, ['song-5']);
          expect(scrobbles.nowPlaying, ['song-5']);
          expect(rows.length, 1);
        },
      );
    }

    test(
      '24 $where: a queue whose reload failed comes back, not one from before it',
      () async {
        final r = await seeded(desktop);
        final gate = Completer<void>();
        r.outage
          ..refuseId = 'song-3'
          ..refusalGate = gate;
        final first = start(r, ['song-3'], 0, settle: false);
        await r.outage.refusalEntered.future;
        final previous = r.handler.skipToPrevious();
        r.outage.clear();
        r.outage.refusalGate = null;
        gate.complete();
        await previous;
        await first;
        await settleRig(r);
        expect(r.handler.snapshot.queueSongIds, ['song-3']);
        r.outage.refuse = true;
        try {
          await r.handler.switchOutput(() => Player(r.outage));
        } on Object {
          // The reload is refused.
        }
        await settleRig(r);
        await start(r, ['song-7'], 0);
        await expectQueue(r, ['song-3'], 0);
      },
    );

    test(
      '37 $where: an edit behind a refresh still stays with the new song',
      () async {
        final r = await seededAs(desktop, ids(12), 5, 7);
        await failWhileLoading(r, () async {
          unawaited(
            r.handler.refreshQueuedSongReplayGain().catchError((Object _) {}),
          );
          await r.handler.addToQueue(['song-0'], expandMatchFlows: false);
        });
        await expectQueue(r, ['song-3', 'song-0'], 0);
      },
    );

    for (final then in ['cannot be prepared', 'is given up by Stop']) {
      test('39 $where: a dropped tap over a failing start, then one that $then,'
          ' leaves no failed song in the player', () async {
        final r = await seededAs(desktop, ids(12), 5, 7);
        final gate = Completer<void>();
        r.outage
          ..refuseId = 'song-3'
          ..refusalGate = gate;
        final first = start(r, ['song-3'], 0, settle: false);
        await r.outage.refusalEntered.future;
        final song = (await r.db.libraryDao.getSongsByIds(['song-7'])).single;
        final attempt = r.handler.beginPlaybackSelection(
          'song-7',
          isExternal: false,
          song: song,
        );
        r.handler.notePlaybackSelectionStage(
          attempt,
          'provisionalPersistenceFailed',
        );
        final prep = r.outage.prepGate = Completer<void>();
        r.outage
          ..prepGateId = 'song-8'
          ..prepFailId = 'song-8';
        final second = start(r, ['song-8'], 0, settle: false);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        if (then == 'is given up by Stop') await r.handler.stop();
        prep.complete();
        await first;
        await second;
        await settleRig(r);
        expectNotPlaying(r);
        await expectQueue(r, ids(12), 5);
        await playAfterReconnect(r, ids(12), 5);
        expect(nativeSeconds(r), 7);
      });
    }

    test('40 $where: closing the app during the unload', () async {
      final r = await seededAs(desktop, ids(12), 5, 7);
      final gate = r.outage.stopGate = Completer<void>();
      r.outage.refuseId = 'song-3';
      final tap = start(r, ['song-3'], 0, settle: false);
      await r.outage.stopEntered.future;
      final closed = r.handler.disposeHandler();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gate.complete();
      await closed;
      await tap;
      expect(await r.db.playQueueDao.getQueueSongIds(), ids(12));
      expect((await r.db.playQueueDao.getQueueState())?.currentIndex, 5);
    });

    test('41 $where: the server dies under the playing song, a tap fails, the '
        'server is back: nothing starts by itself', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      await r.handler.play();
      await native(r).seek(const Duration(seconds: 7));
      r.outage.refuse = true;
      native(r)
        ..state = ProcessingState.idle
        ..errorCode = 1;
      native(r).playbackEvents.add(native(r).playbackEvent);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await start(r, ['song-3'], 0);
      r.outage
        ..clear()
        ..loads.clear();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(r.outage.loads, isEmpty);
      expectNotPlaying(r);
      await playAfterReconnect(r, ids(12), 5);
      expect(nativeSeconds(r), 7);
    });

    for (final at in [0, 7]) {
      test('48 $where: a refused output switch when the current song left the '
          'server goes on at the next one (@$at)', () async {
        final r = await seededAs(desktop, ids(12), 5, at);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        r.outage
          ..clear()
          ..noSourceId = 'song-5'
          ..refuse = true;
        await r.handler
            .switchOutput(() => Player(r.outage))
            .catchError((Object _) {});
        await settleRig(r);
        final left = ids(12)..removeAt(5);
        await expectQueue(r, left, 5);
        await playAfterReconnect(r, left, 5);
        expect(nativeSeconds(r), 0);
      });

      test('47 $where: a refused output switch while an earlier song is away '
          'keeps the row (@$at)', () async {
        final r = await seededAs(desktop, ids(12), 5, at);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        r.outage
          ..clear()
          ..away = {'song-2'}
          ..refuse = true;
        await r.handler
            .switchOutput(() => Player(r.outage))
            .catchError((Object _) {});
        await settleRig(r);
        await expectQueue(r, ids(12), 5);
        await playAfterReconnect(r, ids(12), 5);
        expect(nativeSeconds(r), at);
      });
    }

    test(
      '42 $where: a refused queue of several songs and its late error',
      () async {
        final r = await seededAs(desktop, ids(12), 5, 7);
        r.outage
          ..refuseId = 'song-9'
          ..lateError = const Duration(milliseconds: 20);
        await start(r, ['song-8', 'song-9', 'song-10'], 1, settle: false);
        r.outage
          ..clear()
          ..loads.clear();
        await settleRig(r);
        expect(r.outage.loads, isEmpty);
        await playAfterReconnect(r, ['song-8', 'song-9', 'song-10'], 1);
      },
    );
  }

  for (final desktop in [false, true]) {
    final w = desktop ? 'desktop' : 'android';

    for (final empty in [false, true]) {
      test('$w: an emptying ${empty ? 'replace' : 'Clear'} during a failing '
          'start drops the replaced queue for good', () async {
        final r = await rig(desktop: desktop);
        await start(r, ids(12), 5);
        await failWhileLoading(
          r,
          () => empty ? r.handler.replaceQueue([]) : r.handler.clearQueue(),
        );
        r.outage.refuse = true;
        try {
          await r.handler.addToQueue(['song-3'], expandMatchFlows: false);
        } on Object {
          // Refused.
        }
        await settleRig(r);
        await start(r, ['song-7'], 0);
        expect(r.handler.snapshot.queueSongIds, isNot(ids(12)));
      });
    }

    for (final next in ['Add to queue', 'Play Next']) {
      test('$w: Clear during a failing start, $next of that song fails, a tap '
          'fails: the cleared queue stays gone', () async {
        final r = await rig(desktop: desktop);
        await start(r, ids(12), 5);
        await failWhileLoading(r, () => r.handler.clearQueue());
        expect(r.handler.snapshot.queueSongIds, isEmpty);
        r.outage.refuse = true;
        try {
          await (next == 'Play Next'
              ? r.handler.playNext(['song-3'])
              : r.handler.addToQueue(['song-3'], expandMatchFlows: false));
        } on Object {
          // Refused.
        }
        await settleRig(r);
        await start(r, ['song-7'], 0);
        expect(r.handler.snapshot.queueSongIds, isNot(ids(12)));
      });
    }

    test('$w: a like given while the one song loads is on the queue that '
        'comes back', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      await failWhileLoading(
        r,
        () => r.handler.syncSongLikedState('song-5', liked: true),
      );
      await expectQueue(r, ids(12), 5);
      expect(r.handler.snapshot.isCurrentSongLiked, isTrue);
    });

    // Guard of `_restoreReplacedQueue`: only the newest load may restore.
    test('$w: a dropped second tap leaves the third to play', () async {
      final r = await seededAs(desktop, ids(12), 5, 7);
      final refusal = Completer<void>();
      final prep = Completer<void>();
      r.outage
        ..refuseId = 'song-3'
        ..refusalGate = refusal;
      final a = start(r, ['song-3'], 0, settle: false);
      await r.outage.refusalEntered.future;
      r.outage
        ..noSourceId = 'song-4'
        ..prepGateId = 'song-4'
        ..prepGate = prep;
      final b = start(r, ['song-4'], 0, settle: false);
      refusal.complete();
      await a;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final c = start(r, ['song-6'], 0, settle: false);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      prep.complete();
      await b;
      await c;
      await settleRig(r);
      expect(r.handler.snapshot.queueSongIds, ['song-6']);
      expect(r.handler.snapshot.playing, isTrue);
    });

    test(
      '$w: a station during a failing start drops the replaced queue',
      () async {
        final r = await rig(desktop: desktop);
        await start(r, ids(12), 5);
        await failWhileLoading(
          r,
          () => r.handler.playRadioStream(
            stationId: 's',
            stationName: 'Station',
            streamUrl: 'https://radio.example/s',
          ),
        );
        await settleRig(r);
        r.outage
          ..clear()
          ..refuse = true;
        try {
          await r.handler.addToQueue(['song-3'], expandMatchFlows: false);
        } on Object {
          // Refused.
        }
        await settleRig(r);
        await start(r, ['song-7'], 0);
        expect(r.handler.snapshot.queueSongIds, isNot(ids(12)));
      },
    );
  }
}
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
//
