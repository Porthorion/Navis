// Starts that fail (#1708), part 4 of 5. The rig is shared.
//
// The five parts have the same line count, padded below, so that
// tool/test_shards.sh ranks them together and puts each on its own shard.
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:just_audio/just_audio.dart';

import 'navis_audio_handler_failed_start_rig.dart';
import 'navis_audio_handler_navigation_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AudioServicePlatform.instance = NoOpAudioService());

  for (final desktop in [false, true]) {
    final where = desktop ? 'desktop' : 'android';
    test('6 $where: three rapid Next while away, then reconnect', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      r.outage
        ..seekHangs = true
        ..refuse = true;
      for (var i = 0; i < 3; i++) {
        unawaited(r.handler.skipToNext());
      }
      await settleRig(r);
      await expectQueue(r, ids(12), 8);
      await playAfterReconnect(r, ids(12), 8);
    });

    // #1708: the queue a new one replaced comes back when its start fails.
    for (final (name, fail) in <(String, Future<void> Function(Rig))>[
      (
        'a one-song start that is refused',
        (r) async {
          r.outage.refuse = true;
          await start(r, ['song-3'], 0);
        },
      ),
      (
        'a one-song start that hangs',
        (r) async {
          r.outage.hang = true;
          await start(r, ['song-3'], 0);
        },
      ),
      (
        'two taps in a row that both fail',
        (r) async {
          final gate = Completer<void>();
          r.outage
            ..refuseId = 'song-3'
            ..refusalGate = gate;
          unawaited(start(r, ['song-3'], 0, settle: false));
          await r.outage.refusalEntered.future;
          r.outage
            ..refuse = true
            ..refusalGate = null;
          final second = start(r, ['song-7'], 0);
          gate.complete();
          await second;
        },
      ),
    ]) {
      test('7 $where: $name keeps the old queue', () async {
        final r = await rig(desktop: desktop);
        await start(r, ids(12), 5);
        await r.handler.pause();
        // The player's own seek: a handler seek reloads a transcoded stream.
        await r.players.first.seek(const Duration(seconds: 7));
        await r.handler.setRepeatMode(AudioServiceRepeatMode.one);
        await settleRig(r);

        await fail(r);

        expect(r.handler.snapshot.playing, isFalse);
        await expectQueue(r, ids(12), 5);
        final state = await r.db.playQueueDao.getQueueState();
        expect(state?.positionMs, 7000, reason: 'saved position');
        expect(state?.repeatMode.name, 'one');
        expect(r.handler.playbackState.value.repeatMode.name, 'one');

        r.outage.clear();
        await r.handler.play();
        await settleRig(r);
        expect(r.handler.snapshot.playing, isTrue);
        expect(r.players.last.position, const Duration(seconds: 7));
        await expectQueue(r, ids(12), 5);
      });
    }

    test('7 $where: a new queue of several songs that is refused stays '
        'listed', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      r.outage.refuse = true;
      await start(r, ['song-3', 'song-2', 'song-1'], 1);
      await expectQueue(r, ['song-3', 'song-2', 'song-1'], 1);
    });

    test('7 $where: after a station, a failed start gives back the song that '
        'was coming', () async {
      final r = await rig(desktop: desktop);
      await start(r, ids(12), 5);
      final gate = Completer<void>();
      r.outage
        ..refuseId = 'song-3'
        ..refusalGate = gate;
      final first = start(r, ['song-3'], 0, settle: false);
      await r.outage.refusalEntered.future;
      final radio = r.handler.playRadioStream(
        stationId: 'r',
        stationName: 'R',
        streamUrl: 'https://example.com/live',
      );
      r.outage
        ..refuse = true
        ..refusalGate = null;
      gate.complete();
      await first;
      try {
        await radio;
      } on Object {
        // The station cannot load either.
      }
      await settleRig(r);
      await start(r, ['song-7'], 0);
      await expectQueue(r, ['song-3'], 0);
    });

    test('15 $where: shuffle during the unload stays on', () async {
      final r = await seeded(desktop);
      await during(
        r,
        () => r.handler.setShuffleMode(AudioServiceShuffleMode.all),
      );
      expect(
        r.handler.playbackState.value.shuffleMode,
        AudioServiceShuffleMode.all,
      );
      expect(r.handler.snapshot.queueSongIds.toSet(), ids(12).toSet());
      expect(r.handler.snapshot.currentSongId, 'song-5');
    });

    test(
      '16 $where: Play then Pause during the unload leaves no start for later',
      () async {
        final r = await seeded(desktop);
        await during(r, () async {
          await r.handler.play();
          await r.handler.pause();
        });
        await r.handler.switchOutput(() => Player(r.outage));
        await settleRig(r);
        expect(r.handler.snapshot.playing, isFalse);
        await expectQueue(r, ids(12), 5);
      },
    );

    for (final (name, second) in [('armed', 52), ('running', 57)]) {
      test('22 $where: a refused tap with a cross-fade $name', () async {
        final r = await rig(desktop: desktop, crossfade: true);
        await r.db.customStatement('UPDATE songs SET duration = 60');
        await start(r, ids(12), 5);
        await r.handler.play();
        await settleRig(r);
        for (final at in [40, second, second]) {
          (r.handler.debugActivePlayer as ControllableAudioPlayer)
            ..simulatedDuration = const Duration(minutes: 1)
            ..simulatedPosition = Duration(seconds: at);
          await Future<void>.delayed(const Duration(milliseconds: 420));
        }
        r.outage.refuseId = 'song-3';
        await start(r, ['song-3'], 0);
        expect(r.handler.snapshot.queueSongIds, ids(12));
        expect([for (final p in r.players) p.isPlaying], everyElement(isFalse));
        expect(
          (r.handler.debugInactiveDeck as ControllableAudioPlayer?)?.isPlaying,
          isNot(true),
        );
        final row = r.handler.snapshot.currentIndex!;
        r.outage
          ..clear()
          ..loads.clear();
        await r.handler.play();
        await settleRig(r);
        expect(r.outage.loads.first, startsWith('song-$row@'));
        expect(r.players.where((p) => p.isPlaying).length, 1);
      });
    }

    test('21 $where: a station that cannot start', () async {
      final r = await seeded(desktop);
      r.outage.refuse = true;
      try {
        await r.handler.playRadioStream(
          stationId: 'r',
          stationName: 'R',
          streamUrl: 'https://example.com/live',
        );
      } on Object {
        // Refused.
      }
      await settleRig(r);
      r.outage.clear();
      await r.handler.skipToNext();
      await settleRig(r);
      await expectQueue(r, ids(12), 6);
    });

    test(
      '37 $where: a ReplayGain refresh while the song is prepared',
      () async {
        final r = await seededAs(desktop, ids(12), 5, 7);
        final gate = Completer<void>();
        r.outage
          ..refuseId = 'song-3'
          ..prepGateId = 'song-3'
          ..prepGate = gate;
        final tap = start(r, ['song-3'], 0, settle: false);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        unawaited(
          r.handler.refreshQueuedSongReplayGain().catchError((Object _) {}),
        );
        gate.complete();
        await tap;
        await settleRig(r);
        await expectQueue(r, ids(12), 5);
      },
    );

    for (final (name, load) in <(String, Future<void> Function(Rig))>[
      ('Play of the queue that came back', (r) => r.handler.play()),
      (
        'a new queue of several songs',
        (r) => start(r, ['song-5', 'song-6', 'song-7'], 0, settle: false),
      ),
      (
        'an output switch',
        (r) => r.handler
            .switchOutput(() => Player(r.outage))
            .catchError((Object _) {}),
      ),
    ]) {
      for (final at in [0, 7]) {
        test(
          '49 $where: a seek while $name fails to load ends with it (@$at)',
          () async {
            final r = await seededAs(desktop, ids(12), 5, at);
            r.outage.refuseId = 'song-3';
            await start(r, ['song-3'], 0);
            final gate = Completer<void>();
            r.outage
              ..clear()
              ..refusalGate = gate
              ..refuseId = 'song-5'
              ..loads.clear();
            final loading = load(r);
            await until(() => r.outage.loads.isNotEmpty);
            final watch = Stopwatch()..start();
            final seek = r.handler.seek(const Duration(seconds: 33));
            await Future<void>.delayed(const Duration(milliseconds: 20));
            gate.complete();
            await seek.timeout(const Duration(seconds: 5), onTimeout: () {});
            expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
            await loading;
            await settleRig(r);
            await playAfterReconnect(
              r,
              name.startsWith('a new')
                  ? ['song-5', 'song-6', 'song-7']
                  : ids(12),
              name.startsWith('a new') ? 0 : 5,
            );
          },
        );
      }
    }

    for (final at in [0, 7]) {
      test('51 $where: Play the moment a shuffled queue on Repeat One is back '
          'keeps both, and its unshuffled order (@$at)', () async {
        final r = await seededAs(desktop, ids(12), 5, 0);
        await r.handler.setShuffleMode(AudioServiceShuffleMode.all);
        await r.handler.setRepeatMode(AudioServiceRepeatMode.one);
        await settleRig(r);
        if (at > 0) await native(r).seek(Duration(seconds: at));
        await settleRig(r);
        final shuffled = [...r.handler.snapshot.queueSongIds];
        expect(shuffled, isNot(ids(12)));
        r.outage.refuseId = 'song-3';
        final tap = start(r, ['song-3'], 0, settle: false);
        await until(() => r.handler.snapshot.queueSongIds.length == 1);
        while (r.handler.snapshot.queueSongIds.length != 12) {
          await Future<void>.delayed(Duration.zero);
        }
        r.outage
          ..clear()
          ..loads.clear();
        await r.handler.play();
        await tap;
        await settleRig(r);
        expect(r.outage.loads.first, 'song-5@$at');
        expectHeld(r, 'song-5', at, playing: true);
        final state = r.handler.playbackState.value;
        expect(state.shuffleMode, AudioServiceShuffleMode.all);
        expect(state.repeatMode, AudioServiceRepeatMode.one);
        await expectQueue(r, shuffled, 0);
        await r.handler.setShuffleMode(AudioServiceShuffleMode.none);
        await settleRig(r);
        await expectQueue(r, ids(12), 5);
      });
    }

    for (final at in [0, 7]) {
      for (final second in ['song-8', 'song-3']) {
        for (final lands in [true, false]) {
          test('52 $where: the unload runs while a second tap on $second is '
              'still resolving, which then ${lands ? 'lands' : 'fails'} '
              '(@$at)', () async {
            final r = await seededAs(desktop, ids(12), 5, at);
            final gate = Completer<void>();
            r.outage
              ..refuseId = 'song-3'
              ..refusalGate = gate;
            final first = start(r, ['song-3'], 0, settle: false);
            await r.outage.refusalEntered.future;
            Future<int> pending(String id) async {
              final song = (await r.db.libraryDao.getSongsByIds([id])).single;
              return r.handler.beginPlaybackSelection(
                id,
                isExternal: false,
                song: song,
              );
            }

            // The old queue is back and its unload waits behind the first load.
            r.handler.notePlaybackSelectionStage(
              await pending('song-7'),
              'provisionalPersistenceFailed',
            );
            await pending(second);
            final emptied = native(r).emptied;
            gate.complete();
            await first;
            await until(() => r.handler.debugQueueLaneIdle);
            await Future<void>.delayed(const Duration(milliseconds: 100));
            expect(native(r).emptied, greaterThan(emptied), reason: 'ran');
            r.outage.clear();
            if (!lands) r.outage.refuseId = second;
            await start(r, [second], 0);
            if (lands) {
              await expectQueue(r, [second], 0);
              expectHeld(r, second, 0, playing: true);
            } else {
              expectNotPlaying(r);
              await expectQueue(r, ids(12), 5);
              await playAfterReconnect(r, ids(12), 5);
              expectHeld(r, 'song-5', at, playing: true);
            }
          });
        }
      }

      for (final (name, overtake) in <(String, Future<void> Function(Rig))>[
        ('a seek', (r) => r.handler.seek(const Duration(seconds: 33))),
        ('an edit', (r) => r.handler.removeAt(10)),
        // The one of these that cancels the load.
        (
          'Start Radio on the current song',
          (r) => r.handler.retainCurrentSongAsQueue('song-5'),
        ),
      ]) {
        test('53 $where: Pause, then $name, overtakes a Play load of the queue '
            'that came back, and an error follows (@$at)', () async {
          final r = await seededAs(desktop, ids(12), 5, at);
          r.outage.refuseId = 'song-3';
          await start(r, ['song-3'], 0);
          r.outage.clear();
          final gate = Completer<void>();
          final entered = Completer<void>();
          native(r)
            ..loadGate = gate
            ..loadEntered = entered;
          final play = r.handler.play();
          await entered.future;
          await r.handler.pause();
          final other = overtake(r);
          await Future<void>.delayed(const Duration(milliseconds: 30));
          gate.complete();
          await play;
          await other;
          await settleRig(r);
          r.outage.loads.clear();
          native(r)
            ..state = ProcessingState.idle
            ..errorCode = 1;
          native(r).playbackEvents.add(native(r).playbackEvent);
          await settleRig(r);
          await r.handler.play();
          await settleRig(r);
          // The player holds the listed queue again: its error is its own,
          // and the song is loaded anew.
          expect(r.outage.loads, isNotEmpty);
          expect(native(r).isPlaying, isTrue);
          // The fake player reports nothing on play by itself.
          native(r).playbackEvents.add(native(r).playbackEvent);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(nativeSong(r), 'song-5');
          expect(r.handler.snapshot.playing, isTrue);
          expect(r.handler.snapshot.currentSongId, 'song-5');
        });
      }
    }

    test('$where: a plain Play does not cancel a pick from the car', () async {
      final r = await rig(desktop: desktop);
      await r.db.customStatement(
        "INSERT INTO playlists (id, name) VALUES ('p', 'Mix')",
      );
      await r.db.customStatement(
        'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
        "VALUES ('p', 'song-1', 0)",
      );
      r.outage.refuse = true;
      await start(r, ids(12), 4);
      r.outage.clear();
      // The listed queue is unloaded, so this Play loads it itself.
      final pick = r.handler.playFromMediaId(AutoMediaId.playlist('p'));
      await r.handler.play();
      await pick;
      await settleRig(r);
      expect(r.handler.snapshot.queueSongIds, ['song-1']);
    });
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
