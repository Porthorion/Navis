// Starts that fail (#1708), part 3 of 5. The rig is shared.
//
// The five parts have the same line count, padded below, so that
// tool/test_shards.sh ranks them together and puts each on its own shard.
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
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'navis_audio_handler_failed_start_rig.dart';
import 'navis_audio_handler_navigation_harness.dart';

Future<void> attempted(Future<void> command) =>
    command.then((_) {}, onError: (Object _) {});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AudioServicePlatform.instance = NoOpAudioService());

  for (final desktop in [false, true]) {
    final where = desktop ? 'desktop' : 'android';
    test('3 $where: a newer Next during the failure wins', () async {
      final r = await rig(desktop: desktop);
      final (old, release) = await inFlightRefusal(r);
      final next = r.handler.skipToNext();
      release();
      await old;
      await next;
      await settleRig(r);
      await expectQueue(r, ids(12), 5);
    });

    test('4 $where: a failure before the cut changes nothing', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      r.outage.noSourceId = 'song-2';
      await start(r, ids(12).reversed.toList(), 9);
      expect(r.handler.snapshot.queueSongIds, ids(12));
      expect(await r.db.playQueueDao.getQueueSongIds(), ids(12));
    });

    test('6 $where: Next three times while away, then reconnect', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      for (var i = 0; i < 3; i++) {
        await refusedNext(r);
      }
      // The first one lists song 6; the later ones fail on a queue the player
      // does not hold and leave it there.
      await expectQueue(r, ids(12), 6);
      await playAfterReconnect(r, ids(12), 6);
    });

    // A restored queue does not play: not now, not after an output switch.
    for (final (name, fail) in <(String, Future<void> Function(Rig))>[
      (
        'it was playing',
        (r) async {
          r.outage.refuseId = 'song-3';
          await start(r, ['song-3'], 0);
        },
      ),
      (
        'it was playing and the start hangs',
        (r) async {
          r.outage.hang = true;
          await start(r, ['song-3'], 0);
        },
      ),
      (
        'Play was pressed during the start',
        (r) async {
          await r.handler.pause();
          await failWhileLoading(r, () async => unawaited(r.handler.play()));
        },
      ),
    ]) {
      test(
        '8 $where: the queue that comes back does not play, $name',
        () async {
          final r = await rig(desktop: desktop);
          await start(r, ids(12), 5);
          await fail(r);

          expectNotPlaying(r);
          await expectQueue(r, ids(12), 5);
          r.outage.clear();
          r.outage.loads.clear();
          await r.handler.play();
          await settleRig(r);
          expect(r.handler.snapshot.playing, isTrue);
          expect(r.outage.loads.first, 'song-5@0');
          await expectQueue(r, ids(12), 5);
        },
      );
    }

    test('10 $where: the queue comes back where it was when the new song '
        'took over', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      final gate = Completer<void>();
      r.outage
        ..prepGate = gate
        ..prepGateId = 'song-3'
        ..refuseId = 'song-3';
      final tap = start(r, ['song-3'], 0, settle: false);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Play goes on into the next song while the tapped one is prepared.
      await r.players.first.seek(
        const Duration(seconds: 40),
        index: r.players.first.currentIndex! + 1,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      gate.complete();
      await tap;
      await settleRig(r);

      await expectQueue(r, ids(12), 6);
      final state = await r.db.playQueueDao.getQueueState();
      expect(state?.positionMs, 40000);
    });

    test('7 $where: a Stop keeps the queue that was coming', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      final gate = Completer<void>();
      r.outage
        ..refuseId = 'song-3'
        ..refusalGate = gate;
      final first = start(r, ['song-3'], 0, settle: false);
      await r.outage.refusalEntered.future;
      final stop = r.handler.stop();
      r.outage
        ..refuse = true
        ..refusalGate = null;
      gate.complete();
      await stop;
      await first;
      await settleRig(r);
      await start(r, ['song-7'], 0);
      await expectQueue(r, ['song-3'], 0);
    });

    test('7 $where: Repeat pressed during a failing start stays', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      final gate = Completer<void>();
      r.outage
        ..refuseId = 'song-3'
        ..refusalGate = gate;
      final tap = start(r, ['song-3'], 0, settle: false);
      await r.outage.refusalEntered.future;
      final press = r.handler.setRepeatMode(AudioServiceRepeatMode.one);
      gate.complete();
      await press;
      await tap;
      await settleRig(r);
      await expectQueue(r, ids(12), 5);
      final state = await r.db.playQueueDao.getQueueState();
      expect(state?.repeatMode.name, 'one');
    });

    for (final when in ['slow', 'hung', 'after']) {
      test('28 $where: a seek of the queue that came back ($when)', () async {
        final r = await seeded(desktop);
        Future<void> seek() => r.handler.seek(const Duration(seconds: 33));
        if (when == 'after') {
          r.outage.refuseId = 'song-3';
          await start(r, ['song-3'], 0);
          r.outage
            ..clear()
            ..loads.clear();
          await seek();
          await settleRig(r);
        } else {
          await during(r, seek, hung: when == 'hung');
        }
        // The same place whether the seek met the unload or came after it. Both
        // load the queue; in the transcoded rig the seek after that load fails.
        expect(
          r.handler.snapshot.position,
          Duration(seconds: desktop ? 33 : 7),
        );
        await expectQueue(r, ids(12), 5);
        await r.handler.play();
        await settleRig(r);
        await expectQueue(r, ids(12), 5);
      });
    }

    for (final (name, alias, back) in [
      ('a waiting song', {'song-9': 'song-1'}, ids(12)..[9] = 'song-1'),
      ('the current song', {'song-5': 'song-1'}, ids(12)..[5] = 'song-1'),
      ('the tapped song', {'song-3': 'song-1'}, ids(12)..[3] = 'song-1'),
    ]) {
      test(
        '35 $where: a sync that renames $name during the failing load',
        () async {
          final r = await seededAs(desktop, ids(12), 5, 7);
          await failWhileLoading(
            r,
            () => r.handler.applySongIdentityAliases(alias),
          );
          await expectQueue(r, back, 5);
          await playAfterReconnect(r, back, 5);
          expect(nativeSeconds(r), 7);
        },
      );

      test(
        '36 $where: a sync that renames $name between two failing taps',
        () async {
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
          gate.complete();
          // The lane is free while song-7 is being saved.
          await until(() => r.handler.debugQueueLaneIdle);
          await r.handler.applySongIdentityAliases(alias);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(r.handler.snapshot.queueSongIds.length, 1);
          r.handler.notePlaybackSelectionStage(
            attempt,
            'provisionalPersistenceFailed',
          );
          await first;
          await settleRig(r);
          await expectQueue(r, back, 5);
          await playAfterReconnect(r, back, 5);
          expect(nativeSeconds(r), 7);
        },
      );
    }

    test('37 $where: a ReplayGain refresh during the failing load', () async {
      final r = await seededAs(desktop, ids(12), 5, 7);
      await failWhileLoading(
        r,
        () async => unawaited(
          r.handler.refreshQueuedSongReplayGain().catchError((Object _) {}),
        ),
      );
      await expectQueue(r, ids(12), 5);
    });

    for (final at in [0, 7]) {
      test('43 $where: an old failed Play does not make the queue that came '
          'back deaf to a seek (@$at)', () async {
        final r = await seededAs(desktop, ids(12), 5, 7);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        // Its own Play fails too, then all is well again.
        r.outage.refuse = true;
        await r.handler.play();
        await settleRig(r);
        await expectQueue(r, ids(12), 5);
        r.outage.clear();
        await start(r, ids(12), 6);
        await r.handler.pause();
        if (at > 0) await native(r).seek(Duration(seconds: at));
        await settleRig(r);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        r.outage
          ..clear()
          ..loads.clear();
        await r.handler.seek(const Duration(seconds: 33));
        await settleRig(r);
        expect(r.outage.loads, contains('song-6@$at'));
        await expectQueue(r, ids(12), 6);
      });

      test('44 $where: Play while the player is emptied, then a late error '
          'of the same song (@$at)', () async {
        final r = await seededAs(desktop, ids(12), 3, at);
        r.outage
          ..refuseId = 'song-3'
          ..lateError = const Duration(milliseconds: 40);
        final gate = r.outage.stopGate = Completer<void>();
        final tap = start(r, ['song-3'], 0, settle: false);
        await r.outage.stopEntered.future;
        r.outage
          ..clear()
          ..loads.clear();
        final play = r.handler.play();
        await Future<void>.delayed(const Duration(milliseconds: 80));
        gate.complete();
        await play;
        await tap;
        await settleRig(r);
        expect(r.outage.loads, ['song-3@$at']);
        expectHeld(r, 'song-3', at, playing: true);
        await expectQueue(r, ids(12), 3);
      });

      // true is the open question of plan-1708-round4.md: a liked song that can
      // play takes the place of the queue, as after a cold start.
      for (final liked in [false]) {
        test(
          '45 $where: no song can play when Play is pressed on the queue '
          'that came back (@$at${liked ? ', a liked one can' : ''})',
          () async {
            final r = await rig(desktop: desktop, count: 14);
            await start(r, ids(12), 5);
            await r.handler.pause();
            if (at > 0) await native(r).seek(Duration(seconds: at));
            await settleRig(r);
            await r.db.customStatement('DELETE FROM play_history');
            if (liked) {
              await r.db.customStatement(
                "UPDATE songs SET starred = 1700000000 WHERE id = 'song-13'",
              );
            }
            r.outage.refuseId = 'song-3';
            await start(r, ['song-3'], 0);
            r.outage
              ..clear()
              ..away = {...ids(liked ? 13 : 14)};
            await r.handler.play();
            await settleRig(r);
            await expectQueue(r, ids(12), 5);
            r.outage.away = {};
            await playAfterReconnect(r, ids(12), 5);
            expect(nativeSeconds(r), at);
          },
        );
      }

      test('46 $where: two failing taps in a row, then a refused output '
          'switch, an edit and Play (@$at)', () async {
        final r = await seededAs(desktop, ids(150), 70, at);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        r.outage.refuseId = 'song-4';
        await start(r, ['song-4'], 0);
        r.outage.refuse = true;
        await r.handler
            .switchOutput(() => Player(r.outage))
            .catchError((Object _) {});
        await settleRig(r);
        await expectQueue(r, ids(150), 70);
        await r.handler.removeAt(2);
        await settleRig(r);
        final left = ids(150)..removeAt(2);
        await expectQueue(r, left, 69);
        await r.handler.removeAt(2);
        await settleRig(r);
        left.removeAt(2);
        await expectQueue(r, left, 68);
        await playAfterReconnect(r, left, 68);
        expect(nativeSeconds(r), at);
      });
    }

    for (final at in [0, 7]) {
      test('50 $where: a seek after a hung start, while no song can play, '
          'loads and moves nothing (@$at)', () async {
        final r = await seededAs(desktop, ids(12), 5, at);
        r.outage.hang = true;
        await start(r, ['song-3'], 0);
        await expectQueue(r, ids(12), 5);
        r.outage
          ..clear()
          ..away = {...ids(12)}
          ..loads.clear();
        final before = r.players.length;
        unawaited(r.handler.seek(const Duration(seconds: 33)));
        await settleRig(r);
        expect(r.outage.loads, isEmpty);
        expect(r.players.length, before, reason: 'no player rebuilt');
        await expectQueue(r, ids(12), 5);
        r.outage.away = {};
        await playAfterReconnect(r, ids(12), 5);
        expect(nativeSeconds(r), anyOf(at, 33));
      });
    }

    test('55 $where: closing the app while the unload waits', () async {
      final r = await seededAs(desktop, ids(12), 5, 7);
      final gate = Completer<void>();
      r.outage
        ..refuseId = 'song-3'
        ..refusalGate = gate;
      final tap = start(r, ['song-3'], 0, settle: false);
      await r.outage.refusalEntered.future;
      // Ahead of the unload, and still loading when the app closes.
      final load = Completer<void>();
      final entered = Completer<void>();
      late Player next;
      unawaited(
        r.handler
            .switchOutput(
              () => next = Player(r.outage)
                ..loadGate = load
                ..loadEntered = entered,
            )
            .catchError((Object _) {}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      gate.complete();
      await entered.future;
      final emptied = next.emptied;
      final closed = r.handler.disposeHandler();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      load.complete();
      await closed;
      await tap;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(next.emptied, emptied, reason: 'nothing touches the player');
      expect(await r.db.playQueueDao.getQueueSongIds(), ids(12));
    });

    // Either takes the old queue's place at once, also when a tap that cannot
    // be prepared overtakes it (#1708).
    for (final station in [false, true]) {
      final what = station ? 'a station' : 'an empty replace';
      test(
        '$where: $what, then a failing tap, leaves the old queue gone',
        () async {
          final r = await seeded(desktop);
          await failWhileLoading(r, () async {
            r.outage.prepFailId = 'song-4';
            final first = attempted(
              station
                  ? r.handler.playRadioStream(
                      stationId: 's',
                      stationName: 'S',
                      streamUrl: 'https://example.com/s',
                    )
                  : r.handler.replaceQueue(const []),
            );
            final tap = start(r, ['song-4'], 0, settle: false);
            await first;
            await tap;
          });
          expect(r.handler.snapshot.queueSongIds, isNot(ids(12)));
        },
      );
    }
  }
}
