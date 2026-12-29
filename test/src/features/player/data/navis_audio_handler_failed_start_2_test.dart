// Starts that fail (#1708), part 2 of 5. The rig is shared.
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
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';

import 'navis_audio_handler_failed_start_rig.dart';
import 'navis_audio_handler_navigation_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AudioServicePlatform.instance = NoOpAudioService());

  for (final desktop in [false, true]) {
    final where = desktop ? 'desktop' : 'android';
    test('2 $where: shuffle off after a failure restores the order', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      await r.handler.setShuffleMode(AudioServiceShuffleMode.all);
      await settleRig(r);
      final shuffled = r.handler.snapshot.queueSongIds;
      await refusedNext(r);
      expect(r.handler.snapshot.queueSongIds, shuffled);
      r.outage.clear();
      await r.handler.setShuffleMode(AudioServiceShuffleMode.none);
      await settleRig(r);
      expect(r.handler.snapshot.queueSongIds, ids(12));
    });

    test('3 $where: a newer replace during the failure wins', () async {
      final r = await rig(desktop: desktop);
      final (old, release) = await inFlightRefusal(r);
      final other = ids(12).reversed.toList();
      final newer = start(r, other, 2, settle: false);
      release();
      await old;
      await newer;
      await settleRig(r);
      await expectQueue(r, other, 2);
    });

    test('6 $where: a second failed jump keeps every song', () async {
      final r = await rig(desktop: desktop);
      r.outage.refuse = true;
      await start(r, ids(12), 4);
      await r.handler.skipToNext();
      await settleRig(r);
      // The new queue never loaded: a failed Next puts it back on its own row.
      expect(r.handler.snapshot.queueSongIds, ids(12));
      expect(r.handler.snapshot.currentIndex, 4);
      expect(await r.db.playQueueDao.getQueueSongIds(), ids(12));
      await playAfterReconnect(r, ids(12), 4);
    });

    for (final (count, target) in [(12, 8), (150, 120)]) {
      test('6 $where: a jump that fails while $count songs fill in leaves '
          'the saved queue alone', () async {
        final r = await rig(desktop: desktop, count: count);
        final gate = Completer<void>();
        final entered = Completer<void>();
        r.players.first
          ..appendGate = gate
          ..appendEntered = entered;
        unawaited(start(r, ids(count), 5, settle: false));
        await entered.future;
        r.outage.noSourceId = 'song-$target';
        unawaited(r.handler.playFromIndex(target));
        gate.complete();
        await settleRig(r);
        await r.handler.debugFlushQueuePersistence();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(await r.db.playQueueDao.getQueueSongIds(), ids(count));
      });
    }

    for (final (name, second) in <(String, Future<void> Function(Rig))>[
      (
        'cannot be prepared',
        (r) {
          r.outage.prepFailId = 'song-7';
          return start(r, ['song-7'], 0, settle: false);
        },
      ),
      ('is unknown', (r) => start(r, ['missing'], 0, settle: false)),
      (
        'cannot be saved',
        (r) async {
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
        },
      ),
    ]) {
      test('9 $where: a second tap that $name keeps the old queue', () async {
        final r = await rig(desktop: desktop);
        await start(r, ids(12), 5);
        await r.handler.pause();
        await r.players.first.seek(const Duration(seconds: 7));
        await settleRig(r);

        await failWhileLoading(r, () => second(r));

        expectNotPlaying(r);
        await expectQueue(r, ids(12), 5);
        r.outage.clear();
        await r.handler.play();
        await settleRig(r);
        expect(r.players.last.position, const Duration(seconds: 7));
        await expectQueue(r, ids(12), 5);
      });
    }

    test(
      '12 $where: the song of the queue that comes back counts once',
      () async {
        final scrobbles = NoopScrobbleService();
        final r = await rig(desktop: desktop, scrobbles: scrobbles);
        // Long enough to be submitted well before it ends.
        await r.db.customStatement('UPDATE songs SET duration = 600');
        await start(r, ids(12), 5);
        Future<void> tickAt(int seconds) async {
          (r.handler.debugActivePlayer as ControllableAudioPlayer)
            ..simulatedDuration = const Duration(minutes: 10)
            ..simulatedPosition = Duration(seconds: seconds);
          await Future<void>.delayed(const Duration(milliseconds: 420));
        }

        Future<int> plays() async =>
            (await r.db
                    .customSelect(
                      "SELECT * FROM play_history WHERE song_id = 'song-5'",
                    )
                    .get())
                .length;

        await r.handler.play();
        await settleRig(r);
        await tickAt(100);
        await tickAt(250);
        expect(scrobbles.submissions, ['song-5']);
        expect(await plays(), 1);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        r.outage.clear();
        await r.handler.play();
        await settleRig(r);
        await tickAt(260);
        await tickAt(420);
        // Past the moment a new listen ignores the position.
        await Future<void>.delayed(const Duration(seconds: 3));
        await tickAt(590);

        expect(scrobbles.submissions, ['song-5']);
        expect(scrobbles.nowPlaying, ['song-5']);
        expect(await plays(), 1);
      },
    );

    test('7 $where: a one-song queue that played is the one that comes '
        'back', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      await start(r, ['song-3'], 0);
      r.outage.refuse = true;
      await start(r, ['song-7'], 0);
      await expectQueue(r, ['song-3'], 0);
    });

    for (final (name, press, row)
        in <(String, Future<void> Function(Rig), int)>[
          ('Next', (r) => r.handler.skipToNext(), 6),
          ('Previous', (r) => r.handler.skipToPrevious(), 4),
        ]) {
      test('13 $where: $name goes on from the row that came back', () async {
        final r = await seeded(desktop, at: 0);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        r.outage.clear();
        await press(r);
        await settleRig(r);
        await expectQueue(r, ids(12), row);
      });
    }

    for (final at in [0, 7]) {
      for (final wait in [1, 60]) {
        test(
          '18 $where: a late error of the failed song ($wait ms) at $at s is not the old '
          "queue's",
          () async {
            final r = await seeded(desktop, at: at);
            r.outage
              ..refuseId = 'song-3'
              ..lateError = Duration(milliseconds: wait);
            final gate = r.outage.stopGate = Completer<void>();
            final tap = start(r, ['song-3'], 0, settle: false);
            await r.outage.stopEntered.future;
            r.outage
              ..clear()
              ..loads.clear();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            gate.complete();
            await tap;
            await settleRig(r);
            expect(
              r.outage.loads,
              isEmpty,
              reason: 'nothing reloads by itself',
            );
            expectNotPlaying(r);
            await playAfterReconnect(r, ids(12), 5);
            expect(nativeSeconds(r), at);
          },
        );
      }
    }

    test(
      '23 $where: a late error does not lose the place of the same song',
      () async {
        final r = await rig(desktop: desktop);
        await start(r, ids(12), 3);
        await r.handler.pause();
        await r.handler.debugActivePlayer.seek(const Duration(seconds: 7));
        await settleRig(r);
        r.outage
          ..refuseId = 'song-3'
          ..lateError = const Duration(milliseconds: 1);
        await start(r, ['song-3'], 0);
        r.outage.loads.clear();
        await settleRig(r);
        expect(r.outage.loads, isEmpty);
        await playAfterReconnect(r, ids(12), 3);
        expect(nativeSeconds(r), 7);
      },
    );

    for (final fail in ['refused', 'hung']) {
      test(
        '26 $where: Play the moment the old queue is back ($fail)',
        () async {
          final r = await seeded(desktop);
          // Play comes while the queue that came back is still being saved.
          if (fail == 'hung') {
            r.outage.hang = true;
          } else {
            r.outage.refuseId = 'song-3';
          }
          final tap = start(r, ['song-3'], 0, settle: false);
          await until(() => r.handler.snapshot.queueSongIds.length == 1);
          while (r.handler.snapshot.queueSongIds.length != 12) {
            await Future<void>.delayed(Duration.zero);
          }
          r.outage
            ..clear()
            ..loads.clear();
          final play = r.handler.play();
          await play;
          await tap;
          await settleRig(r);
          expect(r.outage.loads.first, 'song-5@7');
          expect((r.handler.debugActivePlayer as Player).isPlaying, isTrue);
          await expectQueue(r, ids(12), 5);
        },
      );
    }

    for (final at in [0, 7]) {
      for (final big in [false, true]) {
        final queue = ids(big ? 150 : 12);
        final row = big ? 70 : 5;
        for (final play in [null, true, false]) {
          test(
            '30 $where: an output switch (play: $play) queued behind the '
            'failing load keeps its queue ($row of ${queue.length} @$at)',
            () async {
              final r = await seededAs(desktop, queue, row, at);
              await failWhileLoading(
                r,
                () async => unawaited(
                  r.handler.switchOutput(() => Player(r.outage), play: play),
                ),
              );
              expectHeld(r, 'song-$row', at, playing: play ?? false);
              await expectQueue(r, queue, row);
            },
          );
        }

        test('31 $where: Resume queue behind the failing load keeps its queue '
            '($row of ${queue.length} @$at)', () async {
          final r = await seededAs(desktop, queue, row, at);
          // Pressed the moment the old queue is back: ahead of the unload.
          final gate = Completer<void>();
          r.outage
            ..refuseId = 'song-3'
            ..refusalGate = gate;
          final tap = start(r, ['song-3'], 0, settle: false);
          await r.outage.refusalEntered.future;
          unawaited(
            r.handler
                .prepareFromMediaId(AutoMediaRoot.resumeQueue)
                .catchError((Object _) {}),
          );
          await Future<void>.delayed(const Duration(milliseconds: 30));
          gate.complete();
          await tap;
          await settleRig(r);
          expect(r.handler.snapshot.playing, isFalse);
          expect(native(r).sourceIds, isNot(['song-3']));
          if (native(r).sourceIds.isNotEmpty) {
            expectHeld(r, 'song-$row', at, playing: false);
          }
          await expectQueue(r, queue, row);
        });
      }

      test('32 $where: a refused output switch behind the failing load, then '
          'Play (@$at)', () async {
        final r = await seededAs(desktop, ids(12), 5, at);
        await failWhileLoading(r, () async {
          r.outage.refuse = true;
          unawaited(
            r.handler
                .switchOutput(() => Player(r.outage))
                .catchError((Object _) {}),
          );
        });
        await expectQueue(r, ids(12), 5);
        await playAfterReconnect(r, ids(12), 5);
        expectHeld(r, 'song-5', at, playing: true);
      });

      test('33 $where: a queue with the song twice comes back on its own copy '
          'after an output switch (@$at)', () async {
        final queue = [...ids(12)..[2] = 'song-5'];
        final r = await seededAs(desktop, queue, 5, at);
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        r.outage.clear();
        await r.handler.switchOutput(() => Player(r.outage));
        await settleRig(r);
        expectHeld(r, 'song-5', at, playing: false);
        await expectQueue(r, queue, 5);
      });

      for (final (name, queue, row) in [
        ('in a queue', ids(12), 3),
        ('alone', ['song-3'], 0),
      ]) {
        for (final slow in [true, false]) {
          test('34 $where: a late error of the same song $name '
              '(${slow ? 'slow' : 'quick'} unload @$at)', () async {
            final r = await seededAs(desktop, ids(12), 3, 0);
            if (queue.length == 1) await start(r, queue, 0);
            await r.handler.pause();
            if (at > 0) await native(r).seek(Duration(seconds: at));
            await settleRig(r);
            r.outage
              ..refuseId = 'song-3'
              ..lateError = const Duration(milliseconds: 20)
              ..loads.clear();
            Completer<void>? gate;
            final Future<void> tap;
            if (slow) {
              // The old player holds song-3 alone too: only the failed one is
              // held back.
              tap = start(r, ['song-3'], 0, settle: false);
              if (queue.length > 1) {
                gate = r.outage.stopGate = Completer<void>();
                await r.outage.stopEntered.future;
              }
            } else {
              tap = start(r, ['song-3'], 0, settle: false);
            }
            await until(() => r.outage.loads.isNotEmpty);
            await Future<void>.delayed(const Duration(milliseconds: 15));
            r.outage
              ..clear()
              ..loads.clear();
            await Future<void>.delayed(const Duration(milliseconds: 80));
            gate?.complete();
            await tap;
            await settleRig(r);
            expect(r.outage.loads, isEmpty, reason: 'nothing by itself');
            expectNotPlaying(r);
            await expectQueue(r, queue, row);
            await playAfterReconnect(r, queue, row);
            expect(nativeSeconds(r), at);
          });
        }
      }

      test(
        '38 $where: a seek of the queue that came back is taken (@$at)',
        () async {
          final r = await seededAs(desktop, ids(12), 5, at);
          r.outage.refuseId = 'song-3';
          await start(r, ['song-3'], 0);
          r.outage
            ..clear()
            ..loads.clear();
          await r.handler.seek(const Duration(seconds: 33));
          await settleRig(r);
          expect(r.outage.loads, contains('song-5@$at'));
          if (desktop) expectHeld(r, 'song-5', 33, playing: false);
          await expectQueue(r, ids(12), 5);
        },
      );
    }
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
