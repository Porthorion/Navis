import 'package:flutter/foundation.dart' show listEquals;

import 'dart:math';

import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_session/audio_session.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:drift/drift.dart' show Value;
import 'package:mocktail/mocktail.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/models/models.dart' as models;
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/library/data/song_identity_reconciler.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/playback_transport_trace.dart';
import 'package:navis/src/features/player/data/recommendation_service.dart';
import 'package:navis/src/features/player/presentation/personal_radio_notifier.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/data/navis_shuffle_order.dart';
import 'package:navis/src/features/player/data/real_time_projection_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';

import '../../../../helpers/test_database.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import 'navis_audio_handler_navigation_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    registerFallbackValue(const RadioFilters());
    // Linux and Windows default to the no-op platform; other hosts would talk
    // to unmocked audio_service plugin channels.
    AudioServicePlatform.instance = NoOpAudioService();
  });

  // Issue #383: a replacement that cancels the running edit before the edit
  // reaches its requeue check must not leave that edit marked as waiting, or
  // every later edit requeues itself forever on microtasks alone. That loop
  // starves timers (even the test timeout), so on a regression this test
  // hangs rather than fails: run it under a shell `timeout`.
  group('queue edit cancelled by a replacement', () {
    test('does not block a later edit', () async {
      final directory = await Directory.systemTemp.createTemp('navis-i383-');
      final (handler, _, database) = await createHandler(directory, 8);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final ids = List<String>.generate(8, (i) => 'song-$i');
      await handler.replaceQueue(ids, expandMatchFlows: false);
      await settleQueue(handler);

      // The edit starts at once and waits for `_ready`; the replacement
      // cancels it there.
      final cancelled = handler.reorderQueue(5, 1);
      final replaced = handler.replaceQueue(
        ids.reversed.toList(),
        expandMatchFlows: false,
      );
      await expectLater(cancelled, throwsA(isA<OperationCancelledException>()));
      await replaced;

      await handler.reorderQueue(3, 0);
      expect(handler.snapshot.queueSongIds.first, 'song-4');
    });
  });

  group('first-byte allowance (#685)', () {
    const timeouts = NavisPlaybackTimeouts(
      remoteStall: Duration(milliseconds: 300),
      remoteLoad: Duration(milliseconds: 1500),
    );
    late PlaybackTransportTrace trace;

    Future<(NavisAudioHandler, ControllableAudioPlayer)> start({
      bool desktop = true,
    }) async {
      final directory = await Directory.systemTemp.createTemp('navis-i685-');
      trace = PlaybackTransportTrace(enabled: true);
      final (handler, player, database) = await createHandler(
        directory,
        3,
        sidecarStreams: true,
        desktopRuntimeOverride: desktop,
        timeouts: timeouts,
        transportTrace: trace,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      player
        ..bufferAfterLoad = true
        ..resetBufferedOnAdvance = true;
      await handler.replaceQueue([
        'song-0',
        'song-1',
        'song-2',
      ], expandMatchFlows: false);
      await settleQueue(handler);
      return (handler, player);
    }

    List<Map<String, Object?>> fired() => trace.entries
        .where((e) => e['decision'] == 'stallWatchdogFired')
        .toList();

    void nudge(ControllableAudioPlayer player) =>
        player.playbackEvents.add(player.playbackEvent);

    Future<void> wait(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    test(
      'a cold desktop stream waits the load window for its first byte',
      () async {
        final (_, player) = await start();
        nudge(player);
        await wait(1000);
        expect(fired(), isEmpty);
        await wait(700);
        expect(fired().first['timeoutMs'], 1500);
        expect(fired().first['firstByte'], isTrue);
      },
    );

    test('a stream that buffered then froze uses the short timeout', () async {
      final (_, player) = await start();
      player.simulatedBuffered = const Duration(seconds: 1);
      nudge(player);
      await wait(700);
      expect(fired().first['timeoutMs'], 300);
      expect(fired().first.containsKey('firstByte'), isFalse);
    });

    test('the reload after the long wait gets the short timeout', () async {
      final (_, player) = await start();
      nudge(player);
      await wait(2300);
      // The reload is cold again (nothing buffered) but already used its
      // allowance.
      expect(fired().first['timeoutMs'], 1500);
      expect(fired()[1]['timeoutMs'], 300);
      expect(fired()[1].containsKey('firstByte'), isFalse);
    });

    test('Next onto a new cold song gets the long wait again', () async {
      final (handler, player) = await start();
      // The reload lands ready, so song-0 cannot stall again and be skipped by
      // the failover before the Next below.
      player.bufferAfterLoad = false;
      final loads = player.sourceLoads;
      nudge(player);
      await until(
        () => fired().isNotEmpty && player.sourceLoads > loads,
        reason: 'the long wait reloads song-0',
      );
      await settleQueue(handler);
      expect(fired().single['firstByte'], isTrue);
      await handler.skipToNext();
      await settleQueue(handler);
      expect(handler.snapshot.currentSongId, 'song-1');
      List<Map<String, Object?>> next() =>
          fired().where((e) => e['songId'] == 'song-1').toList();
      player.state = ProcessingState.buffering;
      nudge(player);
      await until(() => next().isNotEmpty, reason: 'song-1 stalls');
      expect(next().first['timeoutMs'], 1500);
      expect(next().first['firstByte'], isTrue);
    });

    test(
      'Next from a song with a large buffer is still a cold start',
      () async {
        final (handler, player) = await start();
        player
          ..state = ProcessingState.ready
          ..simulatedBuffered = const Duration(minutes: 2);
        nudge(player);
        await handler.skipToNext();
        await settleQueue(handler);
        player.state = ProcessingState.buffering;
        nudge(player);
        await wait(700);
        expect(fired(), isEmpty);
        await wait(1000);
        expect(fired().first['timeoutMs'], 1500);
      },
    );

    test('a buffering/ready flip at 0/0 re-arms without spending it', () async {
      final (_, player) = await start();
      nudge(player);
      await wait(500);
      player.state = ProcessingState.ready;
      nudge(player);
      await pumpEventQueue(times: 20);
      player.state = ProcessingState.buffering;
      nudge(player);
      await wait(1000);
      expect(fired(), isEmpty);
      await wait(700);
      expect(fired().first['timeoutMs'], 1500);
      expect(fired().first['firstByte'], isTrue);
    });

    test('Android keeps the short timeout', () async {
      final (_, player) = await start(desktop: false);
      nudge(player);
      await wait(700);
      expect(fired().first['timeoutMs'], 300);
    });

    test('a player error inside the window recovers at once', () async {
      final (_, player) = await start();
      final loads = player.sourceLoads;
      player
        ..state = ProcessingState.idle
        ..errorCode = 0;
      nudge(player);
      await wait(600);
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, greaterThan(loads));
      expect(fired(), isEmpty);
    });

    test('a station keeps the short stall timeout', () async {
      final directory = await Directory.systemTemp.createTemp('navis-i685r-');
      final (handler, player, database) = await createHandler(
        directory,
        1,
        timeouts: timeouts,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      final loads = player.sourceLoads;
      player
        ..state = ProcessingState.buffering
        ..isPlaying = true;
      nudge(player);
      await wait(700);
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads + 1);
    });
  });

  group('idle playback recovery', () {
    NetworkReconciliation net({required bool online}) =>
        (connected: online, serverReachable: online);

    Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)> setup({
      Future<NetworkReconciliation> Function()? reconcile,
      Future<bool> Function()? deviceConnected,
      Stream<void>? recovered,
      bool remote = false,
      int count = 3,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      bool Function()? readCanStream,
      PlaybackTransportTrace? trace,
    }) async {
      final directory = await Directory.systemTemp.createTemp('navis-idle-');
      final created = await createHandler(
        directory,
        count,
        readCanStream: readCanStream,
        transportTrace: trace,
        reconcileNetwork: reconcile,
        checkDeviceConnected: deviceConnected,
        recoveredNetwork: recovered,
        sidecarStreams: remote,
        timeouts: timeouts,
      );
      addTearDown(() async {
        await created.$1.disposeHandler();
        await created.$3.close();
        await directory.delete(recursive: true);
      });
      return created;
    }

    test('permanent focus loss permits a later explicit Play', () async {
      final (handler, player, _) = await setup();
      final session = TestAudioSession();
      handler.debugWireAudioSession(session);
      addTearDown(session.close);
      await handler.replaceQueue(['song-0'], expandMatchFlows: false);
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.unknown),
      );
      await pumpEventQueue();
      expect(player.playing, isFalse);
      await handler.play();
      await pumpEventQueue();
      expect(player.playing, isTrue);
    });

    // iOS reports every "began" as unknown, and an "ended" as pause with
    // shouldResume or unknown without it.
    for (final (end, resumes) in [
      (AudioInterruptionType.pause, true),
      (AudioInterruptionType.unknown, false),
    ]) {
      test('interruption ending as ${end.name} resumes: $resumes', () async {
        final (handler, player, _) = await setup();
        final session = TestAudioSession();
        handler.debugWireAudioSession(session);
        addTearDown(session.close);
        await handler.replaceQueue(['song-0'], expandMatchFlows: false);
        session.interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.unknown),
        );
        await pumpEventQueue();
        expect(player.playing, isFalse);
        session.interruptions.add(AudioInterruptionEvent(false, end));
        await pumpEventQueue();
        expect(player.playing, resumes);
        expect(handler.playbackState.value.playing, resumes);
        // A later resume signal must not revive the given-up playback.
        session.interruptions.add(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        expect(player.playing, resumes);
      });
    }

    test('Play during an interruption survives a no-resume end', () async {
      final (handler, player, _) = await setup();
      final session = TestAudioSession();
      handler.debugWireAudioSession(session);
      addTearDown(session.close);
      await handler.replaceQueue(['song-0'], expandMatchFlows: false);
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.unknown),
      );
      await pumpEventQueue();
      await handler.play();
      await pumpEventQueue();
      session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.unknown),
      );
      await pumpEventQueue();
      expect(player.playing, isTrue);
    });

    test('a no-resume end cancels a pending denied Play', () async {
      final (handler, player, _) = await setup();
      final session = TestAudioSession();
      handler.debugWireAudioSession(session);
      addTearDown(session.close);
      await handler.replaceQueue(
        ['song-0'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      player.focusDenials = 1;
      await handler.play();
      await pumpEventQueue();
      session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.unknown),
      );
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(player.focusRequests, 1);
      expect(player.playing, isFalse);
    });

    test('headphone removal cancels a pending denied Play', () async {
      final (handler, player, _) = await setup();
      final session = TestAudioSession();
      handler.debugWireAudioSession(session);
      addTearDown(session.close);
      await handler.replaceQueue(
        ['song-0'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      player.focusDenials = 1;
      await handler.play();
      await pumpEventQueue();
      session.noisy.add(null);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(player.focusRequests, 1);
      expect(player.playing, isFalse);
    });

    test('denied Play resumes silently without another user command', () async {
      final (handler, player, _) = await setup();
      await handler.replaceQueue(
        ['song-0'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      player.focusDenials = 1;
      final failures = <PlaybackLoadFailure>[];
      final subscription = handler.loadFailureStream.listen(failures.add);
      addTearDown(subscription.cancel);
      await handler.play();
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(player.focusRequests, 2);
      expect(player.playing, isTrue);
      expect(failures, isEmpty);
    });

    test(
      'a phone interruption blocks the focus retry until the call ends',
      () async {
        final (handler, player, _) = await setup();
        final session = TestAudioSession();
        handler.debugWireAudioSession(session);
        addTearDown(session.close);
        await handler.replaceQueue(
          ['song-0'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        player.focusDenials = 1;
        await handler.play();
        await pumpEventQueue();
        session.interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 1150));
        expect(player.focusRequests, 1);
        expect(player.playing, isFalse);
        session.interruptions.add(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        expect(player.focusRequests, 2);
        expect(player.playing, isTrue);
      },
    );

    test('Pause cancels the pending denied Play', () async {
      final (handler, player, _) = await setup();
      await handler.replaceQueue(
        ['song-0'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      player.focusDenials = 1;
      await handler.play();
      await pumpEventQueue();
      await handler.pause();
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(player.focusRequests, 1);
      expect(player.playing, isFalse);
    });

    test('offline recovery waits before spending the reload retry and preserves position', () async {
      var online = false;
      final recovered = StreamController<void>.broadcast();
      addTearDown(recovered.close);
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: online),
        recovered: recovered.stream,
        remote: true,
      );
      await handler.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      player
        ..simulatedPosition = const Duration(seconds: 42)
        ..state = ProcessingState.buffering;
      final loads = player.sourceLoads;
      await handler.debugRecoverCurrentSong();
      await handler.debugRecoverCurrentSong();
      expect(player.sourceLoads, loads);
      expect(handler.snapshot.currentSongId, 'song-0');
      online = true;
      recovered.add(null);
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.sourceLoads, greaterThan(loads));
      expect(handler.snapshot.currentSongId, 'song-0');
      expect(player.position, const Duration(seconds: 42));
      expect(player.playing, isTrue);
    });

    test(
      'a reload refused as temporarily unavailable retries instead of skipping',
      () async {
        var canStream = true;
        final trace = PlaybackTransportTrace(enabled: true);
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          remote: true,
          readCanStream: () => canStream,
          trace: trace,
        );
        await handler.replaceQueue([
          'song-0',
          'song-1',
        ], expandMatchFlows: false);
        canStream = false;
        player
          ..simulatedPosition = const Duration(seconds: 42)
          ..state = ProcessingState.buffering;
        await handler.debugRecoverCurrentSong();
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(
          trace.entries.where((e) => e['decision'] == 'skipPastFailedSong'),
          isEmpty,
        );
        expect(handler.snapshot.currentSongId, 'song-0');
        canStream = true;
        final loads = player.sourceLoads;
        await Future<void>.delayed(const Duration(milliseconds: 3500));
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(player.sourceLoads, greaterThan(loads));
        expect(handler.snapshot.currentSongId, 'song-0');
        expect(player.position, const Duration(seconds: 42));
      },
    );

    test(
      'offline, a queue rebuild skips a missing song and keeps the downloads',
      () async {
        final directory = await Directory.systemTemp.createTemp('navis-gate-');
        final api = SubsonicApiClient(
          idKey: '',
          baseUrl: 'https://example.com',
          authConfig: const SubsonicAuthConfig(
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
          enableLogging: false,
        );
        final (handler, player, database) = await createHandler(
          directory,
          4,
          readApiClient: () => api,
          readCanStream: () => false,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await database.cacheDao.removeCachedTrack('song-1');
        final ids = List<String>.generate(4, (i) => 'song-$i');
        await handler.replaceQueue(ids, expandMatchFlows: false);
        await settleQueue(handler);
        expect(handler.snapshot.queueSongIds, ['song-0', 'song-2', 'song-3']);
        await handler.skipToNext();
        await pumpEventQueue(times: 50);
        expect(handler.snapshot.currentSongId, 'song-2');
        player.moveTo(2);
        await pumpEventQueue(times: 50);
        expect(handler.snapshot.currentSongId, 'song-3');
      },
    );

    test(
      'a second verified network outage reloads the same song again',
      () async {
        var online = true;
        final recovered = StreamController<void>.broadcast();
        addTearDown(recovered.close);
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: online),
          recovered: recovered.stream,
          remote: true,
        );
        await handler.replaceQueue([
          'song-0',
          'song-1',
        ], expandMatchFlows: false);
        for (var outage = 0; outage < 2; outage++) {
          online = false;
          player
            ..simulatedPosition = const Duration(seconds: 42)
            ..state = ProcessingState.buffering;
          final loads = player.sourceLoads;
          await handler.debugRecoverCurrentSong();
          online = true;
          recovered.add(null);
          await pumpEventQueue(times: 100);
          await settleQueue(handler);
          expect(player.sourceLoads, loads + 1);
          expect(handler.snapshot.currentSongId, 'song-0');
          expect(player.position, const Duration(seconds: 42));
        }
      },
    );

    for (final radio in [false, true]) {
      test(
        'native error fields recover ${radio ? 'radio' : 'a song'} after the network returns',
        () async {
          var online = false;
          final recovered = StreamController<void>.broadcast();
          addTearDown(recovered.close);
          final (handler, player, _) = await setup(
            reconcile: () async => net(online: online),
            recovered: recovered.stream,
            remote: !radio,
          );
          if (radio) {
            await handler.playRadioStream(
              stationId: 'fixture',
              stationName: 'Fixture',
              streamUrl: 'https://radio.example.invalid/live',
            );
          } else {
            await handler.replaceQueue([
              'song-0',
              'song-1',
            ], expandMatchFlows: false);
          }
          player
            ..simulatedPosition = const Duration(seconds: 42)
            ..state = ProcessingState.idle
            ..isPlaying = false;
          final loads = player.sourceLoads;
          final error = PlaybackEvent(
            processingState: ProcessingState.idle,
            updatePosition: const Duration(seconds: 42),
            currentIndex: 0,
            errorCode: 0,
            errorMessage: 'Source error',
          );
          player.playbackEvents.add(error);
          player.playbackEvents.add(error);
          await pumpEventQueue();
          expect(player.sourceLoads, loads);
          online = true;
          recovered.add(null);
          await pumpEventQueue(times: 100);
          expect(player.sourceLoads, greaterThan(loads));
          if (!radio) await settleQueue(handler);
          expect(handler.snapshot.currentIndex, radio ? null : 0);
          if (radio) {
            expect(
              (player.sequence.single as ProgressiveAudioSource)
                  .options!
                  .androidUseDefaultLoadErrorHandling,
              isTrue,
            );
          }
          expect(player.playing, isTrue);
          if (!radio) expect(player.position, const Duration(seconds: 42));
        },
      );
    }

    test(
      'a rejected station start clears its pending network recovery state',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: false),
        );
        final gate = Completer<void>();
        final entered = Completer<void>();
        player
          ..loadGate = gate
          ..loadEntered = entered
          ..blockedLoadError = StateError('fixture start failure');
        final starting = handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        final failed = expectLater(
          starting,
          throwsA(isA<RadioPlaybackUnavailableException>()),
        );
        await entered.future;
        player.playbackEvents.addError(PlayerException(0, 'Source error', 0));
        await pumpEventQueue();
        gate.complete();
        await failed;
        await pumpEventQueue();
        expect(handler.snapshot.isRadioMode, isFalse);
        expect(
          handler.snapshot.processingState,
          isNot(AudioProcessingState.buffering),
        );
      },
    );

    test('Pause then Play rearms radio recovery while older reconciliation finishes', () async {
      final reconciliation = Completer<bool>();
      final entered = Completer<void>();
      var checks = 0;
      final (handler, player, _) = await setup(
        reconcile: () {
          if (checks++ == 0) {
            entered.complete();
            return reconciliation.future.then((online) => net(online: online));
          }
          return Future.value(net(online: true));
        },
      );
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      final loads = player.sourceLoads;
      player
        ..state = ProcessingState.idle
        ..isPlaying = false;
      player.playbackEvents.addError(
        PlayerException(0, 'network unavailable', null),
      );
      await entered.future;
      await handler.pause();
      await handler.play();
      reconciliation.complete(true);
      await pumpEventQueue(times: 100);
      await Future<void>.delayed(const Duration(milliseconds: 3200));
      expect(player.sourceLoads, greaterThan(loads));
      expect(player.playing, isTrue);
      expect(handler.snapshot.radioStation?.stationId, 'fixture');
    });

    for (final cancel in ['none', 'stop', 'pause', 'replace']) {
      test('radio network recovery preserves intent ($cancel)', () async {
        var online = false;
        final recovered = StreamController<void>.broadcast();
        addTearDown(recovered.close);
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: online),
          recovered: recovered.stream,
        );
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        final notices = <void>[];
        final subscription = handler.radioStreamErrorStream.listen(notices.add);
        addTearDown(subscription.cancel);
        final loads = player.sourceLoads;
        player.isPlaying = false;
        player.playbackEvents.addError(
          PlayerException(0, 'network unavailable', null),
        );
        await pumpEventQueue();
        expect(handler.snapshot.isRadioMode, isTrue);
        expect(notices, isEmpty);
        if (cancel == 'stop') await handler.stopRadio();
        if (cancel == 'pause') await handler.pause();
        if (cancel == 'replace')
          await handler.replaceQueue(
            ['song-2'],
            autoPlay: false,
            expandMatchFlows: false,
          );
        final loadsAfterCommand = player.sourceLoads;
        online = true;
        recovered.add(null);
        await pumpEventQueue(times: 100);
        if (cancel == 'none') {
          expect(player.sourceLoads, greaterThan(loads));
          expect(player.playing, isTrue);
          expect(handler.snapshot.radioStation?.stationId, 'fixture');
        } else {
          expect(player.sourceLoads, loadsAfterCommand);
          expect(player.playing, isFalse);
        }
      });
    }
    PlaybackEvent nativeError(int code, {String message = 'Source error'}) =>
        PlaybackEvent(
          processingState: ProcessingState.idle,
          updatePosition: const Duration(seconds: 42),
          currentIndex: 0,
          errorCode: code,
          errorMessage: message,
        );

    Future<void> failSong(ControllableAudioPlayer player) async {
      player
        ..simulatedPosition = const Duration(seconds: 42)
        ..state = ProcessingState.idle
        ..isPlaying = false
        ..errorCode = 0;
      player.playbackEvents.add(nativeError(0));
      await pumpEventQueue();
    }

    test('a natural advance clears a pending song recovery', () async {
      var online = false;
      final recovered = StreamController<void>.broadcast();
      addTearDown(recovered.close);
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: online),
        recovered: recovered.stream,
        remote: true,
      );
      await handler.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      player.state = ProcessingState.buffering;
      await handler.debugRecoverCurrentSong();
      expect(handler.snapshot.processingState, AudioProcessingState.buffering);
      player
        ..state = ProcessingState.ready
        ..moveTo(1);
      await pumpEventQueue();
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(
        handler.snapshot.processingState,
        isNot(AudioProcessingState.buffering),
      );
      final loads = player.sourceLoads;
      online = true;
      recovered.add(null);
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads);
      expect(handler.snapshot.currentSongId, 'song-1');
    });

    test('a song that recovered by itself is not reloaded online', () async {
      var online = false;
      final recovered = StreamController<void>.broadcast();
      addTearDown(recovered.close);
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: online),
        recovered: recovered.stream,
        remote: true,
      );
      await handler.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      player
        ..simulatedPosition = const Duration(seconds: 42)
        ..state = ProcessingState.buffering;
      await handler.debugRecoverCurrentSong();
      player
        ..state = ProcessingState.ready
        ..simulatedPosition = const Duration(seconds: 50);
      final loads = player.sourceLoads;
      online = true;
      recovered.add(null);
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads);
      expect(player.position, const Duration(seconds: 50));
      expect(
        handler.snapshot.processingState,
        isNot(AudioProcessingState.buffering),
      );
    });

    test(
      'Pause in the offline hold, then Play once online, resumes the song',
      () async {
        var online = false;
        final recovered = StreamController<void>.broadcast();
        addTearDown(recovered.close);
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: online),
          recovered: recovered.stream,
          remote: true,
        );
        await handler.replaceQueue([
          'song-0',
          'song-1',
        ], expandMatchFlows: false);
        await failSong(player);
        await handler.pause();
        online = true;
        recovered.add(null);
        await pumpEventQueue(times: 100);
        final loads = player.sourceLoads;
        await handler.play();
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(player.sourceLoads, loads + 1);
        expect(handler.snapshot.currentSongId, 'song-0');
        expect(player.position, const Duration(seconds: 42));
        expect(player.playing, isTrue);
      },
    );

    test('a normal build installs no seek trace callback', () async {
      final (handler, _, _) = await setup();
      await handler.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      await handler.seek(const Duration(seconds: 30));
      expect(handler.debugSeekTraceInstalled, isFalse);
    });

    test('a seek in the offline hold moves the recovery target', () async {
      var online = false;
      final recovered = StreamController<void>.broadcast();
      addTearDown(recovered.close);
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: online),
        recovered: recovered.stream,
        remote: true,
        timeouts: const NavisPlaybackTimeouts(
          load: Duration(milliseconds: 300),
        ),
      );
      await handler.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      final failures = <PlaybackLoadFailure>[];
      final subscription = handler.loadFailureStream.listen(failures.add);
      addTearDown(subscription.cancel);
      await failSong(player);
      await handler.seek(const Duration(seconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final loads = player.sourceLoads;
      online = true;
      recovered.add(null);
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.sourceLoads, loads + 1);
      expect(player.position, const Duration(seconds: 60));
      expect(player.playing, isTrue);
      expect(failures, isEmpty);
    });

    test('a station reconnects on device connectivity alone', () async {
      final (handler, player, _) = await setup(
        reconcile: () async => (connected: true, serverReachable: false),
      );
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      final loads = player.sourceLoads;
      player
        ..state = ProcessingState.idle
        ..isPlaying = false;
      player.playbackEvents.add(nativeError(2001));
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads + 1);
      expect(player.playing, isTrue);
      expect(handler.snapshot.radioStation?.stationId, 'fixture');
    });

    for (final (code, message) in [
      (2005, 'Source error'),
      (2004, 'Source error (HTTP 404)'),
    ]) {
      test('a dead station ($code $message) stops with one notice', () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
        );
        await handler.replaceQueue(
          ['song-0'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        final notices = <void>[];
        final subscription = handler.radioStreamErrorStream.listen(notices.add);
        addTearDown(subscription.cancel);
        player
          ..state = ProcessingState.idle
          ..isPlaying = false;
        player.playbackEvents.add(nativeError(code, message: message));
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(handler.snapshot.isRadioMode, isFalse);
        expect(notices, hasLength(1));
        expect(handler.snapshot.queueSongIds, ['song-0']);
        expect(player.playing, isFalse);
      });
    }

    test(
      'a dead station restores a queue over the eager limit paused',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          count: 70,
        );
        final songIds = List<String>.generate(70, (index) => 'song-$index');
        await handler.replaceQueue(
          songIds,
          autoPlay: false,
          expandMatchFlows: false,
        );
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        player
          ..state = ProcessingState.idle
          ..isPlaying = false;
        final playRequests = player.focusRequests;
        player.playbackEvents.add(nativeError(2005));
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(handler.snapshot.isRadioMode, isFalse);
        expect(handler.snapshot.queueSongIds, songIds);
        // A real Play waits for audio focus, so one requested here lands after
        // the restore's pause and starts the old queue.
        expect(player.focusRequests, playRequests);
        expect(player.playing, isFalse);
      },
    );

    for (final count in [1, 80]) {
      test(
        'rejected station start restores $count playing songs paused with one notice',
        () async {
          final (handler, player, _) = await setup(count: count);
          final songIds = List.generate(count, (index) => 'song-$index');
          await handler.replaceQueue(songIds, expandMatchFlows: false);
          await settleQueue(handler);
          await handler.debugFlushQueuePersistence();
          expect(player.playing, isTrue);
          final notices = <void>[];
          final subscription = handler.radioStreamErrorStream.listen(
            notices.add,
          );
          addTearDown(subscription.cancel);
          // The native load can fail without emitting a playback stream error,
          // and just_audio retains its separate playing flag after that failure.
          player.failLoadSongId = 'radio:dead';
          await expectLater(
            handler.playRadioStream(
              stationId: 'dead',
              stationName: 'Dead station',
              streamUrl: 'http://127.0.0.1:9/dead.mp3',
            ),
            throwsA(isA<RadioPlaybackUnavailableException>()),
          );
          await pumpEventQueue(times: 100);
          await settleQueue(handler);
          expect(handler.snapshot.queueSongIds, songIds);
          expect(handler.snapshot.isRadioMode, isFalse);
          expect(handler.snapshot.isLoading, isFalse);
          expect(player.playing, isFalse);
          expect(handler.snapshot.playing, isFalse);
          expect(handler.playbackState.value.playing, isFalse);
          expect(notices, hasLength(1));
        },
      );
    }

    test(
      'a dead station on first start does not leave the load stuck',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
        );
        await handler.replaceQueue(['song-0'], expandMatchFlows: false);
        await handler.debugFlushQueuePersistence();
        final notices = <void>[];
        final subscription = handler.radioStreamErrorStream.listen(notices.add);
        addTearDown(subscription.cancel);
        final gate = Completer<void>();
        final entered = Completer<void>();
        player
          ..loadGate = gate
          ..loadEntered = entered;
        final starting = handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        await entered.future;
        player.playbackEvents.add(nativeError(2005));
        await pumpEventQueue();
        gate.completeError(StateError('source load also rejected'));
        await starting;
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(handler.snapshot.isRadioMode, isFalse);
        expect(handler.snapshot.isLoading, isFalse);
        expect(handler.snapshot.queueSongIds, ['song-0']);
        expect(handler.snapshot.playing, isFalse);
        expect(player.playing, isFalse);
        expect(notices, hasLength(1));
      },
    );

    Future<void> dropStation(ControllableAudioPlayer player) async {
      player
        ..state = ProcessingState.idle
        ..isPlaying = false;
      // A stream error, unlike a repeated native error event, is never merged.
      player.playbackEvents.addError(
        PlayerException(0, 'network unavailable', null),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await pumpEventQueue(times: 50);
    }

    test(
      'a station that keeps connecting and dropping stops after the budget',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          timeouts: const NavisPlaybackTimeouts(
            radioRecovery: Duration(milliseconds: 600),
            radioHealthyPlay: Duration(seconds: 30),
          ),
        );
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        final notices = <void>[];
        final subscription = handler.radioStreamErrorStream.listen(notices.add);
        addTearDown(subscription.cancel);
        for (var i = 0; i < 12 && handler.snapshot.isRadioMode; i++) {
          // Each reconnect takes a while: that failure time adds up.
          final reconnect = Completer<void>();
          player.loadGate = reconnect;
          await dropStation(player);
          reconnect.complete();
          await pumpEventQueue(times: 50);
        }
        expect(handler.snapshot.isRadioMode, isFalse);
        expect(notices, hasLength(1));
      },
    );

    // Issue #527: a stalled or ended station stream never reports an error.
    void endStation(ControllableAudioPlayer player) {
      player
        ..state = ProcessingState.completed
        ..isPlaying = true;
      player.playbackEvents.add(player.playbackEvent);
    }

    void stallStation(ControllableAudioPlayer player) {
      player
        ..state = ProcessingState.buffering
        ..isPlaying = true;
      player.playbackEvents.add(player.playbackEvent);
    }

    Future<(NavisAudioHandler, ControllableAudioPlayer)> playStation({
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      Future<NetworkReconciliation> Function()? reconcile,
    }) async {
      final (handler, player, _) = await setup(
        reconcile: reconcile ?? () async => net(online: true),
        timeouts: timeouts,
      );
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      return (handler, player);
    }

    String stationUrl(ControllableAudioPlayer player) =>
        (player.sequence.single as UriAudioSource).uri.toString();

    test('a station whose stream ends reconnects once', () async {
      final (handler, player) = await playStation();
      final loads = player.sourceLoads;
      final stops = player.stopCalls;
      endStation(player);
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads + 1);
      expect(player.stopCalls, stops + 1);
      expect(stationUrl(player), 'https://radio.example.invalid/live');
      expect(player.playing, isTrue);
      expect(handler.snapshot.radioStation?.stationId, 'fixture');
    });

    test('Play on an ended station reconnects instead of replaying', () async {
      final (handler, player) = await playStation();
      final loads = player.sourceLoads;
      // The end was never reported as an event (a dropped one).
      player
        ..state = ProcessingState.completed
        ..isPlaying = false;
      await handler.play();
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads + 1);
      expect(player.state, ProcessingState.ready);
      expect(player.playing, isTrue);
    });

    test('an error then an end in one outage reconnect once', () async {
      final (handler, player) = await playStation();
      final loads = player.sourceLoads;
      final reconnect = Completer<void>();
      player.loadGate = reconnect;
      await dropStation(player);
      endStation(player);
      await pumpEventQueue(times: 50);
      reconnect.complete();
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads + 1);
      expect(handler.snapshot.isRadioMode, isTrue);
    });

    test('a station that keeps ending stops after the budget', () async {
      final (handler, player) = await playStation(
        timeouts: const NavisPlaybackTimeouts(
          radioRecovery: Duration(milliseconds: 600),
          radioHealthyPlay: Duration(seconds: 30),
        ),
      );
      final notices = <void>[];
      final subscription = handler.radioStreamErrorStream.listen(notices.add);
      addTearDown(subscription.cancel);
      for (var i = 0; i < 12 && handler.snapshot.isRadioMode; i++) {
        final reconnect = Completer<void>();
        player.loadGate = reconnect;
        endStation(player);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        reconnect.complete();
        await pumpEventQueue(times: 50);
      }
      expect(handler.snapshot.isRadioMode, isFalse);
      expect(notices, hasLength(1));
    });

    for (final cancel in ['stop', 'replace']) {
      test('an ended station reconnect is abandoned on $cancel', () async {
        var online = false;
        final recovered = StreamController<void>.broadcast();
        addTearDown(recovered.close);
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: online),
          recovered: recovered.stream,
        );
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        endStation(player);
        await pumpEventQueue();
        if (cancel == 'stop') {
          await handler.stopRadio();
        } else {
          await handler.replaceQueue(
            ['song-2'],
            autoPlay: false,
            expandMatchFlows: false,
          );
        }
        final loadsAfterCommand = player.sourceLoads;
        online = true;
        recovered.add(null);
        await pumpEventQueue(times: 100);
        expect(player.sourceLoads, loadsAfterCommand);
        expect(player.playing, isFalse);
      });
    }

    const stall = NavisPlaybackTimeouts(
      remoteStall: Duration(milliseconds: 300),
    );

    test(
      'a station stuck buffering reconnects after the stall timeout',
      () async {
        final (_, player) = await playStation(timeouts: stall);
        final loads = player.sourceLoads;
        stallStation(player);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(player.sourceLoads, loads);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await pumpEventQueue(times: 100);
        expect(player.sourceLoads, loads + 1);
        expect(stationUrl(player), 'https://radio.example.invalid/live');
        expect(player.playing, isTrue);
      },
    );

    test(
      'a metadata update during a stall still reconnects the station',
      () async {
        final (handler, player) = await playStation(timeouts: stall);
        final loads = player.sourceLoads;
        stallStation(player);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        handler.updateRadioMetadata(title: 'Next song');
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await pumpEventQueue(times: 100);
        expect(player.sourceLoads, loads + 1);
      },
    );

    test(
      're-selecting a stalled station does not add a stale reconnect',
      () async {
        final (handler, player) = await playStation(timeouts: stall);
        final loads = player.sourceLoads;
        stallStation(player);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final gate = player.loadGate = Completer<void>();
        final reselect = handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        await Future<void>.delayed(const Duration(milliseconds: 450));
        gate.complete();
        await reselect;
        await pumpEventQueue(times: 100);
        expect(player.sourceLoads, loads + 1);
      },
    );

    test('a station buffering with progress is left alone', () async {
      final (_, player) = await playStation(timeouts: stall);
      final loads = player.sourceLoads;
      stallStation(player);
      for (var i = 1; i <= 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        player.simulatedBuffered = Duration(seconds: i);
        player.playbackEvents.add(player.playbackEvent);
      }
      expect(player.sourceLoads, loads);
    });

    test('a ready station that keeps advancing is left alone', () async {
      final (_, player) = await playStation(timeouts: stall);
      final loads = player.sourceLoads;
      player
        ..simulateProgress = true
        ..state = ProcessingState.ready
        ..isPlaying = true;
      player.playbackEvents.add(player.playbackEvent);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(player.sourceLoads, loads);
    });

    test('a paused station is not watched for a stall', () async {
      final (_, player) = await playStation(timeouts: stall);
      final loads = player.sourceLoads;
      player
        ..state = ProcessingState.buffering
        ..isPlaying = false;
      player.playbackEvents.add(player.playbackEvent);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(player.sourceLoads, loads);
    });

    test(
      'a station that played healthily gets a fresh recovery budget',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          timeouts: const NavisPlaybackTimeouts(
            radioRecovery: Duration(milliseconds: 600),
            radioHealthyPlay: Duration(milliseconds: 200),
          ),
        );
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        // About 250 ms of failure per drop would exceed the budget by the
        // fourth drop if it carried over.
        for (var i = 0; i < 5; i++) {
          final reconnect = Completer<void>();
          player.loadGate = reconnect;
          await dropStation(player);
          await Future<void>.delayed(const Duration(milliseconds: 150));
          reconnect.complete();
          await Future<void>.delayed(const Duration(milliseconds: 1200));
        }
        expect(handler.snapshot.isRadioMode, isTrue);
        expect(player.playing, isTrue);
      },
    );

    test(
      'a station on a flaky network that mostly plays keeps playing',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          timeouts: const NavisPlaybackTimeouts(
            radioRecovery: Duration(seconds: 1),
            radioHealthyPlay: Duration(seconds: 30),
          ),
        );
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        // Each drop reconnects at once; only the play time between drops
        // adds up past the budget.
        for (var i = 0; i < 5; i++) {
          await dropStation(player);
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        expect(handler.snapshot.isRadioMode, isTrue);
        expect(player.playing, isTrue);
      },
    );

    test('being offline never stops a station or shows a notice', () async {
      var online = false;
      final recovered = StreamController<void>.broadcast();
      addTearDown(recovered.close);
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: online),
        recovered: recovered.stream,
        timeouts: const NavisPlaybackTimeouts(
          radioRecovery: Duration(seconds: 3),
        ),
      );
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      final notices = <void>[];
      final subscription = handler.radioStreamErrorStream.listen(notices.add);
      addTearDown(subscription.cancel);
      final loads = player.sourceLoads;
      player
        ..state = ProcessingState.idle
        ..isPlaying = false;
      player.playbackEvents.add(nativeError(2001));
      await pumpEventQueue();
      // Offline past the budget: the retry at 3 s finds no connection.
      await Future<void>.delayed(const Duration(milliseconds: 4500));
      await pumpEventQueue(times: 100);
      expect(handler.snapshot.isRadioMode, isTrue);
      expect(notices, isEmpty);
      online = true;
      recovered.add(null);
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, greaterThan(loads));
      expect(player.playing, isTrue);
      expect(handler.snapshot.isRadioMode, isTrue);
    });

    test('a station reconnect never waits for the server probe', () async {
      final (handler, player, _) = await setup(
        reconcile: () => Completer<NetworkReconciliation>().future,
        deviceConnected: () async => true,
      );
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      final loads = player.sourceLoads;
      player
        ..state = ProcessingState.idle
        ..isPlaying = false;
      player.playbackEvents.add(nativeError(2001));
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads + 1);
      expect(player.playing, isTrue);
    });

    test(
      'an explicit Play overrides a focus holder that never returns focus',
      () async {
        final (handler, player, _) = await setup();
        final session = TestAudioSession();
        handler.debugWireAudioSession(session);
        addTearDown(session.close);
        await handler.replaceQueue(['song-0'], expandMatchFlows: false);
        session.interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        expect(player.playing, isFalse);
        await handler.play();
        await pumpEventQueue();
        expect(player.playing, isTrue);
        expect(session.activations, [false]);
      },
    );

    test(
      'denied focus stops retrying after its budget and stays paused',
      () async {
        final (handler, player, _) = await setup(
          timeouts: const NavisPlaybackTimeouts(
            focusRetry: Duration(milliseconds: 500),
          ),
        );
        await handler.replaceQueue(
          ['song-0'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        player.focusDenials = 100;
        await handler.play();
        await Future<void>.delayed(const Duration(milliseconds: 3500));
        expect(player.focusRequests, 2);
        expect(player.playing, isFalse);
        expect(handler.playbackState.value.playing, isFalse);
      },
    );

    test(
      'granted focus restarts the retry budget for a later denial',
      () async {
        final (handler, player, _) = await setup(
          timeouts: const NavisPlaybackTimeouts(
            focusRetry: Duration(milliseconds: 1500),
          ),
        );
        final session = TestAudioSession();
        handler.debugWireAudioSession(session);
        addTearDown(session.close);
        await handler.replaceQueue(
          ['song-0'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        player
          ..playCompletesOnPause = true
          ..focusDenials = 1;
        await handler.play();
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        expect(player.playing, isTrue);
        // A native reload interrupts the pending play() call while playing.
        player.playCompleter!.completeError(
          PlayerInterruptedException('reload'),
        );
        player.playCompleter = null;
        session.interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await Future<void>.delayed(const Duration(milliseconds: 1000));
        player.focusDenials = 1;
        final requests = player.focusRequests;
        session.interruptions.add(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        expect(player.focusRequests, requests + 2);
        expect(player.playing, isTrue);
      },
    );

    test('Play while recovery waits to reload plays with one press', () async {
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: true),
        remote: true,
      );
      await handler.replaceQueue(
        ['song-0', 'song-1'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      // A queue edit holds the lane, so the reload waits behind it.
      final gate = Completer<void>();
      final entered = Completer<void>();
      player
        ..appendGate = gate
        ..appendEntered = entered;
      final adding = handler
          .addToQueue(['song-2'], expandMatchFlows: false)
          .catchError((Object _) {});
      await entered.future;
      await failSong(player);
      await pumpEventQueue(times: 20);
      await handler.play();
      gate.complete();
      await adding;
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.playing, isTrue);
      expect(
        handler.snapshot.processingState,
        isNot(AudioProcessingState.buffering),
      );
    });

    test(
      'Play survives a reload that fails again while the queue fills',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          remote: true,
        );
        await handler.replaceQueue(
          ['song-0', 'song-1'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        // A queue edit holds the lane, so the reload waits behind it.
        final gate = Completer<void>();
        final entered = Completer<void>();
        player
          ..appendGate = gate
          ..appendEntered = entered;
        final adding = handler
            .addToQueue(['song-2'], expandMatchFlows: false)
            .catchError((Object _) {});
        await entered.future;
        await failSong(player);
        await pumpEventQueue(times: 20);
        await handler.play();
        // The reloaded stream fails at once, and the rest of the queue is
        // still being restored, so recovery cannot start again.
        final fill = Completer<void>();
        player
          ..failAfterLoad = true
          ..appendGate = fill
          ..appendEntered = Completer<void>();
        gate.complete();
        await adding;
        await pumpEventQueue(times: 100);
        player.failAfterLoad = false;
        fill.complete();
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(player.state, ProcessingState.ready);
        expect(player.playing, isTrue);
      },
    );

    test('a held Play applies once a restore reloads its song', () async {
      final (handler, player, database) = await setup(
        reconcile: () async => net(online: false),
        remote: true,
        count: 70,
      );
      final ids = List<String>.generate(70, (index) => 'song-$index');
      await handler.replaceQueue(ids, autoPlay: false, expandMatchFlows: false);
      await settleQueue(handler);
      await database.playQueueDao.saveQueue(currentIndex: 0, songIds: ids);
      await failSong(player);
      // Offline, Play holds its request for the failed song.
      await handler.play();
      await pumpEventQueue(times: 20);
      // Android Auto restores the saved queue in two phases without
      // superseding the Play; the restore reloads the same song.
      await handler.prepareFromMediaId('recent/resume');
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.state, ProcessingState.ready);
      expect(player.playing, isTrue);
      expect(
        handler.snapshot.processingState,
        isNot(AudioProcessingState.buffering),
      );
    });

    test(
      'a stream that fails right after its load reported ready ends paused',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          remote: true,
        );
        player.failOnPlay = true;
        await handler.replaceQueue(['song-0'], expandMatchFlows: false);
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(player.state, ProcessingState.idle);
        expect(player.playing, isFalse);
        expect(handler.snapshot.playing, isFalse);
      },
    );

    test(
      'a mid-queue stream that fails right after its load skips to the next',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          remote: true,
        );
        player.failOnPlay = true;
        await handler.replaceQueue([
          'song-0',
          'song-1',
        ], expandMatchFlows: false);
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(player.index, 1);
        expect(player.playing, isTrue);
      },
    );

    test('a paused load whose stream fails after apply never starts', () async {
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: true),
        remote: true,
      );
      player.failOnPlay = true;
      await handler.replaceQueue(
        ['song-0', 'song-1'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.playedFrom, isEmpty);
      expect(player.playing, isFalse);
      expect(handler.snapshot.playing, isFalse);
    });

    test(
      'a retry reload that also fails after apply skips without looping',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: true),
          remote: true,
        );
        player
          ..failOnPlay = true
          ..failOnPlayRepeats = 1;
        await handler.replaceQueue([
          'song-0',
          'song-1',
        ], expandMatchFlows: false);
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(player.index, 1);
        expect(player.playing, isTrue);
        // Both failing Plays were song-0's; song-1 then played without one.
        expect(player.failOnPlayRepeats, 0);
        expect(player.playedFrom, hasLength(2));
      },
    );

    test('an error event that is not idle still counts as a failure', () async {
      var online = false;
      final recovered = StreamController<void>.broadcast();
      addTearDown(recovered.close);
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: online),
        recovered: recovered.stream,
        remote: true,
      );
      await handler.replaceQueue(
        ['song-0', 'song-1'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      player
        ..simulatedPosition = const Duration(seconds: 42)
        ..state = ProcessingState.idle
        ..errorCode = 0;
      player.playbackEvents.add(
        PlaybackEvent(
          processingState: ProcessingState.buffering,
          updatePosition: const Duration(seconds: 42),
          currentIndex: 0,
          errorCode: 0,
          errorMessage: 'Source error',
        ),
      );
      await pumpEventQueue(times: 20);
      await handler.play();
      await pumpEventQueue(times: 20);
      final loads = player.sourceLoads;
      online = true;
      recovered.add(null);
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.sourceLoads, greaterThan(loads));
      expect(player.playing, isTrue);
    });

    test('Play on a failed song during a seek never hangs', () async {
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: false),
        remote: true,
        timeouts: const NavisPlaybackTimeouts(
          load: Duration(milliseconds: 300),
          seekProgress: Duration(milliseconds: 300),
        ),
      );
      await handler.replaceQueue(
        ['song-0', 'song-1'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      await failSong(player);
      await handler.pause();
      // The seek waits for the failed source to become ready.
      final seeking = handler.seek(const Duration(seconds: 60));
      await pumpEventQueue();
      await handler.play();
      await seeking;
      await settleQueue(handler);
      expect(
        handler.snapshot.processingState,
        isNot(AudioProcessingState.buffering),
      );
    });

    test('Play on a song that was never prepared plays it directly', () async {
      final (handler, player, _) = await setup(remote: true);
      await handler.replaceQueue(
        ['song-0', 'song-1'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      // With gapless off, an autoPlay:false load stays unprepared.
      player.state = ProcessingState.idle;
      final loads = player.sourceLoads;
      await handler.play();
      await pumpEventQueue(times: 100);
      expect(player.sourceLoads, loads);
      expect(player.playing, isTrue);
    });

    test(
      'Play on a song loaded after another one failed plays it directly',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: false),
          remote: true,
        );
        await handler.replaceQueue([
          'song-0',
          'song-1',
        ], expandMatchFlows: false);
        await failSong(player);
        await pumpEventQueue(times: 20);
        await handler.replaceQueue(
          ['song-1', 'song-2'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        // just_audio's idle player keeps the failed song's error until the
        // next song is prepared (a load with preload: false); its Play loads
        // the song.
        player
          ..state = ProcessingState.idle
          ..errorCode = 0
          ..playRequested = false;
        final loads = player.sourceLoads;
        await handler.play();
        await pumpEventQueue(times: 100);
        expect(player.sourceLoads, loads);
        expect(player.playRequested, isTrue);
      },
    );

    test('Play during the probe keeps a seek made during a stall', () async {
      final probe = Completer<NetworkReconciliation>();
      final (handler, player, _) = await setup(
        reconcile: () => probe.future,
        remote: true,
      );
      await handler.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      player
        ..simulatedPosition = const Duration(seconds: 42)
        ..state = ProcessingState.buffering;
      final recovering = handler.debugRecoverCurrentSong();
      await pumpEventQueue();
      await handler.seek(const Duration(seconds: 180));
      // The stream resumes by itself at 1:00 while the probe still runs.
      player
        ..simulatedPosition = const Duration(seconds: 60)
        ..state = ProcessingState.ready;
      await handler.play();
      probe.complete(net(online: true));
      await recovering;
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.position, const Duration(seconds: 180));
      expect(player.playing, isTrue);
    });

    test(
      'a seek during a stall applies once the song resumes by itself',
      () async {
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: false),
          remote: true,
        );
        await handler.replaceQueue([
          'song-0',
          'song-1',
        ], expandMatchFlows: false);
        player
          ..simulatedPosition = const Duration(seconds: 42)
          ..state = ProcessingState.buffering;
        await handler.debugRecoverCurrentSong();
        player.state = ProcessingState.ready;
        await handler.seek(const Duration(seconds: 60));
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        expect(player.position, const Duration(seconds: 60));
        expect(
          handler.snapshot.processingState,
          isNot(AudioProcessingState.buffering),
        );
      },
    );

    test('Play in the offline hold keeps an earlier seek target', () async {
      var online = false;
      final recovered = StreamController<void>.broadcast();
      addTearDown(recovered.close);
      final (handler, player, _) = await setup(
        reconcile: () async => net(online: online),
        recovered: recovered.stream,
        remote: true,
      );
      await handler.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      await failSong(player);
      await handler.seek(const Duration(seconds: 60));
      await handler.play();
      await pumpEventQueue(times: 20);
      online = true;
      recovered.add(null);
      await pumpEventQueue(times: 100);
      await settleQueue(handler);
      expect(player.position, const Duration(seconds: 60));
      expect(player.playing, isTrue);
    });

    test(
      'a resume after a long interruption has a fresh focus budget',
      () async {
        final (handler, player, _) = await setup(
          timeouts: const NavisPlaybackTimeouts(
            focusRetry: Duration(milliseconds: 1500),
          ),
        );
        final session = TestAudioSession();
        handler.debugWireAudioSession(session);
        addTearDown(session.close);
        await handler.replaceQueue(
          ['song-0'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        player.focusDenials = 1;
        await handler.play();
        await pumpEventQueue();
        session.interruptions.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        // Past the first denial's budget; the resume retries after 1 s.
        await Future<void>.delayed(const Duration(milliseconds: 2600));
        player.focusDenials = 1;
        session.interruptions.add(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        expect(player.playing, isTrue);
      },
    );

    test(
      'a Play that re-arms recovery leaves no old focus budget behind',
      () async {
        var online = false;
        final recovered = StreamController<void>.broadcast();
        addTearDown(recovered.close);
        final (handler, player, _) = await setup(
          reconcile: () async => net(online: online),
          recovered: recovered.stream,
          remote: true,
          timeouts: const NavisPlaybackTimeouts(
            focusRetry: Duration(milliseconds: 1500),
          ),
        );
        await handler.replaceQueue(
          ['song-0', 'song-1'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        player.focusDenials = 100;
        await handler.play();
        await failSong(player);
        // Re-arms recovery of the failed song without requesting focus.
        await handler.play();
        await pumpEventQueue(times: 20);
        // Offline for longer than the first denial's budget.
        await Future<void>.delayed(const Duration(milliseconds: 2600));
        player.focusDenials = 1;
        online = true;
        recovered.add(null);
        await pumpEventQueue(times: 100);
        await settleQueue(handler);
        // The reloaded song's denied play retries after 1 s.
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        expect(player.playing, isTrue);
      },
    );

    test('the media button cancels a pending focus retry', () async {
      final (handler, player, _) = await setup();
      await handler.replaceQueue(
        ['song-0'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      player.focusDenials = 100;
      await handler.play();
      await pumpEventQueue();
      await handler.click();
      // Between the cancelled retry at 1 s and the next one at 3 s.
      await Future<void>.delayed(const Duration(milliseconds: 2000));
      expect(player.focusRequests, 1);
      expect(player.playing, isFalse);
    });

    test('Play during a pending focus retry keeps its budget', () async {
      final (handler, player, _) = await setup(
        timeouts: const NavisPlaybackTimeouts(focusRetry: Duration(seconds: 5)),
      );
      await handler.replaceQueue(
        ['song-0'],
        autoPlay: false,
        expandMatchFlows: false,
      );
      player.focusDenials = 100;
      await handler.play();
      await Future<void>.delayed(const Duration(milliseconds: 2000));
      await handler.play();
      await Future<void>.delayed(const Duration(milliseconds: 6000));
      // Denied at 0, 1, 2 (this Play), 3 and the budget's end at 5 s. A
      // fresh budget would retry again at 7 s.
      expect(player.focusRequests, 5);
      expect(handler.playbackState.value.playing, isFalse);
    });
  });

  for (final fails in [false, true]) {
    test('bootstrap includes local initialization (failure: $fails)', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-local-init-',
      );
      final gate = Completer<void>();
      final player = ControllableAudioPlayer()
        ..volumeGate = gate
        ..volumeEntered = Completer<void>()
        ..failVolume = fails;
      final (handler, _, database) = await createHandler(
        directory,
        1,
        initialPlayer: player,
        waitForReady: false,
      );
      final container = ProviderContainer(
        overrides: [
          audioHandlerInitializerProvider.overrideWithValue(
            () async => handler,
          ),
          audioBootstrapTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 30),
          ),
          audioBootstrapRetryDelayProvider.overrideWithValue(
            const Duration(days: 1),
          ),
        ],
      );
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        container.dispose();
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final bootstrap = container.read(
        audioBootstrapControllerProvider.notifier,
      );
      final initialization = bootstrap.retry();
      await player.volumeEntered!.future;
      if (fails) gate.complete();
      await initialization;
      final state = container.read(audioBootstrapControllerProvider);
      expect(state.status, AudioBootstrapStatus.failed);
      expect(state.timedOut, !fails);
      expect(container.read(audioHandlerProvider), isNull);
      if (!fails) {
        gate.complete();
        await pumpEventQueue(times: 100);
        expect(
          container.read(audioBootstrapControllerProvider).isReady,
          isTrue,
        );
      } else {
        expect(bootstrap.isRetryScheduled, isTrue);
      }
    });
  }

  test('bootstrap readiness excludes saved queue restoration', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navis-ready-without-restore-',
    );
    late GatedPlayQueueDao library;
    final (handler, player, database) = await createHandler(
      directory,
      3,
      savedQueueIndex: 1,
      waitForReady: false,
      createPlayQueueDao: (db) => library = GatedPlayQueueDao(db),
    );
    final container = ProviderContainer(
      overrides: [
        audioHandlerInitializerProvider.overrideWithValue(() async => handler),
      ],
    );
    addTearDown(() async {
      if (!library.release.isCompleted) library.release.complete();
      container.dispose();
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    await container.read(audioBootstrapControllerProvider.notifier).retry();
    await library.entered.future.timeout(const Duration(seconds: 1));
    expect(container.read(audioBootstrapControllerProvider).isReady, isTrue);
    expect(library.release.isCompleted, isFalse);
    expect(player.sequence, isEmpty);
    library.release.complete();
    await handler.debugWaitForStartupQueueRestore();
    expect(handler.snapshot.currentIndex, 1);
    expect(player.sequence, isEmpty);
  });

  for (final recent in [false, true]) {
    test(
      'large unavailable saved queue falls back on first Play (recent: $recent)',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-large-fallback-',
        );
        final (handler, player, database) = await createHandler(
          directory,
          70,
          savedQueueIndex: 0,
          seed: (db) async {
            // No song of the saved queue can play.
            for (var i = 0; i < 70; i++) {
              final cached = await db.cacheDao.getCachedTrack('song-$i');
              await File(cached!.filePath).delete();
            }
            // The fallback one can: it is outside the saved queue.
            await db.libraryDao.upsertSongs([
              SongsTableCompanion.insert(id: 'other', title: 'Other'),
            ]);
            final file = File('${directory.path}/other.mp3');
            await file.writeAsBytes(const [1, 2, 3]);
            await db.cacheDao.upsertCachedTrack(
              CachedTracksTableCompanion.insert(
                songId: 'other',
                filePath: file.path,
                fileSize: 3,
                format: 'mp3',
                cacheType: CacheType.permanent,
                downloadStatus: DownloadStatus.complete,
                lastAccessedAt: DateTime.now(),
              ),
            );
            if (recent) {
              await db.historyDao.addPlayHistory('other');
            } else {
              await db.libraryDao.setEntityStarred(
                'song',
                'other',
                DateTime.now(),
              );
            }
          },
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await handler.play();
        expect(handler.snapshot.queueSongIds, ['other']);
        await settleQueue(handler);
        expect(player.sourceIds, ['other']);
        expect(player.isPlaying, isTrue);
        expect(handler.playbackState.value.errorMessage, isNull);
        await handler.debugFlushQueuePersistence();
        expect((await database.playQueueDao.getQueueItems()).map((s) => s.id), [
          'other',
        ]);
      },
    );
  }

  test(
    'second Play restarts superseded recent preparation for the newest command',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-second-play-',
      );
      late GatedHistoryDao history;
      final (handler, player, database) = await createHandler(
        directory,
        2,
        createHistoryDao: (db) => history = GatedHistoryDao(db),
      );
      addTearDown(() async {
        if (!history.release.isCompleted) history.release.complete();
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final first = handler.play();
      await history.entered.future.timeout(const Duration(seconds: 1));
      final second = handler.play();
      await pumpEventQueue();
      history.release.complete();
      await Future.wait([first, second]);
      await settleQueue(handler);
      expect(history.lookups, 2);
      expect(handler.snapshot.queueSongIds, ['song-1']);
      expect(player.sourceIds, ['song-1']);
      expect(player.isPlaying, isTrue);
      expect(player.sourceLoads, 1);
      expect(handler.playbackState.value.errorMessage, isNull);
    },
  );

  for (final command in ['pause', 'stop', 'replace', 'play']) {
    test(
      'overlapping empty-queue Plays respect newer $command during radio fetch',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-radio-transport-',
        );
        final entered = Completer<void>();
        final batch = Completer<RecommendationBatch>();
        final service = MockRecommendationService();
        var fetches = 0;
        when(
          () => service.personalRadio(
            any(),
            excludedIds: any(named: 'excludedIds'),
            count: any(named: 'count'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) {
          fetches++;
          if (!entered.isCompleted) entered.complete();
          return batch.future;
        });
        late ProviderContainer container;
        final (handler, player, database) = await createHandler(
          directory,
          2,
          startPersonalRadio: ({required autoPlay, isCurrent}) async =>
              (await container
                      .read(personalRadioProvider.notifier)
                      .start(autoPlay: autoPlay, isCurrent: isCurrent))
                  .succeeded,
        );
        container = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            audioHandlerProvider.overrideWithValue(handler),
            subsonicApiProvider.overrideWithValue(null),
            recommendationServiceProvider.overrideWithValue(service),
            lyricsPrewarmProvider.overrideWithValue((_) async {}),
          ],
        );
        addTearDown(() async {
          if (!batch.isCompleted) {
            batch.complete(
              const RecommendationBatch(
                songs: [],
                source: RecommendationSource.server,
              ),
            );
          }
          container.dispose();
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final first = handler.play();
        await entered.future.timeout(const Duration(seconds: 1));
        final second = handler.play();
        await pumpEventQueue();
        expect(fetches, 1, reason: 'both Plays join the held radio fetch');
        switch (command) {
          case 'pause':
            await handler.pause();
          case 'stop':
            await handler.stop();
          case 'replace':
            await handler.replaceQueue(['song-1'], autoPlay: false);
          case 'play':
            // The second Play remains the newest intent.
            break;
        }
        batch.complete(
          const RecommendationBatch(
            songs: [models.Song(id: 'song-0', title: 'Song 0')],
            source: RecommendationSource.server,
          ),
        );
        await Future.wait([first, second]);
        await settleQueue(handler);
        expect(handler.snapshot.queueSongIds, switch (command) {
          'replace' => ['song-1'],
          'play' => ['song-0'],
          _ => isEmpty,
        });
        expect(handler.snapshot.playing, command == 'play');
        expect(player.isPlaying, command == 'play');
        expect(
          player.sourceLoads,
          command == 'pause' || command == 'stop' ? 0 : 1,
        );
        expect(fetches, command == 'play' ? 2 : 1);
        expect(container.read(personalRadioProvider).busy, isFalse);
        expect(handler.playbackState.value.errorMessage, isNull);
        await handler.debugFlushQueuePersistence();
        expect(
          (await database.playQueueDao.getQueueItems()).map((song) => song.id),
          handler.snapshot.queueSongIds,
        );
      },
    );
  }

  for (final replacement in [false, true]) {
    test(
      'cancelled first Play preserves newer queue (replacement: $replacement)',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-cancel-play-',
        );
        late GatedSourceResolver resolver;
        final (handler, player, database) = await createHandler(
          directory,
          3,
          savedQueueIndex: 0,
          wrapResolver: (base) => resolver = GatedSourceResolver(base)
            ..blockedSongId = 'song-0'
            ..entered = Completer<void>()
            ..release = Completer<void>(),
          seed: (db) => db.libraryDao.upsertSongs([
            SongsTableCompanion.insert(
              id: 'song-1',
              title: 'Fallback',
              starred: Value(DateTime.now()),
            ),
          ]),
        );
        addTearDown(() async {
          if (!resolver.release!.isCompleted) resolver.release!.complete();
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final play = handler.play();
        await resolver.entered!.future.timeout(const Duration(seconds: 1));
        final newer = replacement
            ? handler.replaceQueue(
                ['song-2'],
                autoPlay: false,
                expandMatchFlows: false,
              )
            : handler.clearQueue();
        resolver.release!.complete();
        await Future.wait([play, newer]);
        await settleQueue(handler);
        expect(
          handler.snapshot.queueSongIds,
          replacement ? ['song-2'] : isEmpty,
        );
        expect(player.isPlaying, isFalse);
      },
    );
  }

  for (final index in [0, 1]) {
    for (final seconds in [2, 42]) {
      test(
        'first Previous uses saved position (index: $index, seconds: $seconds)',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'navis-first-previous-',
          );
          final (handler, player, database) = await createHandler(
            directory,
            3,
            savedQueueIndex: index,
            seed: (db) => db.playQueueDao.saveQueue(
              songIds: ['song-0', 'song-1', 'song-2'],
              currentIndex: index,
              positionMs: seconds * 1000,
            ),
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          expect(player.sequence, isEmpty);
          await handler.skipToPrevious();
          await settleQueue(handler);
          expect(
            handler.snapshot.currentIndex,
            seconds > 3 ? index : (index - 1).clamp(0, 2),
          );
          expect(player.position, Duration.zero);
          expect(player.isPlaying, isFalse);
        },
      );
    }
  }

  test(
    'radio after metadata restore retains station media-session metadata',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-restored-radio-',
      );
      final (handler, _, database) = await createHandler(
        directory,
        3,
        savedQueueIndex: 1,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final items = <MediaItem?>[];
      final subscription = handler.mediaItem.listen(items.add);
      addTearDown(subscription.cancel);
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture Radio',
        streamUrl: 'https://fixture.invalid/radio',
      );
      await pumpEventQueue();
      expect(handler.snapshot.radioStation?.stationId, 'fixture');
      expect(handler.mediaItem.value?.id, 'radio:fixture');
      final stationPublished = items.indexWhere(
        (item) => item?.id == 'radio:fixture',
      );
      expect(stationPublished, greaterThanOrEqualTo(0));
      expect(items.skip(stationPublished), everyElement(isNotNull));
      expect(handler.snapshot.queueSongIds, isEmpty);
    },
  );

  test('uncached saved queue publishes metadata and position before any source resolution', () async {
    final directory = await Directory.systemTemp.createTemp(
      'navis-lazy-restore-',
    );
    final api = SubsonicApiClient(
      idKey: '',
      baseUrl: 'https://example.com',
      authConfig: const SubsonicAuthConfig(
        username: 'fixture',
        password: 'synthetic',
        apiVersion: '1.16.1',
      ),
      enableLogging: false,
    );
    late GatedSourceResolver resolver;
    final (handler, player, database) = await createHandler(
      directory,
      3,
      savedQueueIndex: 2,
      cacheSongs: false,
      readApiClient: () => api,
      wrapResolver: (base) => resolver = GatedSourceResolver(base)
        ..blockedSongId = 'song-1'
        ..entered = Completer<void>()
        ..release = Completer<void>(),
      seed: (db) => db.playQueueDao.saveQueue(
        songIds: ['song-1', 'song-0', 'song-1'],
        currentIndex: 2,
        positionMs: 42000,
        repeatMode: RepeatMode.all,
      ),
    );
    addTearDown(() async {
      if (!resolver.release!.isCompleted) resolver.release!.complete();
      await handler.disposeHandler();
      await database.close();
      api.close();
      await directory.delete(recursive: true);
    });
    expect(resolver.entered!.isCompleted, isFalse);
    expect(player.sequence, isEmpty);
    expect(handler.snapshot.currentIndex, 2);
    expect(handler.snapshot.position, const Duration(seconds: 42));
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-0', 'song-1']);
    expect(handler.queue.value.map((item) => item.id), [
      'song-1',
      'song-0',
      'song-1',
    ]);
    expect(handler.mediaItem.value?.id, 'song-1');
    expect(handler.playbackState.value.queueIndex, 2);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.ready,
    );
    expect(handler.playbackState.value.playing, isFalse);
    expect(
      handler.playbackState.value.updatePosition,
      const Duration(seconds: 42),
    );
    final play = handler.play();
    await resolver.entered!.future.timeout(const Duration(seconds: 1));
    expect(handler.snapshot.isLoading, isTrue);
    resolver.release!.complete();
    await play;
    expect(handler.snapshot.currentIndex, 2);
    expect(player.position, const Duration(seconds: 42));
    expect(player.isPlaying, isTrue);
    expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-0', 'song-1']);
  });

  for (final command in ['prepare', 'seek', 'next']) {
    test('first $command lazily materializes the restored queue', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-lazy-transport-',
      );
      final (handler, player, database) = await createHandler(
        directory,
        3,
        savedQueueIndex: 1,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      expect(player.sequence, isEmpty);
      switch (command) {
        case 'prepare':
          await handler.prepare();
        case 'seek':
          await handler.seek(const Duration(seconds: 9));
        case 'next':
          await handler.skipToNext();
      }
      await settleQueue(handler);
      expect(player.sequence, hasLength(3));
      expect(handler.snapshot.currentIndex, command == 'next' ? 2 : 1);
      expect(player.isPlaying, isFalse);
    });
  }

  group('pending selection metadata', () {
    for (final path in ['ids', 'rows', 'remote', 'skip', 'jump']) {
      test(
        'publishes target before source preparation completes ($path)',
        () async {
          late GatedSourceResolver resolver;
          final directory = await Directory.systemTemp.createTemp(
            'navis-pending-',
          );
          final (handler, player, database) = await createHandler(
            directory,
            4,
            wrapResolver: (base) => resolver = GatedSourceResolver(base),
            queueWindow: const NavisQueueWindow(
              deferThreshold: 1,
              ahead: 0,
              behind: 0,
              lowWater: 0,
              page: 1,
              nearJump: 0,
            ),
          );
          addTearDown(() async {
            resolver.release?.complete();
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          final rows = await database.libraryDao.getSongsByIds([
            'song-0',
            'song-1',
            'song-2',
            'song-3',
          ]);
          await handler.replaceQueueWithData(
            path == 'skip' || path == 'jump' ? rows : [rows[0]],
            expandMatchFlows: false,
          );
          final target = rows[path == 'jump' ? 3 : 1].copyWith(
            title: 'Picked title',
            artistName: const Value('Picked artist'),
            albumName: const Value('Picked album'),
            duration: const Value(123),
          );
          await database.libraryDao.upsertSongs([
            SongsTableCompanion.insert(
              id: target.id,
              title: target.title,
              artistName: Value(target.artistName),
              albumName: Value(target.albumName),
              duration: Value(target.duration),
            ),
          ]);
          resolver.blockedSongId = target.id;
          resolver.entered = Completer<void>();
          resolver.release = Completer<void>();
          Future<void> operation;
          if (path == 'remote') {
            handler.beginPlaybackSelection(
              target.id,
              isExternal: true,
              song: target.copyWith(isExternal: true),
            );
            expect(handler.mediaItem.valueOrNull?.title, target.title);
            expect(handler.snapshot.loadingSongId, target.id);
            operation = handler.replaceQueueWithData([
              target.copyWith(isExternal: true),
            ], expandMatchFlows: false);
          } else if (path == 'ids') {
            operation = handler.replaceQueue([
              target.id,
            ], expandMatchFlows: false);
          } else if (path == 'rows') {
            operation = handler.replaceQueueWithData([
              target,
            ], expandMatchFlows: false);
            expect(handler.mediaItem.valueOrNull?.id, target.id);
          } else if (path == 'skip') {
            operation = handler.skipToNext();
          } else {
            operation = handler.playFromIndex(3);
          }
          await resolver.entered!.future;
          expect(player.audibleSongId, 'song-0');
          final pending = handler.mediaItem.valueOrNull!;
          expect(pending.id, target.id);
          expect(pending.title, target.title);
          expect(pending.artist, target.artistName);
          expect(pending.album, target.albumName);
          expect(pending.duration, const Duration(seconds: 123));
          expect(handler.snapshot.currentSongId, target.id);
          expect(handler.snapshot.isLoading, isTrue);
          expect(handler.snapshot.loadingSongId, target.id);
          resolver.blockedSongId = null;
          resolver.release!.complete();
          resolver.release = null;
          await operation;
          await settleQueue(handler);
          expect(handler.mediaItem.valueOrNull?.id, target.id);
          expect(handler.mediaItem.valueOrNull?.title, pending.title);
          expect(handler.snapshot.isLoading, isFalse);
        },
      );
    }

    test(
      'failed source preparation restores metadata for the held source',
      () async {
        late GatedSourceResolver resolver;
        final directory = await Directory.systemTemp.createTemp(
          'navis-pending-failed-',
        );
        final (handler, player, database) = await createHandler(
          directory,
          2,
          wrapResolver: (base) => resolver = GatedSourceResolver(base),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final rows = await database.libraryDao.getSongsByIds([
          'song-0',
          'song-1',
        ]);
        await handler.replaceQueueWithData([rows[0]], expandMatchFlows: false);
        resolver.blockedSongId = 'song-1';
        resolver.entered = Completer<void>();
        resolver.release = Completer<void>();
        resolver.failure = StateError('source failed');
        final operation = handler.replaceQueueWithData([
          rows[1],
        ], expandMatchFlows: false);
        final failed = expectLater(operation, throwsStateError);
        await resolver.entered!.future;
        expect(handler.mediaItem.valueOrNull?.id, 'song-1');
        resolver.release!.complete();
        await failed;
        expect(handler.mediaItem.valueOrNull?.id, 'song-0');
        expect(handler.snapshot.currentSongId, 'song-0');
        expect(handler.snapshot.isLoading, isFalse);
        expect(player.audibleSongId, 'song-0');
      },
    );

    test('failed provisional persistence retains the radio session', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-radio-held-',
      );
      final (handler, player, database) = await createHandler(directory, 1);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      player.icyEvents = StreamController<IcyMetadata?>.broadcast();
      await handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture FM',
        streamUrl: 'https://radio.example.invalid/stream',
      );
      player.icyEvents!.add(
        IcyMetadata(
          info: IcyInfo(title: 'Held artist - Held title', url: null),
          headers: null,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final held = handler.snapshot.radioStation;
      final heldItem = handler.mediaItem.valueOrNull;
      final song = (await database.libraryDao.getSongsByIds(['song-0'])).single;
      final attempt = handler.beginPlaybackSelection(
        'song-0',
        isExternal: true,
        song: song,
      );
      expect(handler.mediaItem.valueOrNull?.id, 'song-0');
      handler.notePlaybackSelectionStage(
        attempt,
        'provisionalPersistenceFailed',
      );
      expect(handler.snapshot.radioStation, held);
      expect(handler.mediaItem.valueOrNull, heldItem);
      expect(handler.snapshot.isLoading, isFalse);
      expect(player.audibleSongId, 'radio:fixture');
      expect(player.icyEvents!.hasListener, isTrue);
      player.icyEvents!.add(
        IcyMetadata(
          info: IcyInfo(title: 'New artist - New title', url: null),
          headers: null,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(handler.snapshot.radioStation?.nowPlayingTitle, 'New title');
      expect(handler.mediaItem.valueOrNull?.title, 'New title');
    });

    test('failed provisional persistence restores held metadata', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-provisional-failed-',
      );
      final (handler, player, database) = await createHandler(directory, 2);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final rows = await database.libraryDao.getSongsByIds([
        'song-0',
        'song-1',
      ]);
      await handler.replaceQueueWithData([rows[0]], expandMatchFlows: false);
      final attempt = handler.beginPlaybackSelection(
        'song-1',
        isExternal: true,
        song: rows[1],
      );
      expect(handler.mediaItem.valueOrNull?.id, 'song-1');
      handler.notePlaybackSelectionStage(
        attempt,
        'provisionalPersistenceFailed',
      );
      expect(handler.mediaItem.valueOrNull?.id, 'song-0');
      expect(handler.snapshot.isLoading, isFalse);
      expect(player.audibleSongId, 'song-0');
    });

    for (final command in ['next', 'previous', 'index']) {
      test(
        'materialized $command publishes metadata before seek settles',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'navis-pending-seek-',
          );
          final (handler, player, database) = await createHandler(directory, 3);
          addTearDown(() async {
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          await handler.replaceQueue(
            ['song-0', 'song-1', 'song-2'],
            startIndex: 1,
            expandMatchFlows: false,
          );
          player.simulatedPosition = Duration.zero;
          player.seekGate = Completer<void>();
          player.seekEntered = Completer<void>();
          final gate = player.seekGate!;
          final operation = switch (command) {
            'next' => handler.skipToNext(),
            'previous' => handler.skipToPrevious(),
            _ => handler.playFromIndex(0),
          };
          final target = command == 'next' ? 'song-2' : 'song-0';
          expect(handler.mediaItem.valueOrNull?.id, target);
          await player.seekEntered!.future;
          expect(player.audibleSongId, 'song-1');
          expect(handler.snapshot.currentSongId, target);
          expect(
            handler.playbackState.value.processingState,
            AudioProcessingState.loading,
          );
          gate.complete();
          await operation;
          await settleQueue(handler);
          expect(player.audibleSongId, target);
          expect(handler.mediaItem.valueOrNull?.id, target);
        },
      );
    }

    test(
      'superseded source preparation cannot overwrite a newer target',
      () async {
        late GatedSourceResolver resolver;
        final directory = await Directory.systemTemp.createTemp(
          'navis-pending-race-',
        );
        final (handler, _, database) = await createHandler(
          directory,
          3,
          wrapResolver: (base) => resolver = GatedSourceResolver(base),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final rows = await database.libraryDao.getSongsByIds([
          'song-0',
          'song-1',
          'song-2',
        ]);
        await handler.replaceQueueWithData([rows[0]], expandMatchFlows: false);
        resolver.blockedSongId = 'song-1';
        resolver.entered = Completer<void>();
        resolver.release = Completer<void>();
        final older = handler.replaceQueueWithData([
          rows[1],
        ], expandMatchFlows: false);
        await resolver.entered!.future;
        expect(handler.mediaItem.valueOrNull?.id, 'song-1');
        final published = <String?>[];
        final sub = handler.mediaItem.listen((item) => published.add(item?.id));
        addTearDown(sub.cancel);
        final newer = handler.replaceQueueWithData([
          rows[2],
        ], expandMatchFlows: false);
        expect(handler.mediaItem.valueOrNull?.id, 'song-2');
        await pumpEventQueue();
        published.clear();
        resolver.release!.complete();
        await Future.wait([older, newer]);
        expect(handler.mediaItem.valueOrNull?.id, 'song-2');
        expect(published, isNot(contains('song-1')));
        expect(handler.snapshot.isLoading, isFalse);
      },
    );
  });

  for (final preparationFailure in [true, false]) {
    test(
      'append ${preparationFailure ? 'keeps a song that cannot play now' : 'skips failed native insertions'} and persists every other occurrence',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-append-',
        );
        final (handler, player, database) = await createHandler(directory, 4);
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await handler.replaceQueue([
          'song-0',
          'song-0',
        ], expandMatchFlows: false);
        if (preparationFailure) {
          await database.cacheDao.removeCachedTrack('song-2');
        } else {
          player.failAppendSongId = 'song-2';
        }
        await handler.addToQueue([
          'song-1',
          'song-2',
          'song-3',
        ], expandMatchFlows: false);
        expect(handler.snapshot.queueSongIds, [
          'song-0',
          'song-0',
          'song-1',
          if (preparationFailure) 'song-2',
          'song-3',
        ]);
        expect(handler.snapshot.currentIndex, 0);
        expect(player.isPlaying, isTrue);
        await handler.debugFlushQueuePersistence();
        expect((await database.playQueueDao.getQueueItems()).map((s) => s.id), [
          'song-0',
          'song-0',
          'song-1',
          if (preparationFailure) 'song-2',
          'song-3',
        ]);
      },
    );
  }

  test(
    'speed and pitch apply to both decks, survive clear, and rollback together',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis_adjustment_decks_',
      );
      final (handler, player, database) = await createHandler(
        directory,
        2,
        crossfade: true,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      const values = PlaybackAdjustments(speed: 1.2735, pitchSemitones: -2.37);
      await handler.setPlaybackAdjustments(values);
      var diagnostics = handler.collectPlaybackDiagnostics();
      expect(player.appliedSpeed, values.speed);
      expect(player.appliedPitch, closeTo(values.pitchFactor, 0.000001));
      expect(diagnostics['crossfadeSpeed'], values.speed);
      expect(
        diagnostics['crossfadePitchFactor'],
        closeTo(values.pitchFactor, 0.000001),
      );
      await handler.clearQueue();
      diagnostics = handler.collectPlaybackDiagnostics();
      expect(diagnostics['playerSpeed'], values.speed);
      expect(
        diagnostics['crossfadePitchFactor'],
        closeTo(values.pitchFactor, 0.000001),
      );
      player.failPitchOnce = true;
      await expectLater(
        handler.setPlaybackAdjustments(
          const PlaybackAdjustments(speed: 1.75, pitchSemitones: 2),
        ),
        throwsStateError,
      );
      expect(player.appliedSpeed, values.speed);
      expect(player.appliedPitch, closeTo(values.pitchFactor, 0.000001));
      await handler.setPlaybackSpeed(1.375);
      expect(player.appliedPitch, closeTo(values.pitchFactor, 0.000001));
      expect(player.appliedSpeed, 1.375);
      final confirmations = <PlaybackAdjustments>[];
      final subscription = handler.playbackAdjustmentsStream.listen(
        confirmations.add,
      );
      const linked = PlaybackAdjustments(speed: 1.25, lockPitchToSpeed: true);
      final lockOperation = handler.setPlaybackAdjustments(linked);
      final directOperation = handler.setSpeed(1.3);
      await Future.wait([lockOperation, directOperation]);
      expect(player.appliedSpeed, 1.3);
      expect(player.appliedPitch, 1.3);
      expect(handler.playbackAdjustments.lockPitchToSpeed, isTrue);
      expect(handler.collectPlaybackDiagnostics()['crossfadePitchFactor'], 1.3);
      final frozen = handler.playbackAdjustments.copyWith(
        lockPitchToSpeed: false,
      );
      await handler.setPlaybackAdjustments(frozen);
      await handler.setPlaybackSpeed(1.5);
      expect(player.appliedPitch, closeTo(1.3, 1e-14));
      await Future<void>.delayed(Duration.zero);
      expect(confirmations.last, handler.playbackAdjustments);
      await subscription.cancel();
    },
  );

  group('iOS independent pitch (I21)', () {
    Future<(NavisAudioHandler, ControllableAudioPlayer)> iosHandler({
      bool? ios = true,
      PlaybackAdjustmentCapabilities? injected,
      EqCapabilities? equalizer = EqCapabilities.available,
    }) async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-ios-pitch-',
      );
      final (handler, player, database) = await createHandler(
        directory,
        1,
        iosRuntimeOverride: ios,
        adjustmentCapabilities: injected,
        equalizerCapabilities: equalizer,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      return (handler, player);
    }

    test('iOS with the equalizer pipeline on reports the iOS limits', () async {
      final (handler, _) = await iosHandler();
      expect(
        handler.playbackAdjustmentCapabilities,
        PlaybackAdjustmentCapabilities.ios,
      );
    });

    // One handler (and database) per test: drift warns when two are open at once.
    test('iOS without the equalizer pipeline reports no pitch', () async {
      final (off, _) = await iosHandler(equalizer: EqCapabilities.unavailable);
      expect(off.playbackAdjustmentCapabilities.pitchSupported, isFalse);
    });

    test('a non-iOS platform reports no pitch', () async {
      final (notIos, _) = await iosHandler(ios: false);
      expect(notIos.playbackAdjustmentCapabilities.pitchSupported, isFalse);
    });

    test('an unset platform reports no pitch', () async {
      final (unset, _) = await iosHandler(ios: null);
      expect(unset.playbackAdjustmentCapabilities.pitchSupported, isFalse);
    });

    test(
      'locked to speed 1.25 sends pitch 1.25 and a speed change re-sends it',
      () async {
        final (handler, player) = await iosHandler();
        await handler.setPlaybackAdjustments(
          const PlaybackAdjustments(speed: 1.25, lockPitchToSpeed: true),
        );
        expect(player.appliedSpeed, 1.25);
        expect(player.appliedPitch, 1.25);
        await handler.setPlaybackSpeed(1.5);
        expect(player.appliedPitch, 1.5);
      },
    );

    test('independent +5 semitones sends the pitch factor', () async {
      final (handler, player) = await iosHandler();
      await handler.setPlaybackAdjustments(
        const PlaybackAdjustments(speed: 1.5, pitchSemitones: 5),
      );
      expect(player.appliedSpeed, 1.5);
      expect(player.appliedPitch, closeTo(pow(2, 5 / 12), 1e-12));
    });

    test('pitch_unavailable downgrades the capabilities once and does not loop', () async {
      final (handler, player) = await iosHandler();
      final before = player.pitchCalls;
      player.pitchError = PlatformException(code: 'pitch_unavailable');
      await expectLater(
        handler.setPlaybackAdjustments(
          const PlaybackAdjustments(pitchSemitones: 2),
        ),
        throwsA(isA<PlatformException>()),
      );
      // One failing call; the rollback does not ask the player for pitch again.
      expect(player.pitchCalls, before + 1);
      expect(handler.playbackAdjustmentCapabilities.pitchSupported, isFalse);
      expect(handler.playbackAdjustments, const PlaybackAdjustments());
      // Speed still works for the rest of the session without touching pitch.
      await handler.setPlaybackSpeed(1.2);
      expect(player.appliedSpeed, 1.2);
      expect(player.pitchCalls, before + 1);
    });
  });

  test(
    'ignored seek during loading reloads the full queue at target',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-nav-test-',
      );
      final (handler, player, database) = await createHandler(directory, 3);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final songs = await database.libraryDao.getSongsByIds(<String>[
        'song-0',
        'song-1',
        'song-2',
      ]);
      await handler.replaceQueueWithData(songs);
      expect(player.audioSources.length, 3);

      player.state = ProcessingState.loading;
      await handler.skipToNext();
      await handler.snapshotStream
          .firstWhere(
            (snapshot) =>
                snapshot.currentIndex == 1 &&
                snapshot.pendingQueueIndex == null &&
                snapshot.processingState == AudioProcessingState.ready,
          )
          .timeout(const Duration(seconds: 5));

      expect(player.currentIndex, 1);
      expect(player.lastSetAudioSourcesCount, 3);
      expect(player.audioSources.length, 3);
    },
  );

  group('iOS queue start (gapless)', () {
    // AVQueuePlayer joins songs gaplessly only when the queue did not start
    // with a single item, so on iOS the first load carries the start song and
    // the one after it. Phase 2 then fills in the rest around them.
    Future<(NavisAudioHandler, ControllableAudioPlayer, List<SongsTableData>)>
    replaceFour({
      required bool ios,
      required int startIndex,
      required Directory directory,
    }) async {
      final (handler, player, database) = await createHandler(
        directory,
        4,
        iosRuntimeOverride: ios,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final songs = await database.libraryDao.getSongsByIds(<String>[
        'song-0',
        'song-1',
        'song-2',
        'song-3',
      ]);
      await handler.replaceQueueWithData(songs, startIndex: startIndex);
      return (handler, player, songs);
    }

    const allSongs = <String>['song-0', 'song-1', 'song-2', 'song-3'];

    test('the first load holds the start song and the next one', () async {
      final directory = await Directory.systemTemp.createTemp('navis-ios-');
      final (handler, player, _) = await replaceFour(
        ios: true,
        startIndex: 0,
        directory: directory,
      );
      expect(player.setAudioSourcesCounts.first, 2);
      expect(player.setAudioSourcesCounts, hasLength(1));
      expect(player.sourceIds, allSongs);
      expect(handler.queue.value.map((item) => item.id), allSongs);
      expect(player.currentIndex, 0);
    });

    test(
      'a start in the middle loads it with the next, then both sides',
      () async {
        final directory = await Directory.systemTemp.createTemp('navis-ios-');
        final (handler, player, _) = await replaceFour(
          ios: true,
          startIndex: 2,
          directory: directory,
        );
        expect(player.setAudioSourcesCounts.first, 2);
        expect(player.sourceIds, allSongs);
        expect(handler.queue.value.map((item) => item.id), allSongs);
        expect(player.currentIndex, 2);
      },
    );

    test('the last song has no next one to load with it', () async {
      final directory = await Directory.systemTemp.createTemp('navis-ios-');
      final (_, player, _) = await replaceFour(
        ios: true,
        startIndex: 3,
        directory: directory,
      );
      expect(player.setAudioSourcesCounts.first, 1);
      expect(player.sourceIds, allSongs);
    });

    // The next song's resolve is gated (or fails) to exercise phase 1's wait.
    Future<
      (
        NavisAudioHandler,
        ControllableAudioPlayer,
        GatedSourceResolver,
        List<SongsTableData>,
      )
    >
    gatedFour({
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      bool hold = true,
      StateError? failure,
    }) async {
      final directory = await Directory.systemTemp.createTemp('navis-ios-');
      late GatedSourceResolver resolver;
      final (handler, player, database) = await createHandler(
        directory,
        4,
        iosRuntimeOverride: true,
        timeouts: timeouts,
        wrapResolver: (base) => resolver = GatedSourceResolver(base)
          ..blockedSongId = 'song-1'
          ..entered = Completer<void>()
          ..release = hold ? Completer<void>() : (Completer<void>()..complete())
          ..failure = failure,
      );
      addTearDown(() async {
        if (!resolver.release!.isCompleted) resolver.release!.complete();
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final songs = await database.libraryDao.getSongsByIds(<String>[
        'song-0',
        'song-1',
        'song-2',
        'song-3',
      ]);
      return (handler, player, resolver, songs);
    }

    test('a next song that cannot resolve starts with one source', () async {
      final (handler, player, _, songs) = await gatedFour(
        hold: false,
        failure: StateError('unavailable'),
      );
      await handler.replaceQueueWithData(songs);
      expect(player.setAudioSourcesCounts.first, 1);
      // Phase 2 cannot resolve it either: the player and Dart agree without it.
      expect(player.sourceIds, ['song-0', 'song-2', 'song-3']);
      expect(handler.queue.value.map((item) => item.id), player.sourceIds);
    });

    test('a slow next song does not delay the start song', () async {
      final (handler, player, resolver, songs) = await gatedFour(
        timeouts: const NavisPlaybackTimeouts(
          nextSongPreload: Duration(milliseconds: 100),
        ),
      );
      final replace = handler.replaceQueueWithData(songs);
      await resolver.entered!.future.timeout(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(player.setAudioSourcesCounts, [1], reason: 'start song alone');
      expect(player.isPlaying || player.sourceIds.isNotEmpty, isTrue);
      resolver.release!.complete();
      await replace;
      expect(player.sourceIds, allSongs, reason: 'phase 2 appends song-1');
      expect(handler.queue.value.map((item) => item.id), allSongs);
    });

    test('a newer queue command while the next song resolves wins', () async {
      final (handler, player, resolver, songs) = await gatedFour();
      final older = handler.replaceQueueWithData(songs);
      await resolver.entered!.future.timeout(const Duration(seconds: 1));
      final newer = handler.replaceQueue([
        'song-2',
        'song-3',
      ], expandMatchFlows: false);
      resolver.release!.complete();
      await Future.wait([older.catchError((Object _) {}), newer]);
      await settleQueue(handler);
      expect(handler.queue.value.map((item) => item.id), ['song-2', 'song-3']);
      expect(player.sourceIds, ['song-2', 'song-3']);
    });

    test(
      'a fill that does not land leaves the queue listing the player',
      () async {
        final directory = await Directory.systemTemp.createTemp('navis-ios-');
        final (handler, player, database) = await createHandler(
          directory,
          4,
          iosRuntimeOverride: true,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final songs = await database.libraryDao.getSongsByIds(allSongs);
        // Every append fails: only the start song and the preloaded next one land.
        player.failAppendSongId = 'song-2';
        await handler.replaceQueueWithData(songs);
        expect(player.sourceIds, ['song-0', 'song-1']);
        expect(handler.queue.value.map((item) => item.id), player.sourceIds);
      },
    );

    for (final usePlay in [true, false]) {
      test(
        'an apply that fails leaves the queue reloadable, play=$usePlay',
        () async {
          final directory = await Directory.systemTemp.createTemp('navis-ios-');
          final (handler, player, database) = await createHandler(
            directory,
            4,
            iosRuntimeOverride: true,
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          final songs = await database.libraryDao.getSongsByIds(allSongs);
          player.failLoadSongId = 'song-0';
          await handler.replaceQueueWithData(songs).catchError((Object _) {});
          await pumpEventQueue(times: 50);
          // The player holds nothing and the whole new queue is listed; Play or
          // a tap loads it from the song that failed.
          expect(player.sourceIds, isEmpty);
          expect(handler.queue.value.map((item) => item.id), ['song-0']);
          expect(handler.snapshot.queueSongIds, allSongs);
          expect(handler.snapshot.currentSongId, 'song-0');
          expect(handler.snapshot.currentIndex, 0);
          await handler.debugFlushQueuePersistence();
          expect(await database.playQueueDao.getQueueSongIds(), allSongs);
          player.failLoadSongId = null;
          if (usePlay) {
            unawaited(handler.play());
            await until(() => player.sourceIds.isNotEmpty);
          } else {
            await handler.playFromIndex(0);
          }
          await settleQueue(handler);
          expect(player.sourceIds[player.index!], 'song-0');
          expect(handler.snapshot.queueSongIds, allSongs);
        },
      );
    }

    test(
      'an advance to the preloaded song before phase 2 lands is listed',
      () async {
        final directory = await Directory.systemTemp.createTemp('navis-ios-');
        final (handler, player, database) = await createHandler(
          directory,
          4,
          iosRuntimeOverride: true,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final songs = await database.libraryDao.getSongsByIds(allSongs);
        final gate = Completer<void>();
        final entered = Completer<void>();
        player
          ..appendGate = gate
          ..appendEntered = entered;
        final replace = handler.replaceQueueWithData(songs);
        await entered.future.timeout(const Duration(seconds: 2));
        // Phase 2 is inside its first append: the player holds [song-0, song-1]
        // and Dart lists the same two. The player advances to song-1 now.
        expect(player.sourceIds, ['song-0', 'song-1']);
        player.moveTo(1);
        await pumpEventQueue(times: 50);
        expect(handler.snapshot.currentSongId, 'song-1');
        gate.complete();
        await replace;
        await settleQueue(handler);
        expect(player.sourceIds, allSongs);
        expect(handler.queue.value.map((item) => item.id), allSongs);
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(handler.snapshot.currentIndex, 1);
      },
    );

    test('other platforms keep loading only the start song first', () async {
      final directory = await Directory.systemTemp.createTemp('navis-ios-');
      final (handler, player, _) = await replaceFour(
        ios: false,
        startIndex: 0,
        directory: directory,
      );
      expect(player.setAudioSourcesCounts.first, 1);
      expect(player.sourceIds, allSongs);
      expect(handler.queue.value.map((item) => item.id), allSongs);
    });
  });

  test('large queue fill applies sources in batches, in order', () async {
    final directory = await Directory.systemTemp.createTemp('navis-nav-test-');
    final (handler, player, database) = await createHandler(directory, 100);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final ids = List<String>.generate(100, (index) => 'song-$index');
    final songs = await database.libraryDao.getSongsByIds(ids);
    final byId = {for (final song in songs) song.id: song};
    final filled = handler.snapshotStream
        .firstWhere((snapshot) => snapshot.queueSongIds.length == 100)
        .timeout(const Duration(seconds: 60));
    await handler.replaceQueueWithData([
      for (final id in ids) byId[id]!,
    ], startIndex: 50);
    await filled;

    // A small first batch then 64-song batches on each side of the start,
    // instead of one native mutation per song.
    expect(player.batchMutationCount, 4);
    expect(handler.snapshot.queueSongIds, ids);
    expect(player.sequence.map((source) => (source.tag as MediaItem).id), ids);
    expect(handler.snapshot.currentIndex, 50);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'large saved queue restores the current item first, then fills in order',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-nav-test-',
      );
      final (handler, player, database) = await createHandler(
        directory,
        100,
        savedQueueIndex: 40,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final ids = List<String>.generate(100, (index) => 'song-$index');

      // Ready resolves before the background fill, with the saved current
      // item already loaded and the full logical queue visible.
      expect(handler.snapshot.currentSongId, 'song-40');
      expect(handler.snapshot.queueSongIds, ids);

      expect(player.sequence, isEmpty);
      await handler.prepare();
      if (player.sequence.length != 100)
        await handler.snapshotStream
            .firstWhere((snapshot) => player.sequence.length == 100)
            .timeout(const Duration(seconds: 30));
      await pumpEventQueue();
      expect(
        player.sequence.map((source) => (source.tag as MediaItem).id),
        ids,
      );
      expect(handler.snapshot.currentIndex, 40);
      expect(handler.snapshot.currentSongId, 'song-40');
      expect(
        (await database.playQueueDao.getQueueItems()).map((song) => song.id),
        ids,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // Issue #627, characterisation guard (it passes without any handler change):
  // the queue view draws the playing row from queueSongIds and currentIndex,
  // so no snapshot may pair a new order with the old index.
  test(
    'characterisation: moving the playing song never publishes a stale index',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-nav-test-',
      );
      final player = _LateIndexPlayer();
      final (handler, _, database) = await createHandler(
        directory,
        6,
        initialPlayer: player,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final ids = List<String>.generate(6, (index) => 'song-$index');
      await handler.replaceQueueWithData(
        await database.libraryDao.getSongsByIds(ids),
        startIndex: 5,
      );
      await settleQueue(handler);
      expect(handler.snapshot.currentIndex, 5);

      final snapshots = <PlaybackSnapshot>[];
      final subscription = handler.snapshotStream.listen(snapshots.add);
      addTearDown(subscription.cancel);
      await handler.reorderQueue(5, 0);
      await pumpEventQueue(times: 20);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(handler.snapshot.queueSongIds.first, 'song-5');
      expect(snapshots, isNotEmpty);
      for (final snapshot in snapshots) {
        final index = snapshot.currentIndex;
        expect(
          index == null ? null : snapshot.queueSongIds[index],
          snapshot.currentSongId,
          reason:
              'queue ${snapshot.queueSongIds} index $index '
              'current ${snapshot.currentSongId}',
        );
        expect(snapshot.currentSongId, 'song-5');
      }
    },
  );

  // Issue #627 part 2: the native index event follows a move late; until then
  // every snapshot must still name the song that was playing, at its own row.
  Future<void> expectEditKeepsPlaying(
    Future<void> Function(NavisAudioHandler handler) edit, {
    required int playing,
    int songs = 6,
  }) async {
    final directory = await Directory.systemTemp.createTemp('navis-nav-test-');
    final player = _LateIndexPlayer();
    final (handler, _, database) = await createHandler(
      directory,
      songs,
      initialPlayer: player,
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final ids = List<String>.generate(songs, (index) => 'song-$index');
    await handler.replaceQueueWithData(
      await database.libraryDao.getSongsByIds(ids),
      startIndex: playing,
    );
    await settleQueue(handler);
    final playingId = 'song-$playing';
    expect(handler.snapshot.currentSongId, playingId);
    final bad = <String>[];
    final subscription = handler.snapshotStream.listen((s) {
      final i = s.currentIndex;
      if (s.currentSongId != playingId ||
          i == null ||
          s.queueSongIds[i] != playingId) {
        bad.add('q=${s.queueSongIds} idx=$i cur=${s.currentSongId}');
      }
    });
    addTearDown(subscription.cancel);
    final items = <String?>[];
    final itemSub = handler.mediaItem.listen((m) => items.add(m?.id));
    addTearDown(itemSub.cancel);
    await edit(handler);
    await pumpEventQueue(times: 20);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(bad, isEmpty, reason: 'every snapshot keeps $playingId playing');
    expect(items.toSet(), {playingId}, reason: 'mediaItem stream: $items');
    expect(handler.snapshot.currentSongId, playingId);
    final i = handler.snapshot.currentIndex!;
    expect(handler.snapshot.queueSongIds[i], playingId);
  }

  for (final (from, to, playing) in const [
    (5, 0, 5), // the playing row moves up
    (1, 5, 3), // a row moves down past the playing one
    (0, 6, 3), // a row dropped at the bottom
    (3, 0, 3), // the playing row dropped at the top
    (4, 1, 2), // a row moves up past the playing one
    (3, 6, 3), // the playing row dropped at the bottom
    (0, 2, 4), // no crossing: nothing shifts
  ]) {
    test('moving row $from to $to keeps song-$playing as the current song '
        'in every snapshot', () async {
      await expectEditKeepsPlaying(
        (handler) => handler.reorderQueue(from, to),
        playing: playing,
      );
    });
  }

  test('removing a row before the playing one keeps the current song in '
      'every snapshot', () async {
    await expectEditKeepsPlaying((handler) => handler.removeAt(1), playing: 3);
  });

  test('two reorders before the index event keep the current song', () async {
    await expectEditKeepsPlaying((handler) async {
      await handler.reorderQueue(5, 0);
      await handler.reorderQueue(0, 6);
    }, playing: 5);
  });

  test('a second reorder further away keeps the current song', () async {
    await expectEditKeepsPlaying((handler) async {
      await handler.reorderQueue(5, 2);
      await handler.reorderQueue(2, 0);
    }, playing: 5);
  });

  test('a reorder then a removal before the index event keep the current '
      'song', () async {
    await expectEditKeepsPlaying((handler) async {
      await handler.reorderQueue(1, 5);
      await handler.removeAt(0);
    }, playing: 3);
  });

  test(
    'a plain index change after a reorder is not pinned to its anchor',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-nav-test-',
      );
      final player = _LateIndexPlayer()..dropIndexEvents = true;
      final (handler, _, database) = await createHandler(
        directory,
        6,
        initialPlayer: player,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final ids = List<String>.generate(6, (index) => 'song-$index');
      await handler.replaceQueueWithData(
        await database.libraryDao.getSongsByIds(ids),
        startIndex: 5,
      );
      await settleQueue(handler);
      await handler.reorderQueue(5, 0);
      player.index = 1; // the backend moved on by itself, no skip call
      player.indexEvents.add(1);
      await pumpEventQueue(times: 20);
      expect(handler.snapshot.currentIndex, 1);
      expect(handler.snapshot.currentSongId, handler.snapshot.queueSongIds[1]);
    },
  );

  test('a reorder anchor never sticks when the index event does not come, '
      'and a later skip is not pinned to it', () async {
    final directory = await Directory.systemTemp.createTemp('navis-nav-test-');
    final player = _LateIndexPlayer()..dropIndexEvents = true;
    final (handler, _, database) = await createHandler(
      directory,
      6,
      initialPlayer: player,
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final ids = List<String>.generate(6, (index) => 'song-$index');
    await handler.replaceQueueWithData(
      await database.libraryDao.getSongsByIds(ids),
      startIndex: 5,
    );
    await settleQueue(handler);
    await handler.reorderQueue(5, 0);
    await handler.skipToQueueItem(3);
    await settleQueue(handler);
    expect(handler.snapshot.currentIndex, 3);
    expect(handler.snapshot.currentSongId, handler.snapshot.queueSongIds[3]);
  });

  test('a burst of reorders persists the final queue once', () async {
    final directory = await Directory.systemTemp.createTemp('navis-nav-test-');
    final (handler, player, database) = await createHandler(directory, 6);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final ids = List<String>.generate(6, (index) => 'song-$index');
    await handler.replaceQueueWithData(
      await database.libraryDao.getSongsByIds(ids),
    );

    for (var i = 0; i < 4; i++) {
      await handler.reorderQueue(5, 1);
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));

    final persistence =
        handler.collectPlaybackDiagnostics()['persistence']!
            as Map<String, Object?>;
    final byContext = persistence['byContext']! as Map<String, int>;
    expect(byContext['reorder queue'], 1);
    expect(
      (await database.playQueueDao.getQueueItems()).map((song) => song.id),
      handler.snapshot.queueSongIds,
    );
    expect(handler.snapshot.queueSongIds, isNot(ids));
  });

  test('skipping right after a queue edit still persists the edit', () async {
    final directory = await Directory.systemTemp.createTemp('navis-nav-test-');
    final (handler, player, database) = await createHandler(directory, 6);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final ids = List<String>.generate(6, (index) => 'song-$index');
    await handler.replaceQueueWithData(
      await database.libraryDao.getSongsByIds(ids),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));

    await handler.reorderQueue(5, 1);
    await handler.skipToNext();
    // The real 300 ms debounce, awaited through its completed write.
    await until(
      () =>
          (((handler.collectPlaybackDiagnostics()['persistence']!
                      as Map<String, Object?>)['byContext']!
                  as Map<String, int>)['reorder queue'] ??
              0) >=
          1,
      cap: const Duration(seconds: 5),
      reason: 'the reorder is written despite the skip',
    );
    // Later saves (the skip's 250 ms transport write) must not undo it: keep
    // a window of three debounce periods past the write.
    await Future<void>.delayed(const Duration(milliseconds: 900));

    expect(handler.snapshot.queueSongIds, isNot(ids));
    expect(
      (await database.playQueueDao.getQueueItems()).map((song) => song.id),
      handler.snapshot.queueSongIds,
    );
  });

  test(
    'unavailable Next reports the desired radio tail during a burst',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-nav-test-',
      );
      final requests = <({int index, String songId})?>[];
      final (handler, player, database) = await createHandler(
        directory,
        3,
        onPersonalRadioQueueEnd: requests.add,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      await handler.replaceQueueWithData(
        await database.libraryDao.getSongsByIds(['song-0', 'song-1', 'song-2']),
      );

      final gate = Completer<void>();
      player.seekGate = gate;
      await handler.skipToNext();
      await handler.skipToNext();
      // Applied skips cancel any held tail skip.
      expect(requests, [null, null]);
      await handler.skipToNext();
      expect(requests.last, (index: 2, songId: 'song-2'));
      expect(handler.snapshot.pendingQueueIndex, 2);
      gate.complete();
      await handler.snapshotStream
          .firstWhere(
            (snapshot) =>
                snapshot.currentIndex == 2 &&
                snapshot.pendingQueueIndex == null,
          )
          .timeout(const Duration(seconds: 5));

      // Ordinary end-of-queue Next stays on the current song until append.
      await handler.skipToNext();
      expect(handler.snapshot.currentSongId, 'song-2');
      expect(requests.nonNulls, [
        (index: 2, songId: 'song-2'),
        (index: 2, songId: 'song-2'),
      ]);

      // Repeat-all still wraps rather than requesting a refill skip.
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      await handler.skipToNext();
      await handler.snapshotStream
          .firstWhere(
            (snapshot) =>
                snapshot.currentIndex == 0 &&
                snapshot.pendingQueueIndex == null,
          )
          .timeout(const Duration(seconds: 5));
      // The wrap is an applied skip, so it only cancels.
      expect(requests.nonNulls, hasLength(2));
      expect(requests.last, isNull);
    },
  );

  test('burst keeps latest target and serializes player mutations', () async {
    final directory = await Directory.systemTemp.createTemp('navis-nav-test-');
    final (handler, player, database) = await createHandler(directory, 20);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final ids = List<String>.generate(20, (index) => 'song-$index');
    await handler.replaceQueueWithData(
      await database.libraryDao.getSongsByIds(ids),
    );
    final gate = Completer<void>();
    player.seekGate = gate;
    await handler.skipToNext();
    for (var i = 0; i < 99; i++) {
      await handler.skipToNext();
    }
    expect(handler.snapshot.pendingQueueIndex, 19);
    expect(
      handler.collectPlaybackDiagnostics()['navigation'],
      containsPair('pendingQueueMutations', 1),
    );
    gate.complete();
    await handler.snapshotStream
        .firstWhere(
          (snapshot) =>
              snapshot.currentIndex == 19 && snapshot.pendingQueueIndex == null,
        )
        .timeout(const Duration(seconds: 5));
    expect(player.maxConcurrentMutations, 1);
  });

  test(
    'Pause during a delayed selection stays paused when load completes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-nav-test-',
      );
      final (handler, player, database) = await createHandler(directory, 3);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final songs = await database.libraryDao.getSongsByIds(<String>[
        'song-0',
        'song-1',
        'song-2',
      ]);
      await handler.replaceQueueWithData(songs);

      final loadEntered = Completer<void>();
      final releaseLoad = Completer<void>();
      player.state = ProcessingState.loading;
      player.loadGate = releaseLoad;
      player.loadEntered = loadEntered;
      await handler.playFromIndex(2);
      await loadEntered.future.timeout(const Duration(seconds: 5));
      await handler.pause();
      final settled = handler.snapshotStream
          .firstWhere(
            (snapshot) =>
                snapshot.currentIndex == 2 &&
                snapshot.pendingQueueIndex == null &&
                snapshot.processingState == AudioProcessingState.ready,
          )
          .timeout(const Duration(seconds: 5));
      releaseLoad.complete();
      final snapshot = await settled;

      expect(snapshot.playing, isFalse);
      expect(player.playing, isFalse);
    },
  );

  for (final input in ['ids', 'expanded rows', 'canonical rows']) {
    for (final duplicate in [false, true]) {
      test('missing prefix preserves the selected occurrence '
          '($input, duplicate=$duplicate)', () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-missing-',
        );
        final (handler, player, database) = await createHandler(directory, 2);
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final rows = await database.libraryDao.getSongsByIds([
          'song-0',
          'song-1',
        ]);
        final requested = [
          'missing',
          'song-0',
          'song-1',
          if (duplicate) ...['song-0', 'song-1'],
        ];
        final startIndex = duplicate ? 3 : 1;
        if (input == 'ids') {
          await handler.replaceQueue(
            requested,
            startIndex: startIndex,
            expandMatchFlows: false,
          );
        } else {
          final first = input == 'canonical rows'
              ? rows.first.copyWith(id: 'retired-0')
              : rows.first;
          if (input == 'canonical rows') {
            await handler.applySongIdentityAliases({'retired-0': 'song-0'});
          }
          await handler.replaceQueueWithData(
            [
              rows.first.copyWith(id: 'missing'),
              first,
              rows.last,
              if (duplicate) ...[first, rows.last],
            ],
            startIndex: startIndex,
            expandMatchFlows: input == 'expanded rows',
          );
        }

        expect(handler.snapshot.currentSongId, 'song-0');
        expect(handler.snapshot.currentIndex, duplicate ? 2 : 0);
        expect(player.index, duplicate ? 2 : 0);
        expect(handler.snapshot.queueSongIds, requested.skip(1));
        await handler.debugFlushQueuePersistence();
        expect(
          (await database.playQueueDao.getQueueState())!.currentIndex,
          duplicate ? 2 : 0,
        );
      });
    }
  }

  group('relinked remote copy in the deferred queue', () {
    // A queue longer than the loaded window keeps later songs deferred. A
    // remote copy there carries its own row; after its relink the entry must
    // hold the library id, or every queue save fails on the deleted row.
    for (final where in ['tail', 'head']) {
      test(
        'the $where entry takes the library id and the queue saves',
        () async {
          final directory = await Directory.systemTemp.createTemp('navis-ext-');
          final database = createTestDatabase();
          const window = NavisQueueWindow(
            deferThreshold: 1,
            ahead: 0,
            behind: 0,
            lowWater: 0,
            page: 1,
            nearJump: 0,
          );
          final first = await createHandler(
            directory,
            4,
            sharedDatabase: database,
            queueWindow: window,
          );
          final handler = first.$1;
          var handlerDisposed = false;
          addTearDown(() async {
            if (!handlerDisposed) await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          await database
              .into(database.songsTable)
              .insert(
                SongsTableData(
                  id: 'ext-deezer-song-9',
                  title: 'Remote copy',
                  artistName: 'Artist',
                  albumName: 'Album',
                  duration: 180,
                  isProvisional: true,
                  isExternal: true,
                ),
              );
          final rows = await database.libraryDao.getSongsByIds([
            'song-0',
            'song-1',
            'song-2',
          ]);
          final remote = (await database.libraryDao.getSongById(
            'ext-deezer-song-9',
          ))!;
          if (where == 'tail') {
            await handler.replaceQueueWithData([
              rows[0],
              rows[1],
              remote,
            ], expandMatchFlows: false);
          } else {
            await handler.replaceQueueWithData(
              [remote, rows[0], rows[1]],
              startIndex: 1,
              expandMatchFlows: false,
            );
          }
          expect(handler.snapshot.queueSongIds, contains('ext-deezer-song-9'));

          await handler.applySongIdentityAliases({
            'ext-deezer-song-9': 'song-2',
          });
          await database.songIdentityDao.remapSongIdentity(
            oldSongId: 'ext-deezer-song-9',
            canonicalSongId: 'song-2',
            matchReason: 'exactMetadata',
          );
          await pumpEventQueue();
          await handler.debugFlushQueuePersistence();

          final live = handler.snapshot.queueSongIds;
          expect(live, isNot(contains('ext-deezer-song-9')));
          expect(live, contains('song-2'));
          final saved = (await database.playQueueDao.getQueueItems())
              .map((song) => song.id)
              .toList();
          expect(saved, live);

          handlerDisposed = true;
          await handler.disposeHandler();
          final second = await createHandler(
            directory,
            4,
            sharedDatabase: database,
            queueWindow: window,
          );
          addTearDown(second.$1.disposeHandler);
          await pumpEventQueue();
          expect(second.$1.snapshot.queueSongIds, live);
        },
      );
    }
  });

  test('a remote row handed over again after its relink is healed', () async {
    final directory = await Directory.systemTemp.createTemp('navis-ext-');
    final (handler, _, database) = await createHandler(
      directory,
      4,
      queueWindow: const NavisQueueWindow(
        deferThreshold: 1,
        ahead: 0,
        behind: 0,
        lowWater: 0,
        page: 1,
        nearJump: 0,
      ),
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    const extId = 'ext-deezer-song-9';
    await database
        .into(database.songsTable)
        .insert(
          SongsTableData(
            id: extId,
            title: 'Remote copy',
            artistName: 'Artist',
            albumName: 'Album',
            duration: 180,
            isProvisional: true,
            isExternal: true,
          ),
        );
    final rows = await database.libraryDao.getSongsByIds(['song-0', 'song-1']);
    final remote = (await database.libraryDao.getSongById(extId))!;
    await handler.replaceQueueWithData([
      rows[0],
      rows[1],
      remote,
    ], expandMatchFlows: false);
    await handler.applySongIdentityAliases({extId: 'song-2'});
    await database.songIdentityDao.remapSongIdentity(
      oldSongId: extId,
      canonicalSongId: 'song-2',
      matchReason: 'exactMetadata',
    );
    await pumpEventQueue();

    // The in-memory row comes back although its database row is gone.
    await handler.replaceQueueWithData([
      rows[0],
      rows[1],
      remote,
    ], expandMatchFlows: false);
    expect(handler.snapshot.queueSongIds, contains(extId));
    await SongIdentityReconciler(
      database.songIdentityDao,
      onBeforeRemap: handler.applySongIdentityAliases,
    ).relinkExternalCopies(<String>[extId]);
    await pumpEventQueue();
    await handler.debugFlushQueuePersistence();

    final live = handler.snapshot.queueSongIds;
    expect(live, ['song-0', 'song-1', 'song-2']);
    expect(
      (await database.playQueueDao.getQueueItems()).map((song) => song.id),
      live,
    );
  });

  group('relinked remote copy ids', () {
    // A remote copy relinked to its library song (#209) is deleted, but
    // callers can still hand the handler its old id. Every entry resolves it.
    for (final nonEmpty in [false, true]) {
      for (final op in [
        'addToQueue',
        'playNext',
        'replaceQueue',
        'replaceQueueWithData',
      ]) {
        test('$op resolves the retired id (nonEmptyQueue=$nonEmpty)', () async {
          final directory = await Directory.systemTemp.createTemp('navis-ext-');
          final (handler, _, database) = await createHandler(directory, 3);
          addTearDown(() async {
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          if (nonEmpty) {
            await handler.replaceQueue(['song-1'], expandMatchFlows: false);
          }
          await handler.applySongIdentityAliases({
            'ext-deezer-song-1': 'song-0',
          });

          switch (op) {
            case 'addToQueue':
              await handler.addToQueue(['ext-deezer-song-1']);
            case 'playNext':
              await handler.playNext(['ext-deezer-song-1']);
            case 'replaceQueue':
              await handler.replaceQueue([
                'ext-deezer-song-1',
              ], expandMatchFlows: false);
            case _:
              final rows = await database.libraryDao.getSongsByIds(['song-0']);
              await handler.replaceQueueWithData([
                rows.single.copyWith(id: 'ext-deezer-song-1'),
              ], expandMatchFlows: false);
          }

          expect(handler.snapshot.queueSongIds, contains('song-0'));
          expect(
            handler.snapshot.queueSongIds,
            isNot(contains('ext-deezer-song-1')),
          );
        });
      }
    }
  });

  group('queue replacement input contracts', () {
    for (final newerReplacement in [false, true]) {
      test('cancelled empty ID resolution preserves the newer queue command '
          '(replacement=$newerReplacement)', () async {
        final directory = await Directory.systemTemp.createTemp('navis-empty-');
        late GatedLibraryDao dao;
        final (handler, player, database) = await createHandler(
          directory,
          3,
          createLibraryDao: (database) => dao = GatedLibraryDao(database),
        );
        addTearDown(() async {
          if (!dao.release.isCompleted) dao.release.complete();
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final ids = ['song-0', 'song-1', 'song-2'];
        await handler.replaceQueue(ids, expandMatchFlows: false);
        final obsolete = handler.replaceQueue([
          'missing',
        ], expandMatchFlows: false);
        await dao.entered.future;
        final newer = newerReplacement
            ? handler.replaceQueue(ids, startIndex: 1, expandMatchFlows: false)
            : handler.skipToNext();
        final settled = handler.snapshotStream.firstWhere(
          (snapshot) =>
              !snapshot.isLoading && snapshot.pendingQueueIndex == null,
        );
        dao.release.complete();
        await obsolete;
        await newer;
        await settled;
        await handler.debugFlushQueuePersistence();

        expect(handler.snapshot.queueSongIds, ids);
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(player.sourceIds, ids);
        expect(
          (await database.playQueueDao.getQueueItems()).map((song) => song.id),
          ids,
        );
        expect(await database.playQueueDao.getQueueState(), isNotNull);
      });
    }

    for (final suppliedRows in [false, true]) {
      test('superseded empty clear keeps the saved queue across native awaits '
          '(rows=$suppliedRows)', () async {
        final directory = await Directory.systemTemp.createTemp('navis-clear-');
        final (handler, player, database) = await createHandler(directory, 3);
        final stopping = Completer<void>();
        final releaseStop = Completer<void>();
        final loading = Completer<void>();
        final releaseLoad = Completer<void>();
        addTearDown(() async {
          if (!releaseStop.isCompleted) releaseStop.complete();
          if (!releaseLoad.isCompleted) releaseLoad.complete();
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final ids = ['song-0', 'song-1', 'song-2'];
        await handler.replaceQueue(ids, expandMatchFlows: false);
        player
          ..stopEntered = stopping
          ..stopGate = releaseStop;
        final obsolete = suppliedRows
            ? handler.replaceQueueWithData([])
            : handler.replaceQueue([], expandMatchFlows: false);
        await stopping.future;
        player
          ..gateNonEmptyLoadsOnly = true
          ..loadEntered = loading
          ..loadGate = releaseLoad;
        final newer = handler.replaceQueue(
          ids,
          startIndex: 1,
          expandMatchFlows: false,
        );
        releaseStop.complete();
        await obsolete;
        await loading.future;
        expect(
          (await database.playQueueDao.getQueueItems()).map((song) => song.id),
          ids,
        );
        releaseLoad.complete();
        await newer;
        expect(handler.snapshot.queueSongIds, ids);
        expect(handler.snapshot.currentSongId, 'song-1');
      });
    }

    for (final suppliedRows in [false, true]) {
      test('admits and saves the logical selection before fill '
          '(rows=$suppliedRows)', () async {
        final directory = await Directory.systemTemp.createTemp('navis-admit-');
        final (handler, player, database) = await createHandler(directory, 4);
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final ids = List.generate(4, (i) => 'song-$i');
        final rows = await database.libraryDao.getSongsByIds(ids);
        final loaded = Completer<void>();
        final releaseLoad = Completer<void>();
        final filling = Completer<void>();
        final releaseFill = Completer<void>();
        player
          ..loadEntered = loaded
          ..loadGate = releaseLoad
          ..appendEntered = filling
          ..appendGate = releaseFill;
        final replacement = suppliedRows
            ? handler.replaceQueueWithData(
                rows,
                startIndex: 1,
                expandMatchFlows: false,
              )
            : handler.replaceQueue(ids, startIndex: 1, expandMatchFlows: false);
        expect(handler.snapshot.isLoading, isTrue);
        expect(handler.snapshot.queueSongIds, ids);
        expect(handler.snapshot.pendingQueueIndex, 1);
        await loaded.future;
        await handler.pause();
        releaseLoad.complete();
        await filling.future;
        final state = (await database.playQueueDao.getQueueState())!;
        expect(state.currentIndex, 1);
        expect(
          (await database.playQueueDao.getQueueItems()).map((s) => s.id),
          ids,
        );
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(handler.snapshot.hasPendingLogicalQueue, isTrue);
        expect(player.playing, isFalse);
        releaseFill.complete();
        await replacement;
        expect(handler.snapshot.queueSongIds, ids);
        expect(handler.snapshot.currentIndex, 1);
        expect(handler.snapshot.isLoading, isFalse);
        expect(player.playing, isFalse);

        if (suppliedRows) {
          await handler.replaceQueueWithData([]);
        } else {
          await handler.replaceQueue([]);
        }
        expect(handler.snapshot.queueSongIds, isEmpty);
        expect(handler.snapshot.isLoading, isFalse);
        expect(await database.playQueueDao.getQueueItems(), isEmpty);
      });

      test('timeout recovery keeps the admitted shuffle order and pause '
          '(rows=$suppliedRows)', () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-recover-',
        );
        final rebuilt = <ControllableAudioPlayer>[];
        final (handler, player, database) = await createHandler(
          directory,
          5,
          rebuiltPlayers: rebuilt,
          timeouts: const NavisPlaybackTimeouts(
            load: Duration(milliseconds: 300),
            remoteLoad: Duration(milliseconds: 300),
            reset: Duration(milliseconds: 100),
            control: Duration(milliseconds: 100),
          ),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final ids = List.generate(5, (i) => 'song-$i');
        final rows = [
          for (final row in await database.libraryDao.getSongsByIds(ids))
            row.copyWith(title: 'Supplied ${row.id}', isExternal: true),
        ];
        await handler.applySongIdentityAliases({'song-3': 'song-4'});
        final inputIds = suppliedRows
            ? ids
            : ['song-0', 'song-1', 'song-2', 'song-4', 'song-4'];
        // Entity Shuffle supplies the shuffled play order and its original.
        final expected = shuffledFromStart(inputIds, 2, Random(7));
        final gate = Completer<void>();
        final entered = Completer<void>();
        player
          ..loadGate = gate
          ..loadEntered = entered;
        final replacement = suppliedRows
            ? handler.replaceQueueWithData([
                for (final id in expected) rows.firstWhere((r) => r.id == id),
              ], originalOrder: inputIds)
            : handler.replaceQueue(
                expected,
                originalOrder: inputIds,
                expandMatchFlows: false,
              );
        await entered.future;
        await handler.pause();
        await replacement;
        if (handler.snapshot.isLoading || handler.snapshot.currentIndex != 1) {
          await handler.snapshotStream.firstWhere(
            (snapshot) => !snapshot.isLoading && snapshot.currentIndex == 1,
          );
        }
        expect(handler.snapshot.queueSongIds, expected);
        expect(handler.snapshot.currentSongId, expected[1]);
        expect(handler.snapshot.playing, isFalse);
        expect(rebuilt.last.sourceIds, expected);
        if (suppliedRows) {
          expect(handler.queue.value.map((item) => item.title), [
            for (final id in expected) 'Supplied $id',
          ]);
        }
        gate.complete();
        await handler.setShuffleMode(AudioServiceShuffleMode.none);
        expect(handler.snapshot.queueSongIds, inputIds);
        expect(handler.snapshot.currentSongId, expected[1]);
      });
    }

    for (final duplicate in [false, true]) {
      test('timeout advances beyond the resolved missing selection '
          '(duplicate=$duplicate)', () async {
        final directory = await Directory.systemTemp.createTemp('navis-next-');
        final rebuilt = <ControllableAudioPlayer>[];
        final (handler, player, database) = await createHandler(
          directory,
          3,
          rebuiltPlayers: rebuilt,
          timeouts: const NavisPlaybackTimeouts(
            load: Duration(milliseconds: 100),
            reset: Duration(milliseconds: 100),
            control: Duration(milliseconds: 100),
          ),
        );
        final entered = Completer<void>();
        final releaseLoad = Completer<void>();
        addTearDown(() async {
          if (!releaseLoad.isCompleted) releaseLoad.complete();
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final requested = [
          'song-0',
          if (duplicate) 'song-1',
          'missing',
          'song-1',
          'song-2',
        ];
        final expected = requested.where((id) => id != 'missing').toList();
        player
          ..loadEntered = entered
          ..loadGate = releaseLoad;
        final replacement = handler.replaceQueue(
          requested,
          startIndex: duplicate ? 2 : 1,
          expandMatchFlows: false,
        );
        await entered.future;
        expect(player.attemptedSongId, 'song-1');
        await handler.pause();
        final recovered = handler.snapshotStream.firstWhere(
          (snapshot) => !snapshot.isLoading,
        );
        await replacement;
        await recovered;
        if (handler.snapshot.isLoading) {
          await handler.snapshotStream.firstWhere(
            (snapshot) => !snapshot.isLoading,
          );
        }
        await handler.debugFlushQueuePersistence();

        expect(handler.snapshot.currentSongId, 'song-2');
        expect(handler.snapshot.currentIndex, expected.length - 1);
        expect(handler.snapshot.queueSongIds, expected);
        expect(handler.snapshot.playing, isFalse);
        expect(rebuilt.single.sourceIds, expected);
        expect(
          (await database.playQueueDao.getQueueItems()).map((song) => song.id),
          expected,
        );
        expect(
          (await database.playQueueDao.getQueueState())!.currentIndex,
          expected.length - 1,
        );
      });
    }

    for (final input in [
      'ids',
      'expanded rows',
      'canonical rows',
      'exact rows',
    ]) {
      test('local row resolution preserves its read policy ($input)', () async {
        final directory = await Directory.systemTemp.createTemp('navis-rows-');
        final (handler, _, database) = await createHandler(
          directory,
          3,
          matchFlow: true,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final flow = await database.matchFlowDao.createFlow();
        await database.matchFlowDao.addSong(flow, 'song-0');
        await database.matchFlowDao.addSong(flow, 'song-1');
        final rows = await database.libraryDao.getSongsByIds([
          'song-0',
          'song-2',
        ]);
        final supplied = [
          for (final row in rows) row.copyWith(title: 'Supplied'),
        ];
        if (input == 'ids') {
          await handler.applySongIdentityAliases({'retired-0': 'song-0'});
          await handler.replaceQueue(['retired-0', 'song-2'], startIndex: 1);
        } else {
          if (input == 'canonical rows') {
            await handler.applySongIdentityAliases({'retired-0': 'song-0'});
            supplied[0] = supplied[0].copyWith(id: 'retired-0');
          }
          await handler.replaceQueueWithData(
            supplied,
            startIndex: 1,
            expandMatchFlows: input == 'expanded rows',
          );
        }
        final expands = input == 'ids' || input == 'expanded rows';
        expect(
          handler.snapshot.queueSongIds,
          expands ? ['song-0', 'song-1', 'song-2'] : ['song-0', 'song-2'],
        );
        expect(handler.snapshot.currentIndex, expands ? 2 : 1);
        expect(handler.snapshot.currentSongId, 'song-2');
        expect(
          handler.currentMediaItem!.title,
          input == 'exact rows' ? 'Supplied' : 'Song 2',
        );
      });
    }

    test(
      'mixed rows bypass expansion and retain remote and retired local rows',
      () async {
        final directory = await Directory.systemTemp.createTemp('navis-mixed-');
        final (handler, _, database) = await createHandler(
          directory,
          3,
          matchFlow: true,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final flow = await database.matchFlowDao.createFlow();
        await database.matchFlowDao.addSong(flow, 'song-0');
        await database.matchFlowDao.addSong(flow, 'song-2');
        final rows = await database.libraryDao.getSongsByIds([
          'song-0',
          'song-1',
        ]);
        await handler.applySongIdentityAliases({
          'song-0': 'song-2',
          'song-1': 'song-2',
        });
        await handler.replaceQueueWithData([
          rows[0].copyWith(isExternal: true, title: 'Remote exact'),
          rows[1].copyWith(title: 'Local exact'),
        ]);
        expect(handler.snapshot.queueSongIds, ['song-0', 'song-1']);
        expect(handler.queue.value.map((item) => item.title), [
          'Remote exact',
          'Local exact',
        ]);
        expect(handler.snapshot.currentSongId, 'song-0');
      },
    );
  });

  test('duplicate song IDs retain the selected queue occurrence', () async {
    final directory = await Directory.systemTemp.createTemp('navis-nav-test-');
    final (handler, player, database) = await createHandler(directory, 2);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final songs = await database.libraryDao.getSongsByIds(<String>[
      'song-0',
      'song-1',
    ]);
    await handler.replaceQueueWithData(<SongsTableData>[
      songs[0],
      songs[1],
      songs[0],
    ], startIndex: 2);

    expect(handler.snapshot.queueSongIds, <String>[
      'song-0',
      'song-1',
      'song-0',
    ]);
    expect(handler.snapshot.currentIndex, 2);
    expect(player.currentIndex, 2);

    await handler.skipToPrevious();
    await handler.snapshotStream
        .firstWhere(
          (snapshot) =>
              snapshot.currentIndex == 1 && snapshot.pendingQueueIndex == null,
        )
        .timeout(const Duration(seconds: 5));
    expect(player.currentIndex, 1);
  });

  test(
    'an edit made after a navigation never overtakes one made before it',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis-fifo-');
      final (handler, player, database) = await createHandler(directory, 10);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final ids = List<String>.generate(10, (i) => 'song-$i');
      // Hold the replacement in its native load.
      final gate = Completer<void>();
      final entered = Completer<void>();
      player
        ..loadGate = gate
        ..loadEntered = entered;
      final replacing = handler.replaceQueue(ids, expandMatchFlows: false);
      await entered.future;

      // A waits for the load a later navigation completes; B arrives after
      // that navigation.
      final first = handler.addToQueue(<String>[
        'song-1',
      ], expandMatchFlows: false);
      final navigation = handler.playFromIndex(2);
      final second = handler.addToQueue(<String>[
        'song-2',
      ], expandMatchFlows: false);
      gate.complete();
      await Future.wait(<Future<void>>[replacing, first, navigation, second])
          .timeout(const Duration(seconds: 5));

      expect(handler.snapshot.queueSongIds, <String>[
        ...ids,
        'song-1',
        'song-2',
      ]);
    },
  );

  test('an edit a replacement discards reports it was cancelled', () async {
    final directory = await Directory.systemTemp.createTemp('navis-cancel-');
    final (handler, player, database) = await createHandler(directory, 10);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final ids = List<String>.generate(10, (i) => 'song-$i');
    final gate = Completer<void>();
    final entered = Completer<void>();
    player
      ..loadGate = gate
      ..loadEntered = entered;
    final replacing = handler.replaceQueue(ids, expandMatchFlows: false);
    await entered.future;

    final edit = handler.addToQueue(<String>[
      'song-1',
    ], expandMatchFlows: false);
    final replacement = handler.replaceQueue(
      ids.reversed.toList(),
      expandMatchFlows: false,
    );
    gate.complete();

    await expectLater(edit, throwsA(isA<OperationCancelledException>()));
    await Future.wait(<Future<void>>[replacing, replacement]);
    expect(handler.snapshot.queueSongIds, ids.reversed.toList());
  });

  group('a queue edit whose native call never returns', () {
    const timeouts = NavisPlaybackTimeouts(
      load: Duration(milliseconds: 150),
      reset: Duration(milliseconds: 150),
    );
    List<String> ids(int count) =>
        List<String>.generate(count, (i) => 'song-$i');

    Future<
      (
        NavisAudioHandler,
        ControllableAudioPlayer,
        List<ControllableAudioPlayer>,
      )
    >
    playingAt(int index) async {
      final directory = await Directory.systemTemp.createTemp('navis-hang-');
      final rebuilt = <ControllableAudioPlayer>[];
      final (handler, player, database) = await createHandler(
        directory,
        10,
        timeouts: timeouts,
        rebuiltPlayers: rebuilt,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      await handler.replaceQueue(ids(10), expandMatchFlows: false);
      expect(player.sourceIds, ids(10));
      player
        ..moveTo(index)
        ..isPlaying = true;
      await pumpEventQueue();
      return (handler, player, rebuilt);
    }

    test('an insert that times out reloads the queue it left', () async {
      final (handler, player, rebuilt) = await playingAt(3);
      player.hang.add('insertAudioSources');

      await expectLater(
        handler.playNext(<String>['song-0'], expandMatchFlows: false),
        throwsA(isA<PlaybackLoadTimeoutException>()),
      );

      final active = rebuilt.first;
      expect(active.sourceIds, ids(10));
      expect(active.index, 3);
      expect(active.isPlaying, isTrue);
      expect(handler.snapshot.queueSongIds, ids(10));
      expect(handler.snapshot.currentSongId, 'song-3');

      // The next edit lands on the reloaded player.
      await handler.addToQueue(<String>['song-1'], expandMatchFlows: false);
      expect(active.sourceIds, <String>[...ids(10), 'song-1']);
    });

    test('an inactive deck insert that never returns frees the lane', () async {
      final directory = await Directory.systemTemp.createTemp('navis-deck-');
      final (handler, _, database) = await createHandler(
        directory,
        4,
        crossfade: true,
        timeouts: timeouts,
        rebuiltPlayers: <ControllableAudioPlayer>[],
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      await handler.replaceQueue(ids(3), expandMatchFlows: false);
      // A prepared deck mirrors the queue edits.
      await handler.debugStartCrossfade();
      final deck = handler.debugInactiveDeck! as ControllableAudioPlayer;
      expect(deck.sequence, hasLength(3));
      deck.hang.add('insertAudioSources');

      await handler
          .playNext(<String>['song-3'], expandMatchFlows: false)
          .timeout(const Duration(seconds: 3));
      await handler
          .playNext(<String>['song-3'], expandMatchFlows: false)
          .timeout(const Duration(seconds: 3));

      expect(
        handler.snapshot.queueSongIds.where((id) => id == 'song-3'),
        hasLength(2),
      );
    });

    test(
      'a removal before the current song that times out keeps the song',
      () async {
        final (handler, player, rebuilt) = await playingAt(3);
        player.hang.add('removeAudioSourceAt');

        await expectLater(
          handler.removeAt(1),
          throwsA(isA<PlaybackLoadTimeoutException>()),
        );

        final expected = ids(10)..removeAt(1);
        expect(rebuilt.first.sourceIds, expected);
        expect(rebuilt.first.index, 2);
        expect(handler.snapshot.currentSongId, 'song-3');
        expect(handler.snapshot.queueSongIds, expected);
      },
    );

    test('a removal that times out still removes the song', () async {
      final (handler, player, rebuilt) = await playingAt(3);
      player.hang.add('removeAudioSourceAt');

      await expectLater(
        handler.removeAt(6),
        throwsA(isA<PlaybackLoadTimeoutException>()),
      );

      final expected = ids(10)..removeAt(6);
      expect(rebuilt.first.sourceIds, expected);
      expect(rebuilt.first.index, 3);
      expect(handler.snapshot.queueSongIds, expected);
    });
  });

  test(
    'a seek served from a completed sidecar file keeps the whole queue',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis-sidecar-');
      final (handler, player, database) = await createHandler(
        directory,
        5,
        sidecarStreams: true,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final ids = List<String>.generate(5, (i) => 'song-$i');
      await handler.replaceQueue(ids, startIndex: 1, expandMatchFlows: false);
      expect(player.sourceIds, ids);
      final sidecar =
          handler.queue.value[1].extras!['sidecarCacheFilePath'] as String;
      // Simulate a no-op native seek, then use the completed local source.
      player
        ..ignoreSeeks = true
        ..simulateProgress = true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await File(sidecar).writeAsBytes(List<int>.filled(64, 1));
      bool served() =>
          handler.queue.value.length == 5 &&
          handler.queue.value[1].extras!['sourceKind'] == 'file' &&
          player.sourceIds.length == 5 &&
          !handler.snapshot.isLoading;

      await handler.seek(const Duration(seconds: 30));
      for (var i = 0; i < 300 && !served(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(player.sourceIds, ids);
      expect(player.index, 1);
      expect(handler.snapshot.queueSongIds, ids);
      expect(handler.queue.value[1].extras!['sourceKind'], 'file');
    },
  );

  // Queue Undo re-inserts a removed song at its old row. Nothing inserted at
  // or before the playing song before, so playback must not restart or jump.
  group('inserting a run at or before the playing song', () {
    for (final crossfade in [true, false]) {
      group('crossfade ${crossfade ? 'on' : 'off'}', () {
        Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)>
        playing(int current) async {
          final directory = await Directory.systemTemp.createTemp(
            'navis-undo-',
          );
          final (handler, player, database) = await createHandler(
            directory,
            10,
            crossfade: crossfade,
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          await handler.replaceQueue(
            <String>['song-0', 'song-1', 'song-2', 'song-3', 'song-4'],
            startIndex: current,
            expandMatchFlows: false,
          );
          await handler.play();
          player.simulatedPosition = const Duration(seconds: 42);
          player.simulateProgress = true;
          player.positionUpdatedAt = DateTime.now();
          return (handler, player, database);
        }

        for (final (label, at) in [('at', 2), ('before', 1)]) {
          test('$label the current index keeps the song playing', () async {
            final (handler, player, database) = await playing(2);
            final loads = player.sourceLoads;
            final seeks = player.seekCalls;
            final starts = player.playedFrom.length;
            final songs = await database.libraryDao.getSongsByIds(<String>[
              'song-7',
            ]);

            await handler.insertQueueRuns(<QueueInsertRun>[
              QueueInsertRun(at, songs),
            ]);

            final expected = <String>[
              'song-0',
              'song-1',
              'song-2',
              'song-3',
              'song-4',
            ]..insert(at, 'song-7');
            expect(handler.snapshot.queueSongIds, expected);
            expect(handler.snapshot.currentSongId, 'song-2');
            expect(handler.snapshot.currentIndex, expected.indexOf('song-2'));
            expect(handler.snapshot.currentIndex, 3);
            expect(player.index, 3);
            expect(player.playing, isTrue);
            expect(player.sourceLoads, loads);
            expect(player.seekCalls, seeks);
            expect(player.playedFrom, hasLength(starts));
            final after = player.position;
            expect(after, greaterThanOrEqualTo(const Duration(seconds: 42)));
            await Future<void>.delayed(const Duration(milliseconds: 60));
            expect(player.position, greaterThan(after));
            expectNativeMirrorsQueue(handler, player);
          });
        }

        test('removing the playing row and restoring it lands before the '
            'next song', () async {
          final (handler, player, database) = await playing(2);
          final songs = await database.libraryDao.getSongsByIds(<String>[
            'song-2',
          ]);

          await handler.removeAt(2);
          expect(handler.snapshot.currentSongId, 'song-3');
          expect(handler.snapshot.currentIndex, 2);
          final starts = player.playedFrom.length;
          final loads = player.sourceLoads;
          final seeks = player.seekCalls;

          await handler.insertQueueRuns(<QueueInsertRun>[
            QueueInsertRun(2, songs),
          ]);

          expect(handler.snapshot.queueSongIds, <String>[
            'song-0',
            'song-1',
            'song-2',
            'song-3',
            'song-4',
          ]);
          expect(handler.snapshot.currentSongId, 'song-3');
          expect(handler.snapshot.currentIndex, 3);
          expect(player.index, 3);
          expect(player.playing, isTrue);
          expect(player.sourceLoads, loads);
          expect(player.playedFrom, hasLength(starts));
          expect(player.seekCalls, seeks);
          final after = player.position;
          expect(after, isNot(Duration.zero));
          await Future<void>.delayed(const Duration(milliseconds: 60));
          expect(player.position, greaterThan(after));
          expectNativeMirrorsQueue(handler, player);
        });

        if (crossfade) {
          // Undo while a fade runs: the fade may be cut short, but the song
          // that is playing must never restart.
          Future<ControllableAudioPlayer> fading(
            NavisAudioHandler handler,
          ) async {
            await handler.debugStartCrossfade();
            return handler.debugInactiveDeck! as ControllableAudioPlayer;
          }

          for (final (label, at) in [('at', 2), ('before', 1)]) {
            test('$label the current index during a fade keeps the song '
                'playing', () async {
              final (handler, player, database) = await playing(2);
              final deck = await fading(handler);
              final loads = player.sourceLoads;
              final seeks = player.seekCalls;
              final starts = player.playedFrom.length;
              final songs = await database.libraryDao.getSongsByIds(<String>[
                'song-7',
              ]);

              await handler.insertQueueRuns(<QueueInsertRun>[
                QueueInsertRun(at, songs),
              ]);
              await handler.debugCompleteCrossfade();
              await pumpEventQueue();

              expect(handler.snapshot.currentSongId, 'song-2');
              expect(handler.snapshot.queueSongIds.indexOf('song-7'), at);
              expect(player.sourceLoads, loads);
              expect(player.seekCalls, seeks);
              expect(player.playedFrom, hasLength(starts));
              // The deck missed the edit: the fade is cancelled (deck_mismatch)
              // and the active player keeps playing at full volume.
              expect(handler.snapshot.currentIndex, 3);
              expect(player.playing, isTrue);
              expect(player.volume, 1.0);
              expect(deck.playing, isFalse);
            });
          }

          test('between the current and incoming song during a fade lets '
              'it finish', () async {
            final (handler, player, database) = await playing(2);
            final deck = await fading(handler);
            final songs = await database.libraryDao.getSongsByIds(<String>[
              'song-7',
            ]);

            await handler.insertQueueRuns(<QueueInsertRun>[
              QueueInsertRun(3, songs),
            ]);
            await handler.debugCompleteCrossfade();
            await pumpEventQueue();

            // The incoming song's index moved with the insert: the fade
            // completes and the deck takes over.
            expect(handler.snapshot.currentSongId, 'song-3');
            expect(handler.snapshot.queueSongIds, <String>[
              'song-0',
              'song-1',
              'song-2',
              'song-7',
              'song-3',
              'song-4',
            ]);
            expect(deck.playing, isTrue);
            expect(deck.volume, 1.0);
            expect(player.playing, isFalse);
          });
        }
      });
    }
  });

  group('released queue window', () {
    const window = NavisQueueWindow(
      deferThreshold: 16,
      ahead: 8,
      lowWater: 3,
      page: 8,
      nearJump: 16,
    );
    List<String> ids(int count, [int from = 0]) =>
        List<String>.generate(count - from, (i) => 'song-${i + from}');

    Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)>
    windowed(int count, {bool startAgain = false}) async {
      final directory = await Directory.systemTemp.createTemp('navis-window-');
      final created = await createHandler(
        directory,
        count,
        queueWindow: window,
        queueEndStartAgain: startAgain,
      );
      addTearDown(() async {
        await created.$1.disposeHandler();
        await created.$3.close();
        await directory.delete(recursive: true);
      });
      return created;
    }

    Future<void> until(bool Function() condition) async {
      for (var i = 0; i < 200 && !condition(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(condition(), isTrue);
    }

    test(
      'OS Next is unavailable at the logical end after releasing history',
      () async {
        final (handler, player, _) = await windowed(60);
        await handler.replaceQueue(ids(60), expandMatchFlows: false);
        await handler.playFromIndex(59);
        await until(
          () =>
              !handler.snapshot.isLoading &&
              handler.snapshot.currentIndex == 59,
        );
        expect(
          handler.collectPlaybackDiagnostics()['deferredHeadLength'],
          greaterThan(0),
        );
        expect(handler.collectPlaybackDiagnostics()['deferredLength'], 0);
        expect(player.index, lessThan(59));
        expect(handler.playbackState.value.queueIndex, player.index);
        expect(
          handler.playbackState.value.controls.map((control) => control.action),
          isNot(contains(MediaAction.skipToNext)),
        );
        expect(
          handler.playbackState.value.systemActions,
          isNot(contains(MediaAction.skipToNext)),
        );
        expect(
          handler.playbackState.value.systemActions,
          contains(MediaAction.skipToPrevious),
        );
      },
    );

    test(
      'system projection composes its window offset with the deferred head',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-system-',
        );
        final (handler, player, database) = await createHandler(
          directory,
          300,
          queueWindow: const NavisQueueWindow(
            deferThreshold: 16,
            ahead: 40,
            behind: 100,
          ),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await handler.replaceQueue(
          ids(300),
          startIndex: 180,
          expandMatchFlows: false,
        );
        final system = RealTimeProjectionAudioHandler(handler);
        await until(() => system.queue.valueOrNull?.first.id == 'song-160');
        expect(handler.queue.value.first.id, 'song-80');
        expect(system.queue.value.first.id, 'song-160');

        await system.removeQueueItem(system.queue.value[1]);
        expect(handler.snapshot.queueSongIds, ids(300)..remove('song-161'));
        expect(player.sourceIds, isNot(contains('song-161')));
        await system.skipToQueueItem(0);
        await until(
          () =>
              handler.snapshot.currentIndex == 160 &&
              !handler.snapshot.isLoading,
        );

        expect(handler.snapshot.currentIndex, 160);
        expect(player.sourceIds[player.index!], 'song-160');
      },
    );

    test('system insert starts an empty queue', () async {
      final (handler, player, _) = await windowed(2);

      await handler.insertQueueItem(
        0,
        const MediaItem(id: 'song-1', title: 'Song 1'),
      );

      expect(handler.snapshot.queueSongIds, ['song-1']);
      expect(player.sourceIds, ['song-1']);
    });

    test('a long queue hands only a window to the player', () async {
      final (handler, player, database) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      expect(handler.snapshot.queueSongIds, ids(60));
      expect(player.sourceIds, ids(9));
      expect(handler.collectPlaybackDiagnostics()['deferredLength'], 51);
      await handler.debugFlushQueuePersistence();
      expect(
        (await database.playQueueDao.getQueueItems()).map((song) => song.id),
        ids(60),
      );
    });

    test('nearing the window end releases a page with one append', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      final batches = player.batchMutationCount;
      player.moveTo(6);
      await until(() => player.sourceIds.length == 17);
      expect(player.batchMutationCount, batches + 1);
      expect(player.sourceIds, ids(17));
      expect(handler.snapshot.queueSongIds, ids(60));
    });

    test(
      'songs that cannot play yet stay deferred instead of dropping',
      () async {
        final (handler, player, database) = await windowed(60);
        await handler.replaceQueue(ids(60), expandMatchFlows: false);
        // Without a cached copy or a session the tail cannot resolve for now.
        for (final id in ids(60, 9)) {
          await database.cacheDao.removeCachedTrack(id);
        }
        player.moveTo(6);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(player.sourceIds, ids(9));
        expect(handler.snapshot.queueSongIds, ids(60));
        expect(handler.collectPlaybackDiagnostics()['deferredLength'], 51);
        await handler.debugFlushQueuePersistence();
        expect(
          (await database.playQueueDao.getQueueItems()).map((song) => song.id),
          ids(60),
        );
      },
    );

    test(
      'a deferred song that can no longer be prepared is reported',
      () async {
        final (handler, player, database) = await windowed(60);
        final dropped = <QueueSongsDropped>[];
        final subscription = handler.droppedSongsStream.listen(dropped.add);
        addTearDown(subscription.cancel);
        await handler.replaceQueue(ids(60), expandMatchFlows: false);
        // Gone from the library while it waited in the tail.
        await database.customStatement(
          "DELETE FROM songs WHERE id = 'song-10'",
        );

        player.moveTo(6);
        await until(() => player.sourceIds.length == 16);

        expect(player.sourceIds, isNot(contains('song-10')));
        expect(dropped.single.songIds, <String>['song-10']);
        expect(dropped.single.reason, QueueDropReason.release);
      },
    );

    test('a near jump into the tail releases through it and seeks', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      // Navigation is admitted immediately and applied in the queue lane.
      await handler.playFromIndex(12);
      await until(() => handler.snapshot.currentSongId == 'song-12');
      expect(player.index, 12);
      expect(handler.snapshot.currentIndex, 12);
      expect(handler.snapshot.currentSongId, 'song-12');
      expect(player.sourceIds, ids(21));
      expect(handler.snapshot.queueSongIds, ids(60));
    });

    test('a far jump rebuilds the player around the target', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      await handler.playFromIndex(50);
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-50' &&
            !handler.snapshot.isLoading,
      );
      expect(handler.snapshot.currentIndex, 50);
      expect(handler.snapshot.currentSongId, 'song-50');
      expect(handler.snapshot.queueSongIds, ids(60));
      // Only a window around the target: 32 before it, 8 after.
      expect(player.sourceIds, ids(59, 18));
      expect(handler.collectPlaybackDiagnostics()['deferredHeadLength'], 18);
      expect(player.index, 32);
    });

    test('jumping back into released songs brings them back', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      await handler.playFromIndex(50);
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-50' &&
            !handler.snapshot.isLoading,
      );

      // Near: the head releases back into the player.
      await handler.playFromIndex(5);
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-5' &&
            !handler.snapshot.isLoading,
      );
      expect(handler.snapshot.currentIndex, 5);
      expect(handler.snapshot.queueSongIds, ids(60));
      // The target, the songs after it and a page before it (here the rest
      // of the 18 released songs).
      expect(player.sourceIds, ids(59));
      expect(player.sourceIds[player.index!], 'song-5');
    });

    group('played songs', () {
      const small = NavisQueueWindow(
        deferThreshold: 16,
        ahead: 4,
        lowWater: 2,
        page: 4,
        nearJump: 8,
        behind: 4,
        trimSlack: 2,
      );

      Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)>
      trimmed() async {
        final directory = await Directory.systemTemp.createTemp('navis-trim-');
        final created = await createHandler(directory, 60, queueWindow: small);
        final (handler, player, database) = created;
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await handler.replaceQueue(ids(60), expandMatchFlows: false);
        // Play through ten songs.
        for (var i = 0; i < 10; i++) {
          player.moveTo(player.index! + 1);
          await until(() => handler.snapshot.currentSongId == 'song-${i + 1}');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        return created;
      }

      int head(NavisAudioHandler handler) =>
          handler.collectPlaybackDiagnostics()['deferredHeadLength'] as int;

      for (final projected in [false, true]) {
        test(
          'system skip selects the published occurrence with a deferred head '
          '(projected=$projected)',
          () async {
            final (handler, player, _) = await trimmed();
            final system = projected
                ? RealTimeProjectionAudioHandler(handler)
                : handler;
            await until(() => system.queue.valueOrNull?.isNotEmpty ?? false);
            final selected = system.queue.value.first.id;
            expect(selected, 'song-6');

            await system.skipToQueueItem(0);
            await until(
              () =>
                  handler.snapshot.currentSongId == selected &&
                  !handler.snapshot.isLoading,
            );

            expect(handler.snapshot.currentSongId, selected);
            expect(handler.snapshot.currentIndex, 6);
            expect(player.sourceIds[player.index!], selected);
          },
        );

        test(
          'system remove edits the published occurrence with a deferred head '
          '(projected=$projected)',
          () async {
            final (handler, player, _) = await trimmed();
            final system = projected
                ? RealTimeProjectionAudioHandler(handler)
                : handler;
            await until(() => system.queue.valueOrNull?.isNotEmpty ?? false);
            final removed = system.queue.value.first;
            expect(removed.id, 'song-6');

            await system.removeQueueItem(removed);

            expect(handler.snapshot.queueSongIds, ids(60)..remove('song-6'));
            expect(handler.snapshot.currentSongId, 'song-10');
            expect(player.sourceIds, isNot(contains('song-6')));
          },
        );
      }

      for (final projected in [false, true]) {
        test('system remove-at edits the native occurrence '
            '(projected=$projected)', () async {
          final (handler, player, _) = await trimmed();
          final system = projected
              ? RealTimeProjectionAudioHandler(handler)
              : handler;
          await until(() => system.queue.valueOrNull?.isNotEmpty ?? false);

          await system.removeQueueItemAt(0);

          expect(handler.snapshot.queueSongIds, ids(60)..remove('song-6'));
          expect(handler.snapshot.currentSongId, 'song-10');
          expect(player.sourceIds, isNot(contains('song-6')));
        });

        test('system insert edits the native position '
            '(projected=$projected)', () async {
          final (handler, player, _) = await trimmed();
          final system = projected
              ? RealTimeProjectionAudioHandler(handler)
              : handler;
          await until(() => system.queue.valueOrNull?.isNotEmpty ?? false);

          await system.insertQueueItem(
            1,
            const MediaItem(id: 'song-0', title: 'Song 0'),
          );

          expect(handler.snapshot.queueSongIds, ids(60)..insert(7, 'song-0'));
          expect(handler.snapshot.currentSongId, 'song-10');
          expect(player.sourceIds.take(3), ['song-6', 'song-0', 'song-7']);
        });
      }

      test('retaining a singleton seed clears deferred played songs', () async {
        final (handler, player, database) = await trimmed();
        for (var index = 59; index >= 6; index--) {
          if (index != 10) await handler.removeAt(index);
        }
        expect(head(handler), 6);
        expect(handler.queue.value.map((item) => item.id), ['song-10']);
        expect(handler.collectPlaybackDiagnostics()['deferredLength'], 0);
        expect(player.index, 0);
        player.simulatedPosition = const Duration(seconds: 15);
        final seeks = player.seekCalls;

        await handler.retainCurrentSongAsQueue('song-10');

        expect(handler.snapshot.queueSongIds, ['song-10']);
        expect(head(handler), 0);
        expect(handler.snapshot.currentIndex, 0);
        expect(player.sourceIds, ['song-10']);
        expect(player.simulatedPosition, const Duration(seconds: 15));
        expect(player.seekCalls, seeks);
        expect(player.isPlaying, isTrue);
        expect(
          (await database.playQueueDao.getQueueItems()).map((song) => song.id),
          ['song-10'],
        );
      });

      for (final allUnavailable in [true, false]) {
        test('offline backward jump retains temporarily unavailable history '
            '(allUnavailable=$allUnavailable)', () async {
          final (handler, player, database) = await trimmed();
          final dropped = <QueueSongsDropped>[];
          final subscription = handler.droppedSongsStream.listen(dropped.add);
          addTearDown(subscription.cancel);
          await database.cacheDao.deleteCachedTracksBySongIds(
            allUnavailable ? ids(6) : ['song-2'],
          );

          await handler.playFromIndex(4);
          await until(() => !handler.snapshot.isLoading);

          expect(handler.snapshot.queueSongIds, ids(60));
          expect(dropped, isEmpty);
          expect(head(handler), allUnavailable ? 6 : 3);
          expect(
            handler.snapshot.currentSongId,
            allUnavailable ? 'song-10' : 'song-4',
          );
          expect(
            player.sourceIds[player.index!],
            allUnavailable ? 'song-10' : 'song-4',
          );
          await handler.debugFlushQueuePersistence();
          expect(
            (await database.playQueueDao.getQueueItems()).map(
              (song) => song.id,
            ),
            ids(60),
          );
        });
      }

      test('beyond the window leave the player in batches', () async {
        final (handler, player, database) = await trimmed();
        expect(head(handler), 6);
        expect(player.sourceIds.first, 'song-6');
        expect(player.index, 4);
        expect(handler.snapshot.currentIndex, 10);
        expect(handler.snapshot.queueSongIds, ids(60));
        await handler.debugFlushQueuePersistence();
        expect(
          (await database.playQueueDao.getQueueItems()).map((s) => s.id),
          ids(60),
        );
        expect((await database.playQueueDao.getQueueState())!.currentIndex, 10);
      });

      test(
        'come back with Previous past the first song the player holds',
        () async {
          final (handler, player, _) = await trimmed();
          for (var target = 9; target >= 4; target--) {
            await handler.skipToPrevious();
            await until(
              () =>
                  handler.snapshot.currentSongId == 'song-$target' &&
                  !handler.snapshot.isLoading,
            );
          }
          expect(handler.snapshot.currentIndex, 4);
          expect(player.sourceIds[player.index!], 'song-4');
          expect(handler.snapshot.queueSongIds, ids(60));
          // One release of the target and a page before it.
          expect(head(handler), 1);
        },
      );
    });

    test('a far jump whose song cannot load keeps the old queue', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      player
        ..moveTo(3)
        ..isPlaying = true;
      await until(() => handler.snapshot.currentSongId == 'song-3');
      player.failLoadSongId = 'song-50';

      await handler.playFromIndex(50);
      await until(
        () =>
            handler.snapshot.lastFailedSongId == 'song-50' &&
            !handler.snapshot.isLoading,
      );

      expect(handler.snapshot.currentSongId, 'song-3');
      expect(handler.snapshot.currentIndex, 3);
      expect(handler.snapshot.queueSongIds, ids(60));
      expect(player.sourceIds.first, 'song-0');
      expect(player.sourceIds[player.index!], 'song-3');
    });

    test('a far jump back rebuilds around the first song', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      await handler.playFromIndex(50);
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-50' &&
            !handler.snapshot.isLoading,
      );

      await handler.playFromIndex(0);
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-0' &&
            !handler.snapshot.isLoading,
      );
      expect(handler.snapshot.currentIndex, 0);
      expect(handler.snapshot.queueSongIds, ids(60));
      expect(player.sourceIds, ids(9));
      expect(handler.collectPlaybackDiagnostics()['deferredHeadLength'], 0);
    });

    group('a remote row matched to a local song', () {
      // The caller's remote row shares a local id; re-reading it by id would
      // silently swap in the local row.
      Future<List<SongsTableData>> queueWithRemote(
        NavisDatabase database,
      ) async {
        final rows = await database.libraryDao.getSongsByIds(ids(60));
        return <SongsTableData>[
          for (final row in rows)
            row.id == 'song-3'
                ? row.copyWith(title: 'Remote 3', isExternal: true)
                : row,
        ];
      }

      String titleOf(NavisAudioHandler handler, String id) =>
          handler.queue.value.firstWhere((item) => item.id == id).title;

      test('keeps its row through a far jump rebuild', () async {
        final (handler, _, database) = await windowed(60);
        await handler.replaceQueueWithData(
          await queueWithRemote(database),
          startIndex: 0,
          autoPlay: false,
          expandMatchFlows: false,
        );
        expect(titleOf(handler, 'song-3'), 'Remote 3');
        await handler.playFromIndex(50);
        await until(
          () =>
              handler.snapshot.currentSongId == 'song-50' &&
              !handler.snapshot.isLoading,
        );
        // Now among the released songs; bring it back.
        await handler.playFromIndex(3);
        await until(
          () =>
              handler.snapshot.currentSongId == 'song-3' &&
              !handler.snapshot.isLoading,
        );
        expect(titleOf(handler, 'song-3'), 'Remote 3');
      });

      test('keeps its row when moved behind the window and back', () async {
        final (handler, player, database) = await windowed(60);
        await handler.replaceQueueWithData(
          await queueWithRemote(database),
          startIndex: 0,
          autoPlay: false,
          expandMatchFlows: false,
        );
        await handler.reorderQueue(3, 40);
        expect(player.sourceIds, isNot(contains('song-3')));
        await handler.reorderQueue(
          handler.snapshot.queueSongIds.indexOf('song-3'),
          3,
        );
        await until(() => player.sourceIds.contains('song-3'));
        expect(titleOf(handler, 'song-3'), 'Remote 3');
      });
    });

    test('edits inside the deferred tail touch no native state', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      final sources = player.sourceIds;
      final mutations = player.batchMutationCount;
      await handler.removeAt(40);
      await handler.reorderQueue(50, 30);
      await handler.addToQueue(['song-0'], expandMatchFlows: false);
      final expected = ids(60)..removeAt(40);
      expected.insert(30, expected.removeAt(50));
      expected.add('song-0');
      expect(handler.snapshot.queueSongIds, expected);
      expect(player.sourceIds, sources);
      expect(player.batchMutationCount, mutations);
    });

    test('moving a deferred song above the playing one keeps it the current '
        'song in every snapshot', () async {
      final directory = await Directory.systemTemp.createTemp('navis-window-');
      final late = _LateIndexPlayer();
      final created = await createHandler(
        directory,
        60,
        queueWindow: window,
        initialPlayer: late,
      );
      final handler = created.$1;
      addTearDown(() async {
        await handler.disposeHandler();
        await created.$3.close();
        await directory.delete(recursive: true);
      });
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      await handler.playFromIndex(2);
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-2' &&
            !handler.snapshot.isLoading,
      );
      late.lateInserts = true;
      final bad = <String>[];
      final subscription = handler.snapshotStream.listen((s) {
        final i = s.currentIndex;
        if (s.currentSongId != 'song-2' ||
            i == null ||
            s.queueSongIds[i] != 'song-2') {
          bad.add('q=${s.queueSongIds.take(5)} idx=$i cur=${s.currentSongId}');
        }
      });
      addTearDown(subscription.cancel);
      await handler.reorderQueue(40, 0);
      await pumpEventQueue(times: 20);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(bad, isEmpty);
      expect(handler.snapshot.currentIndex, 3);
    });

    test('moving a deferred song into the window inserts it once', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      await handler.reorderQueue(40, 3);
      expect(handler.snapshot.queueSongIds[3], 'song-40');
      expect(player.sourceIds[3], 'song-40');
      expect(player.sourceIds, hasLength(10));
      expect(handler.snapshot.queueSongIds, hasLength(60));
    });

    group('Navis-owned shuffle', () {
      for (final (count, current) in [(12, 5), (60, 5), (100, 50)]) {
        test('turning shuffle on shuffles the whole queue without restarting '
            '($count songs at $current)', () async {
          final (handler, player, _) = await windowed(count);
          await handler.replaceQueue(
            ids(count),
            startIndex: current,
            expandMatchFlows: false,
          );
          await handler.play();
          player.simulatedPosition = const Duration(seconds: 42);
          final item = handler.mediaItem.value;
          final loads = player.sourceLoads;
          final seeks = player.seekCalls;
          final stops = player.stopCalls;
          final starts = player.playedFrom.length;
          final check = watchAudioMetadata(handler, [player]);
          if (current > window.behind) {
            expect(
              handler.collectPlaybackDiagnostics()['deferredHeadLength'],
              isPositive,
            );
          }

          await handler.setShuffleMode(AudioServiceShuffleMode.all);

          final queue = handler.snapshot.queueSongIds;
          expect(queue, shuffledFromStart(ids(count), current, Random(7)));
          expect(queue.first, 'song-$current');
          expect(queue, hasLength(count));
          expect(queue.toSet(), ids(count).toSet());
          expect(handler.snapshot.currentIndex, 0);
          expect(handler.snapshot.shuffleMode, AudioServiceShuffleMode.all);
          expect(handler.mediaItem.value, same(item));
          expect(player.index, 0);
          expect(player.position, const Duration(seconds: 42));
          expect(player.playing, isTrue);
          expect(player.sourceLoads, loads);
          expect(player.seekCalls, seeks);
          expect(player.stopCalls, stops);
          expect(player.playedFrom, hasLength(starts));
          expect(handler.playbackState.value.queueIndex, 0);
          expect(handler.queue.value.first, same(item));
          if (count > window.deferThreshold) {
            expect(
              handler.collectPlaybackDiagnostics()['deferredLength'],
              isPositive,
            );
            expect(player.sourceIds.length, lessThan(count));
          }
          expect(handler.collectPlaybackDiagnostics()['deferredHeadLength'], 0);
          await check();

          await handler.setShuffleMode(AudioServiceShuffleMode.none);

          expect(handler.snapshot.queueSongIds, ids(count));
          expect(handler.snapshot.currentIndex, current);
          expect(handler.snapshot.currentSongId, 'song-$current');
          expect(handler.mediaItem.value, same(item));
          expect(player.position, const Duration(seconds: 42));
          expect(player.playing, isTrue);
          expect(player.sourceLoads, loads);
          expect(player.seekCalls, seeks);
          expect(player.stopCalls, stops);
          expect(player.playedFrom, hasLength(starts));
          expectNativeMirrorsQueue(handler, player);
        });
      }

      for (final repeat in [
        AudioServiceRepeatMode.none,
        AudioServiceRepeatMode.all,
        AudioServiceRepeatMode.one,
      ]) {
        test('previous after shuffle behaves like the start of a queue '
            '($repeat)', () async {
          final (handler, player, _) = await windowed(60);
          await handler.replaceQueue(
            ids(60),
            startIndex: 5,
            expandMatchFlows: false,
          );
          await handler.setRepeatMode(repeat);
          player.simulatedPosition = const Duration(seconds: 42);
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          expect(handler.snapshot.currentIndex, 0);
          final order = List<String>.of(handler.snapshot.queueSongIds);
          expect(
            player.appliedLoopMode,
            repeat == AudioServiceRepeatMode.one ? LoopMode.one : LoopMode.off,
          );

          await handler.skipToPrevious();
          await settleQueue(handler);
          expect(handler.snapshot.currentIndex, 0);
          expect(handler.snapshot.currentSongId, 'song-5');
          expect(player.position, Duration.zero);

          await handler.skipToPrevious();
          await settleQueue(handler);
          final expected = repeat == AudioServiceRepeatMode.all ? 59 : 0;
          expect(handler.snapshot.currentIndex, expected);
          expect(handler.snapshot.currentSongId, order[expected]);
          expect(handler.snapshot.queueSongIds, order);
          expectNativeMirrorsQueue(handler, player);
        });
      }

      test('turning shuffle off restores the order, with songs added while '
          'shuffled', () async {
        final (handler, player, _) = await windowed(60);
        await handler.replaceQueue(ids(60), expandMatchFlows: false);
        player.moveTo(5);
        await handler.setShuffleMode(AudioServiceShuffleMode.all);
        await handler.playNext(<String>['song-0'], expandMatchFlows: false);
        await handler.addToQueue(<String>['song-1'], expandMatchFlows: false);
        // Later in the shuffled play order.
        player.moveTo(7);
        final playing = handler.snapshot.queueSongIds[7];

        await handler.setShuffleMode(AudioServiceShuffleMode.none);

        final expected = <String>[...ids(6), 'song-0', ...ids(60, 6), 'song-1'];
        expect(handler.snapshot.queueSongIds, expected);
        expect(handler.snapshot.shuffleMode, AudioServiceShuffleMode.none);
        expect(handler.snapshot.currentSongId, playing);
        expect(handler.snapshot.currentIndex, expected.indexOf(playing));
        expect(player.sourceIds[player.index!], playing);
        expectNativeMirrorsQueue(handler, player);
      });

      Future<void> expectMode(
        NavisAudioHandler handler,
        NavisDatabase database,
        AudioServiceShuffleMode mode,
      ) async {
        await handler.debugFlushQueuePersistence();
        expect(handler.snapshot.shuffleMode, mode);
        expect(handler.playbackState.value.shuffleMode, mode);
        expect(
          (await database.playQueueDao.getQueueState())!.shuffleMode,
          mode == AudioServiceShuffleMode.all
              ? ShuffleMode.all
              : ShuffleMode.off,
        );
      }

      for (final rows in [false, true]) {
        test('a plain replace after shuffle plays in order with shuffle off '
            '(rows=$rows)', () async {
          final (handler, player, database) = await windowed(60);
          await handler.replaceQueue(ids(60), expandMatchFlows: false);
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          await expectMode(handler, database, AudioServiceShuffleMode.all);
          expect(handler.snapshot.queueSongIds, isNot(ids(60)));

          if (rows) {
            await handler.replaceQueueWithData(
              await database.libraryDao.getSongsByIds(ids(60)),
              startIndex: 10,
              expandMatchFlows: false,
            );
          } else {
            await handler.replaceQueue(
              ids(60),
              startIndex: 10,
              expandMatchFlows: false,
            );
          }
          expect(handler.snapshot.queueSongIds, ids(60));
          expect(handler.snapshot.currentSongId, 'song-10');
          await expectMode(handler, database, AudioServiceShuffleMode.none);
          expectNativeMirrorsQueue(handler, player);

          // The toggle still shuffles and restores the new queue.
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          expect(handler.snapshot.currentSongId, 'song-10');
          expect(handler.snapshot.queueSongIds.first, 'song-10');
          expect(handler.snapshot.queueSongIds, isNot(ids(60)));
          await handler.setShuffleMode(AudioServiceShuffleMode.none);
          expect(handler.snapshot.queueSongIds, ids(60));
          expect(handler.snapshot.currentSongId, 'song-10');
        });
      }

      test(
        'entity Shuffle turns shuffle on and the next Play turns it off',
        () async {
          final (handler, player, database) = await windowed(60);
          final shuffled = (await database.libraryDao.getSongsByIds(ids(60)))
            ..shuffle(Random(5));
          await handler.replaceQueueWithData(
            shuffled,
            originalOrder: ids(60),
            expandMatchFlows: false,
          );
          expect(handler.snapshot.queueSongIds, [
            for (final r in shuffled) r.id,
          ]);
          await expectMode(handler, database, AudioServiceShuffleMode.all);

          await handler.replaceQueue(ids(60), expandMatchFlows: false);
          expect(handler.snapshot.queueSongIds, ids(60));
          await expectMode(handler, database, AudioServiceShuffleMode.none);
          expectNativeMirrorsQueue(handler, player);
        },
      );

      test(
        'Add to queue and Play next never change the shuffle mode',
        () async {
          final (handler, _, database) = await windowed(30);
          await handler.replaceQueue(ids(10), expandMatchFlows: false);
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          await handler.addToQueue(['song-20'], expandMatchFlows: false);
          await handler.playNext(['song-21'], expandMatchFlows: false);
          await expectMode(handler, database, AudioServiceShuffleMode.all);
          expect(handler.snapshot.queueSongIds, hasLength(12));

          await handler.setShuffleMode(AudioServiceShuffleMode.none);
          await handler.addToQueue(['song-22'], expandMatchFlows: false);
          await handler.playNext(['song-23'], expandMatchFlows: false);
          await expectMode(handler, database, AudioServiceShuffleMode.none);
        },
      );

      test('batched inserts into a shuffled queue keep it shuffled', () async {
        final (handler, _, database) = await windowed(30);
        await handler.replaceQueue(ids(10), expandMatchFlows: false);
        await handler.setShuffleMode(AudioServiceShuffleMode.all);
        final order = List.of(handler.snapshot.queueSongIds);
        await handler.mergeIntoUpcoming(
          await database.libraryDao.getSongsByIds(ids(30, 10)),
          notBefore: 1,
          random: Random(7),
        );
        await expectMode(handler, database, AudioServiceShuffleMode.all);
        expect(handler.snapshot.queueSongIds, hasLength(30));
        // The earlier songs keep their shuffled order.
        expect(
          handler.snapshot.queueSongIds.where(ids(10).contains).toList(),
          order,
        );
      });

      test('clearing the queue ends its shuffle mode', () async {
        final (handler, _, database) = await windowed(30);
        await handler.replaceQueue(ids(10), expandMatchFlows: false);
        await handler.setShuffleMode(AudioServiceShuffleMode.all);
        await handler.clearQueue();
        expect(handler.snapshot.shuffleMode, AudioServiceShuffleMode.none);
        await handler.addToQueue(ids(5), expandMatchFlows: false);
        expect(handler.snapshot.queueSongIds, ids(5));
        await expectMode(handler, database, AudioServiceShuffleMode.none);
      });

      test(
        'a mix started from a shuffled queue starts with shuffle off',
        () async {
          final (handler, _, database) = await windowed(30);
          await handler.replaceQueue(ids(10), expandMatchFlows: false);
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          final current = handler.snapshot.currentSongId!;
          await handler.retainCurrentSongAsQueue(current);
          await handler.addToQueue(ids(30, 20), expandMatchFlows: false);
          expect(handler.snapshot.queueSongIds, [current, ...ids(30, 20)]);
          await expectMode(handler, database, AudioServiceShuffleMode.none);

          // Toggling on and off again still restores the mix order.
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          await handler.setShuffleMode(AudioServiceShuffleMode.none);
          expect(handler.snapshot.queueSongIds, [current, ...ids(30, 20)]);
        },
      );

      test(
        'no emission pairs the old queue with the new mode or the reverse',
        () async {
          final (handler, _, _) = await windowed(30);
          await handler.replaceQueue(ids(10), expandMatchFlows: false);
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          final shuffled = List.of(handler.snapshot.queueSongIds);
          expect(shuffled, isNot(ids(10)));
          final seen = <PlaybackSnapshot>[];
          final sub = handler.snapshotStream.listen(seen.add);
          await handler.replaceQueue(
            ids(10),
            startIndex: 3,
            expandMatchFlows: false,
          );
          await settleQueue(handler);
          await sub.cancel();
          expect(seen, isNotEmpty);
          for (final snapshot in seen) {
            final oldQueue = listEquals(snapshot.queueSongIds, shuffled);
            final newQueue = listEquals(snapshot.queueSongIds, ids(10));
            expect(oldQueue || newQueue, isTrue);
            expect(
              snapshot.shuffleMode,
              oldQueue
                  ? AudioServiceShuffleMode.all
                  : AudioServiceShuffleMode.none,
              reason: 'queue ${snapshot.queueSongIds}',
            );
          }
        },
      );

      test('repeat all never reshuffles an in-order queue', () async {
        final (handler, player, _) = await windowed(12);
        await handler.replaceQueue(ids(12), expandMatchFlows: false);
        await handler.setShuffleMode(AudioServiceShuffleMode.all);
        await handler.replaceQueue(ids(12), expandMatchFlows: false);
        await handler.setRepeatMode(AudioServiceRepeatMode.all);
        player.moveTo(11);
        await handler.skipToNext();
        await until(() => handler.snapshot.currentSongId == 'song-0');
        expect(handler.snapshot.queueSongIds, ids(12));
        expect(handler.snapshot.shuffleMode, AudioServiceShuffleMode.none);
      });

      Future<(NavisAudioHandler, ControllableAudioPlayer)> restoring({
        required List<String> playOrder,
        required int currentIndex,
        List<int>? originalOrder,
      }) async {
        final directory = await Directory.systemTemp.createTemp('navis-shuf-');
        final (handler, player, database) = await createHandler(
          directory,
          60,
          queueWindow: window,
          seed: (database) => database.playQueueDao.saveQueue(
            currentIndex: currentIndex,
            songIds: playOrder,
            shuffleMode: ShuffleMode.all,
            originalOrder: originalOrder,
          ),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await until(
          () =>
              handler.snapshot.queueSongIds.length == 60 &&
              !handler.snapshot.isLoading,
        );
        return (handler, player);
      }

      test(
        'a saved shuffled queue restores in play order and unshuffles',
        () async {
          final playOrder = ids(60).reversed.toList();
          final (handler, player) = await restoring(
            playOrder: playOrder,
            currentIndex: 2,
            originalOrder: <int>[for (var i = 59; i >= 0; i--) i],
          );
          expect(handler.snapshot.queueSongIds, playOrder);
          expect(handler.snapshot.shuffleMode, AudioServiceShuffleMode.all);
          expect(handler.snapshot.currentSongId, 'song-57');

          await handler.prepare();
          await settleQueue(handler);
          await handler.setShuffleMode(AudioServiceShuffleMode.none);
          expect(handler.snapshot.queueSongIds, ids(60));
          expect(handler.snapshot.currentSongId, 'song-57');
          expectNativeMirrorsQueue(handler, player);
        },
      );

      test('a queue saved before Navis owned shuffle is shuffled again after '
          'the current song', () async {
        final (handler, player) = await restoring(
          playOrder: ids(60),
          currentIndex: 4,
        );
        final queue = handler.snapshot.queueSongIds;
        expect(queue.take(5), ids(5));
        expect(queue.skip(5).toSet(), ids(60, 5).toSet());
        expect(queue.skip(5), isNot(ids(60, 5)));
        expect(handler.snapshot.currentSongId, 'song-4');

        await handler.prepare();
        await settleQueue(handler);
        await handler.setShuffleMode(AudioServiceShuffleMode.none);
        expect(handler.snapshot.queueSongIds, ids(60));
        expectNativeMirrorsQueue(handler, player);
      });

      test('the play order and the original order are both saved', () async {
        final directory = await Directory.systemTemp.createTemp('navis-shuf-');
        final (handler, player, database) = await createHandler(
          directory,
          60,
          queueWindow: window,
        );
        var closed = false;
        Future<void> close() async {
          if (closed) return;
          await handler.disposeHandler();
          await database.close();
          closed = true;
        }

        addTearDown(() async {
          await close();
          await directory.delete(recursive: true);
        });
        await handler.replaceQueue(ids(60), expandMatchFlows: false);
        player.moveTo(3);
        await handler.setShuffleMode(AudioServiceShuffleMode.all);
        await handler.debugFlushQueuePersistence();

        final saved = await database.playQueueDao.getQueueEntries();
        expect(
          saved.map((entry) => entry.song.id),
          handler.snapshot.queueSongIds,
        );
        final byOriginal = List.of(saved)
          ..sort((a, b) => a.originalOrder!.compareTo(b.originalOrder!));
        expect(byOriginal.map((entry) => entry.song.id), ids(60));
        final state = (await database.playQueueDao.getQueueState())!;
        expect(state.currentIndex, 0);
        expect(state.shuffleMode, ShuffleMode.all);
        final playOrder = List.of(handler.snapshot.queueSongIds);
        await close();
        final (restored, restoredPlayer) = await restoring(
          playOrder: saved.map((entry) => entry.song.id).toList(),
          currentIndex: state.currentIndex!,
          originalOrder: saved.map((entry) => entry.originalOrder!).toList(),
        );
        expect(restored.snapshot.queueSongIds, playOrder);
        expect(restored.snapshot.currentSongId, 'song-3');
        expect(restored.snapshot.currentIndex, 0);
        expect(restored.snapshot.shuffleMode, AudioServiceShuffleMode.all);
        await restored.prepare();
        await settleQueue(restored);
        await restored.setShuffleMode(AudioServiceShuffleMode.none);
        expect(restored.snapshot.queueSongIds, ids(60));
        expect(restored.snapshot.currentSongId, 'song-3');
        expect(restored.snapshot.currentIndex, 3);
        expectNativeMirrorsQueue(restored, restoredPlayer);
      });
    });

    test('repeat all waits until nothing is deferred on either side', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
      expect(player.appliedLoopMode, LoopMode.off);
      await handler.playFromIndex(59);
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-59' &&
            !handler.snapshot.isLoading,
      );
      // The first songs were released from the player, so it cannot wrap to
      // them itself; Navis wraps once the last song ends.
      expect(player.appliedLoopMode, LoopMode.off);
      player.state = ProcessingState.completed;
      await handler.play();
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-0' &&
            !handler.snapshot.isLoading,
      );
      expect(handler.snapshot.currentIndex, 0);
      expect(player.appliedLoopMode, LoopMode.off);
    });

    test('repeat all resumes when a new queue has nothing deferred', () async {
      final (handler, player, _) = await windowed(60, startAgain: true);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
      expect(player.appliedLoopMode, LoopMode.off);
      await handler.replaceQueue(['song-3'], expandMatchFlows: false);
      expect(player.appliedLoopMode, LoopMode.all);
      expect(handler.snapshot.repeatMode, AudioServiceRepeatMode.all);
    });

    test('previous from the first song wraps into the deferred tail with '
        'repeat all', () async {
      final (handler, _, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      await handler.skipToPrevious();
      await until(
        () =>
            handler.snapshot.currentSongId == 'song-59' &&
            !handler.snapshot.isLoading,
      );
      expect(handler.snapshot.queueSongIds, ids(60));
    });

    test('an upcoming merge keeps the next two songs and one native '
        'removal', () async {
      final (handler, player, database) = await windowed(30);
      await handler.replaceQueue(ids(10), expandMatchFlows: false);
      final incoming = await database.libraryDao.getSongsByIds(ids(30, 10));
      final removals = player.rangeRemovals;
      await handler.mergeIntoUpcoming(
        incoming,
        notBefore: 1,
        random: Random(7),
      );
      final queue = handler.snapshot.queueSongIds;
      expect(queue, hasLength(30));
      expect(queue.take(3), ['song-0', 'song-1', 'song-2']);
      expect(queue.toSet(), ids(30).toSet());
      expect(player.rangeRemovals, removals + 1);
      // The earlier songs keep their relative order among the new ones.
      final earlier = queue.where(ids(10).contains).toList();
      expect(earlier, ids(10));
    });

    test('a merge into a queue with deferred songs makes no native call '
        'and spreads over the deferred songs', () async {
      final (handler, player, database) = await windowed(60);
      await handler.replaceQueue(ids(40), expandMatchFlows: false);
      final held = player.sourceIds;
      expect(held, ids(9));
      final removals = player.rangeRemovals;
      final batches = player.batchMutationCount;
      final incoming = await database.libraryDao.getSongsByIds(ids(60, 40));
      await handler.mergeIntoUpcoming(
        incoming,
        notBefore: 1,
        random: Random(7),
      );
      expect(player.sourceIds, held);
      expect(player.rangeRemovals, removals);
      expect(player.batchMutationCount, batches);
      final queue = handler.snapshot.queueSongIds;
      expect(queue.take(9), held);
      expect(queue.toSet(), ids(60).toSet());
      expect(queue.where(ids(40).contains).toList(), ids(40));
      // Not simply appended: new songs land among the deferred ones.
      expect(
        queue.skip(9).take(31).toSet().intersection(ids(60, 40).toSet()),
        isNotEmpty,
      );
    });

    test('a song refreshed in place does not stop a release', () async {
      final (handler, player, _) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      // Liked-state (and art) updates replace queue entries outside the
      // queue lane, any time.
      var refreshing = true;
      var liked = false;
      final refresher = () async {
        while (refreshing) {
          liked = !liked;
          await handler.syncSongLikedState('song-0', liked: liked);
          await Future<void>.delayed(Duration.zero);
        }
      }();
      addTearDown(() => refreshing = false);
      player.moveTo(6);
      await until(() => player.sourceIds.length == 17);
      refreshing = false;
      await refresher;
      expect(player.sourceIds, ids(17));
      expect(handler.snapshot.queueSongIds, ids(60));
    });
    test('the notification heart follows the like and the track', () async {
      final (handler, _, _) = await windowed(3);
      String? heartIcon() => handler.playbackState.value.controls
          .firstWhere((c) => c.customAction?.name == navisToggleLikeAction)
          .androidIcon;
      await handler.replaceQueue(ids(3), expandMatchFlows: false);
      expect(heartIcon(), 'drawable/ic_navis_heart_off');
      await handler.toggleLike();
      expect(heartIcon(), 'drawable/ic_navis_heart_on');
      await handler.toggleLike();
      expect(heartIcon(), 'drawable/ic_navis_heart_off');
    });

    test('the notification like on a remote song changes nothing', () async {
      final (handler, _, database) = await windowed(3);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'ext-deezer-song-1', title: 'Remote'),
      ]);
      // Played from a cached file, so the queue can load without a session.
      final cached = File(
        '${(await Directory.systemTemp.createTemp('navis-ext-')).path}/ext.mp3',
      )..createSync();
      addTearDown(() => cached.parent.delete(recursive: true));
      await cached.writeAsBytes(<int>[1, 2, 3]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'ext-deezer-song-1',
          filePath: cached.path,
          fileSize: 3,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
      await handler.replaceQueue(<String>[
        'ext-deezer-song-1',
        'song-1',
      ], expandMatchFlows: false);

      expect(handler.snapshot.currentSongId, 'ext-deezer-song-1');
      expect(
        handler.playbackState.value.controls
            .firstWhere((c) => c.customAction?.name == navisToggleLikeAction)
            .androidIcon,
        'drawable/ic_navis_heart_disabled',
      );
      await handler.toggleLike();

      expect(
        await database.libraryDao.getSongStarred('ext-deezer-song-1'),
        isNull,
      );
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
    });

    test('an alias update from inside a database transaction does not wait '
        'for queue work', () async {
      final (handler, player, database) = await windowed(60);
      await handler.replaceQueue(ids(60), expandMatchFlows: false);
      // As sync does, before it remaps the rows in the same transaction: the
      // queue must not make the transaction wait for it.
      await database.transaction(() async {
        await handler
            .applySongIdentityAliases(<String, String>{'song-30': 'song-31'})
            .timeout(const Duration(seconds: 2));
      });
      await until(
        () =>
            handler.debugQueueLaneIdle &&
            handler.snapshot.queueSongIds[30] == 'song-31',
      );
      // Queue work started from inside the transaction must not keep using
      // it after it closed: its coalesced save lands, and a release still
      // reads the database.
      await Future<void>.delayed(const Duration(seconds: 1));
      final saved = await database.playQueueDao.getQueueItems();
      expect(saved.elementAt(30).id, 'song-31');
      player.moveTo(6);
      await until(() => player.sourceIds.length == 17);
    });
  });

  for (final (count, lateFailure) in [(3, false), (3, true), (70, false)]) {
    const loadDeadline = Duration(milliseconds: 500);
    test('timed-out explicit saved queue preparation cannot change a newer selection '
        '(count=$count, lateFailure=$lateFailure)', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-restore-timeout-',
      );
      final gate = Completer<void>();
      final entered = Completer<void>();
      final initialPlayer = ControllableAudioPlayer()
        ..loadGate = gate
        ..loadEntered = entered
        ..keepStreamsAfterDispose = true
        ..blockedLoadError = lateFailure
            ? StateError('late restore failure')
            : null;
      final rebuilt = <ControllableAudioPlayer>[];
      final (handler, _, database) = await createHandler(
        directory,
        count,
        savedQueueIndex: 0,
        initialPlayer: initialPlayer,
        waitForReady: false,
        rebuiltPlayers: rebuilt,
        // Shortened from the 12 s default. prepare() runs the in-lane restore,
        // which never arms the queueRestore timer: the gated native load's
        // deadline is the only timeout here, already spent before
        // replaceQueue, so no later deadline is left to race the selection.
        timeouts: const NavisPlaybackTimeouts(load: loadDeadline),
      );
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        await pumpEventQueue();
        await handler.disposeHandler();
        initialPlayer.keepStreamsAfterDispose = false;
        await initialPlayer.dispose();
        await database.close();
        await directory.delete(recursive: true);
      });
      await handler.waitUntilReady();
      await handler.debugWaitForStartupQueueRestore();
      expect(initialPlayer.sequence, isEmpty);
      final preparing = handler.prepare();
      await entered.future.timeout(const Duration(seconds: 5));
      await preparing.timeout(const Duration(seconds: 30));
      expect((await database.playQueueDao.getQueueItems()).length, count);

      await handler.replaceQueue(['song-2'], expandMatchFlows: false);
      final selectedPlayer =
          handler.debugActivePlayer as ControllableAudioPlayer;
      expect(selectedPlayer.isPlaying, isTrue);
      gate.complete();
      await pumpEventQueue(times: 50);

      expect(identical(handler.debugActivePlayer, selectedPlayer), isTrue);
      expect(selectedPlayer.isPlaying, isTrue);
      expect(selectedPlayer.sourceIds, ['song-2']);
      expect(handler.snapshot.currentSongId, 'song-2');
      expect(handler.mediaItem.value?.id, 'song-2');
      expect(handler.snapshot.queueSongIds, ['song-2']);
      expect(
        handler.collectPlaybackDiagnostics()['queueRestoreOutcome'],
        'timeout',
      );
      await handler.debugFlushQueuePersistence();
      expect(
        (await database.playQueueDao.getQueueItems()).map((song) => song.id),
        ['song-2'],
      );
    });
  }

  group('deferred startup queue restore', () {
    SubsonicApiClient createApiClient() => SubsonicApiClient(
      idKey: '',
      baseUrl: 'https://example.com',
      authConfig: const SubsonicAuthConfig(
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      enableLogging: false,
    );

    String restoreOutcome(NavisAudioHandler handler) =>
        handler.collectPlaybackDiagnostics()['queueRestoreOutcome']! as String;

    test('restores a reconfirmed song after the library rebuild', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-rebuilt-queue-restore-',
      );
      final api = createApiClient();
      final (handler, player, database) = await createHandler(
        directory,
        1,
        savedQueueIndex: 0,
        cacheSongs: false,
        readApiClient: () => api,
        seed: (database) async {
          final repository = await seedSyncSession(database);
          await database.libraryDao.clearLibraryData();
          const album = models.Album(
            id: 'album',
            name: 'Album',
            songCount: 1,
            songs: [
              models.Song(
                id: 'song-0',
                title: 'Reconfirmed song',
                albumId: 'album',
              ),
            ],
          );
          final syncApi = FakeLibrarySyncApi()
            ..fastPathPages[0] = [album]
            ..albumDetails['album'] = album;
          final result = await serialDriftEngine(
            api: syncApi,
            database: database,
            repository: repository,
          ).executeSyncPlan(syncPlanForTest(LibrarySyncPlanKind.fullRepair));
          expect(result.freshness, LibrarySyncFreshness.current);
        },
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      expect(restoreOutcome(handler), 'restored');
      expect(handler.snapshot.queueSongIds, ['song-0']);
      expect(handler.snapshot.currentIndex, 0);
      expect(handler.mediaItem.value?.title, 'Reconfirmed song');
      expect(player.isPlaying, isFalse);
      expect(await database.playQueueDao.getQueueItems(), hasLength(1));
    });

    test(
      'publishes paused metadata before the session becomes available',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-deferred-restore-',
        );
        SubsonicApiClient? api;
        final (handler, player, database) = await createHandler(
          directory,
          3,
          savedQueueIndex: 1,
          cacheSongs: false,
          readApiClient: () => api,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });

        expect(restoreOutcome(handler), 'restored');
        expect(handler.snapshot.queueSongIds, ['song-0', 'song-1', 'song-2']);
        expect(player.sequence, isEmpty);

        // Still no session: the retry defers again and keeps the saved queue.
        await handler.retryDeferredQueueRestore();
        expect(restoreOutcome(handler), 'restored');
        expect(handler.snapshot.queueSongIds, ['song-0', 'song-1', 'song-2']);
        expect(player.sequence, isEmpty);

        api = createApiClient();
        await handler.prepare();

        expect(restoreOutcome(handler), 'restored');
        expect(handler.snapshot.queueSongIds, ['song-0', 'song-1', 'song-2']);
        expect(handler.snapshot.currentIndex, 1);
        expect(player.isPlaying, isFalse);
        expect((await database.playQueueDao.getQueueItems()).map((s) => s.id), [
          'song-0',
          'song-1',
          'song-2',
        ]);

        // Once restored, a later session change does not restore again.
        await handler.replaceQueue(
          ['song-2'],
          autoPlay: false,
          expandMatchFlows: false,
        );
        await handler.retryDeferredQueueRestore();
        expect(handler.snapshot.queueSongIds, ['song-2']);
      },
    );

    test('yields to a queue the user starts meanwhile', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-deferred-restore-user-',
      );
      SubsonicApiClient? api;
      final (handler, player, database) = await createHandler(
        directory,
        3,
        savedQueueIndex: 0,
        cacheSongs: false,
        readApiClient: () => api,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      expect(restoreOutcome(handler), 'restored');

      api = createApiClient();
      // The session arrives together with the user's own selection.
      final retry = handler.retryDeferredQueueRestore();
      final userQueue = handler.replaceQueue([
        'song-2',
      ], expandMatchFlows: false);
      await Future.wait([retry, userQueue]);
      await handler.retryDeferredQueueRestore();

      expect(handler.snapshot.queueSongIds, ['song-2']);
      expect(handler.snapshot.queueSongIds, ['song-2']);
      expect(player.isPlaying, isTrue);
    });

    test(
      'restores offline metadata and streams only after explicit Play',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navis-deferred-restore-offline-',
        );
        final api = createApiClient();
        var online = false;
        final (handler, player, database) = await createHandler(
          directory,
          2,
          savedQueueIndex: 1,
          cacheSongs: false,
          readApiClient: () => api,
          readCanStream: () => online,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        expect(restoreOutcome(handler), 'restored');
        expect(player.sequence, isEmpty);
        expect(handler.snapshot.currentIndex, 1);

        online = true;
        await handler.play();

        expect(restoreOutcome(handler), 'restored');
        expect(handler.snapshot.queueSongIds, ['song-0', 'song-1']);
        expect(handler.snapshot.currentIndex, 1);
        expect(player.isPlaying, isTrue);
      },
    );
  });

  group('queue window model', () {
    // A tiny window, so heads, tails, releases and trims happen constantly.
    const tiny = NavisQueueWindow(
      deferThreshold: 12,
      ahead: 3,
      lowWater: 2,
      page: 3,
      nearJump: 5,
      behind: 3,
      trimSlack: 1,
    );
    final seeds =
        int.tryParse(Platform.environment['NAVIS_QUEUE_MODEL_SEEDS'] ?? '') ??
        500;
    const steps = 24;
    const songCount = 30;

    Future<void> settle(NavisAudioHandler handler) async {
      if (handler.snapshot.isLoading) {
        await handler.snapshotStream.firstWhere(
          (snapshot) => !snapshot.isLoading,
        );
      }
      var quiet = 0;
      for (var i = 0; i < 2000 && quiet < 3; i++) {
        await Future<void>.delayed(Duration.zero);
        quiet = handler.debugQueueLaneIdle && !handler.snapshot.isLoading
            ? quiet + 1
            : 0;
      }
      if (quiet < 3) fail('queue work did not settle');
    }

    test('matches a plain list through random edits and navigation', () async {
      final previousHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      Completer<void>? warmEntered;
      Completer<void>? warmGate;
      server.listen((request) async {
        final gate = warmGate;
        if (gate != null) {
          if (warmEntered case final entered? when !entered.isCompleted) {
            entered.complete();
          }
          await gate.future;
        }
        try {
          request.response
            ..contentLength = 2
            ..add([1, 2]);
          await request.response.close();
        } on HttpException {
          // Navigation may supersede a warm-up probe.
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
      addTearDown(() async {
        if (warmGate case final gate? when !gate.isCompleted) gate.complete();
        await server.close(force: true);
        HttpOverrides.global = previousHttp;
      });
      final directory = await Directory.systemTemp.createTemp('navis-model-');
      addTearDown(() => directory.delete(recursive: true));
      for (var seed = 0; seed < seeds; seed++) {
        final random = Random(seed);
        final players = <ControllableAudioPlayer>[];
        final (handler, player, database) = await createHandler(
          directory,
          songCount,
          queueWindow: tiny,
          players: players,
          readApiClient: () => api,
          // Android's direct-stream warm; desktop does none (#681).
          desktopRuntimeOverride: false,
          wrapResolver: DirectStreamResolver.new,
        );
        final invariant = watchAudioMetadata(handler, players);
        final log = <String>[];
        try {
          var model = List<String>.generate(20, (i) => 'song-$i');
          var current = random.nextInt(model.length);
          await handler.replaceQueue(
            model,
            startIndex: current,
            expandMatchFlows: false,
          );
          await settle(handler);

          void check(String step) {
            expectAudioMatchesMetadata(handler, players, settled: true);
            final reason = 'seed $seed after ${log.join(', ')}';
            final snapshot = handler.snapshot;
            expect(snapshot.queueSongIds, model, reason: reason);
            expect(snapshot.currentIndex, current, reason: reason);
            expect(snapshot.currentSongId, model[current], reason: reason);
            final head =
                handler.collectPlaybackDiagnostics()['deferredHeadLength']
                    as int;
            final native = player.sourceIds;
            expect(
              native,
              model.sublist(head, head + native.length),
              reason: reason,
            );
            expect(player.index! + head, current, reason: reason);
            expect(player.shuffleEnabled, isFalse, reason: reason);
          }

          check('start');
          for (var step = 0; step < steps; step++) {
            final song = 'song-${random.nextInt(songCount)}';
            switch (random.nextInt(10)) {
              case 0:
                log.add('next');
                await handler.skipToNext();
                if (current < model.length - 1) current++;
              case 1:
                log.add('previous');
                await handler.skipToPrevious();
                if (current > 0) current--;
              case 2:
                final target = random.nextInt(model.length);
                log.add('jump $target');
                await handler.playFromIndex(target);
                current = target;
              case 3:
                final index = player.index!;
                if (index + 1 >= player.sourceIds.length) continue;
                log.add('advance');
                player.moveTo(index + 1);
                current++;
              case 4:
                log.add('add $song');
                await handler.addToQueue(<String>[
                  song,
                ], expandMatchFlows: false);
                model = <String>[...model, song];
              case 5:
                log.add('play next $song');
                await handler.playNext(<String>[song], expandMatchFlows: false);
                model = <String>[...model]..insert(current + 1, song);
              case 6:
                if (model.length < 3) continue;
                var index = random.nextInt(model.length);
                if (index == current) index = (index + 1) % model.length;
                log.add('remove $index');
                await handler.removeAt(index);
                model = <String>[...model]..removeAt(index);
                if (index < current) current--;
              case 7:
                var from = random.nextInt(model.length);
                if (from == current) from = (from + 1) % model.length;
                final to = random.nextInt(model.length + 1);
                final adjusted = from < to ? to - 1 : to;
                if (from == adjusted) continue;
                log.add('move $from to $to');
                await handler.reorderQueue(from, to);
                final next = <String>[...model];
                next.insert(adjusted, next.removeAt(from));
                model = next;
                if (from < current && adjusted >= current) {
                  current--;
                } else if (from > current && adjusted <= current) {
                  current++;
                }
              case 9:
                final cold = seed % 10 == 0;
                log.add('replace shuffled rows external cold=$cold');
                final ids = List<String>.generate(20, (i) => 'song-$i');
                final rows = await database.libraryDao.getSongsByIds(ids);
                rows[1] = rows[1].copyWith(
                  id: cold ? 'cold-model-$seed-$step' : rows[1].id,
                  isExternal: true,
                );
                if (cold) {
                  await database.libraryDao.upsertSongs([
                    SongsTableCompanion.insert(
                      id: rows[1].id,
                      title: rows[1].title,
                      isExternal: const Value(true),
                    ),
                  ]);
                }
                final original = rows.map((song) => song.id).toList();
                rows.shuffle(Random(seed * steps + step));
                // A cold external selection tests the same first-byte gate as
                // entity Shuffle while the model continues editing its queue.
                if (cold) {
                  final remote = rows.indexWhere((song) => song.isExternal);
                  rows.insert(0, rows.removeAt(remote));
                  warmEntered = Completer<void>();
                  warmGate = Completer<void>();
                }
                final replacing = handler.replaceQueueWithData(
                  rows,
                  originalOrder: original,
                  expandMatchFlows: false,
                );
                if (cold) {
                  await warmEntered!.future;
                  expectAudioMatchesMetadata(
                    handler,
                    players,
                    previousSongId: model[current],
                  );
                  warmGate!.complete();
                  warmGate = null;
                }
                await replacing;
                model = rows.map((song) => song.id).toList();
                current = 0;
              case 8:
                final on =
                    handler.snapshot.shuffleMode ==
                    AudioServiceShuffleMode.none;
                log.add(on ? 'shuffle on' : 'shuffle off');
                final playing = model[current];
                await handler.setShuffleMode(
                  on
                      ? AudioServiceShuffleMode.all
                      : AudioServiceShuffleMode.none,
                );
                await settle(handler);
                final reordered = handler.snapshot.queueSongIds;
                expect(
                  List<String>.of(reordered)..sort(),
                  List<String>.of(model)..sort(),
                  reason: 'seed $seed: ${log.join(', ')}',
                );
                expect(
                  handler.snapshot.currentSongId,
                  playing,
                  reason: 'seed $seed: ${log.join(', ')}',
                );
                if (on) {
                  expect(
                    handler.snapshot.currentIndex,
                    0,
                    reason: 'seed $seed: ${log.join(', ')}',
                  );
                  expect(
                    reordered.first,
                    playing,
                    reason: 'seed $seed: ${log.join(', ')}',
                  );
                }
                model = List<String>.of(reordered);
                current = handler.snapshot.currentIndex!;
            }
            await settle(handler);
            check(log.last);
          }
          await handler.debugFlushQueuePersistence();
          final saved = await database.playQueueDao.getQueueItems();
          expect(
            saved.map((song) => song.id),
            model,
            reason: 'seed $seed saved: ${log.join(', ')}',
          );
          expect(
            (await database.playQueueDao.getQueueState())!.currentIndex,
            current,
            reason: 'seed $seed saved index: ${log.join(', ')}',
          );
          await invariant();
        } finally {
          handler.debugSnapshotObserver = null;
          await handler.disposeHandler();
          await database.close();
        }
      }
    }, timeout: const Timeout(Duration(minutes: 10)));
  });

  // Issue #1472: a load that ends early while the queue is still filling
  // keeps every song.
  group('fill interrupted', () {
    const smallWindow = NavisQueueWindow(
      deferThreshold: 3,
      ahead: 1,
      lowWater: 1,
      page: 1,
      nearJump: 1,
      behind: 1,
    );
    final six = [for (var i = 0; i < 6; i++) 'song-$i'];
    const short = NavisPlaybackTimeouts(load: Duration(seconds: 2));

    late NavisAudioHandler handler;
    late NavisDatabase db;
    late _HoldingGate gate;
    late Directory directory;

    Future<void> start({
      List<String>? ids,
      int startIndex = 0,
      int count = 6,
      bool crossfade = false,
      bool paused = true,
      NavisQueueWindow window = smallWindow,
      List<String>? originalOrder,
      bool? ios,
      bool remote = false,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      bool keeps = false,
      bool startAgain = false,
      bool lockCached = false,
    }) async {
      directory = await Directory.systemTemp.createTemp('navis-i1472-');
      (handler, _, db) = await createHandler(
        directory,
        count,
        crossfade: crossfade,
        queueWindow: window,
        iosRuntimeOverride: ios,
        sidecarStreams: remote,
        timeouts: timeouts,
        initialPlayer: keeps ? _KeepingPlayer() : null,
        deckFactory: keeps ? _KeepingPlayer.new : null,
        queueEndStartAgain: startAgain,
        rebuiltPlayers: <ControllableAudioPlayer>[],
        wrapResolver: (base) => gate = _HoldingGate(
          lockCached ? FreshRangeResolver(base, directory, []) : base,
        ),
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await db.close();
        await directory.delete(recursive: true);
      });
      if (ids?.isEmpty ?? false) return;
      await handler.replaceQueue(
        ids ?? six,
        startIndex: startIndex,
        originalOrder: originalOrder,
        expandMatchFlows: false,
      );
      await settleQueue(handler);
      if (paused) await handler.pause();
    }

    ControllableAudioPlayer active() =>
        handler.debugActivePlayer as ControllableAudioPlayer;
    Future<void> calm() async {
      for (var i = 0; i < 3; i++) {
        await pumpEventQueue();
        await until(() => handler.debugQueueLaneIdle);
      }
      await pumpEventQueue();
    }

    Future<void> idle() async {
      await until(() => !handler.snapshot.isLoading);
      await calm();
    }

    Future<List<String>> saved([NavisDatabase? from]) async => [
      for (final s in await (from ?? db).playQueueDao.getQueueItems()) s.id,
    ];

    /// Far tap lands on [target], the fill is held resolving [held].
    Future<Completer<void>> landAndHoldFill(int target, String held) async {
      final release = gate.hold(held);
      await handler.playFromIndex(target);
      await gate.entries[held]!.future;
      await pumpEventQueue();
      return release;
    }

    Future<void> check(
      List<String> expected, {
      String? audible,
      int? loads,
    }) async {
      // The next save (position, edit, backgrounding) must write the full queue.
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(handler.snapshot.queueSongIds, expected, reason: 'logical queue');
      expectNativeMirrorsQueue(handler, active());
      if (audible != null) {
        expect(handler.snapshot.currentSongId, audible);
        expect(active().sourceIds[active().index!], audible);
      }
      if (loads != null) {
        expect(active().sourceLoads, loads, reason: 'audible song reloaded');
      }
    }

    Future<Object?> outcome(Future<void> work) =>
        work.then((_) => null, onError: (Object error) => error);

    /// A new queue whose native load failed after it was listed: it alone is
    /// listed and saved, on [row] at 0:00 with its own modes, not playing.
    /// With [play], Play then loads it.
    Future<void> expectFailedNewQueue(
      List<String> ids, {
      int row = 0,
      List<String>? original,
      bool play = true,
    }) async {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      final snapshot = handler.snapshot;
      expect(snapshot.queueSongIds, ids, reason: 'logical queue');
      expect(snapshot.currentIndex, row);
      expect(snapshot.currentSongId, ids[row]);
      expect(snapshot.position, Duration.zero);
      final state = handler.playbackState.value;
      expect(
        state.shuffleMode,
        original == null
            ? AudioServiceShuffleMode.none
            : AudioServiceShuffleMode.all,
      );
      expect(state.repeatMode, AudioServiceRepeatMode.none);
      expect(state.playing, isFalse);
      expect(active().isPlaying, isFalse);
      final stored = (await db.playQueueDao.getQueueState())!;
      expect(
        (
          stored.currentIndex,
          stored.positionMs,
          stored.shuffleMode,
          stored.repeatMode,
        ),
        (
          row,
          0,
          original == null ? ShuffleMode.off : ShuffleMode.all,
          RepeatMode.off,
        ),
      );
      expect(
        [
          for (final entry in await db.playQueueDao.getQueueEntries())
            '${entry.song.id}:${entry.originalOrder}',
        ],
        [for (final id in ids) '$id:${original?.indexOf(id)}'],
        reason: 'saved queue',
      );
      if (!play) return;
      active().failLoadSongId = null;
      await outcome(handler.play());
      await idle();
      await check(ids, audible: ids[row]);
    }

    for (final paused in [true, false]) {
      test('V1 paused=$paused far 4, fill held before, tap 1 fails', () async {
        await start(paused: paused);
        final release = await landAndHoldFill(4, 'song-3');
        final loads = active().sourceLoads;
        gate.fails.add('song-1');
        await handler.playFromIndex(1);
        release.complete();
        await calm();
        await check(six, audible: 'song-4', loads: loads);
        expect(await saved(), six);
      });
    }

    test('V1b far 4, tap 5 is already in the player', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      gate.fails.add('song-5');
      await handler.playFromIndex(5);
      release.complete();
      await calm();
      await check(six, audible: 'song-5', loads: loads);
    });

    test('V1b far 3, tap 5 fails (not in the player yet)', () async {
      await start();
      final release = await landAndHoldFill(3, 'song-2');
      gate.fails.add('song-5');
      await handler.playFromIndex(5);
      release.complete();
      await calm();
      await check(six, audible: 'song-3');
    });

    test('V1c reverse: start 5, far 1, tap 4 fails', () async {
      await start(startIndex: 5);
      final release = await landAndHoldFill(1, 'song-0');
      final loads = active().sourceLoads;
      gate.fails.add('song-4');
      await handler.playFromIndex(4);
      release.complete();
      await calm();
      await check(six, audible: 'song-1', loads: loads);
    });

    test('V1d far 4, tap 1 fails in the NATIVE load', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      active().failLoadSongId = 'song-1';
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V1e edit after the failure saves the queue; restart', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      gate.fails.clear();
      await handler.addToQueue(['song-2'], expandMatchFlows: false);
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      final (again, _, _) = await createHandler(
        directory,
        6,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, [...six, 'song-2']);
      expect(again.snapshot.currentSongId, 'song-4');
    });

    test('V1f kill right after the failure, no edit; restart', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await handler.pause();
      await calm();
      final (again, _, _) = await createHandler(
        directory,
        6,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, six);
      expect(again.snapshot.currentSongId, 'song-4');
    });

    test('V2a two failing taps, one after the other', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.addAll(['song-1', 'song-2']);
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await handler.playFromIndex(
        handler.snapshot.queueSongIds.length > 2 ? 2 : 0,
      );
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V2b second failing tap while the first still resolves', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      gate.fails.addAll(['song-1', 'song-2']);
      final slow = gate.hold('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await gate.entries['song-1']!.future;
      await handler.playFromIndex(2);
      slow.complete();
      await calm();
      await check(six, audible: 'song-4', loads: loads);
    });

    test(
      'V2c second failing tap while the first is in its native load',
      () async {
        await start();
        final release = await landAndHoldFill(4, 'song-3');
        gate.fails.add('song-2');
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        await handler.playFromIndex(1);
        release.complete();
        await entered.future;
        await handler.playFromIndex(2);
        load.complete();
        await calm();
        await check(six, audible: 'song-1');
      },
    );

    test('V3a first tap still resolving, second fails', () async {
      await start();
      final slow = gate.hold('song-4');
      gate.fails.add('song-5');
      await handler.playFromIndex(4);
      await gate.entries['song-4']!.future;
      await handler.playFromIndex(5);
      slow.complete();
      await calm();
      await check(six, audible: 'song-0');
    });

    test('V3b first tap in its native load, second fails', () async {
      await start();
      gate.fails.add('song-5');
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      await handler.playFromIndex(4);
      await entered.future;
      await handler.playFromIndex(5);
      load.complete();
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V3c T4: first tap fails, second during its restore fails', () async {
      await start();
      active().failLoadSongId = 'song-4';
      final slow = gate.hold('song-0');
      gate.fails.add('song-5');
      await handler.playFromIndex(4);
      await gate.entries['song-0']!.future;
      await handler.playFromIndex(5);
      slow.complete();
      await calm();
      await check(six, audible: 'song-0');
    });

    test('V4 shuffled queue', () async {
      const order = [
        'song-3',
        'song-0',
        'song-5',
        'song-1',
        'song-4',
        'song-2',
      ];
      await start(ids: order, originalOrder: six);
      final release = await landAndHoldFill(4, 'song-1');
      gate.fails.add('song-0');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(order, audible: 'song-4');
    });

    test('V5 the same song twice', () async {
      const ids = ['song-0', 'song-4', 'song-2', 'song-3', 'song-4', 'song-5'];
      await start(ids: ids);
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-2');
      await handler.playFromIndex(2);
      release.complete();
      await calm();
      await check(ids, audible: 'song-4');
      expect(handler.snapshot.currentIndex, 4);
    });

    test('V7 the rest of the queue still plays after the failure', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await handler.skipToNext();
      await calm();
      expect(handler.snapshot.currentSongId, 'song-5');
      for (final id in ['song-4', 'song-3']) {
        await handler.skipToPrevious();
        await calm();
        expect(handler.snapshot.currentSongId, id);
      }
    });

    test('V8 short queue, normal window: Play, then a failing tap', () async {
      await start(paused: false, window: const NavisQueueWindow());
      final release = gate.hold('song-3');
      unawaited(
        handler
            .replaceQueue(six, startIndex: 4, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-3']!.future;
      await pumpEventQueue();
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V9 a failing NEW queue during the fill', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      unawaited(
        handler
            .replaceQueue(['song-1'], expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      release.complete();
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V10 control: the second tap loads', () async {
      await start(window: const NavisQueueWindow());
      final release = gate.hold('song-3');
      unawaited(
        handler
            .replaceQueue(six, startIndex: 4, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-3']!.future;
      await pumpEventQueue();
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-1');
    });

    test('V11 the player advanced during the fill', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      active().moveTo(1);
      await pumpEventQueue();
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-5', loads: loads);
    });

    test(
      'V12 a hole: only the first batch before the song was added',
      () async {
        final ids = [for (var i = 0; i < 20; i++) 'song-$i'];
        await start(
          ids: ids,
          count: 20,
          paused: false,
          window: const NavisQueueWindow(),
        );
        final release = gate.hold('song-9');
        unawaited(
          handler
              .replaceQueue(ids, startIndex: 15, expandMatchFlows: false)
              .catchError((Object _) {}),
        );
        await gate.entries['song-9']!.future;
        await pumpEventQueue();
        final loads = active().sourceLoads;
        gate.fails.add('song-2');
        await handler.playFromIndex(2);
        release.complete();
        await calm();
        await check(ids, audible: 'song-15', loads: loads);
      },
    );

    test(
      'V13 a remote selection that cannot be saved during the fill',
      () async {
        await start();
        final release = await landAndHoldFill(4, 'song-3');
        final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
        final attempt = handler.beginPlaybackSelection(
          'song-1',
          isExternal: true,
          song: song,
        );
        handler.notePlaybackSelectionStage(
          attempt,
          'provisionalPersistenceFailed',
        );
        release.complete();
        await calm();
        await check(six, audible: 'song-4');
      },
    );

    test('V14 crossfade on: V1', () async {
      await start(crossfade: true, paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-4', loads: loads);
    });

    test('V16 new queue resolving, then a failing tap', () async {
      await start();
      final other = six.reversed.toList();
      final slow = gate.hold('song-3');
      unawaited(
        handler
            .replaceQueue(other, startIndex: 2, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-3']!.future;
      gate.fails.add('song-5');
      await handler.playFromIndex(0);
      slow.complete();
      await calm();
      await check(six, audible: 'song-0');
    });

    test('V17 Stop during the fill (nothing fails)', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      await handler.stop();
      release.complete();
      await calm();
      await check(six, audible: 'song-4', loads: loads);
      expect(active().isPlaying, isFalse);
    });

    test('a station started during the fill stays', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      final radio = handler.playRadioStream(
        stationId: 'fixture',
        stationName: 'Fixture',
        streamUrl: 'https://radio.example.invalid/live',
      );
      release.complete();
      await radio;
      await calm();
      gate.fails.add('song-1');
      await expectLater(
        handler.replaceQueue(['song-1'], expandMatchFlows: false),
        throwsA(anything),
      );
      await calm();
      expect(handler.snapshot.queueSongIds, isEmpty);
      expect(active().sourceIds, ['radio:fixture']);
    });

    for (final (retired, row) in [('song-2', 2), ('song-4', 4)]) {
      test('$retired gets a new id during the fill', () async {
        await start(count: 7);
        final release = await landAndHoldFill(4, 'song-3');
        await handler.applySongIdentityAliases({retired: 'song-6'});
        await db.songIdentityDao.remapSongIdentity(
          oldSongId: retired,
          canonicalSongId: 'song-6',
          matchReason: 'exactMetadata',
        );
        gate.fails.add('song-1');
        await handler.playFromIndex(1);
        release.complete();
        await calm();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await handler.debugFlushQueuePersistence();
        final expected = [...six]..[row] = 'song-6';
        expect(handler.snapshot.queueSongIds, expected);
        expect(await saved(), expected);
      });
    }

    for (final fails in [false, true]) {
      test('a third tap while a batch insert is held, fails=$fails', () async {
        await start();
        final player = active();
        final insert = player.insertGate = Completer<void>();
        final entered = player.insertEntered = Completer<void>();
        await handler.playFromIndex(4);
        await entered.future;
        final loads = player.sourceLoads;
        if (fails) gate.fails.addAll(['song-1', 'song-0']);
        await handler.playFromIndex(1);
        await handler.playFromIndex(0);
        insert.complete();
        await calm();
        // Failing: the held batch is listed, so the audible song is not
        // loaded again.
        await check(
          six,
          audible: fails ? 'song-4' : 'song-0',
          loads: fails ? loads : null,
        );
      });
    }

    test('the song returns at its position after a native failure', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      await handler.pause();
      active().simulatedPosition = const Duration(seconds: 42);
      active().failLoadSongId = 'song-1';
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-4');
      expect(active().position, const Duration(seconds: 42));
      expect(active().isPlaying, isFalse);
    });

    for (final advanced in [false, true]) {
      test('iOS, a preloaded next song, advanced=$advanced', () async {
        await start(ios: true, paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        final loads = active().sourceLoads;
        if (advanced) {
          active().moveTo(1);
          await pumpEventQueue();
        }
        gate.fails.add('song-1');
        await handler.playFromIndex(1);
        release.complete();
        await calm();
        await check(six, audible: advanced ? 'song-5' : 'song-4', loads: loads);
      });
    }

    test('iOS, a tap lands while the next song still resolves', () async {
      await start(ios: true);
      final next = gate.hold('song-5');
      await handler.playFromIndex(4);
      await gate.entries['song-5']!.future;
      // Phase 1 now waits for the next song.
      await pumpEventQueue();
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      next.complete();
      await calm();
      await check(six, audible: 'song-0');
    });

    for (final previous in [false, true]) {
      test('a failing skip during the fill, previous=$previous', () async {
        await start();
        await handler.setRepeatMode(AudioServiceRepeatMode.all);
        final release = await landAndHoldFill(4, 'song-3');
        final loads = active().sourceLoads;
        gate.fails.add(previous ? 'song-3' : 'song-5');
        previous ? await handler.skipToPrevious() : await handler.skipToNext();
        release.complete();
        await calm();
        // Previous goes on past it, as it does once the fill has left it out.
        await check(
          six,
          audible: previous ? 'song-2' : 'song-5',
          loads: previous ? null : loads,
        );
      });
    }

    for (final (row, window) in [
      (1, smallWindow),
      (5, smallWindow),
      (1, const NavisQueueWindow()),
      (5, const NavisQueueWindow()),
    ]) {
      test('a new queue at $row whose fill hangs keeps every song, '
          'behind=${window.behind}', () async {
        await start(window: window, timeouts: short);
        active().hang.add(row == 1 ? 'addAudioSources' : 'insertAudioSources');
        await handler
            .replaceQueue(six, startIndex: row, expandMatchFlows: false)
            .catchError((Object _) {});
        await idle();
        await check(six, audible: 'song-$row');
      });
    }

    test('a saved queue whose startup fill hangs keeps every song', () async {
      final ids = [for (var i = 0; i < 70; i++) 'song-$i'];
      await start(ids: ids, count: 70, window: const NavisQueueWindow());
      await handler.disposeHandler();
      final player = ControllableAudioPlayer()..hang.add('addAudioSources');
      final rebuilt = <ControllableAudioPlayer>[];
      final (again, _, _) = await createHandler(
        directory,
        70,
        sharedDatabase: db,
        initialPlayer: player,
        rebuiltPlayers: rebuilt,
        timeouts: const NavisPlaybackTimeouts(load: Duration(seconds: 2)),
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      await again.play();
      await pumpEventQueue();
      await until(() => rebuilt.isNotEmpty);
      await until(() => !again.snapshot.isLoading && again.debugQueueLaneIdle);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, ids);
    });

    test('Pause while a tapped song is saved keeps the queue', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
      handler.beginPlaybackSelection('song-1', isExternal: true, song: song);
      await handler.pause();
      release.complete();
      await calm();
      await check(six, audible: 'song-4', loads: loads);
      expect(active().isPlaying, isFalse);
    });

    test('a tap right after Stop keeps the queue', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      await handler.stop();
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-1');
    });

    test('V3d first tap resolving, second fails in the NATIVE load', () async {
      await start();
      final slow = gate.hold('song-4');
      active().failLoadSongId = 'song-5';
      await handler.playFromIndex(4);
      await gate.entries['song-4']!.future;
      await handler.playFromIndex(5);
      slow.complete();
      await calm();
      await check(six, audible: 'song-0');
    });

    test('V15 far tap on the second copy fails: old song returns', () async {
      const ids = ['song-0', 'song-1', 'song-2', 'song-3', 'song-1', 'song-5'];
      await start(ids: ids);
      active().failLoadSongId = 'song-1';
      await handler.playFromIndex(4);
      await calm();
      await check(ids, audible: 'song-0');
    });

    test('V16 native new queue resolving, then a failing tap in it', () async {
      await start();
      final other = six.reversed.toList();
      final slow = gate.hold('song-3');
      unawaited(
        handler
            .replaceQueue(other, startIndex: 2, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-3']!.future;
      active().failLoadSongId = 'song-5';
      await handler.playFromIndex(0);
      slow.complete();
      await calm();
      await expectFailedNewQueue(other);
    });

    test('the recovery fill of a long queue hangs', () async {
      await start(
        paused: false,
        window: const NavisQueueWindow(),
        timeouts: short,
      );
      await handler.playFromIndex(2);
      await calm();
      active()
        ..state = ProcessingState.buffering
        ..hang.add('addAudioSources');
      await handler.debugRecoverCurrentSong();
      await Future<void>.delayed(const Duration(seconds: 4));
      await idle();
      await check(six, audible: 'song-2');
    });

    for (final next in [
      ['song-1'],
      ['song-1', 'song-2', 'song-3'],
    ]) {
      for (final filling in [true, false]) {
        test(
          'a new queue of ${next.length} fails natively, filling=$filling',
          () async {
            await start(paused: false);
            Completer<void>? release;
            if (filling) release = await landAndHoldFill(4, 'song-3');
            active().failLoadSongId = 'song-1';
            unawaited(
              handler
                  .replaceQueue(next, expandMatchFlows: false)
                  .catchError((Object _) {}),
            );
            release?.complete();
            await idle();
            // A one-song queue gives the old one back (#1708).
            await (next.length == 1
                ? expectFailedNewQueue(six, row: filling ? 4 : 0)
                : expectFailedNewQueue(next));
          },
        );
      }
    }

    // Known limit (#1472 plan): a native fill call that hangs AND a tap that
    // then fails keep the queue, but the song restarts at 0:00.
    for (final advanced in [false, true]) {
      test('a hung fill, then a failing tap, advanced=$advanced', () async {
        await start(
          paused: false,
          window: const NavisQueueWindow(),
          timeouts: short,
        );
        active().hang.add('insertAudioSources');
        unawaited(
          handler
              .replaceQueue(six, startIndex: 4, expandMatchFlows: false)
              .catchError((Object _) {}),
        );
        await until(() => active().sourceIds.length == 2);
        await pumpEventQueue();
        if (advanced) {
          active().moveTo(1);
          await pumpEventQueue();
        }
        gate.fails.add('song-1');
        await handler.playFromIndex(1);
        await Future<void>.delayed(const Duration(seconds: 4));
        await idle();
        await check(six, audible: 'song-4');
        expect(active().isPlaying, isTrue);
      });
    }

    test('a restarted queue whose tap fails natively keeps its song', () async {
      await start(startIndex: 4, paused: false);
      await handler.pause();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      final (again, player, _) = await createHandler(
        directory,
        6,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      player.failLoadSongId = 'song-1';
      await again.playFromIndex(1);
      await until(() => !again.snapshot.isLoading && again.debugQueueLaneIdle);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, six);
      expect(again.snapshot.currentSongId, 'song-4');
    });

    for (final filling in [true, false]) {
      test('a tap superseded at its pause by a failing new queue, '
          'filling=$filling', () async {
        await start(paused: false);
        Completer<void>? release;
        if (filling) release = await landAndHoldFill(4, 'song-3');
        // A row the player does not hold, so the tap rebuilds.
        final row = filling ? 1 : 3;
        final player = active();
        gate.fails.add('song-5');
        final slow = gate.hold('song-$row');
        await handler.playFromIndex(row);
        release?.complete();
        await gate.entries['song-$row']!.future;
        var superseded = false;
        player.onPause = () {
          player.onPause = null;
          superseded = true;
          unawaited(
            handler
                .replaceQueue(['song-5'], expandMatchFlows: false)
                .catchError((Object _) {}),
          );
        };
        slow.complete();
        await idle();
        expect(superseded, isTrue);
        await check(six);
        expect(active().isPlaying, isTrue);
      });
    }

    test('a new queue in its native load, then a failing third', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final next = ['song-2', 'song-0', 'song-5'];
      unawaited(
        handler
            .replaceQueue(next, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      release.complete();
      await entered.future;
      gate.fails.add('song-1');
      unawaited(
        handler
            .replaceQueue(['song-1'], expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      load.complete();
      await idle();
      expect(handler.snapshot.queueSongIds, next);
    });

    for (final native in [true, false]) {
      test('a new queue that fails during a fill, native=$native: '
          '${native ? 'it stays listed' : 'the old one stays'}', () async {
        await start(paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        if (native) {
          active().failLoadSongId = 'song-1';
        } else {
          gate.fails.add('song-1');
        }
        unawaited(
          handler
              .replaceQueue(
                ['song-1', 'song-2', 'song-0'],
                expandMatchFlows: false,
                originalOrder: ['song-0', 'song-1', 'song-2'],
              )
              .catchError((Object _) {}),
        );
        release.complete();
        await idle();
        if (native) {
          await expectFailedNewQueue(
            ['song-1', 'song-2', 'song-0'],
            original: ['song-0', 'song-1', 'song-2'],
          );
          return;
        }
        await check(six, audible: 'song-4');
        expect(active().isPlaying, isTrue);
        expect(await saved(), six);
        expect((await db.playQueueDao.getQueueState())!.currentIndex, 4);
      });
    }

    // Amendment A: an explicit Play loads what a failed new queue listed.
    for (final remote in [false, true]) {
      test(
        'Play loads a failed new queue with an empty player, remote=$remote',
        () async {
          await start(ids: const [], remote: remote);
          final player = active()..failLoadSongId = 'song-2';
          await handler
              .replaceQueue(six, startIndex: 2, expandMatchFlows: false)
              .catchError((Object _) {});
          await idle();
          expect(player.sourceIds, isEmpty);
          expect(handler.snapshot.queueSongIds, six);
          expect(handler.snapshot.currentSongId, 'song-2');
          final loads = player.sourceLoads;
          await Future<void>.delayed(const Duration(milliseconds: 450));
          await calm();
          expect(player.sourceLoads, loads, reason: 'nothing restarts itself');
          player.failLoadSongId = null;
          unawaited(handler.play());
          await until(() => active().sourceIds.isNotEmpty);
          await idle();
          await check(six, audible: 'song-2');
          expect(active().isPlaying, isTrue);
        },
      );
    }

    test('a failed new queue whose Play fails again stays listed', () async {
      await start(startIndex: 2);
      await handler.clearQueue();
      active().failLoadSongId = 'song-5';
      await outcome(handler.replaceQueue(['song-5'], expandMatchFlows: false));
      await idle();
      await expectFailedNewQueue(['song-5'], play: false);
      await outcome(handler.play());
      await idle();
      await handler.pause();
      await expectFailedNewQueue(['song-5']);
    });

    // Amendment B: the timeout path keeps a queue that is already part filled.
    test('a later head batch hangs and the reload fails too', () async {
      final ids = [for (var i = 0; i < 20; i++) 'song-$i'];
      await start(
        ids: const [],
        count: 20,
        window: const NavisQueueWindow(),
        timeouts: short,
      );
      final release = gate.hold('song-9');
      unawaited(
        handler
            .replaceQueue(ids, startIndex: 19, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-9']!.future;
      await pumpEventQueue();
      expect(active().sourceIds.length, greaterThan(1));
      active().hang.add('insertAudioSources');
      // The reload after the timeout cannot prepare anything either.
      gate.fails.addAll(ids.where((id) => id != 'song-9'));
      release.complete();
      await until(() => !handler.snapshot.isLoading);
      await calm();
      expect(active().sourceIds, isEmpty);
      expect(handler.snapshot.queueSongIds, ids);
      expect(handler.snapshot.currentSongId, 'song-19');
      expect(handler.snapshot.currentIndex, 19);
      // A tap that fails afterwards loads the queue again on the same row.
      gate.fails
        ..clear()
        ..add('song-2');
      await handler.playFromIndex(2);
      await idle();
      await check(ids, audible: 'song-19');
    });

    Future<void> queueThatFails([String id = 'song-6']) async {
      gate.fails.add(id);
      unawaited(outcome(handler.replaceQueue([id], expandMatchFlows: false)));
      await pumpEventQueue();
    }

    Future<void> expectCleared() async {
      await calm();
      expect(handler.snapshot.queueSongIds, isEmpty, reason: 'logical queue');
      expect(active().sourceIds, isEmpty, reason: 'player');
      expect(await saved(), isEmpty, reason: 'saved queue');
    }

    // Each case holds one native call that writes the queue lists when it
    // returns, and leaves it on the lane.
    for (final writer in [
      'head fill batch',
      'tail fill batch',
      'tail release',
      'played songs release',
      'play next',
      'reorder into the window',
    ]) {
      test('Clear while a $writer is held stays cleared', () async {
        await start(
          count: 7,
          paused: false,
          startIndex: writer == 'played songs release' ? 4 : 0,
        );
        final player = active();
        final release = Completer<void>();
        final entered = Completer<void>();
        if (writer == 'tail fill batch' || writer == 'tail release') {
          player
            ..appendGate = release
            ..appendEntered = entered;
        } else {
          player
            ..insertGate = release
            ..insertEntered = entered;
        }
        final work = outcome(switch (writer) {
          'tail release' => Future<void>.sync(() => player.moveTo(1)),
          'played songs release' => handler.playFromIndex(2),
          'play next' => handler.playNext(['song-5'], expandMatchFlows: false),
          'reorder into the window' => handler.reorderQueue(4, 1),
          'head fill batch' => handler.replaceQueue(
            six,
            startIndex: 4,
            expandMatchFlows: false,
          ),
          _ => handler.replaceQueue(six, expandMatchFlows: false),
        });
        await entered.future;
        unawaited(outcome(handler.clearQueue()));
        await queueThatFails();
        release.complete();
        await expectCleared();
        // Discarded or done; never a RangeError on the emptied lists.
        expect(await work, isNot(isA<Error>()));
      });
    }

    test('Clear, then a new queue that fails natively, is saved', () async {
      await start(count: 7, paused: false);
      unawaited(outcome(handler.clearQueue()));
      active().failLoadSongId = 'song-6';
      await outcome(
        handler.replaceQueue(['song-6', 'song-2'], expandMatchFlows: false),
      );
      await idle();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(await saved(), handler.snapshot.queueSongIds);
    });

    for (final (writer, held) in [
      ('played songs release', 'song-2'),
      ('play next', 'song-5'),
      ('reorder into the window', 'song-4'),
    ]) {
      test('Clear while a $writer resolves stays cleared', () async {
        await start(
          count: 7,
          paused: false,
          startIndex: writer == 'played songs release' ? 4 : 0,
        );
        final release = gate.hold(held);
        unawaited(
          outcome(switch (writer) {
            'played songs release' => handler.playFromIndex(2),
            'play next' => handler.playNext([
              'song-5',
            ], expandMatchFlows: false),
            _ => handler.reorderQueue(4, 1),
          }),
        );
        await gate.entries[held]!.future;
        unawaited(outcome(handler.clearQueue()));
        await queueThatFails();
        release.complete();
        await expectCleared();
      });
    }

    for (final then in ['Stop', 'a failed save']) {
      test('a new id during a fill, then $then', () async {
        await start(count: 7, paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        await handler.applySongIdentityAliases({'song-2': 'song-6'});
        await db.songIdentityDao.remapSongIdentity(
          oldSongId: 'song-2',
          canonicalSongId: 'song-6',
          matchReason: 'exactMetadata',
        );
        if (then == 'Stop') {
          await handler.stop();
        } else {
          final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
          final attempt = handler.beginPlaybackSelection(
            'song-1',
            isExternal: true,
            song: song,
          );
          handler.notePlaybackSelectionStage(
            attempt,
            'provisionalPersistenceFailed',
          );
        }
        release.complete();
        await idle();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await calm();
        await handler.debugFlushQueuePersistence();
        final expected = [...six]..[2] = 'song-6';
        expect(handler.snapshot.queueSongIds, expected);
        expect(await saved(), expected);
      });
    }

    for (final url in ['not a url', 'https://radio.example.invalid/live']) {
      test('Clear, then a station that fails: $url', () async {
        await start(count: 7, paused: false);
        unawaited(outcome(handler.clearQueue()));
        active().failLoadSongId = 'radio:f';
        await outcome(
          handler.playRadioStream(
            stationId: 'f',
            stationName: 'F',
            streamUrl: url,
          ),
        );
        await idle();
        expect(handler.snapshot.queueSongIds, isEmpty);
        expect(active().sourceIds, isNot(contains('song-0')));
        expect(await saved(), isEmpty);
      });
    }

    test(
      'a tap on a listed queue with an empty player keeps the row',
      () async {
        await start(count: 7, ids: const []);
        active().failLoadSongId = 'song-0';
        await outcome(handler.replaceQueue(six, expandMatchFlows: false));
        await idle();
        expect(active().sourceIds, isEmpty);
        active().failLoadSongId = 'song-2';
        await outcome(handler.playFromIndex(2));
        await idle();
        expect(handler.snapshot.queueSongIds, six);
        expect(handler.snapshot.currentSongId, 'song-0');
      },
    );

    test('Clear while a held fill batch then fails stays cleared', () async {
      await start(count: 7, paused: false);
      final player = active()..failAppendSongId = 'song-1';
      final warnings = <String>[];
      AppLogger.debugWarningSink = warnings.add;
      addTearDown(() => AppLogger.debugWarningSink = null);
      final release = player.appendGate = Completer<void>();
      final entered = player.appendEntered = Completer<void>();
      final work = outcome(handler.replaceQueue(six, expandMatchFlows: false));
      await entered.future;
      unawaited(outcome(handler.clearQueue()));
      await queueThatFails();
      release.complete();
      await expectCleared();
      expect(await work, isNot(isA<Error>()));
      // Dropped with the queue, not handled as a batch that could not load.
      expect(warnings, everyElement(isNot(contains('skipping the batch'))));
    });

    for (final head in [true, false]) {
      test(
        'Clear, then a station, while a batch is held, head=$head',
        () async {
          await start(count: 7, paused: false);
          final player = active();
          final release = Completer<void>();
          final entered = Completer<void>();
          if (head) {
            player
              ..insertGate = release
              ..insertEntered = entered;
          } else {
            player
              ..appendGate = release
              ..appendEntered = entered;
          }
          final work = outcome(
            handler.replaceQueue(
              six,
              startIndex: head ? 4 : 0,
              expandMatchFlows: false,
            ),
          );
          await entered.future;
          unawaited(outcome(handler.clearQueue()));
          final radio = handler.playRadioStream(
            stationId: 'fixture',
            stationName: 'Fixture',
            streamUrl: 'https://radio.example.invalid/live',
          );
          release.complete();
          await radio;
          await calm();
          expect(await work, isNot(isA<Error>()));
          expect(handler.snapshot.queueSongIds, isEmpty);
          expect(active().sourceIds, ['radio:fixture']);
          expect(await saved(), isEmpty);
        },
      );
    }

    test('Clear while a new queue loads natively, which then fails', () async {
      await start(count: 7, paused: false);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      player.blockedLoadError = StateError('load failed');
      unawaited(
        outcome(
          handler.replaceQueue(['song-1', 'song-2'], expandMatchFlows: false),
        ),
      );
      await entered.future;
      unawaited(outcome(handler.clearQueue()));
      await queueThatFails();
      load.complete();
      await expectCleared();
    });

    for (final how in ['a failing new queue', 'a failing save']) {
      test('Clear during the fill, then $how', () async {
        await start(count: 7, paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        unawaited(outcome(handler.clearQueue()));
        await pumpEventQueue();
        if (how == 'a failing new queue') {
          await queueThatFails();
        } else {
          final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
          final attempt = handler.beginPlaybackSelection(
            'song-1',
            isExternal: true,
            song: song,
          );
          handler.notePlaybackSelectionStage(
            attempt,
            'provisionalPersistenceFailed',
          );
        }
        release.complete();
        await expectCleared();
      });
    }

    test('Clear without a fill, then a failing new queue', () async {
      await start(count: 7, paused: false);
      unawaited(outcome(handler.clearQueue()));
      await queueThatFails();
      await expectCleared();
    });

    test('Clear, a new queue still resolving, then Stop', () async {
      await start(count: 7, paused: false);
      unawaited(outcome(handler.clearQueue()));
      final release = gate.hold('song-6');
      unawaited(
        outcome(handler.replaceQueue(['song-6'], expandMatchFlows: false)),
      );
      await pumpEventQueue();
      await handler.stop();
      release.complete();
      await expectCleared();
    });

    test('Clear, a failing new queue, and a song added meanwhile', () async {
      await start(count: 7, paused: false);
      unawaited(outcome(handler.clearQueue()));
      final release = gate.hold('song-6');
      await queueThatFails();
      await gate.entries['song-6']!.future;
      final added = outcome(
        handler.addToQueue(['song-2'], expandMatchFlows: false),
      );
      release.complete();
      await added;
      await calm();
      await handler.debugFlushQueuePersistence();
      expect(handler.snapshot.queueSongIds, ['song-2']);
      expect(active().sourceIds, everyElement('song-2'));
      expect(await saved(), ['song-2']);
    });

    test('Clear, then a new queue that starts', () async {
      await start(count: 7, paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      unawaited(outcome(handler.clearQueue()));
      final next = handler.replaceQueue([
        'song-1',
        'song-2',
      ], expandMatchFlows: false);
      release.complete();
      await next;
      await calm();
      await check(['song-1', 'song-2'], audible: 'song-1');
      expect(await saved(), ['song-1', 'song-2']);
    });

    for (final edit in ['add', 'remove', 'none']) {
      test(
        'a tapped song is being saved during the fill, edit=$edit',
        () async {
          await start(count: 7, paused: false);
          final release = await landAndHoldFill(4, 'song-3');
          final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
          final attempt = handler.beginPlaybackSelection(
            'song-1',
            isExternal: true,
            song: song,
          );
          release.complete();
          await calm();
          if (edit == 'add') {
            await handler.addToQueue(['song-6'], expandMatchFlows: false);
          } else if (edit == 'remove') {
            await handler.removeAt(0);
          }
          await handler.seek(const Duration(seconds: 5));
          await calm();
          expect(active().position, Duration.zero, reason: 'seek not ignored');
          final expected = switch (edit) {
            'add' => [...six, 'song-6'],
            'remove' => six.sublist(1),
            _ => six,
          };
          final row = expected.indexOf('song-4');
          await handler.debugFlushQueuePersistence();
          expect(await saved(), expected);
          expect((await db.playQueueDao.getQueueState())!.currentIndex, row);
          handler.notePlaybackSelectionStage(
            attempt,
            'provisionalPersistenceFailed',
          );
          await calm();
          await check(expected, audible: 'song-4');
          expect(handler.snapshot.currentIndex, row);
        },
      );
    }

    for (final then in ['tap0', 'next', 'stop']) {
      test(
        'a tapped song is being saved during the fill, then $then',
        () async {
          await start(paused: false);
          final release = await landAndHoldFill(4, 'song-3');
          final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
          handler.beginPlaybackSelection(
            'song-1',
            isExternal: true,
            song: song,
          );
          switch (then) {
            case 'tap0':
              await handler.playFromIndex(0);
            case 'next':
              await handler.skipToNext();
            default:
              await handler.stop();
          }
          release.complete();
          await idle();
          await check(
            six,
            audible: switch (then) {
              'tap0' => 'song-0',
              'next' => 'song-5',
              _ => 'song-4',
            },
          );
        },
      );
    }

    test('Stop during a new queue native load, then a restart', () async {
      await start(count: 7, paused: false);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      const next = ['song-2', 'song-0', 'song-5'];
      unawaited(
        outcome(
          handler.replaceQueue(next, startIndex: 1, expandMatchFlows: false),
        ),
      );
      await entered.future;
      await handler.stop();
      load.complete();
      await idle();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(handler.snapshot.queueSongIds, next);
      expect(await saved(), next);
      await handler.disposeHandler();
      final (again, _, _) = await createHandler(
        directory,
        7,
        sharedDatabase: db,
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, next);
      expect(again.snapshot.currentSongId, 'song-0');
    });

    for (final play in [true, false]) {
      test('Stop during the native load of a tap, play=$play', () async {
        await start(paused: false);
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        await handler.playFromIndex(4);
        await entered.future;
        await handler.stop();
        if (play) unawaited(handler.play());
        load.complete();
        await idle();
        expect(handler.snapshot.queueSongIds, six);
        expect(active().isPlaying, play);
      });
    }

    test(
      'retain current during a one-song native load ends the load',
      () async {
        await start(paused: false);
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        unawaited(
          outcome(handler.replaceQueue(['song-2'], expandMatchFlows: false)),
        );
        await entered.future;
        final retain = handler.retainCurrentSongAsQueue('song-2');
        load.complete();
        await retain;
        await calm();
        expect(handler.snapshot.queueSongIds, ['song-2']);
        expect(handler.snapshot.isLoading, isFalse);
      },
    );

    // Same Vibes and Instant Mix retain the song of a one-song queue they
    // have just started: it must not be reloaded, sought or paused.
    for (final when in [
      'playing',
      'native load',
      'resolve',
      'resolve, listed',
    ]) {
      test('retain current of a one-song queue, $when', () async {
        await start(
          ids: when == 'resolve'
              ? ['song-0', 'song-1']
              : when == 'resolve, listed'
              ? six
              : ['song-2'],
          paused: false,
        );
        final player = active();
        var pauses = 0;
        final loads = player.sourceLoads;
        final seeks = player.seekCalls;
        Future<Object?>? started;
        Completer<void>? release;
        if (when == 'native load') {
          // Another one-song queue, so that its load is what is held.
          release = player.loadGate = Completer<void>();
          final entered = player.loadEntered = Completer<void>();
          started = outcome(
            handler.replaceQueue(['song-3'], expandMatchFlows: false),
          );
          await entered.future;
        } else if (when.startsWith('resolve')) {
          release = gate.hold('song-3');
          started = outcome(
            handler.replaceQueue(['song-3'], expandMatchFlows: false),
          );
          await gate.entries['song-3']!.future;
        }
        final song = when == 'playing' ? 'song-2' : 'song-3';
        player.onPause = () => pauses++;
        final retain = handler.retainCurrentSongAsQueue(song);
        release?.complete();
        await retain;
        await started;
        await idle();
        await check([song], audible: song);
        expect(await saved(), [song]);
        expect(player.isPlaying, isTrue);
        expect(player.seekCalls, seeks, reason: 'seek');
        expect(
          player.sourceLoads,
          when == 'playing' ? loads : loads + 1,
          reason: 'loads',
        );
        if (!when.startsWith('resolve')) expect(pauses, 0);
      });
    }

    for (final then in ['pause', 'load fails']) {
      test('retain current during a one-song native load, $then', () async {
        await start(paused: false);
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        final started = outcome(
          handler.replaceQueue(['song-2'], expandMatchFlows: false),
        );
        await entered.future;
        final retain = outcome(handler.retainCurrentSongAsQueue('song-2'));
        if (then == 'pause') {
          unawaited(handler.pause());
          load.complete();
        } else {
          load.completeError(StateError('load failed'));
        }
        final error = await retain;
        await started;
        await idle();
        // A failed start gives the old queue back: nothing of it is cut.
        if (then == 'load fails') {
          expect(error, isA<StateError>());
          await expectFailedNewQueue(six);
          return;
        }
        expect(error, isNull);
        expect(handler.snapshot.queueSongIds, ['song-2']);
        expect(await saved(), ['song-2']);
        expectNativeMirrorsQueue(handler, active());
        expect(active().isPlaying, isFalse);
      });
    }

    test('retain waits for a one-song load that gets a song added', () async {
      await start(paused: false);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final started = outcome(
        handler.replaceQueue(['song-2'], expandMatchFlows: false),
      );
      await entered.future;
      final added = outcome(
        handler.addToQueue(['song-3'], expandMatchFlows: false),
      );
      final retain = outcome(handler.retainCurrentSongAsQueue('song-2'));
      load.complete();
      expect(await retain, isNull);
      await added;
      await started;
      await idle();
      expect(handler.snapshot.queueSongIds, ['song-2']);
      expectNativeMirrorsQueue(handler, active());
    });

    test(
      'retain fails when its song cannot be resolved and the old queue starts '
      'with it',
      () async {
        await start(paused: false);
        final release = gate.hold('song-0');
        final started = outcome(
          handler.replaceQueue(['song-0'], expandMatchFlows: false),
        );
        await gate.entries['song-0']!.future;
        final retain = outcome(handler.retainCurrentSongAsQueue('song-0'));
        gate.fails.add('song-0');
        release.complete();
        expect(await retain, isStateError);
        await started;
        await idle();
        expect(handler.snapshot.queueSongIds, six);
        expect(await saved(), six);
      },
    );

    test('retain current during a one-song load takes the mix mode', () async {
      await start(paused: false);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final started = outcome(
        handler.replaceQueue(
          ['song-2'],
          originalOrder: ['song-2'],
          expandMatchFlows: false,
        ),
      );
      await entered.future;
      final retain = handler.retainCurrentSongAsQueue('song-2');
      load.complete();
      await retain;
      await started;
      await idle();
      expect(
        handler.playbackState.value.shuffleMode,
        AudioServiceShuffleMode.none,
      );
    });

    test('retain current during the fill ends the load', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final retain = handler.retainCurrentSongAsQueue('song-4');
      release.complete();
      await retain;
      await calm();
      expect(handler.snapshot.isLoading, isFalse);
      await handler.addToQueue(['song-2'], expandMatchFlows: false);
      await calm();
      gate.fails.add('song-1');
      await outcome(handler.replaceQueue(['song-1'], expandMatchFlows: false));
      await idle();
      await check(['song-4', 'song-2'], audible: 'song-4');
    });

    for (final held in ['resolve', 'native insert']) {
      for (final then in ['continues', 'a failing new queue']) {
        test('a new id while a batch is at its $held, $then', () async {
          await start(
            count: 7,
            ids: const [],
            window: const NavisQueueWindow(),
          );
          final player = active();
          final release = held == 'resolve'
              ? gate.hold('song-3')
              : (player.insertGate = Completer<void>());
          final entered = held == 'resolve'
              ? gate.entries['song-3']!
              : (player.insertEntered = Completer<void>());
          unawaited(
            outcome(
              handler.replaceQueue(six, startIndex: 4, expandMatchFlows: false),
            ),
          );
          await entered.future;
          await handler.applySongIdentityAliases({'song-2': 'song-6'});
          await db.songIdentityDao.remapSongIdentity(
            oldSongId: 'song-2',
            canonicalSongId: 'song-6',
            matchReason: 'exactMetadata',
          );
          if (then != 'continues') await queueThatFails('song-5');
          release.complete();
          await idle();
          await handler.debugFlushQueuePersistence();
          final expected = [...six]..[2] = 'song-6';
          expect(handler.snapshot.queueSongIds, expected);
          expect(await saved(), expected);
        });
      }
    }

    test(
      'a failed one-song queue gives a failed new queue before it back',
      () async {
        await start(count: 7, ids: const []);
        active().failLoadSongId = 'song-2';
        await outcome(
          handler.replaceQueue(['song-2', 'song-3'], expandMatchFlows: false),
        );
        await idle();
        expect(active().sourceIds, isEmpty);
        active().failLoadSongId = 'song-1';
        await outcome(
          handler.replaceQueue(['song-1'], expandMatchFlows: false),
        );
        await idle();
        await expectFailedNewQueue(['song-2', 'song-3']);
      },
    );

    test('a song saved during a new queue load keeps its row', () async {
      await start(count: 7, paused: false, startIndex: 4);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      unawaited(
        outcome(
          handler.replaceQueue(
            ['song-2', 'song-3'],
            startIndex: 1,
            expandMatchFlows: false,
          ),
        ),
      );
      await entered.future;
      final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
      handler.beginPlaybackSelection('song-1', isExternal: true, song: song);
      await pumpEventQueue();
      expect(handler.snapshot.currentIndex, 1);
      load.complete();
    });

    test(
      'a song saved over an empty player keeps the queue position',
      () async {
        await start(count: 7, ids: const []);
        active().failLoadSongId = 'song-3';
        await outcome(
          handler.replaceQueue(
            ['song-2', 'song-3'],
            startIndex: 1,
            expandMatchFlows: false,
          ),
        );
        await idle();
        expect(active().sourceIds, isEmpty);
        final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
        handler.beginPlaybackSelection('song-1', isExternal: true, song: song);
        await pumpEventQueue();
        expect(handler.snapshot.currentIndex, 1);
      },
    );

    test(
      'a saved song that fails natively over a restored queue gives it back',
      () async {
        await start(startIndex: 4, paused: false);
        await handler.disposeHandler();
        final player = ControllableAudioPlayer();
        final (again, _, _) = await createHandler(
          directory,
          7,
          queueWindow: smallWindow,
          sharedDatabase: db,
          initialPlayer: player,
        );
        addTearDown(again.disposeHandler);
        await pumpEventQueue();
        expect(again.snapshot.currentSongId, 'song-4');
        final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
        again.beginPlaybackSelection('song-1', isExternal: true, song: song);
        player.failLoadSongId = 'song-1';
        await outcome(again.replaceQueue(['song-1'], expandMatchFlows: false));
        handler = again;
        await idle();
        await expectFailedNewQueue(six, row: 4);
      },
    );

    test(
      'a saved song that fails over a failed new queue gives that one back',
      () async {
        await start(count: 7, ids: const []);
        active().failLoadSongId = 'song-3';
        await outcome(
          handler.replaceQueue(
            ['song-2', 'song-3'],
            startIndex: 1,
            expandMatchFlows: false,
          ),
        );
        await idle();
        expect(active().sourceIds, isEmpty);
        final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
        handler.beginPlaybackSelection('song-1', isExternal: true, song: song);
        active().failLoadSongId = 'song-1';
        await outcome(
          handler.replaceQueue(['song-1'], expandMatchFlows: false),
        );
        await idle();
        await expectFailedNewQueue(['song-2', 'song-3'], row: 1);
      },
    );

    for (final url in ['mms://radio.example.invalid/live', 'not a url']) {
      test('a station with a bad URL during the fill: $url', () async {
        await start(paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        final radio = outcome(
          handler.playRadioStream(
            stationId: 'f',
            stationName: 'F',
            streamUrl: url,
          ),
        );
        release.complete();
        await radio;
        await idle();
        await check(six, audible: 'song-4');
      });
    }

    for (final station in [true, false]) {
      test('stopRadio during the fill, station=$station', () async {
        await start(paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        final radio = station
            ? outcome(
                handler.playRadioStream(
                  stationId: 'f',
                  stationName: 'F',
                  streamUrl: 'https://radio.example.invalid/live',
                ),
              )
            : Future<void>.value();
        final stop = handler.stopRadio();
        release.complete();
        await Future.wait([radio, stop]);
        await idle();
        expect(handler.snapshot.queueSongIds, six);
      });
    }

    for (final edit in ['remove', 'add']) {
      test('$edit during the fill, then two failing taps', () async {
        await start(count: 7, paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        final slow = gate.hold('song-1');
        gate.fails.addAll(['song-1', 'song-2']);
        final done = outcome(
          edit == 'remove'
              ? handler.removeAt(0)
              : handler.addToQueue(['song-6'], expandMatchFlows: false),
        );
        await handler.playFromIndex(1);
        release.complete();
        await gate.entries['song-1']!.future;
        await handler.playFromIndex(2);
        slow.complete();
        await idle();
        expect(await done, isNull);
        expect(
          handler.snapshot.queueSongIds,
          edit == 'remove' ? six.sublist(1) : [...six, 'song-6'],
        );
        expectNativeMirrorsQueue(handler, active());
      });
    }

    test('Stop, then a new queue that starts', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      await handler.stop();
      final next = handler.replaceQueue([
        'song-1',
        'song-2',
      ], expandMatchFlows: false);
      release.complete();
      await next;
      await idle();
      await check(['song-1', 'song-2'], audible: 'song-1');
    });

    test('a liked change of the start song during a tap fill', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      await handler.syncSongLikedState('song-4', liked: true);
      release.complete();
      await idle();
      await check(six, audible: 'song-4');
      expect(handler.snapshot.currentIndex, 4);
      await handler.skipToNext();
      await idle();
      await check(six, audible: 'song-5');
    });

    test('an interrupted short queue wraps, shuffles and goes back', () async {
      await start(count: 7);
      final release = await landAndHoldFill(4, 'song-3');
      await handler.stop();
      release.complete();
      await idle();
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      await handler.playFromIndex(5);
      await idle();
      await handler.skipToNext();
      await idle();
      await check(six, audible: 'song-0');
      await handler.playFromIndex(4);
      await idle();
      await handler.playFromIndex(handler.snapshot.currentIndex! - 1);
      await idle();
      await handler.skipToPrevious();
      await idle();
      await check(six, audible: 'song-2');
      await handler.setShuffleMode(AudioServiceShuffleMode.all);
      await calm();
      expect(handler.snapshot.queueSongIds, unorderedEquals(six));
      await handler.setShuffleMode(AudioServiceShuffleMode.none);
      await calm();
      await check(six, audible: 'song-2');
    });

    test(
      'a head batch whose index event is late keeps the current song',
      () async {
        directory = await Directory.systemTemp.createTemp('navis-i1472-');
        final player = _LateIndexPlayer()..lateInserts = true;
        (handler, _, db) = await createHandler(
          directory,
          20,
          initialPlayer: player,
          wrapResolver: (base) => gate = _HoldingGate(base),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await db.close();
          await directory.delete(recursive: true);
        });
        final ids = [for (var i = 0; i < 20; i++) 'song-$i'];
        final release = gate.hold('song-9');
        unawaited(
          outcome(
            handler.replaceQueue(ids, startIndex: 15, expandMatchFlows: false),
          ),
        );
        await gate.entries['song-9']!.future;
        await pumpEventQueue();
        final seen = <String?>[];
        final sub = handler.mediaItem.listen((item) => seen.add(item?.id));
        addTearDown(sub.cancel);
        release.complete();
        await calm();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await calm();
        expect(seen, isNot(contains(null)));
        expect(seen.last, 'song-15');
        expect(handler.snapshot.currentIndex, 15);
        expect(handler.snapshot.queueSongIds, ids);
      },
    );

    /// The listed queue and its row are on disk and survive a restart.
    Future<void> expectSaved(List<String> ids) async {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(handler.snapshot.queueSongIds, ids, reason: 'logical queue');
      expect(await saved(), ids, reason: 'saved queue');
      final current = handler.snapshot.currentSongId;
      expect(
        (await db.playQueueDao.getQueueState())!.currentIndex,
        handler.snapshot.currentIndex,
        reason: 'saved row',
      );
      final (again, _, _) = await createHandler(
        directory,
        12,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, ids, reason: 'after restart');
      expect(again.snapshot.currentSongId, current, reason: 'after restart');
    }

    Future<void> failSelection([String id = 'song-11']) async {
      final song = (await db.libraryDao.getSongsByIds([id])).single;
      final attempt = handler.beginPlaybackSelection(
        id,
        isExternal: true,
        song: song,
      );
      handler.notePlaybackSelectionStage(
        attempt,
        'provisionalPersistenceFailed',
      );
    }

    const before = ['song-9', 'song-10', 'song-11'];

    for (final (name, ios, startIndex, commands) in [
      ('Previous on row 0', false, 0, ['previous']),
      ('iOS Next onto the preloaded song', true, 4, ['next']),
      ('a tap on the loading row', false, 3, ['tap 3']),
      ('two quick commands', false, 0, ['next', 'previous']),
      ('two quick taps', false, 3, ['tap 3', 'tap 3']),
      ('a failing far tap', false, 0, ['fail 5']),
    ]) {
      test('a new queue is saved after $name during its load', () async {
        await start(ids: before, count: 12, ios: ios);
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        unawaited(
          outcome(
            handler.replaceQueue(
              six,
              startIndex: startIndex,
              expandMatchFlows: false,
            ),
          ),
        );
        await entered.future;
        final work = <Future<Object?>>[];
        for (final command in commands) {
          if (command == 'fail 5') gate.fails.add('song-5');
          work.add(
            outcome(switch (command) {
              'previous' => handler.skipToPrevious(),
              'next' => handler.skipToNext(),
              'tap 3' => handler.playFromIndex(3),
              _ => handler.playFromIndex(5),
            }),
          );
        }
        await pumpEventQueue();
        load.complete();
        await Future.wait(work);
        await idle();
        await expectSaved(six);
      });
    }

    test('a one-song queue is saved after Previous during its load', () async {
      await start(ids: before, count: 12);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      unawaited(
        outcome(handler.replaceQueue(['song-1'], expandMatchFlows: false)),
      );
      await entered.future;
      final previous = handler.skipToPrevious();
      await pumpEventQueue();
      load.complete();
      await previous;
      await idle();
      await expectSaved(['song-1']);
    });

    test('a skipped song and Next during the fill are saved', () async {
      await start(ids: before, count: 12, window: const NavisQueueWindow());
      final player = active();
      final release = player.insertGate = Completer<void>();
      final entered = player.insertEntered = Completer<void>();
      gate.fails.add('song-1');
      unawaited(
        outcome(
          handler.replaceQueue(six, startIndex: 4, expandMatchFlows: false),
        ),
      );
      await entered.future;
      final next = handler.skipToNext();
      await pumpEventQueue();
      release.complete();
      await next;
      await idle();
      await expectSaved([...six]..remove('song-1'));
    });

    for (final command in ['Stop', 'a failed save', 'a tap']) {
      test('$command at the loop-mode write leaves lists and player '
          'together', () async {
        // The new queue takes Repeat All, which a short one plays natively.
        await start(
          ids: ['song-9', 'song-10'],
          count: 12,
          keeps: true,
          startAgain: true,
        );
        final player = active() as _KeepingPlayer;
        final release = player.loopGate = Completer<void>();
        final entered = player.loopEntered = Completer<void>();
        final work = outcome(
          handler.replaceQueue(six, startIndex: 4, expandMatchFlows: false),
        );
        await entered.future;
        final titles = <String?>[];
        final other = switch (command) {
          'Stop' => outcome(handler.stop()),
          'a failed save' => failSelection(),
          _ => outcome(handler.playFromIndex(1)),
        };
        await pumpEventQueue();
        final sub = handler.mediaItem.listen((item) => titles.add(item?.id));
        addTearDown(sub.cancel);
        await pumpEventQueue();
        titles.clear();
        release.complete();
        await other;
        await work;
        await idle();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await calm();
        // The overtaken queue's start song does not come back as the title.
        if (command == 'a tap') expect(titles, isNot(contains('song-4')));
        expectNativeMirrorsQueue(handler, active());
        expect(
          active().sourceIds[active().index!],
          handler.snapshot.currentSongId,
        );
      });
    }

    test('a one-song queue still loops', () async {
      await start(count: 7, paused: false, startAgain: true);
      await handler.replaceQueue(['song-1'], expandMatchFlows: false);
      await idle();
      expect(active().appliedLoopMode, LoopMode.all);
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      expect(active().appliedLoopMode, LoopMode.one);
    });

    for (final then in ['Play', 'a tap']) {
      test('the loop mode a cancelled load left is synced by $then', () async {
        await start(
          ids: ['song-9', 'song-10'],
          count: 12,
          keeps: true,
          startAgain: true,
        );
        await calm();
        final player = active();
        expect(player.appliedLoopMode, LoopMode.all);
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        unawaited(
          outcome(
            handler.replaceQueue(six, startIndex: 5, expandMatchFlows: false),
          ),
        );
        await entered.future;
        await handler.stop();
        load.complete();
        await idle();
        if (then == 'Play') {
          await handler.play();
        } else {
          await handler.playFromIndex(5);
        }
        await idle();
        expect(active().appliedLoopMode, LoopMode.off);
      });
    }

    test('iOS, a failed first queue keeps lists and player together', () async {
      await start(ids: const [], count: 12, ios: true, keeps: true);
      active().failLoadSongId = 'song-0';
      await outcome(handler.replaceQueue(six, expandMatchFlows: false));
      await idle();
      expect(handler.snapshot.queueSongIds, six);
      expectNativeMirrorsQueue(handler, active());
      // The song loads now, and the rest is released after it in order.
      active()
        ..failLoadSongId = null
        ..state = ProcessingState.ready;
      await handler.play();
      await calm();
      active().moveTo(1);
      await calm();
      await check(six, audible: 'song-1');
    });

    test('a failed save during a new queue load saves the new queue', () async {
      await start(ids: before, count: 12);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final work = outcome(
        handler.replaceQueue(six, startIndex: 2, expandMatchFlows: false),
      );
      await entered.future;
      await failSelection();
      load.complete();
      await work;
      await idle();
      await expectSaved(six);
    });

    test('an edit just before a failed save is saved', () async {
      await start(count: 12);
      await handler.addToQueue(['song-7'], expandMatchFlows: false);
      await failSelection();
      await idle();
      await expectSaved([...six, 'song-7']);
    });

    for (final over in ['a station', 'an empty queue']) {
      test('a failed save over $over writes no queue', () async {
        await start(ids: over == 'a station' ? before : const [], count: 12);
        if (over == 'a station') {
          await handler.playRadioStream(
            stationId: 'fixture',
            stationName: 'Fixture',
            streamUrl: 'https://radio.example.invalid/live',
          );
          await calm();
        }
        final disk = await saved();
        final state = await db.playQueueDao.getQueueState();
        await failSelection();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await calm();
        expect(await saved(), disk);
        expect(await db.playQueueDao.getQueueState(), state);
      });
    }

    test('a failed save over a restored queue keeps its position', () async {
      await start(startIndex: 4);
      await handler.seek(const Duration(seconds: 75));
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      await handler.disposeHandler();
      final (again, _, _) = await createHandler(
        directory,
        7,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      handler = again;
      final stored = (await db.playQueueDao.getQueueState())!;
      expect(stored.positionMs, 75000);
      await failSelection('song-1');
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await pumpEventQueue();
      final state = (await db.playQueueDao.getQueueState())!;
      expect((state.currentIndex, state.positionMs), (4, 75000));
      expect(await saved(), six);
    });

    for (final command in ['a failing tap', 'a tap', 'Stop']) {
      test('$command while a batch is held that then fails drops '
          'nothing', () async {
        final twelve = [for (var i = 0; i < 12; i++) 'song-$i'];
        await start(ids: twelve, count: 12);
        final release = Completer<void>();
        final entered = Completer<void>();
        active()
          ..insertGate = release
          ..insertEntered = entered;
        await handler.playFromIndex(6);
        await entered.future;
        if (command == 'a failing tap') gate.fails.add('song-0');
        final other = outcome(
          command == 'Stop' ? handler.stop() : handler.playFromIndex(0),
        );
        await pumpEventQueue();
        release.completeError(StateError('batch failed'));
        await other;
        await idle();
        await expectSaved(twelve);
      });
    }

    /// Saves a paused queue at row 4, 1:15, and restarts on it, unplayed.
    Future<void> restartAtRow4({
      ControllableAudioPlayer? player,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      Future<void> Function()? beforeClose,
    }) async {
      await start(startIndex: 4);
      await handler.seek(const Duration(seconds: 75));
      await beforeClose?.call();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      await handler.disposeHandler();
      final (again, _, _) = await createHandler(
        directory,
        9,
        queueWindow: smallWindow,
        sharedDatabase: db,
        initialPlayer: player,
        timeouts: timeouts,
        rebuiltPlayers: <ControllableAudioPlayer>[],
        wrapResolver: (base) => gate = _HoldingGate(base),
      );
      addTearDown(again.disposeHandler);
      await pumpEventQueue();
      handler = again;
    }

    Future<void> expectPlace(List<String> ids) async {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      final state = (await db.playQueueDao.getQueueState())!;
      expect((state.currentIndex, state.positionMs), (4, 75000));
      expect(await saved(), ids);
    }

    for (final how in [
      'cannot be resolved',
      'fails natively',
      'follows a tapped song',
      'follows another that had not landed',
    ]) {
      test(
        'a new queue over a restored one that $how keeps its place',
        () async {
          await restartAtRow4();
          if (how == 'fails natively') {
            active().failLoadSongId = 'song-7';
          } else {
            gate.fails.add('song-7');
          }
          if (how == 'follows a tapped song') {
            handler.beginPlaybackSelection(
              'song-7',
              isExternal: true,
              song: await db.libraryDao.getSongById('song-7'),
            );
            await pumpEventQueue();
          }
          Completer<void>? first;
          Future<Object?>? superseded;
          if (how == 'follows another that had not landed') {
            first = gate.hold('song-8');
            superseded = outcome(
              handler.replaceQueue(['song-8'], expandMatchFlows: false),
            );
            await gate.entries['song-8']!.future;
          }
          final work = outcome(
            handler.replaceQueue(['song-7'], expandMatchFlows: false),
          );
          first?.complete();
          await work;
          await superseded;
          await idle();
          expect(handler.snapshot.queueSongIds, six);
          await expectPlace(six);
          active().failLoadSongId = null;
          await handler.play();
          await idle();
          expect(handler.snapshot.currentSongId, 'song-4');
          expect(active().sourceIds[active().index!], 'song-4');
          expect(active().position.inSeconds, 75);
        },
      );
    }

    for (final command in ['Stop', 'a tapped song and Pause']) {
      test('$command while a new queue resolves over a restored one keeps '
          'its place', () async {
        await restartAtRow4();
        final release = gate.hold('song-7');
        final work = outcome(
          handler.replaceQueue(['song-7'], expandMatchFlows: false),
        );
        await gate.entries['song-7']!.future;
        if (command == 'Stop') {
          await handler.stop();
        } else {
          handler.beginPlaybackSelection(
            'song-8',
            isExternal: true,
            song: await db.libraryDao.getSongById('song-8'),
          );
          await handler.pause();
        }
        release.complete();
        await work;
        await idle();
        await expectPlace(six);
      });
    }

    test('an empty replacement over a restored queue clears it', () async {
      await restartAtRow4();
      await outcome(handler.replaceQueue([], expandMatchFlows: false));
      await idle();
      await expectCleared();
      expect(handler.snapshot.position, Duration.zero);
      expect(handler.playbackState.value.updatePosition, Duration.zero);
      await handler.addToQueue(['song-1'], expandMatchFlows: false);
      await handler.play();
      await idle();
      expect(active().position, Duration.zero);
    });

    for (final keeps in [false, true]) {
      test('a restored queue a failed one-song queue gives back stays while '
          'nothing loads, keeps=$keeps', () async {
        final _Dies player = keeps ? _DeadKeepingPlayer() : _DeadPlayer();
        await restartAtRow4(player: player);
        player.dead = true;
        await outcome(
          handler.replaceQueue(['song-7'], expandMatchFlows: false),
        );
        await idle();
        await expectPlace(six);
        await outcome(handler.play());
        await idle();
        expect(handler.snapshot.queueSongIds, six);
        await expectPlace(six);
        player.dead = false;
        await handler.pause();
        await handler.play();
        await idle();
        expect(handler.snapshot.currentSongId, 'song-4');
        expect(active().position.inSeconds, 75);
      });
    }

    test(
      'Clear while a new queue resolves over a restored one clears',
      () async {
        await restartAtRow4();
        final release = gate.hold('song-7');
        final work = outcome(
          handler.replaceQueue(['song-7'], expandMatchFlows: false),
        );
        await gate.entries['song-7']!.future;
        final clear = outcome(handler.clearQueue());
        release.complete();
        await clear;
        await work;
        await idle();
        await expectCleared();
      },
    );

    for (final previous in [false, true]) {
      test('Pause while a tapped song is saved during a new queue load saves '
          'the new queue, Previous first=$previous', () async {
        await start(ids: before, count: 12);
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        final work = outcome(
          handler.replaceQueue(six, startIndex: 2, expandMatchFlows: false),
        );
        await entered.future;
        Future<Object?>? skip;
        if (previous) {
          skip = outcome(handler.skipToPrevious());
          await pumpEventQueue();
        }
        handler.beginPlaybackSelection(
          'song-7',
          isExternal: true,
          song: await db.libraryDao.getSongById('song-7'),
        );
        await handler.pause();
        load.complete();
        await work;
        await skip;
        await idle();
        await expectSaved(six);
      });
    }

    test('a failing tap during a new queue load saves the new queue', () async {
      await start(ids: before, count: 12);
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final work = outcome(handler.replaceQueue(six, expandMatchFlows: false));
      await entered.future;
      player.rejectNextSeek = true;
      final tap = outcome(handler.playFromIndex(0));
      await pumpEventQueue();
      load.complete();
      await tap;
      await work;
      await idle();
      await expectSaved(six);
    });

    test('Play after a superseded hung load loads the listed queue', () async {
      await start(
        ids: before,
        count: 12,
        timeouts: const NavisPlaybackTimeouts(
          load: Duration(milliseconds: 200),
          reset: Duration(milliseconds: 200),
          control: Duration(milliseconds: 200),
        ),
      );
      final player = active();
      player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      unawaited(
        outcome(
          handler.replaceQueue(six, startIndex: 3, expandMatchFlows: false),
        ),
      );
      await entered.future;
      await handler.stop();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await idle();
      expect(active().sourceIds, isEmpty);
      await handler.play();
      await idle();
      await check(six, audible: 'song-3');
      expect(active().isPlaying, isTrue);
    });

    for (final during in ['an output switch', 'a timeout reload']) {
      test('Play while $during resolves keeps the position', () async {
        await start(count: 7, startIndex: 4, timeouts: short);
        active().simulatedPosition = const Duration(seconds: 5);
        final release = gate.hold('song-4');
        final Future<Object?> work;
        if (during == 'an output switch') {
          work = outcome(handler.switchOutput(ControllableAudioPlayer.new));
        } else {
          active().hang.add('addAudioSources');
          work = outcome(handler.addToQueue(['song-6']));
        }
        await gate.entries['song-4']!.future;
        await pumpEventQueue();
        final play = outcome(handler.play());
        await pumpEventQueue();
        release.complete();
        await work;
        await play;
        await idle();
        expect(handler.snapshot.currentSongId, 'song-4');
        expect(active().sourceIds[active().index!], 'song-4');
        // Not restarted from the top.
        expect(active().position.inSeconds, 5);
        expect(active().isPlaying, isTrue);
      });
    }

    test('Stop at the volume write of an empty player, then Play', () async {
      await start(count: 7, ids: const []);
      final player = active();
      final release = player.volumeGate = Completer<void>();
      final entered = player.volumeEntered = Completer<void>();
      final work = outcome(handler.replaceQueue(six, expandMatchFlows: false));
      await entered.future;
      final stop = handler.stop();
      release.complete();
      await stop;
      await work;
      await idle();
      expect(active().sourceIds, isEmpty);
      await handler.play();
      await idle();
      await check(six, audible: 'song-0');
    });

    test('iOS, a retried first load keeps the next song once', () async {
      await start(
        ids: const [],
        count: 12,
        ios: true,
        keeps: true,
        lockCached: true,
      );
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      player.blockedLoadError = StateError('native');
      final work = outcome(handler.replaceQueue(six, expandMatchFlows: false));
      await entered.future;
      load.complete();
      await work;
      await idle();
      // The first load took two songs and failed; the retry takes one, and
      // the next song is still released, once.
      expect(handler.snapshot.queueSongIds, six);
      expectNativeMirrorsQueue(handler, active());
    });

    test('Play during a load over an empty player loads it once', () async {
      await start(count: 7, ids: const []);
      final release = gate.hold('song-0');
      final work = outcome(handler.replaceQueue(six, expandMatchFlows: false));
      await gate.entries['song-0']!.future;
      final play = outcome(handler.play());
      await pumpEventQueue();
      release.complete();
      await work;
      await play;
      await idle();
      expect(active().sourceLoads, 1);
      await check(six, audible: 'song-0');
    });

    for (final via in ['a failed new queue', 'an output switch']) {
      test('Clear during the reload after $via, overtaken', () async {
        await start(count: 12, paused: false);
        // After a failed new queue, Play is what reloads it.
        final reloaded = via == 'a failed new queue' ? 'song-7' : 'song-1';
        if (via == 'a failed new queue') {
          await handler.clearQueue();
          active().failLoadSongId = 'song-7';
          await outcome(
            handler.replaceQueue(['song-7'], expandMatchFlows: false),
          );
          await idle();
          active().failLoadSongId = null;
        }
        final release = gate.hold(reloaded);
        if (via == 'a failed new queue') {
          unawaited(outcome(handler.play()));
        } else {
          unawaited(outcome(handler.switchOutput(ControllableAudioPlayer.new)));
        }
        await gate.entries[reloaded]!.future;
        unawaited(outcome(handler.clearQueue()));
        await failSelection();
        release.complete();
        await idle();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await calm();
        expect(handler.snapshot.queueSongIds, isEmpty, reason: 'lists');
        expect(handler.snapshot.currentSongId, isNull);
        expect(active().sourceIds, isEmpty, reason: 'player');
        expect(await saved(), isEmpty, reason: 'saved queue');
      });
    }

    test('retain current while the tapped song is only being saved', () async {
      await start(count: 7, paused: false);
      final song = (await db.libraryDao.getSongsByIds(['song-6'])).single;
      handler.beginPlaybackSelection('song-6', isExternal: true, song: song);
      expect(await outcome(handler.retainCurrentSongAsQueue('song-6')), isNull);
      await calm();
      expect(handler.snapshot.queueSongIds, ['song-6']);
    });

    test(
      'retain current of a resolving one-song queue that fails natively',
      () async {
        await start(paused: false);
        final release = gate.hold('song-3');
        final started = outcome(
          handler.replaceQueue(['song-3'], expandMatchFlows: false),
        );
        await gate.entries['song-3']!.future;
        final retain = outcome(handler.retainCurrentSongAsQueue('song-3'));
        active().failLoadSongId = 'song-3';
        release.complete();
        expect(await retain, isA<StateError>());
        await started;
        await idle();
        await expectFailedNewQueue(six);
      },
    );

    Future<void> shuffleAndRepeatOne() async {
      await handler.setShuffleMode(AudioServiceShuffleMode.all);
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
    }

    /// Shuffle, repeat and each saved song's unshuffled position.
    Future<String> savedModes() async {
      final state = (await db.playQueueDao.getQueueState())!;
      final entries = await db.playQueueDao.getQueueEntries();
      return '${state.shuffleMode.name} ${state.repeatMode.name} '
          '${[for (final e in entries) '${e.song.id}:${e.originalOrder}']}';
    }

    Future<void> settledSave() async {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
    }

    const newQueue = ['song-6', 'song-7'];

    for (final how in [
      'cannot be resolved',
      'fails natively',
      'is stopped',
      'follows a restored queue',
      'follows another that had not landed',
    ]) {
      test(
        'a failed new queue that $how '
        '${how == 'fails natively' ? 'keeps its own modes' : 'leaves shuffle, its order and repeat as they were'}',
        () async {
          if (how == 'follows a restored queue') {
            await restartAtRow4(beforeClose: shuffleAndRepeatOne);
          } else {
            await start(count: 9);
            await shuffleAndRepeatOne();
          }
          await settledSave();
          final before = await savedModes();
          expect(before, startsWith('all one'));
          if (how == 'is stopped') {
            final release = gate.hold('song-6');
            final work = outcome(
              handler.replaceQueue(newQueue, expandMatchFlows: false),
            );
            await gate.entries['song-6']!.future;
            await handler.stop();
            release.complete();
            await work;
          } else {
            if (how == 'fails natively') {
              active().failLoadSongId = 'song-6';
            } else {
              gate.fails.add('song-6');
            }
            Completer<void>? first;
            Future<Object?>? superseded;
            if (how == 'follows another that had not landed') {
              first = gate.hold('song-8');
              superseded = outcome(
                handler.replaceQueue(['song-8'], expandMatchFlows: false),
              );
              await gate.entries['song-8']!.future;
            }
            final work = outcome(
              handler.replaceQueue(newQueue, expandMatchFlows: false),
            );
            first?.complete();
            await superseded;
            await work;
          }
          await idle();
          await settledSave();
          if (how == 'fails natively') {
            await expectFailedNewQueue(newQueue);
            return;
          }
          expect(await savedModes(), before);
          final state = handler.playbackState.value;
          expect(state.shuffleMode, AudioServiceShuffleMode.all);
          expect(state.repeatMode, AudioServiceRepeatMode.one);
        },
      );
    }

    test(
      'repeat changed while a new queue resolves survives its failure',
      () async {
        await start(count: 9);
        final release = gate.hold('song-6');
        gate.fails.add('song-6');
        final work = outcome(
          handler.replaceQueue(newQueue, expandMatchFlows: false),
        );
        await gate.entries['song-6']!.future;
        await handler.setRepeatMode(AudioServiceRepeatMode.all);
        release.complete();
        await work;
        await idle();
        await settledSave();
        expect(
          handler.playbackState.value.repeatMode,
          AudioServiceRepeatMode.all,
        );
        expect((await savedModes()).split(' ')[1], 'all');
      },
    );

    for (final (how, command, expected) in [
      ('cannot be resolved', 'next', 'song-4'),
      ('cannot be resolved', 'previous', 'song-2'),
      ('is stopped', 'next', 'song-4'),
    ]) {
      test(
        '$command after a new queue that $how goes from the listed row',
        () async {
          await start(count: 9, startIndex: 3);
          if (how == 'is stopped') {
            final release = gate.hold('song-6');
            final work = outcome(
              handler.replaceQueue(newQueue, expandMatchFlows: false),
            );
            await gate.entries['song-6']!.future;
            await handler.stop();
            release.complete();
            await work;
          } else {
            gate.fails.add('song-6');
            await outcome(
              handler.replaceQueue(newQueue, expandMatchFlows: false),
            );
          }
          await idle();
          command == 'next'
              ? await handler.skipToNext()
              : await handler.skipToPrevious();
          await idle();
          expect(handler.snapshot.currentSongId, expected);
        },
      );
    }

    for (final how in [
      'the app closes',
      'the task is removed',
      'repeat changes',
    ]) {
      for (final restored in [true, false]) {
        test(
          '$how while a new queue resolves over a '
          '${restored ? 'restored' : 'playing'} queue keeps its row',
          () async {
            if (restored) {
              await restartAtRow4(beforeClose: shuffleAndRepeatOne);
            } else {
              await start(count: 9, startIndex: 4);
              await handler.seek(const Duration(seconds: 75));
              await shuffleAndRepeatOne();
            }
            await settledSave();
            final state = (await db.playQueueDao.getQueueState())!;
            final row = (state.currentIndex, state.positionMs);
            expect(row.$2, 75000);
            final before = await savedModes();
            final release = gate.hold('song-7');
            final work = outcome(
              handler.replaceQueue(
                newQueue,
                startIndex: 1,
                expandMatchFlows: false,
              ),
            );
            await gate.entries['song-7']!.future;
            switch (how) {
              case 'the app closes':
                await handler.disposeHandler();
              case 'the task is removed':
                await handler.onTaskRemoved();
              default:
                await handler.setRepeatMode(AudioServiceRepeatMode.all);
            }
            // What a killed process leaves on disk: nothing runs after this.
            final killed = (await db.playQueueDao.getQueueState())!;
            expect((killed.currentIndex, killed.positionMs), row);
            expect(
              await savedModes(),
              how == 'repeat changes'
                  ? before.replaceFirst('all one', 'all all')
                  : before,
            );
            release.complete();
            await work;
          },
        );
      }
    }

    test('retaining the current song while a new queue resolves keeps the '
        'mode the retain sets', () async {
      await start(count: 9);
      await shuffleAndRepeatOne();
      final current = handler.snapshot.currentSongId!;
      final release = gate.hold('song-6');
      final work = outcome(
        handler.replaceQueue(newQueue, expandMatchFlows: false),
      );
      await gate.entries['song-6']!.future;
      // A pause first: no retry of the tapped queue then cancels the retain.
      await handler.pause();
      final retain = outcome(handler.retainCurrentSongAsQueue(current));
      await pumpEventQueue();
      release.complete();
      expect(await retain, isNull);
      await work;
      await idle();
      await settledSave();
      expect(await savedModes(), 'off off [$current:null]');
    });

    for (final how in ['an edit, then a new queue', 'a new queue listed']) {
      test('closing after $how saves the queue that is listed', () async {
        await start(count: 9);
        Completer<void>? release;
        Future<Object?>? work;
        var listed = newQueue;
        if (how == 'a new queue listed') {
          release = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          work = outcome(
            handler.replaceQueue(newQueue, expandMatchFlows: false),
          );
          await entered.future;
        } else {
          await handler.removeAt(5);
          listed = handler.snapshot.queueSongIds;
          release = gate.hold('song-6');
          work = outcome(
            handler.replaceQueue(newQueue, expandMatchFlows: false),
          );
          await gate.entries['song-6']!.future;
        }
        await handler.disposeHandler();
        expect(await saved(), listed);
        release.complete();
        await work;
      });
    }

    test('closing gives up a new queue that is still resolving', () async {
      await start(count: 9);
      await shuffleAndRepeatOne();
      await settledSave();
      final before = await savedModes();
      final listed = handler.snapshot.queueSongIds;
      final release = gate.hold('song-6');
      final work = outcome(
        handler.replaceQueue(newQueue, expandMatchFlows: false),
      );
      await gate.entries['song-6']!.future;
      await handler.disposeHandler();
      release.complete();
      await work;
      await calm();
      // Landing later, it would list itself over what the close saved.
      expect(await saved(), listed);
      expect(await savedModes(), before);
    });

    test(
      'closing right after a new queue is asked for keeps the old modes',
      () async {
        await start(count: 9);
        await shuffleAndRepeatOne();
        await settledSave();
        final before = await savedModes();
        final work = outcome(
          handler.replaceQueue(newQueue, expandMatchFlows: false),
        );
        await handler.disposeHandler();
        await work;
        await calm();
        expect(await savedModes(), before);
      },
    );

    test('a new queue that times out over a restored one does not start at '
        'its place', () async {
      await restartAtRow4(timeouts: short);
      final never = active().loadGate = active().replacementLoadGate =
          Completer<void>();
      addTearDown(() {
        if (!never.isCompleted) never.complete();
      });
      await outcome(handler.replaceQueue(newQueue, expandMatchFlows: false));
      await idle();
      await settledSave();
      final state = (await db.playQueueDao.getQueueState())!;
      expect(state.positionMs, 0);
    });

    // #1472 plan 3: exactly one queue is listed; a queue that is coming is held
    // aside until it lists, and listing is final.
    group('one listed queue', () {
      const incoming = ['song-6', 'song-7'];
      const three = ['song-6', 'song-7', 'song-8'];

      String queued(
        int row,
        List<String> ids, {
        int ms = 0,
        String modes = 'off off',
        List<String>? original,
      }) =>
          '$row $ms $modes '
          '${[for (final id in ids) '$id:${original?.indexOf(id)}']}';

      Future<String> disk() async {
        final state = (await db.playQueueDao.getQueueState())!;
        return '${state.currentIndex} ${state.positionMs} ${await savedModes()}';
      }

      String memory(NavisAudioHandler of) {
        final snapshot = of.snapshot;
        final state = of.playbackState.value;
        final shuffle = state.shuffleMode == AudioServiceShuffleMode.all
            ? 'all'
            : 'off';
        final repeat = state.repeatMode == AudioServiceRepeatMode.none
            ? 'off'
            : state.repeatMode.name;
        return '${snapshot.currentIndex} ${snapshot.position.inMilliseconds} '
            '$shuffle $repeat ${snapshot.queueSongIds}';
      }

      String inMemory(
        int row,
        List<String> ids, {
        int ms = 0,
        String modes = 'off off',
      }) => '$row $ms $modes $ids';

      /// Loads ended, and a save they scheduled written.
      Future<void> settle() async {
        await idle();
        await handler.debugFlushQueuePersistence();
        await calm();
      }

      /// The listed queue: as saved, then in memory, the position last.
      Future<void> expectQueue(
        int row,
        List<String> ids, {
        int ms = 0,
        String modes = 'off off',
        List<String>? original,
      }) async {
        expect(
          await disk(),
          queued(row, ids, ms: ms, modes: modes, original: original),
          reason: 'saved queue',
        );
        String place(String text) => text.replaceFirst(RegExp(r' \d+'), '');
        expect(
          place(memory(handler)),
          place(inMemory(row, ids, ms: ms, modes: modes)),
          reason: 'in memory',
        );
        expect(
          handler.snapshot.position.inMilliseconds,
          ms,
          reason: 'in-memory position',
        );
      }

      /// A second start of the app on the same database, the first still alive
      /// (nothing more is flushed for it).
      Future<NavisAudioHandler> startAgainOnDisk() async {
        final (again, _, _) = await createHandler(
          directory,
          9,
          queueWindow: smallWindow,
          sharedDatabase: db,
          rebuiltPlayers: <ControllableAudioPlayer>[],
        );
        addTearDown(again.disposeHandler);
        await pumpEventQueue();
        return again;
      }

      Future<void> expectRestarts(
        int row,
        List<String> ids, {
        int ms = 0,
        String modes = 'off off',
      }) async {
        expect(
          memory(await startAgainOnDisk()),
          inMemory(row, ids, ms: ms, modes: modes),
          reason: 'after restart',
        );
      }

      /// The old queue of six at row 4 and 1:15, playing paused or restored.
      Future<({int row, List<String> ids, String modes})> oldQueue({
        required bool restored,
        bool shuffled = true,
        ControllableAudioPlayer? player,
        bool keeps = false,
      }) async {
        Future<void> modes() async {
          if (shuffled) {
            await handler.setShuffleMode(AudioServiceShuffleMode.all);
          }
          await handler.setRepeatMode(AudioServiceRepeatMode.one);
        }

        if (restored) {
          await restartAtRow4(beforeClose: modes, player: player);
        } else {
          await start(count: 9, startIndex: 4, keeps: keeps);
          await handler.seek(const Duration(seconds: 75));
          await modes();
        }
        await settle();
        return (
          row: handler.snapshot.currentIndex!,
          ids: handler.snapshot.queueSongIds,
          modes: shuffled ? 'all one' : 'off one',
        );
      }

      Future<void> expectOld(
        ({int row, List<String> ids, String modes}) old, {
        int? row,
        int ms = 75000,
      }) => expectQueue(
        row ?? old.row,
        old.ids,
        ms: ms,
        modes: old.modes,
        original: old.modes.startsWith('all') ? six : null,
      );

      /// Holds the next native load of a non-empty queue.
      ({Completer<void> release, Completer<void> entered}) holdLoad({
        StateError? error,
      }) {
        final release = Completer<void>();
        final entered = Completer<void>();
        active()
          ..gateNonEmptyLoadsOnly = true
          ..loadGate = release
          ..loadEntered = entered
          ..blockedLoadError = error;
        return (release: release, entered: entered);
      }

      for (final restored in [false, true]) {
        final over = 'over a ${restored ? 'restored' : 'playing'} queue';

        for (final command in ['Next', 'a row tap']) {
          test('F1 $command while a new queue resolves, its target fails, '
              '$over', () async {
            await oldQueue(restored: restored);
            final release = gate.hold('song-6');
            final work = outcome(
              handler.replaceQueue(three, expandMatchFlows: false),
            );
            await gate.entries['song-6']!.future;
            active().failLoadSongId = 'song-7';
            final skip = outcome(
              command == 'Next'
                  ? handler.skipToNext()
                  : handler.playFromIndex(1),
            );
            await pumpEventQueue();
            release.complete();
            await work;
            await skip;
            await settle();
            await expectQueue(1, three);
            expect(
              active().sourceIds,
              isNot(contains('song-7')),
              reason: 'set-up: the target never loaded',
            );
            await expectRestarts(1, three);
          });
        }

        test('F2 repeat pressed after the listing, then a native failure, '
            '$over', () async {
          await oldQueue(restored: restored);
          final load = holdLoad(error: StateError('late'));
          final work = outcome(
            handler.replaceQueue(incoming, expandMatchFlows: false),
          );
          await load.entered.future;
          await handler.setRepeatMode(AudioServiceRepeatMode.all);
          load.release.complete();
          await work;
          await settle();
          await expectQueue(0, incoming, modes: 'off all');
          await expectRestarts(0, incoming, modes: 'off all');
        });

        test('F3/F6 close after the listing, then the held load ends, '
            '$over', () async {
          await oldQueue(restored: restored);
          final load = holdLoad();
          final work = outcome(
            handler.replaceQueue(
              incoming,
              startIndex: 1,
              expandMatchFlows: false,
            ),
          );
          await load.entered.future;
          await handler.disposeHandler();
          expect(await disk(), queued(1, incoming), reason: 'at close');
          load.release.complete();
          await work;
          await calm();
          // Nothing to await for a write that must not happen.
          await settledSave();
          expect(await disk(), queued(1, incoming), reason: 'after the load');
          await expectRestarts(1, incoming);
        });

        for (final how in ['task removed', 'repeat pressed']) {
          test('F5 $how after the listing, $over', () async {
            await oldQueue(restored: restored);
            final load = holdLoad();
            final work = outcome(
              handler.replaceQueue(
                incoming,
                startIndex: 1,
                expandMatchFlows: false,
              ),
            );
            await load.entered.future;
            if (how == 'task removed') {
              await handler.onTaskRemoved();
            } else {
              await handler.setRepeatMode(AudioServiceRepeatMode.all);
            }
            // What a killed process leaves on disk.
            expect(
              await disk(),
              queued(
                1,
                incoming,
                modes: how == 'task removed' ? 'off off' : 'off all',
              ),
            );
            load.release.complete();
            await work;
          });
        }

        for (final then in ['Play', 'Next', 'Stop', 'close']) {
          test('F4 a new queue fails natively, then $then, $over', () async {
            await oldQueue(restored: restored);
            active().failLoadSongId = 'song-6';
            await outcome(
              handler.replaceQueue(incoming, expandMatchFlows: false),
            );
            await settle();
            await expectQueue(0, incoming);
            active().failLoadSongId = null;
            switch (then) {
              case 'Play':
                await handler.play();
              case 'Next':
                await handler.skipToNext();
              case 'Stop':
                await handler.stop();
              default:
                await handler.disposeHandler();
            }
            if (then == 'close') {
              expect(await disk(), queued(0, incoming));
              await expectRestarts(0, incoming);
              return;
            }
            await settle();
            final row = then == 'Next' ? 1 : 0;
            await expectQueue(row, incoming);
            if (then == 'Play') {
              expect(active().isPlaying, isTrue);
              expect(active().sourceIds[active().index!], 'song-6');
              expect(active().position, Duration.zero);
            }
          });
        }

        test('F4 Play after a failure that left the player its sources, '
            '$over', () async {
          final kept = restored ? _KeepingPlayer() : null;
          await oldQueue(restored: restored, player: kept, keeps: !restored);
          active().failLoadSongId = 'song-6';
          await outcome(
            handler.replaceQueue(incoming, expandMatchFlows: false),
          );
          await settle();
          active().failLoadSongId = null;
          await handler.play();
          await settle();
          await expectQueue(0, incoming);
          expect(active().isPlaying, isTrue);
          expect(active().sourceIds[active().index!], 'song-6');
          expect(active().position, Duration.zero);
        });

        for (final how in ['fails', 'Stop', 'Next', 'close', 'task removed']) {
          test('a one-song queue resolving, then $how, $over', () async {
            final old = await oldQueue(restored: restored);
            final release = gate.hold('song-8');
            final work = outcome(
              handler.replaceQueue(['song-8'], expandMatchFlows: false),
            );
            await gate.entries['song-8']!.future;
            if (how == 'fails') gate.fails.add('song-8');
            if (how == 'Stop') await handler.stop();
            if (how == 'Next') await handler.skipToNext();
            if (how == 'close') await handler.disposeHandler();
            if (how == 'task removed') await handler.onTaskRemoved();
            if (how == 'close' || how == 'task removed') {
              expect(
                await disk(),
                queued(
                  old.row,
                  old.ids,
                  ms: 75000,
                  modes: old.modes,
                  original: six,
                ),
                reason: 'what a killed app keeps',
              );
            }
            release.complete();
            await work;
            if (how == 'task removed') return;
            if (how == 'close') {
              await expectRestarts(
                old.row,
                old.ids,
                ms: 75000,
                modes: old.modes,
              );
              return;
            }
            await settle();
            final next = how == 'Next';
            await expectOld(
              old,
              row: next ? old.row + 1 : null,
              ms: next ? 0 : 75000,
            );
          });
        }

        for (final press in ['shuffle', 'repeat']) {
          for (final fails in [false, true]) {
            test('A5 $press pressed while a one-song queue resolves belongs '
                'to it, fails=$fails, $over', () async {
              final old = await oldQueue(restored: restored, shuffled: false);
              final release = gate.hold('song-8');
              final work = outcome(
                handler.replaceQueue(['song-8'], expandMatchFlows: false),
              );
              await gate.entries['song-8']!.future;
              final pressed = outcome(
                press == 'shuffle'
                    ? handler.setShuffleMode(AudioServiceShuffleMode.all)
                    : handler.setRepeatMode(AudioServiceRepeatMode.all),
              );
              await pumpEventQueue();
              if (fails) gate.fails.add('song-8');
              release.complete();
              await work;
              await pressed;
              await settle();
              if (fails) {
                // The pressed repeat stays; shuffle was for the new queue.
                await expectOld(
                  press == 'repeat'
                      ? (row: old.row, ids: old.ids, modes: 'off all')
                      : old,
                );
              } else {
                await expectQueue(
                  0,
                  ['song-8'],
                  modes: press == 'shuffle' ? 'all off' : 'off all',
                  original: press == 'shuffle' ? ['song-8'] : null,
                );
              }
            });
          }
        }

        for (final command in ['remove', 'move', 'shuffle']) {
          test('A3 $command after a new queue failed natively, then Play and '
              'restart, $over', () async {
            await oldQueue(restored: restored, shuffled: false);
            active().failLoadSongId = 'song-8';
            await outcome(
              handler.replaceQueue(
                three,
                startIndex: 2,
                expandMatchFlows: false,
              ),
            );
            await settle();
            await expectQueue(2, three);
            active().failLoadSongId = null;
            switch (command) {
              case 'remove':
                await handler.removeAt(0);
              case 'move':
                await handler.reorderQueue(0, 3);
              default:
                await handler.setShuffleMode(AudioServiceShuffleMode.all);
            }
            await settle();
            final row = command == 'shuffle' ? 0 : 1;
            final modes = command == 'shuffle' ? 'all off' : 'off off';
            var ids = command == 'remove'
                ? ['song-7', 'song-8']
                : ['song-7', 'song-8', 'song-6'];
            if (command == 'shuffle') {
              // The order of the other two is random.
              ids = handler.snapshot.queueSongIds;
              expect(ids.first, 'song-8');
              expect(ids, unorderedEquals(three));
            }
            final original = command == 'shuffle' ? three : null;
            await expectQueue(row, ids, modes: modes, original: original);
            await handler.play();
            await settle();
            await expectQueue(row, ids, modes: modes, original: original);
            expect(active().sourceIds[active().index!], 'song-8');
            expect(active().position, Duration.zero);
            await expectRestarts(row, ids, modes: modes);
          });
        }
      }

      test('F4/item 4 a repeat press between the listing and the retry of a '
          'lock-cached first load survives', () async {
        await start(
          ids: const [],
          count: 9,
          ios: true,
          keeps: true,
          lockCached: true,
        );
        await handler.replaceQueue(six, expandMatchFlows: false);
        await settle();
        final load = holdLoad(error: StateError('native'));
        final work = outcome(
          handler.replaceQueue(incoming, expandMatchFlows: false),
        );
        await load.entered.future;
        final retry = gate.hold('song-6');
        load.release.complete();
        await gate.entries['song-6']!.future;
        await handler.setRepeatMode(AudioServiceRepeatMode.all);
        retry.complete();
        await work;
        await settle();
        await expectQueue(0, incoming, modes: 'off all');
      });

      for (final fails in [false, true]) {
        test('item 6 a lock-cache retry pending when another queue is tapped '
            'never lists with its modes, fails=$fails', () async {
          await start(
            ids: const [],
            count: 9,
            ios: true,
            keeps: true,
            lockCached: true,
          );
          await handler.replaceQueue(six, expandMatchFlows: false);
          await settle();
          final seen = <String>{};
          final watch = handler.playbackState.listen((state) {
            final ids = handler.snapshot.queueSongIds;
            seen.add('${state.shuffleMode.name} ${ids.join(',')}');
          });
          addTearDown(watch.cancel);
          final load = holdLoad(error: StateError('native'));
          final first = outcome(
            handler.replaceQueue(incoming, expandMatchFlows: false),
          );
          await load.entered.future;
          final retry = gate.hold('song-6');
          load.release.complete();
          await gate.entries['song-6']!.future;
          final second = gate.hold('song-8');
          const next = ['song-8', 'song-1'];
          final work = outcome(
            handler.replaceQueue(
              next,
              originalOrder: ['song-1', 'song-8'],
              expandMatchFlows: false,
            ),
          );
          await pumpEventQueue();
          retry.complete();
          await gate.entries['song-8']!.future;
          await pumpEventQueue();
          if (fails) gate.fails.add('song-8');
          second.complete();
          await first;
          await work;
          await settle();
          expect(
            seen,
            isNot(contains('all ${incoming.join(',')}')),
            reason: "the first queue with the second one's shuffle",
          );
          if (fails) {
            await expectQueue(0, incoming);
          } else {
            await expectQueue(
              0,
              next,
              modes: 'all off',
              original: ['song-1', 'song-8'],
            );
          }
        });
      }

      test(
        'a failing far jump over an unplayed queue, then close (pin)',
        () async {
          final old = await oldQueue(restored: true);
          gate.fails.add(old.ids[5]);
          await handler.playFromIndex(5);
          await idle();
          await handler.disposeHandler();
          expect(
            await disk(),
            queued(
              old.row,
              old.ids,
              ms: 75000,
              modes: old.modes,
              original: six,
            ),
          );
          await expectRestarts(old.row, old.ids, ms: 75000, modes: old.modes);
        },
      );

      test('a second tap during a far jump that then fails (pin)', () async {
        final old = await oldQueue(restored: false);
        final release = gate.hold(old.ids[5]);
        await handler.playFromIndex(5);
        await gate.entries[old.ids[5]]!.future;
        gate.fails.add(old.ids[3]);
        await handler.playFromIndex(3);
        release.complete();
        await settle();
        await expectOld(old);
      });

      test('a station right after an edit keeps the edit', () async {
        await start(count: 9);
        await handler.reorderQueue(5, 1);
        final ids = handler.snapshot.queueSongIds;
        await outcome(
          handler.playRadioStream(
            stationId: 's',
            stationName: 'S',
            streamUrl: 'https://radio.example.invalid/live',
          ),
        );
        await settle();
        expect(await disk(), queued(0, ids));
        await expectRestarts(0, ids);
      });

      for (final how in ['Clear', 'a station']) {
        test(
          'a failed new queue, then $how, then the next queue and Next',
          () async {
            await oldQueue(restored: false);
            active().failLoadSongId = 'song-7';
            await outcome(
              handler.replaceQueue(
                incoming,
                startIndex: 1,
                expandMatchFlows: false,
              ),
            );
            await settle();
            active().failLoadSongId = null;
            if (how == 'Clear') {
              await handler.clearQueue();
            } else {
              await outcome(
                handler.playRadioStream(
                  stationId: 's',
                  stationName: 'S',
                  streamUrl: 'https://radio.example.invalid/live',
                ),
              );
              await handler.stopRadio();
            }
            await idle();
            const next = ['song-1', 'song-2', 'song-3'];
            await handler.replaceQueue(next, expandMatchFlows: false);
            await idle();
            await handler.skipToNext();
            await settle();
            await expectQueue(1, next);
          },
        );
      }

      for (final fails in [false, true]) {
        test('A1 a far jump fails late while a new queue is coming, the new '
            'queue fails=$fails', () async {
          final old = await oldQueue(restored: false);
          final load = holdLoad(error: StateError('late'));
          await handler.playFromIndex(5);
          await load.entered.future;
          final release = gate.hold('song-6');
          final work = outcome(
            handler.replaceQueue(
              incoming,
              originalOrder: ['song-7', 'song-6'],
              expandMatchFlows: false,
            ),
          );
          await pumpEventQueue();
          load.release.complete();
          await gate.entries['song-6']!.future;
          await pumpEventQueue();
          if (fails) gate.fails.add('song-6');
          release.complete();
          await work;
          await settle();
          if (!fails) {
            await expectQueue(
              0,
              incoming,
              modes: 'all off',
              original: ['song-7', 'song-6'],
            );
            return;
          }
          // The old queue was in the player: Play loads it anew from 0:00.
          await expectOld(old, ms: 0);
          await handler.play();
          await settle();
          expect(active().sourceIds[active().index!], old.ids[old.row]);
          expect(active().position.inSeconds, 0);
        });

        test('A1 the restore of the old queue fails while a new queue is '
            'coming, the new queue fails=$fails', () async {
          final old = await oldQueue(restored: true);
          final restore = gate.hold(old.ids[old.row]);
          final play = outcome(handler.play());
          await gate.entries[old.ids[old.row]]!.future;
          final release = gate.hold('song-6');
          final work = outcome(
            handler.replaceQueue(
              incoming,
              originalOrder: ['song-7', 'song-6'],
              expandMatchFlows: false,
            ),
          );
          await pumpEventQueue();
          gate.fails.addAll(old.ids);
          restore.complete();
          await play;
          await gate.entries['song-6']!.future;
          await pumpEventQueue();
          if (fails) gate.fails.add('song-6');
          release.complete();
          await work;
          await settle();
          if (!fails) {
            await expectQueue(
              0,
              incoming,
              modes: 'all off',
              original: ['song-7', 'song-6'],
            );
            return;
          }
          await expectOld(old);
          gate.fails.clear();
          await handler.play();
          await settle();
          expect(active().sourceIds[active().index!], old.ids[old.row]);
          expect(active().position.inSeconds, 75);
        });
      }

      for (final fails in [false, true]) {
        test('A1 a restore whose songs fail while a new queue is coming ends, '
            'the new queue fails=$fails', () async {
          await start(ids: const [], count: 9);
          await db.playQueueDao.saveQueue(
            currentIndex: 4,
            songIds: six,
            positionMs: 75000,
          );
          final restore = gate.hold('song-4');
          final prepare = outcome(handler.prepare());
          await gate.entries['song-4']!.future;
          final release = gate.hold('song-6');
          final work = outcome(
            handler.replaceQueue(
              incoming,
              originalOrder: ['song-7', 'song-6'],
              expandMatchFlows: false,
            ),
          );
          await pumpEventQueue();
          gate.fails.addAll(six);
          restore.complete();
          await prepare;
          await gate.entries['song-6']!.future;
          await pumpEventQueue();
          final restored = handler
              .collectPlaybackDiagnostics()['queueRestoreOutcome'];
          if (fails) gate.fails.add('song-6');
          release.complete();
          await work;
          await settle();
          if (fails) {
            expect(
              await disk(),
              queued(4, six, ms: 75000),
              reason: 'saved queue',
            );
          } else {
            await expectQueue(
              0,
              incoming,
              modes: 'all off',
              original: ['song-7', 'song-6'],
            );
          }
          expect(restored, 'superseded');
        });
      }

      test('A2 rows still in flight do not take the modes of an entity Shuffle '
          'tap', () async {
        directory = await Directory.systemTemp.createTemp('navis-i1472-');
        late _HeldRowsDao rows;
        (handler, _, db) = await createHandler(
          directory,
          9,
          queueWindow: smallWindow,
          createLibraryDao: (db) => rows = _HeldRowsDao(db),
          wrapResolver: (base) => gate = _HoldingGate(base),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await db.close();
          await directory.delete(recursive: true);
        });
        rows.holdFor = 'song-0';
        // An empty queue: adding sets up a queue from these ids.
        final add = outcome(
          handler.addToQueue(['song-0'], expandMatchFlows: false),
        );
        await rows.entered.future;
        final work = outcome(
          handler.replaceQueue(
            incoming,
            originalOrder: ['song-7', 'song-6'],
            expandMatchFlows: false,
          ),
        );
        await pumpEventQueue();
        rows.release.complete();
        await add;
        await work;
        await settle();
        await expectQueue(
          0,
          incoming,
          modes: 'all off',
          original: ['song-7', 'song-6'],
        );
      });

      for (final (how, stays) in [
        ('a failed tap', false),
        ('Stop', false),
        ('Stop', true),
      ]) {
        test('A4 $how leaves a listed queue whose load is still held silent'
            '${stays ? ', the player left finished' : ''}', () async {
          await oldQueue(restored: false, shuffled: false);
          await handler.play();
          await idle();
          final player = active();
          final load = holdLoad();
          final work = outcome(
            handler.replaceQueue(
              incoming,
              startIndex: 1,
              expandMatchFlows: false,
            ),
          );
          await load.entered.future;
          Future<Object?> command;
          if (how == 'Stop') {
            command = outcome(handler.stop());
          } else {
            gate.fails.add('song-8');
            command = outcome(
              handler.replaceQueue(['song-8'], expandMatchFlows: false),
            );
          }
          await pumpEventQueue();

          /// The source it holds moves on, then finishes.
          Future<void> moveAndFinish() async {
            final index = player.index;
            final state = player.state;
            if (index != null && player.sourceIds.length > 1) {
              final to = index + 1 < player.sourceIds.length
                  ? index + 1
                  : index - 1;
              player.index = to;
              player.emitAutoAdvance(from: index, to: to);
              player.indexEvents.add(to);
              player.playbackEvents.add(player.playbackEvent);
              await pumpEventQueue();
              // Back to the source it holds: only the events were stale.
              player.index = index;
            }
            player.state = ProcessingState.completed;
            player.playbackEvents.add(player.playbackEvent);
            await pumpEventQueue();
            if (!stays) player.state = state;
          }

          // The player still holds the old queue.
          await moveAndFinish();
          load.release.complete();
          await work;
          await command;
          await settle();
          await moveAndFinish();
          await settle();
          expect(active(), same(player), reason: 'player not rebuilt');
          expect(player.isPlaying, isFalse);
          await expectQueue(1, incoming);
          await handler.play();
          await settle();
          expect(player.isPlaying, isTrue);
          expect(player.sourceIds[player.index!], 'song-7');
          expect(player.position, Duration.zero);
          await expectQueue(1, incoming);
        });
      }

      test('A6 a station over a restored queue with a save pending keeps its '
          'place', () async {
        final old = await oldQueue(restored: true);
        final retired = old.ids[5];
        await handler.applySongIdentityAliases({retired: 'song-6'});
        await db.songIdentityDao.remapSongIdentity(
          oldSongId: retired,
          canonicalSongId: 'song-6',
          matchReason: 'exactMetadata',
        );
        await outcome(
          handler.playRadioStream(
            stationId: 's',
            stationName: 'S',
            streamUrl: 'https://radio.example.invalid/live',
          ),
        );
        await settle();
        final state = (await db.playQueueDao.getQueueState())!;
        expect((state.currentIndex, state.positionMs), (old.row, 75000));
        expect(await saved(), [...old.ids]..[5] = 'song-6');
      });

      test('A7 closing before the listing saves the old place when the player '
          'no longer holds the old queue', () async {
        final old = await oldQueue(restored: false);
        final moving = gate.hold(old.ids[old.row]);
        final move = outcome(handler.switchOutput(ControllableAudioPlayer.new));
        await gate.entries[old.ids[old.row]]!.future;
        final release = gate.hold('song-6');
        final work = outcome(
          handler.replaceQueue(incoming, expandMatchFlows: false),
        );
        await pumpEventQueue();
        expect(active().sourceIds, isEmpty, reason: 'set-up');
        final close = handler.disposeHandler();
        await pumpEventQueue();
        moving.complete();
        release.complete();
        await move;
        await work;
        await close;
        expect(
          await disk(),
          queued(old.row, old.ids, ms: 75000, modes: old.modes, original: six),
        );
      });

      test('A1 a far jump overtaken by Clear does not come back behind a new '
          'queue', () async {
        await oldQueue(restored: false);
        final load = holdLoad(error: StateError('late'));
        await handler.playFromIndex(5);
        await load.entered.future;
        final cleared = outcome(handler.clearQueue());
        final release = gate.hold('song-6');
        final work = outcome(
          handler.replaceQueue(incoming, expandMatchFlows: false),
        );
        await pumpEventQueue();
        load.release.complete();
        await gate.entries['song-6']!.future;
        await pumpEventQueue();
        gate.fails.add('song-6');
        release.complete();
        await work;
        await cleared;
        await settle();
        expect(handler.snapshot.queueSongIds, isEmpty);
        expect(await saved(), isEmpty);
      });

      test('A7 closing before the listing does not give a jumped-to song the '
          'old time', () async {
        await oldQueue(restored: false);
        final load = holdLoad();
        await handler.playFromIndex(5);
        await load.entered.future;
        final release = gate.hold('song-6');
        final work = outcome(
          handler.replaceQueue(incoming, expandMatchFlows: false),
        );
        await pumpEventQueue();
        final close = handler.disposeHandler();
        await pumpEventQueue();
        load.release.complete();
        release.complete();
        await work;
        await close;
        final state = (await db.playQueueDao.getQueueState())!;
        expect((state.currentIndex, state.positionMs), isNot((5, 75000)));
      });

      test('A3 removing a song after a new queue failed natively over a '
          'playing queue stays paused', () async {
        await oldQueue(restored: false, shuffled: false);
        await handler.play();
        await idle();
        active().failLoadSongId = 'song-8';
        await outcome(
          handler.replaceQueue(three, startIndex: 2, expandMatchFlows: false),
        );
        await settle();
        active().failLoadSongId = null;
        await handler.removeAt(0);
        await settle();
        expect(active().isPlaying, isFalse);
        expect(handler.playbackState.value.playing, isFalse);
      });

      for (final (by, read, fails) in [
        for (final by in ['prepare', 'Play'])
          for (final read in ['items', 'entries', 'none'])
            for (final fails in [false, true]) (by, read, fails),
      ]) {
        final when = read == 'none'
            ? '$by is asked while a new queue resolves'
            : 'a new queue is tapped while $by reads the saved $read';
        test('a late restore: $when, the new queue fails=$fails', () async {
          directory = await Directory.systemTemp.createTemp('navis-i1472-');
          late _HeldQueueDao rows;
          (handler, _, db) = await createHandler(
            directory,
            9,
            queueWindow: smallWindow,
            createPlayQueueDao: (db) => rows = _HeldQueueDao(db),
            wrapResolver: (base) => gate = _HoldingGate(base),
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await db.close();
            await directory.delete(recursive: true);
          });
          await handler.debugWaitForStartupQueueRestore();
          await db.playQueueDao.saveQueue(
            currentIndex: 4,
            songIds: six,
            positionMs: 75000,
            shuffleMode: ShuffleMode.all,
            repeatMode: RepeatMode.one,
            originalOrder: [0, 1, 2, 3, 4, 5],
          );
          final old = (row: 4, ids: six, modes: 'all one');
          rows.holdFor = read;
          Future<Object?> ask() =>
              outcome(by == 'Play' ? handler.play() : handler.prepare());
          Future<Object?>? prepare;
          if (read != 'none') {
            prepare = ask();
            await rows.entered.future;
          }
          final release = gate.hold('song-6');
          final work = outcome(
            handler.replaceQueue(incoming, expandMatchFlows: false),
          );
          await pumpEventQueue();
          rows.release.complete();
          await gate.entries['song-6']!.future;
          prepare ??= ask();
          await pumpEventQueue();
          // Play may wait for the queue that is coming.
          if (by == 'prepare') await prepare;
          await pumpEventQueue();
          if (fails) gate.fails.add('song-6');
          release.complete();
          await work;
          await prepare;
          await settle();
          if (!fails) {
            await expectQueue(0, incoming);
            expect(active().sourceIds[active().index!], 'song-6');
            return;
          }
          if (by == 'Play') await handler.pause();
          await settle();
          expect(
            await disk(),
            queued(4, six, ms: 75000, modes: 'all one', original: six),
            reason: 'saved queue',
          );
          gate.fails.clear();
          await handler.play();
          await settle();
          expect(active().sourceIds[active().index!], 'song-4');
          expect(active().position.inSeconds, 75);
          await handler.pause();
          await settle();
          await expectOld(old);
        });
      }

      for (final by in ['prepare', 'Play']) {
        test('a late restore: a new queue that listed while $by read the '
            'saved items stays', () async {
          directory = await Directory.systemTemp.createTemp('navis-i1472-');
          late _HeldQueueDao rows;
          (handler, _, db) = await createHandler(
            directory,
            9,
            queueWindow: smallWindow,
            createPlayQueueDao: (db) => rows = _HeldQueueDao(db),
            wrapResolver: (base) => gate = _HoldingGate(base),
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await db.close();
            await directory.delete(recursive: true);
          });
          await handler.debugWaitForStartupQueueRestore();
          await db.playQueueDao.saveQueue(currentIndex: 4, songIds: six);
          rows.holdFor = 'items';
          final prepare = outcome(
            by == 'Play' ? handler.play() : handler.prepare(),
          );
          await rows.entered.future;
          await handler.replaceQueue(incoming, expandMatchFlows: false);
          await idle();
          final loads = active().sourceLoads;
          rows.release.complete();
          await prepare;
          await settle();
          await expectQueue(0, incoming);
          expect(active().sourceIds[active().index!], 'song-6');
          expect(active().isPlaying, isTrue);
          expect(active().sourceLoads, loads, reason: 'not loaded again');
        });
      }

      for (final keeps in [false, true]) {
        for (final row in [0, 2]) {
          test('retaining the song of a new queue that failed natively at '
              'row $row makes it the whole queue, keeps=$keeps', () async {
            await oldQueue(restored: false, shuffled: false, keeps: keeps);
            final song = three[row];
            active().failLoadSongId = song;
            await outcome(
              handler.replaceQueue(
                three,
                startIndex: row,
                expandMatchFlows: false,
              ),
            );
            await settle();
            active().failLoadSongId = null;
            final held = active().sourceIds.toList();

            await handler.retainCurrentSongAsQueue(song);
            await settle();

            expect(active().sourceIds, held, reason: 'no native edit');
            await expectQueue(0, [song]);
            await handler.play();
            await settle();
            expect(active().sourceIds, [song]);
            expect(active().index, 0);
          });
        }
      }

      // B1: a listed queue whose start song never loaded is edited as listed.
      const quick = NavisPlaybackTimeouts(
        load: Duration(milliseconds: 500),
        reset: Duration(milliseconds: 500),
        control: Duration(milliseconds: 500),
      );
      final edits =
          <
            String,
            ({
              int start,
              Future<void> Function() edit,
              List<String> ids,
              int row,
            })
          >{
            'remove before': (
              start: 1,
              edit: () => handler.removeAt(0),
              ids: ['song-7', 'song-8'],
              row: 0,
            ),
            'remove the start song': (
              start: 1,
              edit: () => handler.removeAt(1),
              ids: ['song-6', 'song-8'],
              row: 1,
            ),
            'remove the last, start song': (
              start: 2,
              edit: () => handler.removeAt(2),
              ids: ['song-6', 'song-7'],
              row: 1,
            ),
            'move': (
              start: 1,
              edit: () => handler.reorderQueue(1, 3),
              ids: ['song-6', 'song-8', 'song-7'],
              row: 2,
            ),
            'add': (
              start: 1,
              edit: () => handler.addToQueue(['song-0']),
              ids: ['song-6', 'song-7', 'song-8', 'song-0'],
              row: 1,
            ),
            'play next': (
              start: 1,
              edit: () => handler.playNext(['song-0']),
              ids: ['song-6', 'song-7', 'song-0', 'song-8'],
              row: 1,
            ),
            'insert a run': (
              start: 1,
              edit: () async {
                final songs = await db.libraryDao.getSongsByIds(['song-0']);
                await handler.insertQueueRuns([QueueInsertRun(0, songs)]);
              },
              ids: ['song-0', 'song-6', 'song-7', 'song-8'],
              row: 2,
            ),
            'merge upcoming': (
              start: 1,
              edit: () async {
                final songs = await db.libraryDao.getSongsByIds(['song-0']);
                await handler.mergeIntoUpcoming(songs, notBefore: 0);
              },
              ids: ['song-6', 'song-7', 'song-8', 'song-0'],
              row: 1,
            ),
            'removeQueueItemAt': (
              start: 1,
              edit: () => handler.removeQueueItemAt(0),
              ids: ['song-6', 'song-8'],
              row: 1,
            ),
            'insertQueueItem': (
              start: 1,
              edit: () => handler.insertQueueItem(
                0,
                const MediaItem(id: 'song-0', title: 'song-0'),
              ),
              ids: ['song-6', 'song-0', 'song-7', 'song-8'],
              row: 2,
            ),
            'addQueueItem': (
              start: 1,
              edit: () => handler.addQueueItem(
                const MediaItem(id: 'song-0', title: 'song-0'),
              ),
              ids: ['song-6', 'song-7', 'song-8', 'song-0'],
              row: 1,
            ),
            'keep current': (
              start: 1,
              edit: () => handler.retainCurrentSongAsQueue('song-7'),
              ids: ['song-7'],
              row: 0,
            ),
          };

      Future<Set<String>> failedListing({
        required bool hang,
        int startIndex = 1,
        List<String> ids = three,
        bool remote = false,
        bool keeps = false,
      }) async {
        final hung = <String>{};
        if (hang) {
          directory = await Directory.systemTemp.createTemp('navis-i1472-');
          (handler, _, db) = await createHandler(
            directory,
            9,
            queueWindow: smallWindow,
            timeouts: quick,
            hungLoadSongs: hung,
            rebuiltPlayers: <ControllableAudioPlayer>[],
            wrapResolver: (base) => gate = _HoldingGate(base),
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await db.close();
            await directory.delete(recursive: true);
          });
          await handler.replaceQueue(six, expandMatchFlows: false);
          await settle();
          // Every song: no failover lands, the queue stays unloaded.
          hung.addAll([for (var i = 0; i < 9; i++) 'song-$i']);
        } else {
          await start(count: 9, remote: remote, keeps: keeps);
          active().failLoadSongId = ids[startIndex];
        }
        // A one-song queue over another would give that one back.
        if (ids.length == 1) await handler.clearQueue();
        await outcome(
          handler.replaceQueue(
            ids,
            // A timeout lists the row after the one that hung.
            startIndex: hang ? startIndex - 1 : startIndex,
            autoPlay: !hang,
            expandMatchFlows: false,
          ),
        );
        if (hang) {
          await Future<void>.delayed(const Duration(seconds: 3));
        }
        await settle();
        await expectQueue(startIndex, ids);
        return hung;
      }

      /// Listed, silent and unloaded; then Play loads the start row.
      Future<void> expectEdited(
        Set<String> hung,
        int row,
        List<String> ids, {
        String modes = 'off off',
        List<String>? original,
      }) async {
        await settle();
        await expectQueue(row, ids, modes: modes, original: original);
        expect(
          handler.queue.value[handler.playbackState.value.queueIndex!].id,
          ids[row],
          reason: 'B2',
        );
        expect(handler.playbackState.value.playing, isFalse);
        await expectRestarts(row, ids, modes: modes);
        hung.clear();
        active().failLoadSongId = null;
        await handler.play();
        await settle();
        expect(await saved(), ids);
        expect(handler.snapshot.currentIndex, row);
        expect(active().audibleSongId, ids[row]);
        // Loaded from the start: only playback since Play has passed.
        expect(active().position, lessThan(const Duration(seconds: 1)));
      }

      for (final hang in [false, true]) {
        final how = hang ? 'hung' : 'failed';
        for (final MapEntry(key: name, value: it) in edits.entries) {
          test('B1 $name on a queue whose start song $how', () async {
            final hung = await failedListing(hang: hang, startIndex: it.start);
            final native = active().sourceIds;
            final clock = Stopwatch()..start();
            await it.edit();
            expect(clock.elapsed, lessThan(quick.load), reason: 'no wait');
            expect(active().sourceIds, native, reason: 'no native edit');
            await expectEdited(hung, it.row, it.ids);
          });
        }

        test(
          'B1 shuffle on and off on a queue whose start song $how',
          () async {
            final hung = await failedListing(hang: hang);
            final native = active().sourceIds;
            await handler.setShuffleMode(AudioServiceShuffleMode.all);
            await settle();
            final shuffled = handler.snapshot.queueSongIds;
            expect(shuffled.first, 'song-7');
            expect(shuffled, unorderedEquals(three));
            await expectQueue(0, shuffled, modes: 'all off', original: three);
            await handler.setShuffleMode(AudioServiceShuffleMode.none);
            expect(active().sourceIds, native, reason: 'no native edit');
            await expectEdited(hung, 1, three);
          },
        );
      }

      test('B1 removing the only song of a failed queue clears it', () async {
        await failedListing(hang: false, startIndex: 0, ids: ['song-6']);
        await handler.removeAt(0);
        await settle();
        expect(handler.snapshot.queueSongIds, isEmpty);
        expect(await saved(), isEmpty);
      });

      test('B1 the start row of a long failed queue moves over unmaterialised '
          'songs, then Next', () async {
        final nine = [for (var i = 0; i < 9; i++) 'song-$i'];
        final hung = await failedListing(hang: false, startIndex: 6, ids: nine);
        await handler.removeAt(6);
        await handler.removeAt(0);
        await handler.reorderQueue(6, 0);
        await settle();
        final ids = ['song-8', ...nine.sublist(1, 6), 'song-7'];
        await expectQueue(6, ids);
        await expectEdited(hung, 6, ids);
      });

      test('B1 Next after removing a failed start song', () async {
        await failedListing(hang: false, startIndex: 0);
        await handler.removeAt(0);
        active().failLoadSongId = null;
        await handler.skipToNext();
        await settle();
        expect(handler.snapshot.currentSongId, 'song-8');
        await handler.play();
        await settle();
        expect(active().audibleSongId, 'song-8');
        expect(handler.snapshot.queueSongIds, ['song-7', 'song-8']);
      });

      test('B1 Play after removing a failed remote start song', () async {
        final hung = await failedListing(hang: false, remote: true);
        await handler.removeAt(1);
        await expectEdited(hung, 1, ['song-6', 'song-8']);
      });

      test('B1 Play after an edit, the player keeping the failed load\'s '
          'songs', () async {
        final hung = await failedListing(hang: false, keeps: true);
        await handler.removeAt(0);
        await expectEdited(hung, 0, ['song-7', 'song-8']);
      });

      test(
        'B4 Resume Queue while a new queue resolves over a station',
        () async {
          await start(count: 9);
          await handler.playRadioStream(
            stationId: 'fixture',
            stationName: 'Fixture',
            streamUrl: 'https://radio.example.invalid/live',
          );
          await settle();
          final release = gate.hold('song-6');
          final work = outcome(
            handler.replaceQueue(incoming, expandMatchFlows: false),
          );
          await gate.entries['song-6']!.future;
          final resumed = handler.playFromMediaId(AutoMediaRoot.resumeQueue);
          await pumpEventQueue();
          release.complete();
          await work;
          await resumed;
          await settle();
          expect(handler.snapshot.queueSongIds, six);
          expect(await saved(), six);
          expect(active().audibleSongId, 'song-0');
        },
      );

      // B3: repeat pressed while the tapped song is being saved.
      for (final fails in [false, true]) {
        test('B3 repeat pressed while a tapped song is saved applies to both '
            'queues, fails=$fails', () async {
          final old = await oldQueue(restored: false, shuffled: false);
          final row = (await db.libraryDao.getSongsByIds(['song-8'])).single;
          handler.beginPlaybackSelection(
            'song-8',
            isExternal: false,
            song: row,
          );
          await handler.setRepeatMode(AudioServiceRepeatMode.all);
          if (fails) gate.fails.add('song-8');
          await outcome(
            handler.replaceQueue(['song-8'], expandMatchFlows: false),
          );
          await settle();
          if (fails) {
            await expectOld((row: old.row, ids: old.ids, modes: 'off all'));
          } else {
            await expectQueue(0, ['song-8'], modes: 'off all');
          }
        });
      }

      // B4: Android Auto Resume Queue is the newest command.
      for (final restored in [false, true]) {
        final over = 'over a ${restored ? 'restored' : 'playing'} queue';

        test(
          'B4 Resume Queue while a new queue resolves drops it, $over',
          () async {
            final old = await oldQueue(restored: restored, shuffled: false);
            final release = gate.hold('song-6');
            final work = outcome(
              handler.replaceQueue(incoming, expandMatchFlows: false),
            );
            await gate.entries['song-6']!.future;
            // A restored queue loads behind the held job in the lane.
            final resumed = handler.playFromMediaId(AutoMediaRoot.resumeQueue);
            await pumpEventQueue();
            release.complete();
            await work;
            await resumed;
            await settle();
            expect(handler.snapshot.queueSongIds, old.ids);
            expect(handler.snapshot.currentIndex, old.row);
            expect(await saved(), old.ids);
            expect(active().audibleSongId, old.ids[old.row]);
          },
        );

        test(
          'B4 Resume Queue once a new queue is listed plays it, $over',
          () async {
            await oldQueue(restored: restored, shuffled: false);
            final load = holdLoad();
            final work = outcome(
              handler.replaceQueue(
                incoming,
                autoPlay: false,
                expandMatchFlows: false,
              ),
            );
            await load.entered.future;
            final resumed = handler.playFromMediaId(AutoMediaRoot.resumeQueue);
            await pumpEventQueue();
            load.release.complete();
            await work;
            await resumed;
            await settle();
            expect(handler.snapshot.queueSongIds, incoming);
            expect(await saved(), incoming);
            expect(active().audibleSongId, 'song-6');
          },
        );
      }
    });

    group('pinned guards', () {
      final twelve = [for (var i = 0; i < 12; i++) 'song-$i'];

      // Of a queue still filling, a tap near the player's window loads its
      // song alone: a slow neighbour must not keep it silent.
      for (final (side, target, neighbour) in [
        ('before', 5, 'song-4'),
        ('after', 8, 'song-9'),
      ]) {
        test('a tap just $side the window during a fill does not wait for its '
            'neighbour', () async {
          await start(ids: twelve, count: 12, paused: false);
          final fill = await landAndHoldFill(6, 'song-5');
          final slow = gate.hold(neighbour);
          await handler.playFromIndex(target);
          fill.complete();
          await until(
            () =>
                active().sourceIds.elementAtOrNull(active().index ?? -1) ==
                'song-$target',
          );
          slow.complete();
          await idle();
          await check(twelve, audible: 'song-$target');
        });
      }

      test('a selection that fails to save across an output switch does not '
          'start a paused player', () async {
        await start(count: 7);
        final song = (await db.libraryDao.getSongsByIds(['song-4'])).single;
        final attempt = handler.beginPlaybackSelection(
          'song-4',
          isExternal: true,
          song: song,
        );
        final release = gate.hold('song-0');
        final moved = outcome(
          handler.switchOutput(ControllableAudioPlayer.new),
        );
        await gate.entries['song-0']!.future;
        handler.notePlaybackSelectionStage(
          attempt,
          'provisionalPersistenceFailed',
        );
        release.complete();
        await moved;
        await idle();
        expect(handler.snapshot.queueSongIds, six);
        expect(active().isPlaying, isFalse);
      });

      test('a batch the player refuses is left out of the queue', () async {
        await start(ids: twelve, count: 12);
        final release = active().insertGate = Completer<void>();
        final entered = active().insertEntered = Completer<void>();
        await handler.playFromIndex(6);
        await entered.future;
        release.completeError(StateError('batch refused'));
        await idle();
        expect(handler.snapshot.queueSongIds.length, lessThan(12));
        expect(handler.snapshot.currentSongId, 'song-6');
        expectNativeMirrorsQueue(handler, active());
      });

      /// The first queue of a session fails natively: listed, not loaded.
      Future<void> failedFirstQueue() async {
        await start(ids: const [], count: 12);
        active().failLoadSongId = 'song-0';
        await outcome(handler.replaceQueue(six, expandMatchFlows: false));
        await idle();
        active().failLoadSongId = null;
        expect(active().sourceIds, isEmpty);
      }

      test('Play while a new queue resolves after a failed one starts the new '
          'queue', () async {
        await failedFirstQueue();
        final release = gate.hold('song-7');
        final work = outcome(
          handler.replaceQueue(['song-7'], expandMatchFlows: false),
        );
        await gate.entries['song-7']!.future;
        final play = outcome(handler.play());
        await pumpEventQueue();
        release.complete();
        await work;
        await play;
        await idle();
        await check(['song-7'], audible: 'song-7');
      });

      /// Restarts the app on a saved queue paused at row 4, 1:15.
      Future<void> restartPaused() async {
        await start(count: 7, startIndex: 4);
        await handler.seek(const Duration(seconds: 75));
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await calm();
        await handler.disposeHandler();
        final (again, _, _) = await createHandler(
          directory,
          7,
          queueWindow: smallWindow,
          sharedDatabase: db,
          wrapResolver: (base) => gate = _HoldingGate(base),
        );
        addTearDown(again.disposeHandler);
        await pumpEventQueue();
        handler = again;
      }

      Future<void> expectResumes() async {
        await handler.play();
        await idle();
        expect(handler.snapshot.currentSongId, 'song-4');
        expect(active().sourceIds[active().index!], 'song-4');
        expect(active().position.inSeconds, 75);
      }

      test('an offline tap on a restored queue keeps its position', () async {
        await restartPaused();
        gate.fails.addAll(['song-1', 'song-4']);
        await handler.playFromIndex(1);
        await idle();
        gate.fails.clear();
        expect(active().sourceIds, isEmpty, reason: 'nothing streams yet');
        await expectResumes();
      });

      test(
        'a tap that cannot load on a restored queue keeps its position',
        () async {
          await restartPaused();
          active().failLoadSongId = 'song-1';
          await handler.playFromIndex(1);
          await idle();
          active().failLoadSongId = null;
          expect(handler.snapshot.queueSongIds, six);
          await expectResumes();
        },
      );
    });
  });

  group('restore, saves and Play (#1472)', () {
    const old = ['song-0', 'song-1', 'song-2', 'song-3', 'song-4'];
    const fresh = ['song-5', 'song-6', 'song-7', 'song-8'];
    const short = NavisPlaybackTimeouts(
      load: Duration(milliseconds: 200),
      reset: Duration(milliseconds: 200),
      control: Duration(milliseconds: 200),
    );
    late NavisAudioHandler h;
    late NavisDatabase db;
    late _SaveDao saves;
    late _FailingRowsDao rows;
    late GatedSourceResolver gate;
    late bool closed;
    // Up to this many songs the player holds the whole queue.
    late int loadedWhole;

    ControllableAudioPlayer active() =>
        h.debugActivePlayer as ControllableAudioPlayer;
    Future<Object?> outcome(Future<void> work) =>
        work.then((_) => null, onError: (Object error) => error);
    Future<void> wait([int ms = 600]) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    /// Waits for the queue lane to stay idle, instead of a fixed time. Saves
    /// are debounced: flush with `onTaskRemoved` before reading the disk.
    Future<void> quiet() async {
      var idle = 0;
      for (var i = 0; i < 2000 && idle < 10; i++) {
        await wait(5);
        idle = h.debugQueueLaneIdle && !h.snapshot.isLoading ? idle + 1 : 0;
      }
    }

    List<String> songs(int count) => List.generate(count, (i) => 'song-$i');

    /// Starts with `old` listed on row 3.
    Future<void> start({
      int count = 9,
      NavisPlayer Function()? deck,
      bool crossfade = false,
      bool? ios,
      NavisQueueWindow? window,
    }) async {
      closed = false;
      // A recovery loads the current song and [NavisQueueWindow.ahead] more.
      loadedWhole = (window?.ahead ?? (count < 200 ? 32 : 4)) + 1;
      final directory = await Directory.systemTemp.createTemp('navis-saves-');
      (h, _, db) = await createHandler(
        directory,
        count,
        timeouts: short,
        // A far jump reloads once the queue is larger than the window.
        crossfade: crossfade,
        iosRuntimeOverride: ios,
        queueWindow:
            window ??
            (count < 200
                ? const NavisQueueWindow()
                : const NavisQueueWindow(
                    deferThreshold: 8,
                    ahead: 4,
                    page: 2,
                    lowWater: 2,
                    nearJump: 4,
                  )),
        rebuiltPlayers: deck == null ? <ControllableAudioPlayer>[] : null,
        deckFactory: deck,
        createPlayQueueDao: (database) => saves = _SaveDao(database),
        createLibraryDao: (database) => rows = _FailingRowsDao(database),
        wrapResolver: (base) => gate = GatedSourceResolver(base),
      );
      addTearDown(() async {
        if (!closed) {
          await h.disposeHandler().timeout(
            const Duration(seconds: 5),
            onTimeout: () {},
          );
        }
        await db.close();
        await directory.delete(recursive: true);
      });
      // A play history, so a fallback queue would have something to take.
      await db.historyDao.addPlayHistory('song-2');
      await h.replaceQueue(old, startIndex: 3, expandMatchFlows: false);
      await settleQueue(h);
      await wait(400);
    }

    /// The whole library restored from disk on [row] and not yet loaded.
    Future<void> restart({
      int count = 9,
      int row = 3,
      int positionMs = 0,
      bool history = true,
      bool positionStreams = false,
      bool lockCached = false,
      NavisPlaybackTimeouts timeouts = short,
      bool crossfade = false,
      Completer<void>? maintenance,
    }) async {
      closed = false;
      loadedWhole = const NavisQueueWindow().ahead + 1;
      final directory = await Directory.systemTemp.createTemp('navis-saves-');
      (h, _, db) = await createHandler(
        directory,
        count,
        timeouts: timeouts,
        crossfade: crossfade,
        rollingCache: maintenance == null
            ? null
            : (dao) => _SlowMaintenance(dao, maintenance.future),
        savedQueueIndex: row,
        positionStreams: positionStreams,
        seed: (database) => database.playQueueDao.savePlaybackState(
          currentIndex: row,
          positionMs: positionMs,
        ),
        rebuiltPlayers: <ControllableAudioPlayer>[],
        createPlayQueueDao: (database) => saves = _SaveDao(database),
        createLibraryDao: (database) => rows = _FailingRowsDao(database),
        wrapResolver: (base) => gate = _HoldingGate(
          lockCached ? FreshRangeResolver(base, directory, []) : base,
        ),
      );
      addTearDown(() async {
        if (!closed) {
          await h.disposeHandler().timeout(
            const Duration(seconds: 5),
            onTimeout: () {},
          );
        }
        await db.close();
        await directory.delete(recursive: true);
      });
      if (history) {
        await db.historyDao.addPlayHistory(count > 2 ? 'song-2' : 'song-0');
      }
      await wait(100);
    }

    Future<List<String>> diskIds() async => [
      for (final song in await db.playQueueDao.getQueueItems()) song.id,
    ];
    Future<String?> diskSong() async => (await diskIds()).elementAtOrNull(
      (await db.playQueueDao.getQueueState())?.currentIndex ?? -1,
    );
    Future<List<int?>> diskRanks() async => [
      for (final entry in await db.playQueueDao.getQueueEntries())
        entry.originalOrder,
    ];

    // The first edit of a restored queue of `count` songs: what it lists and
    // saves, and the song it leaves current.
    final restoredEdits =
        <
          String,
          (
            Future<void> Function(),
            List<String> Function(int count),
            String current,
          )
        >{
          'removing the current song': (
            () => h.removeAt(3),
            (count) => songs(count)..removeAt(3),
            'song-4',
          ),
          'removing row 0': (
            () => h.removeAt(0),
            (count) => songs(count)..removeAt(0),
            'song-3',
          ),
          'moving row 0': (
            () => h.reorderQueue(0, 4),
            (count) => songs(count)
              ..removeAt(0)
              ..insert(3, 'song-0'),
            'song-3',
          ),
          'Add to Queue': (
            () => h.addToQueue(['song-0'], expandMatchFlows: false),
            (count) => [...songs(count), 'song-0'],
            'song-3',
          ),
          'Play Next': (
            () => h.playNext(['song-0'], expandMatchFlows: false),
            (count) => songs(count)..insert(4, 'song-0'),
            'song-3',
          ),
          // Compared as sets below, as are the next two.
          'merge': (
            () async {
              await h.mergeIntoUpcoming(
                await db.libraryDao.getSongsByIds(['song-0', 'song-1']),
                notBefore: 1,
                random: Random(7),
              );
            },
            (count) => [...songs(count), 'song-0', 'song-1'],
            'song-3',
          ),
          'shuffle': (
            () => h.setShuffleMode(AudioServiceShuffleMode.all),
            songs,
            'song-3',
          ),
          'shuffle on and off': (
            () async {
              await h.setShuffleMode(AudioServiceShuffleMode.all);
              await h.setShuffleMode(AudioServiceShuffleMode.none);
            },
            songs,
            'song-3',
          ),
          'Keep Current': (
            () => h.retainCurrentSongAsQueue('song-3'),
            (_) => ['song-3'],
            'song-3',
          ),
        };
    for (final MapEntry(key: name, value: (edit, expected, current))
        in restoredEdits.entries) {
      for (final (count, held) in [
        (9, false),
        (9, true),
        (70, false),
        (70, true),
      ]) {
        test('$name ${held ? 'while' : 'before'} a restored queue of $count '
            'loads applies to the whole queue', () async {
          await restart(count: count, positionMs: 75000);
          if (held) {
            final gate = Completer<void>();
            final entered = Completer<void>();
            active()
              ..loadGate = gate
              ..loadEntered = entered;
            final play = outcome(h.play());
            await entered.future;
            final work = edit();
            await pumpEventQueue();
            gate.complete();
            await Future.wait([play, work]);
          } else {
            await edit();
          }
          await quiet();
          await h.onTaskRemoved();
          if (!held) expect(active().setAudioSourcesCounts, isEmpty);

          // Another current song starts from its beginning.
          final (from, to) = current == 'song-3' ? (75, 78) : (0, 3);
          final listed = h.snapshot.queueSongIds;
          if (name == 'shuffle') {
            expect(listed, unorderedEquals(expected(count)));
            expect(listed, isNot(expected(count)));
          } else if (name == 'merge') {
            expect(listed, unorderedEquals(expected(count)));
            // The current song and the next two stay where they were.
            expect(listed.take(6), songs(6));
          } else {
            expect(listed, expected(count));
          }
          expect(await diskIds(), listed);
          expect(h.snapshot.currentSongId, current);
          expect(await diskSong(), current);
          if (!held) {
            expect(
              (await db.playQueueDao.getQueueState())!.positionMs,
              inInclusiveRange(from * 1000, to * 1000),
            );
          }

          await h.play();
          await settleQueue(h);
          expect(h.snapshot.queueSongIds, listed);
          // A merge leaves what it spread past the player for later refills;
          // settleQueue has checked that the player holds the list's start.
          if (name != 'merge') expect(active().sourceIds, listed);
          expect(active().audibleSongId, current);
          if (!held) {
            expect(active().position.inSeconds, inInclusiveRange(from, to));
          }
        });
      }
    }

    Set<String> unplayable() => (gate as _HoldingGate).fails;

    for (final count in [9, 70]) {
      for (final (name, row, gone, next, from) in [
        ('a later song', 3, 'song-7', 'song-3', 75),
        ('the current song', 3, 'song-3', 'song-4', 0),
        ('the current, last song', count - 1, 'song-${count - 1}', 'song-0', 0),
      ]) {
        test('Play skips $name of a restored queue of $count that cannot '
            'load (#1532)', () async {
          await restart(
            count: count,
            row: row,
            positionMs: 75000,
            positionStreams: true,
          );
          unplayable().add(gone);

          await h.play();
          await quiet();

          // It cannot play for now, so it stays queued.
          expect(h.snapshot.queueSongIds, songs(count));
          expect(h.snapshot.currentSongId, next);
          expect(active().audibleSongId, next);
          expect(active().position.inSeconds, inInclusiveRange(from, from + 3));
          await h.onTaskRemoved();
          expect(await diskIds(), songs(count));
          expect(await diskSong(), next);
        });
      }

      // The queue each leaves when song-3 only cannot play for now; one that is
      // gone for good leaves it as well.
      for (final (name, command, queue, playing)
          in <(String, Future<void> Function(), List<String>, String?)>[
            ('Clear', () => h.clearQueue(), [], null),
            (
              'a new queue',
              () => h.replaceQueue(fresh, expandMatchFlows: false),
              fresh,
              'song-5',
            ),
            ('Next', () => h.skipToNext(), songs(count), 'song-4'),
            ('a tap', () => h.playFromIndex(6), songs(count), 'song-6'),
            ('Pause', () => h.pause(), songs(count), null),
            (
              'removing row 0',
              () => h.removeAt(0),
              songs(count)..remove('song-0'),
              'song-4',
            ),
            (
              'removing row 7',
              () => h.removeAt(7),
              songs(count)..remove('song-7'),
              'song-4',
            ),
            (
              'removing the song that cannot load',
              () => h.removeAt(3),
              songs(count)..remove('song-3'),
              'song-4',
            ),
            (
              'a station',
              () => h.playRadioStream(
                stationId: 's',
                stationName: 's',
                streamUrl: 'https://radio.example/s',
              ),
              // Not shown under the station; still saved, as checked below.
              [],
              'radio:s',
            ),
            (
              'removing rows 7 and 6',
              () => Future.wait([h.removeAt(7), h.removeAt(6)]),
              songs(count)..removeWhere(['song-7', 'song-6'].contains),
              'song-4',
            ),
            (
              'putting a song back before row 7',
              () async {
                await h.insertQueueRuns([
                  QueueInsertRun(
                    7,
                    await db.libraryDao.getSongsByIds(['song-0']),
                  ),
                ]);
              },
              songs(count)..insert(7, 'song-0'),
              'song-4',
            ),
            (
              'removing row 3, then the new row 3',
              () => Future.wait([h.removeAt(3), h.removeAt(3)]),
              songs(count)..removeWhere(['song-4', 'song-3'].contains),
              'song-5',
            ),
            (
              'removing row 7 and moving row 6 to row 5',
              () => Future.wait([h.removeAt(7), h.reorderQueue(6, 5)]),
              songs(count)
                ..removeWhere(['song-7', 'song-6'].contains)
                ..insert(5, 'song-6'),
              'song-4',
            ),
            (
              'moving row 7 to row 5 and removing row 6',
              () => Future.wait([h.reorderQueue(7, 5), h.removeAt(6)]),
              songs(count)
                ..removeWhere(['song-7', 'song-5'].contains)
                ..insert(5, 'song-7'),
              'song-4',
            ),
            (
              'moving row 7 to row 5',
              () => h.reorderQueue(7, 5),
              songs(count)
                ..remove('song-7')
                ..insert(5, 'song-7'),
              'song-4',
            ),
            (
              'moving row 0 to the end',
              () => h.reorderQueue(0, count),
              songs(count)
                ..remove('song-0')
                ..add('song-0'),
              'song-4',
            ),
            (
              'Add to Queue and removing row 7',
              () => Future.wait([
                h.addToQueue(['song-0'], expandMatchFlows: false),
                h.removeAt(7),
              ]),
              songs(count)
                ..remove('song-7')
                ..add('song-0'),
              'song-4',
            ),
            (
              'putting a song before row 8 and removing row 7',
              () async {
                final song = await db.libraryDao.getSongsByIds(['song-0']);
                await Future.wait([
                  h.insertQueueRuns([QueueInsertRun(8, song)]),
                  h.removeAt(7),
                ]);
              },
              songs(count)
                ..remove('song-7')
                ..insert(7, 'song-0'),
              'song-4',
            ),
            (
              'shuffle off and removing row 7',
              () async {
                final shuffle = h.setShuffleMode(AudioServiceShuffleMode.none);
                await pumpEventQueue();
                await Future.wait([shuffle, h.removeAt(7)]);
              },
              songs(count)..remove('song-7'),
              'song-4',
            ),
          ]) {
        for (final gone in [false, true]) {
          test(
            '$name while Play looks for a song of a restored queue of $count '
            'that can load${gone ? ', one is gone' : ''}',
            () async {
              await restart(
                count: count,
                positionMs: 75000,
                positionStreams: true,
              );
              final looking = gate as _HoldingGate;
              (gone ? looking.gone : looking.fails).add('song-3');
              final expected = gone && queue != fresh
                  ? ([...queue]..remove('song-3'))
                  : queue;
              final lookup = looking.hold('song-4');
              final play = outcome(h.play());
              await looking.entries['song-4']!.future;
              final work = outcome(command());
              await wait(30);
              lookup.complete();
              await Future.wait([play, work]);
              await quiet();

              expect(h.snapshot.queueSongIds, expected);
              expect(active().audibleSongId, playing);
              expect(h.snapshot.isLoading, isFalse);
              await h.onTaskRemoved();
              expect(
                await diskIds(),
                name == 'a station' ? songs(count) : expected,
              );
            },
          );
        }
      }

      for (final how in ['Add to Queue', 'Play Next', 'a merge']) {
        test('Play keeps a restored queue of $count when $how brought a song '
            'that cannot load', () async {
          await restart(count: count, positionMs: 75000, positionStreams: true);
          await db.libraryDao.upsertSongs([
            SongsTableCompanion.insert(id: 'gone', title: 'Gone'),
          ]);
          unplayable().add('gone');
          await switch (how) {
            'Add to Queue' => h.addToQueue(['gone'], expandMatchFlows: false),
            'Play Next' => h.playNext(['gone'], expandMatchFlows: false),
            _ => h.mergeIntoUpcoming(
              await db.libraryDao.getSongsByIds(['gone']),
              notBefore: 1,
              random: Random(7),
            ),
          };
          expect(h.snapshot.queueSongIds, contains('gone'));

          await h.play();
          await quiet();

          // Past what the player holds, the song is only skipped later.
          final listed = h.snapshot.queueSongIds;
          expect([...listed]..remove('gone'), songs(count));
          final held = active().sourceIds;
          expect(held, listed.take(held.length));
          expect(held, isNot(contains('gone')));
          expect(h.snapshot.currentSongId, 'song-3');
          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(75, 78));
          await h.onTaskRemoved();
          expect(await diskIds(), listed);
          expect(await diskSong(), 'song-3');
        });
      }

      test('Play looks on when the song it moved a restored queue of $count to '
          'loses its source', () async {
        await restart(
          count: count,
          positionMs: 75000,
          positionStreams: true,
          lockCached: true,
        );
        unplayable().add('song-3');
        active().failLoadSongId = 'song-4';
        (gate as _HoldingGate).failsDirect.add('song-4');

        await h.play();
        await quiet();

        expect(h.snapshot.queueSongIds, songs(count));
        expect(h.snapshot.currentSongId, 'song-5');
        expect(active().audibleSongId, 'song-5');
      });

      test('Play keeps a restored queue of $count when the recent songs cannot '
          'load either', () async {
        await restart(count: count, positionMs: 75000, positionStreams: true);
        unplayable().addAll(songs(count));

        await outcome(h.play());
        await quiet();

        expect(h.snapshot.queueSongIds, songs(count));
        expect(h.snapshot.currentSongId, 'song-3');
        expect(h.snapshot.isLoading, isFalse);
        expect(active().playing, isFalse);
        await h.onTaskRemoved();
        expect(await diskIds(), songs(count));
        expect(await diskSong(), 'song-3');
        expect((await db.playQueueDao.getQueueState())!.positionMs, 75000);

        unplayable().clear();
        await h.prepare();
        await quiet();
        expect(active().playing, isFalse);

        await h.play();
        await quiet();
        expect(active().audibleSongId, 'song-3');
        expect(active().position.inSeconds, inInclusiveRange(75, 78));
      });

      test('Play keeps the place of a restored queue of $count when the song '
          'it moved to is lost and no other can load', () async {
        await restart(
          count: count,
          positionMs: 75000,
          history: false,
          positionStreams: true,
          lockCached: true,
        );
        unplayable().addAll(songs(count)..remove('song-4'));
        active().failLoadSongId = 'song-4';
        (gate as _HoldingGate).failsDirect.add('song-4');

        await outcome(h.play());
        await quiet();

        expect(h.snapshot.queueSongIds, songs(count));
        expect(h.snapshot.currentSongId, 'song-3');
        expect(h.snapshot.isLoading, isFalse);
        expect(active().playing, isFalse);
        await h.onTaskRemoved();
        expect(await diskIds(), songs(count));
        expect(await diskSong(), 'song-3');
        expect((await db.playQueueDao.getQueueState())!.positionMs, 75000);
      });

      test('Android Auto preparing Resume Queue of $count over a playing '
          'station ends paused on the queue', () async {
        await start(count: count);
        await h.replaceQueue(
          songs(count),
          startIndex: 3,
          expandMatchFlows: false,
        );
        await settleQueue(h);
        await h.playRadioStream(
          stationId: 's',
          stationName: 's',
          streamUrl: 'https://radio.example/s',
        );
        await quiet();
        expect(active().playing, isTrue);

        await h.prepareFromMediaId('recent/resume');
        await quiet();

        expect(active().playing, isFalse);
        expect(h.playbackState.value.playing, isFalse);
        expect(
          active().sourceIds,
          songs(count).take(active().sourceIds.length),
        );
        // The station stays shown over the songs until #1533 is fixed.
        expect(active().sourceIds[active().index!], 'song-3');
      });

      test(
        'Play keeps a restored queue of $count with no playable song, at its '
        'place (#1532)',
        () async {
          await restart(
            count: count,
            positionMs: 75000,
            history: false,
            positionStreams: true,
          );
          unplayable().addAll(songs(count));

          await outcome(h.play());
          await quiet();

          expect(h.snapshot.queueSongIds, songs(count));
          expect(h.snapshot.currentSongId, 'song-3');
          expect(h.snapshot.isLoading, isFalse);
          expect(active().playing, isFalse);
          await h.onTaskRemoved();
          expect(await diskIds(), songs(count));
          expect(await diskSong(), 'song-3');
          expect((await db.playQueueDao.getQueueState())!.positionMs, 75000);

          // The Play that found nothing is over: prepare() only loads.
          unplayable().clear();
          await h.prepare();
          await quiet();
          expect(active().playing, isFalse);

          await h.play();
          await quiet();
          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(75, 78));
        },
      );

      for (final sequence in [
        'play',
        'pause',
        'pause,play',
        'play,pause',
        'play,pause,play',
        'stop,play',
      ]) {
        test('the last of Play, $sequence wins while a restored queue of '
            '$count loads (#1517)', () async {
          await restart(count: count, positionMs: 75000, positionStreams: true);
          final held = Completer<void>();
          final entered = Completer<void>();
          active()
            ..loadGate = held
            ..loadEntered = entered;
          final work = [outcome(h.play())];
          await entered.future;
          for (final command in sequence.split(',')) {
            work.add(
              outcome(switch (command) {
                'play' => h.play(),
                'stop' => h.stop(),
                _ => h.pause(),
              }),
            );
            await wait(20);
          }
          held.complete();
          await Future.wait(work);
          await quiet();

          final playing = !sequence.endsWith('pause');
          expect(active().playing, playing);
          expect(h.playbackState.value.playing, playing);
          expect(h.snapshot.queueSongIds, songs(count));
          expect(h.snapshot.currentSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(75, 78));
        });
      }

      for (final sequence in [
        'none',
        'play',
        'play,pause',
        'play,pause,play',
        'pause,play',
      ]) {
        test('commands $sequence while a failed station brings back a queue of '
            '$count', () async {
          await start(count: count);
          await h.replaceQueue(
            songs(count),
            startIndex: 3,
            expandMatchFlows: false,
          );
          await settleQueue(h);
          final station = Completer<void>();
          final stationEntered = Completer<void>();
          active()
            ..loadGate = station
            ..loadEntered = stationEntered;
          final work = [
            outcome(
              h.playRadioStream(
                stationId: 's',
                stationName: 's',
                streamUrl: 'https://radio.example/s',
              ),
            ),
          ];
          await stationEntered.future;
          final reading = gate
            ..blockedSongId = 'song-3'
            ..entered = Completer<void>()
            ..release = Completer<void>();
          station.completeError(StateError('dead'));
          await reading.entered!.future;
          final held = Completer<void>();
          final entered = Completer<void>();
          active()
            ..loadGate = held
            ..loadEntered = entered;
          reading
            ..blockedSongId = null
            ..release!.complete();
          await entered.future;
          if (sequence != 'none') {
            for (final command in sequence.split(',')) {
              work.add(outcome(command == 'play' ? h.play() : h.pause()));
              await wait(20);
            }
          }
          held.complete();
          await Future.wait(work);
          await quiet();

          final playing = sequence != 'none' && !sequence.endsWith('pause');
          expect(h.snapshot.radioStation, isNull);
          expect(h.snapshot.queueSongIds, songs(count));
          expect(h.snapshot.currentSongId, 'song-3');
          expect(active().playing, playing);
          expect(h.playbackState.value.playing, playing);
        });
      }

      test('a seek while Play loads a restored queue of $count opens the '
          'target', () async {
        await restart(count: count, positionMs: 75000, positionStreams: true);
        final held = Completer<void>();
        final entered = Completer<void>();
        active()
          ..simulateProgress = true
          ..loadGate = held
          ..loadEntered = entered;
        final play = outcome(h.play());
        await entered.future;
        final seek = outcome(h.seek(const Duration(seconds: 30)));
        await wait(20);
        held.complete();
        await Future.wait([play, seek]);
        await quiet();

        expect(h.snapshot.queueSongIds, songs(count));
        expect(active().audibleSongId, 'song-3');
        expect(active().position.inSeconds, inInclusiveRange(30, 33));
      });
    }

    for (final count in [9, 64, 70, 300]) {
      for (final (how, load) in <(String, Future<void> Function())>[
        ('prepare', () => h.prepare()),
        ('preparing Resume Queue', () => h.prepareFromMediaId('recent/resume')),
        ('Play', () => h.play()),
        (
          'a station that fails',
          () async {
            final entered = Completer<void>();
            final held = Completer<void>();
            active()
              ..loadGate = held
              ..loadEntered = entered;
            final station = outcome(
              h.playRadioStream(
                stationId: 's',
                stationName: 's',
                streamUrl: 'https://radio.example/s',
              ),
            );
            await entered.future;
            held.completeError(StateError('dead'));
            await station;
          },
        ),
      ]) {
        test('$how keeps the songs of a restored queue of $count that cannot '
            'play while offline', () async {
          await restart(count: count, positionMs: 75000, positionStreams: true);
          final offline = songs(count)..remove('song-3');
          unplayable().addAll(offline);

          await load();
          await quiet();

          expect(h.snapshot.radioStation, isNull);
          expect(h.snapshot.queueSongIds, songs(count));
          expect(h.snapshot.currentSongId, 'song-3');
          expect(active().playing, how == 'Play');
          await h.onTaskRemoved();
          expect(await diskIds(), songs(count));
          expect(await diskSong(), 'song-3');

          // Online again every song plays.
          unplayable().clear();
          await h.play();
          await quiet();
          expect(active().audibleSongId, 'song-3');
          await h.skipToNext();
          await quiet();
          expect(active().audibleSongId, 'song-4');
          await h.playFromIndex(0);
          await quiet();
          expect(active().audibleSongId, 'song-0');
          expect(h.snapshot.queueSongIds, songs(count));
          expect(await diskIds(), songs(count));
        });
      }
    }

    for (final count in [12, 70, 300]) {
      for (final (how, go, next) in <(String, Future<void> Function(), String)>[
        (
          'the end of song-6',
          () async => active().finishCurrentTrack(),
          'song-9',
        ),
        ('Next', () => h.skipToNext(), 'song-9'),
        ('a tap on song-9', () => h.playFromIndex(9), 'song-9'),
        ('a tap on offline song-7', () => h.playFromIndex(7), 'song-6'),
        ('Previous', () => h.skipToPrevious(), 'song-3'),
        ('a tap on song-0', () => h.playFromIndex(0), 'song-0'),
      ]) {
        test('$how in a restored queue of $count passes over its offline songs '
            'and keeps them', () async {
          await restart(count: count, row: 6, positionStreams: true);
          unplayable().addAll(['song-4', 'song-5', 'song-7', 'song-8']);
          await h.play();
          await quiet();
          expect(active().audibleSongId, 'song-6');

          await go();
          await quiet();

          expect(active().audibleSongId, next);
          expect(h.snapshot.currentSongId, next);
          expect(h.snapshot.currentIndex, songs(count).indexOf(next));
          expect(h.snapshot.queueSongIds, songs(count));
          await h.onTaskRemoved();
          expect(await diskIds(), songs(count));
          expect(await diskSong(), next);
        });
      }
    }

    for (final (name, edit, change)
        in <(String, Future<void> Function(), void Function(List<String>))>[
          (
            'moving offline song-7 next to the playing song',
            () => h.reorderQueue(7, 4),
            (all) => all.insert(4, all.removeAt(7)),
          ),
          (
            'moving offline song-1 to the end',
            () => h.reorderQueue(1, 9),
            (all) => all.add(all.removeAt(1)),
          ),
          (
            'moving song-5 before offline song-1',
            () => h.reorderQueue(5, 1),
            (all) => all.insert(1, all.removeAt(5)),
          ),
          (
            'moving the playing song past offline song-7',
            () => h.reorderQueue(3, 9),
            (all) => all.add(all.removeAt(3)),
          ),
          (
            'moving the playing song before offline song-1',
            () => h.reorderQueue(3, 0),
            (all) => all.insert(0, all.removeAt(3)),
          ),
          (
            'putting offline song-1 back behind the last song',
            () async {
              await h.removeAt(8);
              await h.removeAt(7);
              await h.insertQueueRuns([
                QueueInsertRun(
                  7,
                  await db.libraryDao.getSongsByIds(['song-1']),
                ),
              ]);
            },
            (all) => all
              ..removeRange(7, 9)
              ..add('song-1'),
          ),
          (
            'shuffle on and off',
            () async {
              await h.setShuffleMode(AudioServiceShuffleMode.all);
              await quiet();
              expect(h.snapshot.queueSongIds, unorderedEquals(songs(9)));
              await h.setShuffleMode(AudioServiceShuffleMode.none);
            },
            (_) {},
          ),
        ]) {
      test('$name keeps every song of a restored queue', () async {
        await restart(positionStreams: true);
        unplayable().addAll(['song-1', 'song-7']);
        await h.play();
        await quiet();
        final loads = active().sourceLoads;

        await edit();
        await quiet();

        final all = songs(9);
        change(all);
        expect(h.snapshot.queueSongIds, all);
        expect(h.snapshot.currentSongId, 'song-3');
        expect(active().audibleSongId, 'song-3');
        expect(active().sourceLoads, loads, reason: 'song-3 was reloaded');
        await h.onTaskRemoved();
        expect(await diskIds(), all);
        expect(await diskSong(), 'song-3');
      });
    }

    test('a restored queue ends quietly before its offline songs, and goes on '
        'once they can play', () async {
      await restart(row: 6, positionStreams: true);
      unplayable().addAll(['song-7', 'song-8']);
      final failures = <Object>[];
      final sub = h.loadFailureStream.listen(failures.add);
      addTearDown(sub.cancel);
      await h.play();
      await quiet();

      active().finishCurrentTrack();
      await quiet();

      final loads = rows.reads;
      await wait(300);
      expect(rows.reads, loads, reason: 'it must not keep trying');
      expect(h.playbackState.value.playing, isFalse);
      expect(h.snapshot.isLoading, isFalse);
      expect(h.snapshot.currentSongId, 'song-6');
      expect(h.snapshot.queueSongIds, songs(9));
      expect(failures, isEmpty);

      unplayable().clear();
      await until(() => active().audibleSongId == 'song-7');
      expect(h.snapshot.queueSongIds, songs(9));
    });

    /// Waits for a release retry to give the player [id].
    Future<void> released(String id) async {
      for (var i = 0; i < 200 && !active().sourceIds.contains(id); i++) {
        await wait(50);
      }
      expect(active().sourceIds, contains(id));
      await wait(100);
    }

    // A second press before the first has landed.
    for (final count in [9, 64, 70]) {
      for (final (name, play, undo, press, lands)
          in <(String, bool, bool, Future<void> Function(), String)>[
            ('Next, Next', false, false, () => h.skipToNext(), 'song-5'),
            (
              'Next, Previous',
              false,
              false,
              () => h.skipToPrevious(),
              'song-3',
            ),
            ('Next, a tap', false, false, () => h.playFromIndex(7), 'song-7'),
            ('Next, Next', true, false, () => h.skipToNext(), 'song-5'),
            ('Next, Next', false, true, () => h.skipToNext(), 'song-5'),
            ('Next, Next', true, true, () => h.skipToNext(), 'song-5'),
          ]) {
        test('${undo ? 'Undo' : 'a removal'}${play ? ' after Play' : ''}, then '
            '$name, of a restored queue of $count stays', () async {
          await restart(count: count, positionStreams: true);
          final song = await db.libraryDao.getSongsByIds(['song-2']);
          if (undo) await h.removeAt(2);
          final first = (gate as _HoldingGate).hold('song-4');
          final work = [
            if (play) outcome(h.play()),
            outcome(
              undo
                  ? h.insertQueueRuns([QueueInsertRun(2, song)])
                  : h.removeAt(2),
            ),
            h.skipToNext(),
          ];
          await (gate as _HoldingGate).entries['song-4']!.future;
          await wait(5);

          work.add(press());
          first.complete();
          expect(await Future.wait(work), everyElement(isNull));
          await quiet();

          final left = songs(count);
          if (!undo) left.removeAt(2);
          expect(h.snapshot.queueSongIds, left);
          final shown = h.snapshot.currentSongId;
          expect(shown, lands);
          expect(h.snapshot.currentIndex, left.indexOf(shown!));
          expect(active().sourceIds[active().index!], shown);
          expectNativeMirrorsQueue(h, active());
          await h.onTaskRemoved();
          expect(await diskIds(), left);
          expect(await diskSong(), shown);
        });
      }

      for (final (name, press, lands)
          in <(String, Future<void> Function(), String)>[
            ('a tap', () => h.playFromIndex(7), 'song-7'),
            ('Next', () => h.skipToNext(), 'song-4'),
            ('Previous', () => h.skipToPrevious(), 'song-2'),
            (
              'Next, Next',
              () async {
                await h.skipToNext();
                await h.skipToNext();
              },
              'song-5',
            ),
          ]) {
        for (final by in ['Play', 'Android Auto']) {
          test('$name while $by still prepares a restored queue of $count '
              'wins', () async {
            final maintenance = Completer<void>();
            await restart(
              count: count,
              positionStreams: true,
              maintenance: maintenance,
            );
            final play = outcome(
              by == 'Play' ? h.play() : h.playFromMediaId('recent/resume'),
            );
            await wait(20);
            await press();
            maintenance.complete();
            await play;
            await quiet();

            expect(active().audibleSongId, lands);
            expect(h.snapshot.currentSongId, lands);
            expect(h.snapshot.isLoading, isFalse);
            expect(h.snapshot.queueSongIds, songs(count));
          });
        }
      }
    }

    // The second press rebuilds the queue the first is still loading, and the
    // third starts from that one.
    for (final count in [9, 70]) {
      for (final (name, edit) in <(String, Future<void> Function())>[
        ('a move', () => h.reorderQueue(6, 1)),
        ('a removal', () => h.removeAt(1)),
      ]) {
        test('$name between three presses of Next on a restored queue of '
            '$count stays', () async {
          for (var ms = 0; ms <= 20; ms++) {
            await restart(count: count, positionStreams: true);
            final work = [outcome(h.skipToNext())];
            await wait(ms ~/ 4);
            work.add(outcome(edit()));
            for (final pause in [ms ~/ 2, ms]) {
              await wait(pause);
              work.add(outcome(h.skipToNext()));
            }
            expect(
              await Future.wait(work),
              everyElement(isNull),
              reason: '$ms',
            );
            await quiet();

            final left = songs(count);
            name == 'a move'
                ? left.insert(1, left.removeAt(6))
                : left.removeAt(1);
            expect(h.snapshot.queueSongIds, left, reason: '$ms');
            expect(h.snapshot.currentSongId, isNot('song-4'), reason: '$ms');
            expectNativeMirrorsQueue(h, active());
            await h.onTaskRemoved();
            expect(await diskIds(), left, reason: '$ms');
          }
        });
      }
    }

    test(
      'two losses of the sound in a row still resume when they end',
      () async {
        await restart(positionStreams: true);
        final session = TestAudioSession();
        h.debugWireAudioSession(session);
        addTearDown(session.close);
        await h.play();
        await quiet();
        for (final begin in [true, true, false]) {
          session.interruptions.add(
            AudioInterruptionEvent(begin, AudioInterruptionType.pause),
          );
          await pumpEventQueue();
          expect(active().playing, !begin);
        }
      },
    );

    for (final (name, losses, plays) in [
      (
        'after another app took the sound plays',
        [AudioInterruptionType.unknown],
        true,
      ),
      (
        'after another app took the sound during a call plays',
        [AudioInterruptionType.pause, AudioInterruptionType.unknown],
        true,
      ),
      (
        'during a call cancels the resume',
        [AudioInterruptionType.pause],
        false,
      ),
    ]) {
      test('one headset click $name', () async {
        await restart(positionStreams: true);
        final session = TestAudioSession();
        h.debugWireAudioSession(session);
        addTearDown(session.close);
        await h.play();
        await quiet();
        for (final loss in losses) {
          session.interruptions.add(AudioInterruptionEvent(true, loss));
          await pumpEventQueue();
        }
        expect(active().playing, isFalse);
        await h.click();
        await quiet();
        expect(active().playing, plays);
        if (plays) return;
        session.interruptions.add(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await quiet();
        expect(active().playing, isFalse);
      });
    }

    for (final turns in [3, 10, 30]) {
      test('a tap $turns turns after a seek and Play of a restored queue '
          'wins', () async {
        await restart(positionStreams: true);
        final seek = outcome(h.seek(const Duration(seconds: 30)));
        final play = outcome(h.play());
        await pumpEventQueue(times: turns);
        await h.playFromIndex(7);
        await Future.wait([seek, play]);
        await quiet();
        expect(active().audibleSongId, 'song-7');
        expect(h.snapshot.currentSongId, 'song-7');
      });
    }

    for (final count in [9, 200]) {
      test(
        'Next while Previous wraps a shuffled queue of $count to its offline '
        'last song moves on',
        () async {
          await restart(count: count, row: 0, positionStreams: true);
          await h.setRepeatMode(AudioServiceRepeatMode.all);
          await h.setShuffleMode(AudioServiceShuffleMode.all);
          await quiet();
          final order = [...h.snapshot.queueSongIds];
          expect(h.snapshot.currentIndex, 0);
          unplayable().add(order.last);
          await h.play();
          await quiet();
          final landing = (gate as _HoldingGate).hold(order[count - 2]);

          await h.skipToPrevious();
          await (gate as _HoldingGate).entries[order[count - 2]]!.future;
          final next = outcome(h.skipToNext());
          landing.complete();
          await next;
          await quiet();

          expect(h.snapshot.isLoading, isFalse);
          // Past the offline last song, at the top.
          expect(active().audibleSongId, order.first);
          expect(h.snapshot.currentSongId, order.first);
          expect(h.snapshot.queueSongIds, order);
          active().finishCurrentTrack();
          await quiet();
          expect(active().audibleSongId, order[1]);
        },
      );
    }

    test('Next on the last row of a shuffled, restored queue with Repeat All '
        'goes to the top', () async {
      await restart(row: 8, positionStreams: true);
      await h.setRepeatMode(AudioServiceRepeatMode.all);
      await h.setShuffleMode(AudioServiceShuffleMode.all);
      await h.reorderQueue(h.snapshot.currentIndex!, 9);
      await quiet();
      final order = [...h.snapshot.queueSongIds];
      expect(h.snapshot.currentIndex, 8);
      await h.skipToNext();
      await quiet();
      expect(h.snapshot.currentSongId, order.first);
      expect(h.snapshot.queueSongIds, order);
    });

    for (final count in [9, 70]) {
      for (final (name, offline, row, lands) in [
        ('with its first songs offline', [0, 1], count - 1, 'song-2'),
        (
          'in front of offline songs',
          [for (var i = 7; i < count; i++) i],
          6,
          'song-0',
        ),
        (
          'around offline songs',
          [0, 1, for (var i = 7; i < count; i++) i],
          6,
          'song-2',
        ),
      ]) {
        for (final pause in [false, true]) {
          test('Play${pause ? ' after Pause' : ''} on a queue of $count that '
              'ended $name starts it again', () async {
            await restart(count: count, row: row, positionStreams: true);
            unplayable().addAll(offline.map((i) => 'song-$i'));
            final failures = <Object>[];
            final sub = h.loadFailureStream.listen(failures.add);
            addTearDown(sub.cancel);
            await h.play();
            await quiet();
            active().finishCurrentTrack();
            await quiet();
            expect(h.playbackState.value.playing, isFalse);

            if (pause) await h.pause();
            await h.play();
            await quiet();

            expect(failures, isEmpty);
            expect(active().state, ProcessingState.ready);
            expect(active().audibleSongId, lands);
            expect(h.snapshot.currentSongId, lands);
            expect(h.playbackState.value.playing, isTrue);
            expect(h.snapshot.queueSongIds, songs(count));
          });
        }
      }

      test('Play on the offline last row of a restored queue of $count whose '
          'load failed starts at the top', () async {
        await restart(count: count, row: count - 1, positionStreams: true);
        unplayable().add('song-${count - 1}');
        await h.play();
        await quiet();
        expect(active().audibleSongId, 'song-0');
        expect(h.snapshot.queueSongIds, songs(count));
      });

      test('Play on an ended queue of $count that is all offline by now '
          'ends', () async {
        await restart(count: count, row: 6, positionStreams: true);
        unplayable().addAll(songs(count)..remove('song-6'));
        await h.play();
        await quiet();
        active().finishCurrentTrack();
        await quiet();
        unplayable().add('song-6');
        await h.play();
        await quiet();
        expect(h.playbackState.value.playing, isFalse);
        expect(active().playing, isFalse);
        expect(h.snapshot.isLoading, isFalse);
        expect(h.snapshot.queueSongIds, songs(count));

        unplayable().clear();
        await h.play();
        await quiet();
        expect(active().audibleSongId, 'song-7');
      });

      test('preparing Resume Queue of $count after its end stays silent, and '
          'Play starts it again', () async {
        await restart(count: count, row: count - 1, positionStreams: true);
        await h.play();
        await quiet();
        active().finishCurrentTrack();
        await quiet();

        await h.prepareFromMediaId('recent/resume');
        await quiet();
        expect(active().playing, isFalse);
        expect(h.playbackState.value.playing, isFalse);
        expect(h.snapshot.queueSongIds, songs(count));

        await h.play();
        await quiet();
        expect(active().audibleSongId, 'song-0');
        expect(active().state, ProcessingState.ready);
      });

      test('preparing Resume Queue of $count while it plays offline leaves it '
          'playing, and shown', () async {
        await restart(count: count, positionStreams: true);
        await h.play();
        await quiet();
        final loads = active().sourceLoads;
        unplayable().addAll(songs(count));
        await h.prepareFromMediaId('recent/resume');
        await quiet();
        expect(active().sourceLoads, loads);
        expect(active().audibleSongId, 'song-3');
        active().finishCurrentTrack();
        await quiet();
        expect(active().audibleSongId, 'song-4');
        expect(h.snapshot.currentSongId, 'song-4');
        await h.removeAt(0);
        await quiet();
        expect(h.snapshot.queueSongIds, songs(count).skip(1));
        expectNativeMirrorsQueue(h, active());
      });

      for (final (name, losses) in [
        ('another app took the sound', [AudioInterruptionType.unknown]),
        (
          'another app took the sound during a call',
          [AudioInterruptionType.pause, AudioInterruptionType.unknown],
        ),
        ('its time is over', <AudioInterruptionType>[]),
      ]) {
        test('a queue of $count that ended before its offline songs stays '
            'silent once $name', () async {
          await restart(
            count: count,
            row: 6,
            positionStreams: true,
            timeouts: NavisPlaybackTimeouts(
              load: short.load,
              reset: short.reset,
              control: short.control,
              radioRecovery: losses.isEmpty
                  ? const Duration(milliseconds: 500)
                  : const Duration(minutes: 10),
            ),
          );
          final session = TestAudioSession();
          h.debugWireAudioSession(session);
          addTearDown(session.close);
          unplayable().addAll(songs(count).skip(7));
          await h.play();
          await quiet();
          active().finishCurrentTrack();
          await quiet();
          expect(h.playbackState.value.playing, isFalse);

          for (final loss in losses) {
            session.interruptions.add(AudioInterruptionEvent(true, loss));
            await pumpEventQueue();
          }
          if (losses.isEmpty) await wait(600);
          unplayable().clear();
          losses.isEmpty ? await wait(4500) : await released('song-7');
          expect(active().state, ProcessingState.completed);
          expect(h.playbackState.value.playing, isFalse);
          expect(h.snapshot.currentSongId, 'song-6');

          await h.play();
          await quiet();
          expect(active().audibleSongId, 'song-7');
        });
      }
    }

    for (final offline in [false, true]) {
      // One added after offline songs waits behind them.
      for (final edit in [
        'play next',
        if (!offline) ...['add', 'add with an offline song'],
        'play',
      ]) {
        test(
          '$edit long after a queue ended${offline ? ' before offline songs' : ''} '
          'plays',
          () async {
            await restart(
              row: offline ? 6 : 8,
              positionStreams: true,
              timeouts: NavisPlaybackTimeouts(
                load: short.load,
                reset: short.reset,
                control: short.control,
                radioRecovery: const Duration(milliseconds: 300),
              ),
            );
            if (offline) unplayable().addAll(['song-7', 'song-8']);
            await h.play();
            await quiet();
            active().finishCurrentTrack();
            await quiet();
            // Longer than a release waits before it tries again.
            await wait(4500);
            expect(h.playbackState.value.playing, isFalse);

            switch (edit) {
              case 'play next':
                await h.playNext(['song-0'], expandMatchFlows: false);
              case 'add':
                await h.addToQueue(['song-0'], expandMatchFlows: false);
              case 'add with an offline song':
                unplayable().add('song-1');
                await h.addToQueue([
                  'song-0',
                  'song-1',
                ], expandMatchFlows: false);
              case _:
                unplayable().clear();
                await h.play();
            }
            await wait(1000);
            expect(active().state, ProcessingState.ready);
            expect(
              active().audibleSongId,
              edit != 'play'
                  ? 'song-0'
                  : offline
                  ? 'song-7'
                  : 'song-0',
            );
            expect(h.snapshot.currentSongId, active().audibleSongId);
          },
        );
      }
    }

    test('an ended queue goes on after an interruption that ends', () async {
      await restart(row: 6, positionStreams: true);
      final session = TestAudioSession();
      h.debugWireAudioSession(session);
      addTearDown(session.close);
      unplayable().addAll(['song-7', 'song-8']);
      await h.play();
      await quiet();
      active().finishCurrentTrack();
      await quiet();
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      unplayable().clear();
      await released('song-7');
      expect(active().audibleSongId, isNull);
      session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.pause),
      );
      await until(() => active().audibleSongId == 'song-7');
    });

    for (final ms in [0, 2, 5, 10, 20]) {
      test('Play $ms ms after removing the last, playing song plays the one '
          'before it', () async {
        await restart(count: 2, row: 1, positionStreams: true);
        await h.play();
        await quiet();
        final stop = active().stopGate = Completer<void>();
        final entered = active().stopEntered = Completer<void>();
        final removal = outcome(h.removeAt(1));
        await entered.future;
        final play = outcome(h.play());
        await wait(ms);
        stop.complete();
        await Future.wait([removal, play]);
        await quiet();
        expect(active().audibleSongId, 'song-0');
        expect(h.snapshot.currentSongId, 'song-0');
        expect(h.snapshot.queueSongIds, ['song-0']);
      });
    }

    for (final count in [9, 70]) {
      test('Keep Current right after Play of a restored queue of $count whose '
          'song is offline ends paused on it', () async {
        await restart(count: count, positionStreams: true);
        unplayable().add('song-3');
        final lookup = (gate as _HoldingGate).hold('song-3');
        final play = outcome(h.play());
        await (gate as _HoldingGate).entries['song-3']!.future;
        final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
        await pumpEventQueue();
        lookup.complete();
        await Future.wait([play, keep]);
        await quiet();
        expect(h.snapshot.queueSongIds, ['song-3']);
        expect(active().playing, isFalse);
        expect(h.playbackState.value.playing, isFalse);

        unplayable().clear();
        await h.play();
        await quiet();
        expect(active().audibleSongId, 'song-3');
      });
    }

    test(
      'a pause after a save that left a song out saves the right song',
      () async {
        await restart(positionStreams: true);
        await h.play();
        await quiet();
        await db.customStatement("DELETE FROM songs WHERE id = 'song-1'");
        await h.removeAt(8);
        await h.onTaskRemoved();
        final left = songs(8)..remove('song-1');
        expect(await diskIds(), left);

        // Its row counts a song the disk does not have.
        await wait(1500);
        await h.pause();
        await wait(600);
        expect(h.snapshot.currentSongId, 'song-3');
        expect(await diskIds(), left);
        expect(await diskSong(), 'song-3');
      },
    );

    test('putting back an offline song during a cross-fade ends the fade and '
        'keeps the song', () async {
      await restart(positionStreams: true, crossfade: true);
      final song = await db.libraryDao.getSongsByIds(['song-8']);
      await h.removeAt(8);
      unplayable().add('song-8');
      await h.play();
      await quiet();
      bool fading() =>
          (h.collectPlaybackDiagnostics()['crossfade']!
                  as Map<String, Object?>)['active']!
              as bool;
      await h.debugStartCrossfade();
      expect(fading(), isTrue);
      await h.insertQueueRuns([QueueInsertRun(5, song)]);
      expect(fading(), isFalse);
      await quiet();
      expect(active().audibleSongId, 'song-3');
      expect(h.snapshot.currentSongId, 'song-3');
      expect(h.snapshot.queueSongIds, songs(8)..insert(5, 'song-8'));
      expectNativeMirrorsQueue(h, active());
    });

    for (final last in [false, true]) {
      test('past an offline song and one that does not load, a restored queue '
          '${last ? 'ends' : 'goes on'}', () async {
        await restart(count: last ? 9 : 12, row: 6, positionStreams: true);
        unplayable().add('song-7');
        await h.play();
        await quiet();
        active().failLoadSongId = 'song-8';

        active().finishCurrentTrack();
        await quiet();

        final reads = rows.reads;
        await wait(300);
        expect(rows.reads, reads, reason: 'it must not keep trying');
        expect(h.snapshot.isLoading, isFalse);
        expect(h.snapshot.queueSongIds, songs(last ? 9 : 12));
        expect(h.playbackState.value.playing, !last);
        expect(h.snapshot.currentSongId, last ? 'song-6' : 'song-9');
        if (!last) expect(active().audibleSongId, 'song-9');
      });
    }

    for (final next in [null, 'song-9']) {
      for (final playing in [true, false]) {
        test('removing the ${playing ? 'playing' : 'paused'} song before '
            'offline songs goes on with $next', () async {
          await restart(count: 12, positionMs: 75000, positionStreams: true);
          unplayable().addAll(
            songs(12)..removeWhere(['song-3', next].contains),
          );
          await h.play();
          await quiet();
          if (!playing) await h.pause();

          await h.removeAt(3);
          await quiet();

          final left = songs(12)..remove('song-3');
          expect(h.snapshot.queueSongIds, left);
          expect(h.snapshot.isLoading, isFalse);
          expect(h.playbackState.value.playing, playing && next != null);
          expect(
            h.snapshot.currentSongId,
            playing && next != null ? next : 'song-4',
          );
          await h.onTaskRemoved();
          expect(await diskIds(), left);
          expect(await diskSong(), h.snapshot.currentSongId);
          expect(
            (await db.playQueueDao.getQueueState())!.positionMs,
            lessThan(3000),
          );

          await h.addToQueue(['song-0'], expandMatchFlows: false);
          await quiet();
          expect(h.snapshot.queueSongIds, [...left, 'song-0']);
          unplayable().clear();
          await h.play();
          await quiet();
          expect(h.snapshot.queueSongIds, [...left, 'song-0']);
          expect(
            active().audibleSongId,
            playing && next != null ? next : 'song-4',
          );
          await h.onTaskRemoved();
          expect(await diskIds(), [...left, 'song-0']);
        });
      }
    }

    // The player holds only the last song: the one before it is offline.
    for (final count in [9, 70]) {
      for (final (name, act, change, inFront)
          in <
            (
              String,
              Future<void> Function(String id)?,
              void Function(List<String>, String id),
              bool,
            )
          >[
            ('nothing else', null, (_, _) {}, false),
            (
              'Add to Queue',
              (id) => h.addToQueue([id], expandMatchFlows: false),
              (all, id) => all.add(id),
              false,
            ),
            (
              'Play Next',
              (id) => h.playNext([id], expandMatchFlows: false),
              (all, id) => all.add(id),
              false,
            ),
            (
              'an insert on row 1',
              (id) async => h.insertQueueRuns([
                QueueInsertRun(1, await db.libraryDao.getSongsByIds([id])),
              ]),
              (all, id) => all.insert(1, id),
              true,
            ),
            (
              'a merge',
              (id) async => h.mergeIntoUpcoming(
                await db.libraryDao.getSongsByIds([id]),
                notBefore: 0,
              ),
              (all, id) => all.add(id),
              false,
            ),
          ]) {
        test('removing the last song of a restored queue of $count with only '
            'offline songs before it keeps those, then $name', () async {
          final last = count - 1;
          await restart(count: count, row: last, positionStreams: true);
          unplayable().addAll(songs(last));
          await h.play();
          await quiet();
          expect(active().sourceIds, ['song-$last']);

          await h.removeAt(last);
          await quiet();
          final left = songs(last);
          expect(h.snapshot.queueSongIds, left);
          expect(h.snapshot.currentSongId, 'song-${last - 1}');
          expect(h.snapshot.currentIndex, last - 1);
          expect(active().sourceIds, isEmpty);
          expect(h.playbackState.value.playing, isFalse);

          if (act != null) await act('song-$last');
          await quiet();
          if (act != null) change(left, 'song-$last');
          expect(h.snapshot.queueSongIds, left);
          await h.onTaskRemoved();
          expect(await diskIds(), left);
          expect(await diskSong(), 'song-${last - 1}');

          unplayable().clear();
          await h.play();
          await quiet();
          expect(active().audibleSongId, 'song-${last - 1}');
          expect(h.snapshot.currentIndex, last - 1 + (inFront ? 1 : 0));
          expect(h.snapshot.queueSongIds, left);
        });
      }
    }

    test('removing the last song goes on at the top with Repeat All, also when '
        'the player holds no other song', () async {
      await restart(row: 8, positionStreams: true);
      unplayable().add('song-7');
      await h.setRepeatMode(AudioServiceRepeatMode.all);
      await h.play();
      await quiet();
      expect(active().sourceIds, ['song-8']);
      await h.removeAt(8);
      await quiet();
      expect(active().audibleSongId, 'song-0');
      expect(h.snapshot.currentIndex, 0);
      expect(h.snapshot.queueSongIds, songs(8));
    });

    // What the player can still play around song-3, and what Play then plays.
    for (final (playable, plays) in [
      (null, null),
      ('song-2', 'song-2'),
      ('song-7', 'song-7'),
    ]) {
      for (final playing in [true, false]) {
        test('Play pressed right after removing the '
            '${playing ? 'playing' : 'paused'} song never plays it, with '
            '$playable left to play', () async {
          await restart(positionStreams: true);
          unplayable().addAll(
            songs(9)..removeWhere(['song-3', playable].contains),
          );
          await h.play();
          await quiet();
          if (!playing) await h.pause();
          final player = active()..playedSongs.clear();

          await h.removeAt(3);
          final play = outcome(h.play());
          await play;
          await quiet();

          final left = songs(9)..remove('song-3');
          expect(active().audibleSongId, plays);
          expect(player.playedSongs, isNot(contains('song-3')));
          expect(active().playedSongs, isNot(contains('song-3')));
          expect(h.playbackState.value.playing, plays != null);
          expect(h.snapshot.currentSongId, plays ?? 'song-4');
          expect(h.snapshot.queueSongIds, left);
          await h.onTaskRemoved();
          expect(await diskIds(), left);
        });
      }
    }

    for (final (name, offline, gone, from, to)
        in <(String, String, String, int, int)>[
          ('a song from behind an offline one', 'song-2', 'song-1', 0, 9),
          ('the playing song to the end', 'song-5', 'song-6', 3, 9),
          ('the last song to the front', 'song-2', 'song-1', 8, 0),
        ]) {
      test('moving $name still moves it when a song on the way is '
          'gone', () async {
        await restart(positionStreams: true);
        unplayable().add(offline);
        await h.play();
        await quiet();
        unplayable().clear();
        (gate as _HoldingGate).gone.add(gone);

        await h.reorderQueue(from, to);
        await quiet();

        final all = songs(9);
        final moved = all.removeAt(from);
        all.insert(to == 0 ? 0 : to - 1, moved);
        all.remove(gone);
        expect(h.snapshot.queueSongIds, all);
        expect(active().audibleSongId, 'song-3');
        expect(h.snapshot.currentSongId, 'song-3');
        await h.onTaskRemoved();
        expect(await diskIds(), all);
      });
    }

    for (final shuffled in [false, true]) {
      for (final (name, row, add) in <(String, int?, Future<void> Function())>[
        (
          'Add to Queue',
          8,
          () => h.addToQueue(['song-8'], expandMatchFlows: false),
        ),
        (
          'Play Next',
          null,
          () => h.playNext(['song-8'], expandMatchFlows: false),
        ),
        (
          'Undo of a removal',
          6,
          () async => h.insertQueueRuns([
            QueueInsertRun(6, await db.libraryDao.getSongsByIds(['song-8'])),
          ]),
        ),
      ]) {
        test('$name of a song that is offline queues it, and it is passed '
            'over, shuffle: $shuffled', () async {
          await restart(positionStreams: true);
          await h.play();
          await quiet();
          await h.removeAt(8);
          if (shuffled) await h.setShuffleMode(AudioServiceShuffleMode.all);
          await quiet();
          final current = h.snapshot.currentIndex!;
          final all = [...h.snapshot.queueSongIds]
            ..insert(row ?? current + 1, 'song-8');
          unplayable().add('song-8');
          final loads = active().sourceLoads;

          await add();
          await quiet();

          expect(h.snapshot.queueSongIds, all);
          expect(active().audibleSongId, 'song-3');
          expect(active().sourceLoads, loads, reason: 'song-3 was reloaded');
          await h.onTaskRemoved();
          expect(await diskIds(), all);

          for (final next in [...all.skip(current + 1)]..remove('song-8')) {
            active().finishCurrentTrack();
            await quiet();
            expect(active().audibleSongId, next);
          }
          expect(h.snapshot.queueSongIds, all);
          if (!shuffled) return;
          await h.setShuffleMode(AudioServiceShuffleMode.none);
          await quiet();
          expect(
            h.snapshot.queueSongIds,
            songs(8)..insert(switch (name) {
              'Play Next' => 4,
              'Add to Queue' => 8,
              _ => songs(8).indexOf(all[5]) + 1,
            }, 'song-8'),
          );
        });
      }
    }

    for (final hang in [null, 'stop', 'setAudioSources']) {
      test('removing the last, playing song stops on the one before it, '
          'hanging: $hang', () async {
        await restart(row: 8, positionStreams: true);
        await h.play();
        await quiet();
        expect(active().sourceIds, songs(9));
        if (hang != null) active().hang.add(hang);

        await h.removeAt(8);
        await quiet();

        expect(h.snapshot.queueSongIds, songs(8));
        expect(h.snapshot.currentSongId, 'song-7');
        expect(h.snapshot.currentIndex, 7);
        expect(active().audibleSongId, isNull);
        expect(h.playbackState.value.playing, isFalse);
        await h.onTaskRemoved();
        expect(await diskIds(), songs(8));

        await h.play();
        await quiet();
        expect(active().audibleSongId, 'song-7');
        expect(h.snapshot.queueSongIds, songs(8));
      });
    }

    for (final (name, edit) in <(String, Future<void> Function())>[
      ('Play Next of', () => h.playNext(['song-8'], expandMatchFlows: false)),
      (
        'an insert of',
        () async => h.insertQueueRuns([
          QueueInsertRun(5, await db.libraryDao.getSongsByIds(['song-8'])),
        ]),
      ),
      ('moving the playing song past', () => h.reorderQueue(3, 9)),
    ]) {
      test('$name an offline song that the player does not take fails and '
          'changes nothing', () async {
        await restart(positionStreams: true);
        await h.play();
        await quiet();
        await h.removeAt(8);
        await quiet();
        unplayable().add('song-8');
        if (name.startsWith('moving')) {
          await h.addToQueue(['song-8'], expandMatchFlows: false);
          await quiet();
        }
        final before = [...h.snapshot.queueSongIds];
        active().hang.add('removeAudioSourceRange');

        final error = await outcome(edit());
        await quiet();

        expect(error, isNotNull);
        expect(h.snapshot.queueSongIds, before);
        expect(h.snapshot.currentSongId, 'song-3');
        await h.onTaskRemoved();
        expect(await diskIds(), before);
      });
    }

    for (final count in [9, 70]) {
      for (final played in [false, true]) {
        test('an output switch while offline keeps every song of a restored '
            'queue of $count, played: $played', () async {
          await restart(count: count, positionMs: 75000, positionStreams: true);
          if (played) {
            await h.play();
            await quiet();
          }
          unplayable().addAll(songs(count)..remove('song-3'));

          await h.switchOutput(ControllableAudioPlayer.new);
          await quiet();

          expect(h.snapshot.queueSongIds, songs(count));
          expect(h.snapshot.currentSongId, 'song-3');
          expect(active().sourceIds, ['song-3']);
          expect(active().position.inSeconds, inInclusiveRange(75, 78));
          await h.onTaskRemoved();
          expect(await diskIds(), songs(count));
          expect(await diskSong(), 'song-3');
        });
      }
    }

    test('Repeat All starts a restored queue again before its offline '
        'songs', () async {
      await restart(row: 6, positionStreams: true);
      unplayable().addAll(['song-7', 'song-8']);
      await h.setRepeatMode(AudioServiceRepeatMode.all);
      await h.play();
      await quiet();
      active().finishCurrentTrack();
      await quiet();
      expect(active().audibleSongId, 'song-0');
      expect(h.snapshot.queueSongIds, songs(9));
    });

    for (final (count, restored) in [(9, true), (40, true), (40, false)]) {
      for (final edit in ['remove', 'tap', 'move']) {
        test('a $edit by shown row while a ${restored ? 'restored' : 'new'} '
            'queue of $count leaves out a song', () async {
          await restart(count: count, positionStreams: true);
          final holding = gate as _HoldingGate;
          holding.gone.addAll(['song-1', 'song-5']);
          final wrong = <PlaybackSnapshot>[];
          final sub = h.snapshotStream.listen((shown) {
            if (shown.queueSongIds.elementAtOrNull(shown.currentIndex ?? -1) !=
                shown.currentSongId) {
              wrong.add(shown);
            }
          });
          addTearDown(sub.cancel);
          final fill = holding.hold('song-2');
          final play = outcome(
            restored
                ? h.play()
                : h.replaceQueue(
                    songs(count),
                    startIndex: 3,
                    expandMatchFlows: false,
                  ),
          );
          await holding.entries['song-2']!.future;
          await pumpEventQueue();

          final shown = h.snapshot.queueSongIds;
          expect(shown, isNot(contains('song-5')));
          final row = shown.indexOf('song-7');
          final work = outcome(switch (edit) {
            'remove' => h.removeAt(row),
            'tap' => h.playFromIndex(row),
            _ => h.reorderQueue(row, 0),
          });
          await pumpEventQueue();
          fill.complete();
          await Future.wait([play, work]);
          await quiet();

          // The tap ends the fill before it reaches song-1.
          final left = songs(count)
            ..removeWhere([if (edit != 'tap') 'song-1', 'song-5'].contains);
          if (edit != 'tap') left.remove('song-7');
          if (edit == 'move') left.insert(0, 'song-7');
          expect(h.snapshot.queueSongIds, left);
          expect(active().audibleSongId, edit == 'tap' ? 'song-7' : 'song-3');
          expect(wrong, isEmpty);
          await h.onTaskRemoved();
          expect(await diskIds(), left);
        });
      }
    }

    test('preparing Resume Queue stays silent after another app took the '
        'sound for good', () async {
      await restart(positionStreams: true);
      final session = TestAudioSession();
      h.debugWireAudioSession(session);
      addTearDown(session.close);
      await h.play();
      await quiet();
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.unknown),
      );
      await quiet();
      expect(active().playing, isFalse);

      await h.prepareFromMediaId('recent/resume');
      await quiet();

      expect(active().playing, isFalse);
      expect(h.snapshot.queueSongIds, songs(9));
    });

    for (final fails in [false, true]) {
      test('Keep Current after a tap and a Pause while a restored queue loads '
          'stays paused, song unavailable: $fails', () async {
        await restart(positionStreams: true);
        final holding = gate as _HoldingGate;
        final first = holding.hold('song-4');
        final play = outcome(h.play());
        await holding.entries['song-4']!.future;
        final lookup = holding.hold('song-6');
        final tap = outcome(h.playFromIndex(6));
        first.complete();
        await holding.entries['song-6']!.future;
        await h.pause();
        if (fails) holding.fails.add('song-6');
        final keep = outcome(h.retainCurrentSongAsQueue('song-6'));
        await pumpEventQueue();
        lookup.complete();
        await Future.wait([play, tap, keep]);
        await quiet();

        expect(active().playing, isFalse);
        expect(h.playbackState.value.playing, isFalse);
        expect(h.snapshot.isLoading, isFalse);
        expect(h.snapshot.queueSongIds, fails ? isNotEmpty : ['song-6']);
      });
    }

    test('Play keeps a restored queue of one whose song cannot load', () async {
      await restart(
        count: 1,
        row: 0,
        positionMs: 75000,
        history: false,
        positionStreams: true,
      );
      unplayable().add('song-0');
      await outcome(h.play());
      await quiet();
      expect(h.snapshot.queueSongIds, ['song-0']);
      expect(active().playing, isFalse);

      unplayable().clear();
      await h.play();
      await quiet();
      expect(active().audibleSongId, 'song-0');
      expect(active().position.inSeconds, inInclusiveRange(75, 78));
    });

    test('a restore that times out lists exactly the saved songs', () async {
      await restart(count: 70);
      active().loadGate = Completer<void>();
      await outcome(h.play());
      await wait();

      expect(h.snapshot.queueSongIds, songs(70));
      expect(h.snapshot.currentSongId, 'song-3');
      expect(h.snapshot.isLoading, isFalse);
      await h.onTaskRemoved();
      expect(await diskIds(), songs(70));
      expect(await diskSong(), 'song-3');

      await h.play();
      await settleQueue(h);
      expect(active().audibleSongId, 'song-3');
      expect(h.snapshot.queueSongIds, songs(70));
    });

    for (final count in [9, 70]) {
      test('a restored queue of $count whose load fails stays saved', () async {
        await restart(count: count);
        active().failLoadSongId = 'song-3';
        await outcome(h.play());
        await wait();

        expect(h.snapshot.queueSongIds, songs(count));
        expect(h.snapshot.currentSongId, 'song-3');
        expect(h.snapshot.isLoading, isFalse);
        expect(h.playbackState.value.playing, isFalse);
        expect(active().audibleSongId, isNull);
        expect(await diskIds(), songs(count));
        expect(await diskSong(), 'song-3');

        active().failLoadSongId = null;
        await h.play();
        await settleQueue(h);
        expect(active().audibleSongId, 'song-3');
        expect(h.snapshot.queueSongIds, songs(count));
      });
    }

    for (final count in [9, 70, 5000]) {
      test('a position save after restoring $count writes no songs', () async {
        await restart(count: count);
        await h.onTaskRemoved();
        await h.setRepeatMode(AudioServiceRepeatMode.all);

        expect(saves.calls, 0);
        expect(await diskSong(), 'song-3');
      });
    }

    for (final press in ['remove', 'shuffle', 'remove held']) {
      test('closing during a $press keeps row and songs together', () async {
        await start();
        final gate = Completer<void>();
        final entered = Completer<void>();
        if (press == 'remove held') {
          active()
            ..removeGate = gate
            ..removeEntered = entered;
        }
        final edit = outcome(
          press == 'shuffle'
              ? h.setShuffleMode(AudioServiceShuffleMode.all)
              : h.removeAt(0),
        );
        if (press == 'remove held') await entered.future;
        final close = h.disposeHandler();
        closed = true;
        await pumpEventQueue();
        gate.complete();
        await edit;
        await close;

        expect(await diskSong(), 'song-3');
        final written = saves.calls;
        await h.setRepeatMode(AudioServiceRepeatMode.all);
        await wait(400);
        expect(saves.calls, written);
      });
    }

    test('a failed song save is made up by the next position save', () async {
      await start();
      saves.failures = 3;
      await h.replaceQueue(fresh, startIndex: 3, expandMatchFlows: false);
      await settleQueue(h);
      await wait(400);
      saves.failures = 0;
      await h.onTaskRemoved();

      expect(await diskIds(), fresh);
      expect(await diskSong(), 'song-8');
    });

    test('a failed save of equal songs keeps the shuffle ranks due', () async {
      await start();
      await h.replaceQueue(['song-0', 'song-1'], expandMatchFlows: false);
      await settleQueue(h);
      await wait(400);
      saves.failures = 2;
      await h.setShuffleMode(AudioServiceShuffleMode.all);
      await wait(400);
      saves.failures = 0;
      await h.onTaskRemoved();

      expect(await diskRanks(), [0, 1]);
    });

    test('a queue cleared elsewhere is not written back by a place', () async {
      await start();
      await db.playQueueDao.clearQueue();
      await h.onTaskRemoved();
      expect(await diskIds(), isEmpty);

      await h.clearQueue();
      await h.replaceQueue(old, startIndex: 3, expandMatchFlows: false);
      await settleQueue(h);
      expect(await diskIds(), old);
      expect(await diskSong(), 'song-3');
    });

    test('a rename on disk before the handler hears of it is kept', () async {
      await start();
      await db.customStatement(
        "UPDATE play_queue_items SET song_id = 'song-8' "
        "WHERE song_id = 'song-3'",
      );
      final written = saves.calls;
      await h.onTaskRemoved();
      expect(saves.calls, written);
      expect(await diskSong(), 'song-8');

      await h.applySongIdentityAliases({'song-3': 'song-8'});
      await wait();
      expect(await diskIds(), [
        'song-0',
        'song-1',
        'song-2',
        'song-8',
        'song-4',
      ]);
    });

    /// The first load of `fresh` (or a far jump) hangs and is stopped.
    Future<Future<Object?>> stopHungLoad({bool jump = false}) async {
      if (jump) {
        await h.replaceQueue(songs(200), expandMatchFlows: false);
        await settleQueue(h);
      }
      active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      final work = outcome(
        jump
            ? h.playFromIndex(150)
            : h.replaceQueue(fresh, startIndex: 1, expandMatchFlows: false),
      );
      await entered.future;
      await h.stop();
      return work;
    }

    for (final gap in [0, 50]) {
      test('Play $gap ms after stopping a hung load loads the queue', () async {
        await start();
        final work = await stopHungLoad();
        await wait(gap);
        await h.play();
        await work;
        await wait();

        expect(h.snapshot.queueSongIds, fresh);
        expect(active().audibleSongId, 'song-6');
      });
    }

    test('Play twice after stopping a hung load loads the queue', () async {
      await start();
      final work = await stopHungLoad();
      await Future.wait([h.play(), h.play()]);
      await work;
      await wait();

      expect(active().audibleSongId, 'song-6');
      expect(h.snapshot.queueSongIds, fresh);
    });

    test('Pause wins over a Play waiting for a stopped load', () async {
      await start();
      final work = await stopHungLoad();
      final play = h.play();
      await pumpEventQueue();
      await h.pause();
      await play;
      await work;
      await wait();

      expect(active().audibleSongId, isNull);
      expect(h.playbackState.value.playing, isFalse);
      expect(h.snapshot.queueSongIds, fresh);
    });

    test('B1 a restored queue whose load failed is edited as listed', () async {
      await restart();
      // The load of the restored queue fails (the fake checks its first song).
      active().failLoadSongId = 'song-3';
      await outcome(h.play());
      await wait();
      expect(active().audibleSongId, isNull);
      final native = active().sourceIds;
      await h.removeAt(0);
      await h.removeAt(2); // The current song.
      await wait();
      final ids = [...songs(9)]
        ..removeAt(0)
        ..removeAt(2);
      expect(active().sourceIds, native);
      expect(h.snapshot.queueSongIds, ids);
      expect(h.snapshot.currentIndex, 2);
      expect([
        for (final s in await db.playQueueDao.getQueueItems()) s.id,
      ], ids);
      active().failLoadSongId = null;
      await h.play();
      await wait();
      expect(h.snapshot.queueSongIds, ids);
      expect(active().audibleSongId, 'song-4');
    });

    test('B1 Clear while an edit of an unheld queue reads rows stays '
        'cleared', () async {
      await restart();
      active().failLoadSongId = 'song-3';
      await outcome(h.play());
      await wait();
      await h.removeAt(0); // Listed only; song-0 can be added again.
      final held = rows.gate = Completer<void>();
      final entered = rows.entered = Completer<void>();
      final added = outcome(h.addToQueue(['song-0']));
      await entered.future;
      final cleared = h.clearQueue();
      final published = <int>[];
      final listener = h.queue.listen((items) => published.add(items.length));
      addTearDown(listener.cancel);
      held.complete();
      await added;
      await cleared;
      await wait();
      expect(published.skip(1).where((length) => length > 0), isEmpty);
      expect(h.snapshot.queueSongIds, isEmpty);
      expect(await db.playQueueDao.getQueueItems(), isEmpty);
    });

    // B7: the rows of a new queue are read before its lane job.
    for (final data in [false, true]) {
      for (final fails in [false, true]) {
        test('B7 shuffle pressed while the ${data ? 'rows' : 'ids'} path reads '
            'belongs to the new queue, fails=$fails', () async {
          await start();
          final library = await db.libraryDao.getSongsByIds(fresh);
          final held = rows.gate = Completer<void>();
          final entered = rows.entered = Completer<void>();
          final work = outcome(
            data
                ? h.replaceQueueWithData(library)
                : h.replaceQueue(fresh, expandMatchFlows: false),
          );
          await entered.future;
          final pressed = h.setShuffleMode(AudioServiceShuffleMode.all);
          await pumpEventQueue();
          if (fails) {
            held.completeError(StateError('read failed'));
          } else {
            held.complete();
          }
          await work;
          await pressed;
          await wait();
          final ids = h.snapshot.queueSongIds;
          if (fails) {
            expect(ids, old);
            expect(
              h.playbackState.value.shuffleMode,
              AudioServiceShuffleMode.none,
            );
          } else {
            expect(ids, unorderedEquals(fresh));
            expect(ids.first, 'song-5');
            expect(
              h.playbackState.value.shuffleMode,
              AudioServiceShuffleMode.all,
            );
            await h.setShuffleMode(AudioServiceShuffleMode.none);
            expect(h.snapshot.queueSongIds, fresh);
          }
        });
      }
    }

    test('B7 a shuffle press does not move to a newer queue', () async {
      await start();
      final library = await db.libraryDao.getSongsByIds(fresh);
      final held = rows.gate = Completer<void>();
      final entered = rows.entered = Completer<void>();
      final first = outcome(h.replaceQueueWithData(library));
      await entered.future;
      final pressed = h.setShuffleMode(AudioServiceShuffleMode.all);
      await pumpEventQueue();
      final second = outcome(
        h.replaceQueue(['song-1', 'song-2'], expandMatchFlows: false),
      );
      held.complete();
      await first;
      await second;
      await pressed;
      await wait();
      expect(h.snapshot.queueSongIds, ['song-1', 'song-2']);
      expect(h.playbackState.value.shuffleMode, AudioServiceShuffleMode.none);
    });

    test('Play after stopping a hung far jump loads its row', () async {
      await start(count: 200);
      final work = await stopHungLoad(jump: true);
      await h.play();
      await work;
      await wait(2000);

      expect(active().audibleSongId, 'song-150');
    });

    test('Play while an output switch holds the lane loads once', () async {
      await start();
      await h.pause();
      final gate = Completer<void>();
      final entered = Completer<void>();
      final remote = ControllableAudioPlayer()
        ..loadGate = gate
        ..loadEntered = entered;
      final handOver = h.switchOutput(() => remote);
      await entered.future;
      final play = h.play();
      await pumpEventQueue();
      gate.complete();
      await handOver;
      await play;
      await wait();

      expect(remote.audibleSongId, 'song-3');
      expect(h.snapshot.queueSongIds, old);
    });

    for (final alias in [false, true]) {
      test('a repeat press during the row reads of a data queue stays '
          '(retired=$alias)', () async {
        await start(count: 10);
        if (alias) {
          await h.applySongIdentityAliases({'song-5': 'song-9'});
        }
        final data = await db.libraryDao.getSongsByIds(fresh);
        final gate = rows.gate = Completer<void>();
        final entered = rows.entered = Completer<void>();
        final work = h.replaceQueueWithData(data);
        await entered.future;
        await h.setRepeatMode(AudioServiceRepeatMode.one);
        gate.complete();
        await work;
        await settleQueue(h);

        expect(h.playbackState.value.repeatMode, AudioServiceRepeatMode.one);
      });
    }

    for (final data in [false, true]) {
      test('a new queue of unknown songs keeps the old (rows=$data)', () async {
        await start();
        final unknown = [
          for (final song in await db.libraryDao.getSongsByIds(['song-5']))
            song.copyWith(id: 'missing'),
        ];
        final error = await outcome(
          data
              ? h.replaceQueueWithData(unknown)
              : h.replaceQueue(['missing'], expandMatchFlows: false),
        );
        await wait();

        expect(error, isA<PlaybackSelectionDroppedException>());

        expect(h.snapshot.queueSongIds, old);
        expect(h.snapshot.currentSongId, 'song-3');
        expect(h.snapshot.isLoading, isFalse);
        expect(await diskIds(), old);
      });
    }

    test('unknown songs over a station stop it and keep the saved', () async {
      await start();
      await h.playRadioStream(
        stationId: 'station',
        stationName: 'Station',
        streamUrl: 'https://radio.test/stream',
      );
      await wait();
      await outcome(h.replaceQueue(['missing'], expandMatchFlows: false));
      await wait();

      expect(active().audibleSongId, isNull);
      expect(active().sourceIds, isEmpty);
      expect(await diskIds(), old);
    });

    test(
      'a Pause during the row reads leaves the new queue its modes',
      () async {
        await start();
        await h.setRepeatMode(AudioServiceRepeatMode.one);
        final data = await db.libraryDao.getSongsByIds(fresh);
        final gate = rows.gate = Completer<void>();
        final entered = rows.entered = Completer<void>();
        final work = outcome(h.replaceQueueWithData(data));
        await entered.future;
        await h.pause();
        gate.complete();
        await work;
        await settleQueue(h);

        expect(h.snapshot.queueSongIds, fresh);
        expect(h.playbackState.value.repeatMode, AudioServiceRepeatMode.none);
      },
    );

    test('closing during a load saves the new queue and no more', () async {
      await start();
      final load = active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      final work = outcome(
        h.replaceQueue(fresh, startIndex: 2, expandMatchFlows: false),
      );
      await entered.future;
      final close = h.disposeHandler();
      closed = true;
      await close.timeout(const Duration(seconds: 5), onTimeout: () {});
      final written = saves.calls;
      load.complete();
      await work;
      await wait();

      expect(saves.calls, written);
      expect(await diskIds(), fresh);
      expect(await diskSong(), 'song-7');
    });

    test('Play while a timed-out seek reloads the queue loads once', () async {
      await start();
      final first = active();
      first.seekGate = Completer<void>();
      final seek = outcome(h.seek(const Duration(seconds: 20)));
      while (identical(active(), first)) {
        await Future<void>.delayed(Duration.zero);
      }
      final load = active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      await entered.future;
      expect(h.debugQueueLaneIdle, isFalse);
      final play = h.play();
      await pumpEventQueue();
      load.complete();
      await play;
      await seek;
      await settleQueue(h);
      await wait();

      expect(active().audibleSongId, 'song-3');
      expect(h.snapshot.queueSongIds, old);
    });

    for (final read in ['row', 'rows']) {
      test('a new queue whose $read read throws keeps the old', () async {
        await start();
        final data = await db.libraryDao.getSongsByIds(fresh);
        read == 'row' ? rows.failSong = true : rows.failRows = true;
        final error = await outcome(
          read == 'row'
              ? h.replaceQueue(fresh, expandMatchFlows: false)
              : h.replaceQueueWithData(data),
        );
        rows
          ..failSong = false
          ..failRows = false;
        await wait();

        expect(error, isStateError);
        expect(h.snapshot.queueSongIds, old);
        expect(h.snapshot.currentSongId, 'song-3');
        expect(h.snapshot.isLoading, isFalse);
        expect(await diskIds(), old);
      });
    }

    // Clear (B5, F11): nothing of the cleared queue comes back.

    Future<void> startAs({required bool restored}) =>
        restored ? restart() : start();

    Completer<void> holdStop() {
      final stop = Completer<void>();
      active()
        ..stopGateFrom = 0
        ..stopGate = stop;
      return stop;
    }

    /// Shown, published and saved: [now], else nothing at all.
    Future<void> expectListed([List<String> now = const []]) async {
      expect(h.snapshot.queueSongIds, now, reason: 'shown');
      expect(h.queue.value.map((item) => item.id), now, reason: 'published');
      expect(await diskIds(), now, reason: 'saved');
      if (now.isNotEmpty) return;
      expect(h.mediaItem.value, isNull);
      expect(h.playbackState.value.queueIndex, isNull);
      expect(h.snapshot.currentIndex, isNull);
      expect(h.snapshot.isLoading, isFalse);
      expect(h.playbackState.value.playing, isFalse);
      expect(
        h.playbackState.value.processingState,
        isNot(
          anyOf(AudioProcessingState.loading, AudioProcessingState.buffering),
        ),
      );
    }

    for (final restored in [false, true]) {
      final of = restored ? 'a restored' : 'a listed';

      test('Clear of $of queue, then Play while the stop is slow, takes the '
          'fallback', () async {
        await startAs(restored: restored);
        final stop = holdStop();
        unawaited(outcome(h.clearQueue()));
        unawaited(outcome(h.play()));
        await wait(100);
        stop.complete();
        await wait();

        await expectListed(['song-2']);
        expect(active().isPlaying, isTrue);
      });

      for (final command in ['Pause', 'Stop']) {
        for (final at in ['at once', 'while the fallback loads']) {
          test('$command $at after Clear and Play of $of queue wins', () async {
            await startAs(restored: restored);
            gate
              ..blockedSongId = 'song-2'
              ..release = Completer<void>()
              ..entered = Completer<void>();
            unawaited(outcome(h.clearQueue()));
            unawaited(outcome(h.play()));
            if (at != 'at once') await gate.entered!.future;
            unawaited(outcome(command == 'Pause' ? h.pause() : h.stop()));
            gate.release!.complete();
            await wait();

            expect(active().isPlaying, isFalse);
            expect(h.playbackState.value.playing, isFalse);
            expect(h.snapshot.queueSongIds, isNot(contains('song-4')));
          });
        }
      }

      test('Resume Queue while Clear of $of queue stops finds none', () async {
        await startAs(restored: restored);
        final stop = holdStop();
        unawaited(outcome(h.clearQueue()));
        unawaited(outcome(h.playFromMediaId('recent/resume')));
        await wait(100);
        await expectListed();
        stop.complete();
        await wait();

        await expectListed();
        expect(active().isPlaying, isFalse);
      });

      for (final call in ['stop', 'empty load']) {
        test('Clear of $of queue whose native $call hangs is empty', () async {
          await startAs(restored: restored);
          final player = active();
          call == 'stop'
              ? player.hangStopsFrom = 0
              : player.hang.add('setAudioSources');
          unawaited(outcome(h.clearQueue()));
          await wait(50);
          await expectListed();
          await wait(1200);

          await expectListed();
        });
      }

      test('Clear of $of queue with a hung stop, then Play', () async {
        await startAs(restored: restored);
        active().hangStopsFrom = 0;
        unawaited(outcome(h.clearQueue()));
        await wait(50);
        unawaited(outcome(h.play()));
        await wait(1500);

        await expectListed(['song-2']);
      });

      for (final end in ['close', 'task removed']) {
        test('Clear of $of queue, then $end during the stop', () async {
          await startAs(restored: restored);
          final stop = holdStop();
          unawaited(outcome(h.clearQueue()));
          await wait(50);
          if (end == 'close') {
            closed = true;
            unawaited(outcome(h.disposeHandler()));
          } else {
            unawaited(outcome(h.onTaskRemoved()));
          }
          await wait();
          final saved = await diskIds();
          stop.complete();
          await wait(100);

          expect(saved, isEmpty);
        });
      }

      test('a station that fails after Clear of $of queue restores '
          'nothing', () async {
        await startAs(restored: restored);
        final stop = holdStop();
        unawaited(outcome(h.clearQueue()));
        active().failLoadSongId = 'radio:one';
        final station = outcome(
          h.playRadioStream(
            stationId: 'one',
            stationName: 'One',
            streamUrl: 'http://radio.test/one',
          ),
        );
        stop.complete();
        expect(await station, isNotNull);
        await wait();

        await expectListed();
      });

      test('a locked database does not delay the stop of Clear of $of '
          'queue', () async {
        await startAs(restored: restored);
        final locked = saves.holdClear = Completer<void>();
        final stops = active().stopCalls;
        unawaited(outcome(h.clearQueue()));
        await wait(100);
        final stopped = active().stopCalls > stops;
        locked.complete();
        await wait();

        expect(stopped, isTrue);
        await expectListed();
      });
    }

    test('a Clear whose rebuilt players hang too is not retried for '
        'ever', () async {
      await start();
      final players = <ControllableAudioPlayer>{};
      final hang = Timer.periodic(const Duration(milliseconds: 10), (_) {
        players.add(active()..hangStopsFrom = 0);
      });
      addTearDown(hang.cancel);
      unawaited(outcome(h.clearQueue()));
      await wait(1500);
      hang.cancel();

      expect(players.length, lessThanOrEqualTo(3));
      await expectListed();
    });

    test('Clear gives up a new queue still resolving too', () async {
      await start();
      gate
        ..blockedSongId = 'song-5'
        ..release = Completer<void>()
        ..entered = Completer<void>();
      unawaited(outcome(h.replaceQueue(fresh, expandMatchFlows: false)));
      await gate.entered!.future;
      unawaited(outcome(h.clearQueue()));
      gate.release!.complete();
      await wait();

      await expectListed();
    });

    test('a new queue after Clear lands, also with Resume Queue', () async {
      await start();
      final stop = holdStop();
      unawaited(outcome(h.clearQueue()));
      gate
        ..blockedSongId = 'song-5'
        ..release = Completer<void>()
        ..entered = Completer<void>();
      unawaited(outcome(h.replaceQueue(fresh, expandMatchFlows: false)));
      unawaited(outcome(h.playFromMediaId('recent/resume')));
      stop.complete();
      await wait(100);
      gate.release!.complete();
      await wait();

      await expectListed(fresh);
    });

    // Pause and Stop after an edit that starts an empty queue (G2a).

    final starters = <String, Future<void> Function()>{
      'Add': () => h.addToQueue(['song-8'], expandMatchFlows: false),
      'Play Next': () => h.playNext(['song-8'], expandMatchFlows: false),
      'Keep Current': () => h.retainCurrentSongAsQueue('song-8'),
    };
    for (final MapEntry(key: edit, value: run) in starters.entries) {
      for (final command in ['Pause', 'Stop']) {
        // Stop while the song resolves is not covered: stop() gives a load up,
        // so the song is not listed (known gap).
        for (final at in [
          'at once',
          if (command == 'Pause') 'while it resolves',
        ]) {
          test('$command $at after $edit to an empty queue leaves the song '
              'listed and silent', () async {
            await start();
            await h.clearQueue();
            gate
              ..blockedSongId = 'song-8'
              ..release = Completer<void>()
              ..entered = Completer<void>();
            unawaited(outcome(run()));
            if (at != 'at once') await gate.entered!.future;
            unawaited(outcome(command == 'Pause' ? h.pause() : h.stop()));
            gate.release!.complete();
            await wait();

            expect(h.snapshot.queueSongIds, ['song-8']);
            expect(active().isPlaying, isFalse);
            expect(h.playbackState.value.playing, isFalse);
          });
        }
      }

      test('a seek while Clear still stops does not silence $edit', () async {
        await start();
        final stop = holdStop();
        unawaited(outcome(h.clearQueue()));
        final done = outcome(run());
        unawaited(outcome(h.seek(const Duration(seconds: 5))));
        await wait(100);
        stop.complete();
        await done;
        await wait();

        expect(h.snapshot.queueSongIds, ['song-8']);
        expect(active().isPlaying, isTrue);
      });

      for (final before in ['Clear', 'Stop', 'a seek']) {
        test('$edit to an empty queue plays after $before', () async {
          await start();
          await h.clearQueue();
          if (before == 'Stop') await h.stop();
          if (before == 'a seek') await h.seek(const Duration(seconds: 5));
          await outcome(run());
          await wait();

          expect(h.snapshot.queueSongIds, ['song-8']);
          expect(active().isPlaying, isTrue);
        });
      }
    }

    // A saved place survives until the restored queue's source is applied.

    Future<int> savedMs() async =>
        (await db.playQueueDao.getQueueState())!.positionMs;

    /// Restored on [row] at 1:30, Play pressed, the load held.
    Future<(Completer<void>, Future<Object?>)> loadingAt90({
      int count = 9,
      int row = 3,
    }) async {
      await restart(count: count, row: row, positionMs: 90000);
      final held = active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      final play = outcome(h.play());
      await entered.future;
      return (held, play);
    }

    for (final count in [9, 70]) {
      for (final how in ['a save', 'a failure', 'Stop', 'close']) {
        test('a restored queue of $count keeps its place through $how during '
            'the load, and Play resumes there', () async {
          final (held, play) = await loadingAt90(count: count);

          await h.onTaskRemoved();
          expect(await savedMs(), 90000, reason: 'saved while loading');
          if (how == 'close') {
            final close = h.disposeHandler();
            closed = true;
            await wait(50);
            held.completeError(StateError('closed'));
            await play;
            await close;
            expect(await savedMs(), 90000);
            return;
          }
          if (how == 'Stop') await h.stop();
          if (how != 'a save') held.completeError(StateError('404'));
          if (how == 'a save') held.complete();
          await play;
          await wait();
          await h.onTaskRemoved();
          if (how != 'a save') {
            expect(await savedMs(), 90000);
            await outcome(h.play());
            await wait();
          }

          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(90, 92));
        });
      }
    }

    for (final cmd in ['stop', 'pause']) {
      test('$cmd while the restored queue loads and then times out keeps its '
          'place', () async {
        final (_, play) = await loadingAt90();

        await (cmd == 'stop' ? h.stop() : h.pause());
        await play;
        await wait(700);
        await h.onTaskRemoved();
        expect(await savedMs(), 90000);
        await outcome(h.play());
        await wait(700);

        expect(active().audibleSongId, 'song-3');
        expect(active().position.inSeconds, inInclusiveRange(90, 92));
      });
    }

    test('after a skip from a restored queue that failed to load, the new row '
        'is saved at its start', () async {
      final (held, play) = await loadingAt90();
      held.completeError(StateError('404'));
      await play;
      await wait();

      await outcome(h.skipToNext());
      await wait();
      await h.onTaskRemoved();

      expect(await diskSong(), 'song-4');
      expect(await savedMs(), lessThan(5000));
    });

    test(
      'a second Play while a restored queue loads does not load it again',
      () async {
        final (held, play) = await loadingAt90();
        final again = outcome(h.play());
        await wait(30);
        held.complete();
        await play;
        await again;
        await wait();

        expect(h.snapshot.currentSongId, 'song-3');
        expect(h.snapshot.position.inSeconds, inInclusiveRange(90, 92));
        expect(active().setAudioSourcesCounts, hasLength(1));
      },
    );

    // D3: an overtaken restore leaves the newer queue alone.

    for (final count in [9, 70]) {
      for (final ends in ['fails', 'finishes']) {
        test('a new queue over a Resume Queue of $count that $ends stays '
            'listed', () async {
          await start(count: count);
          if (count > 64) {
            await h.replaceQueue(songs(count), expandMatchFlows: false);
            await settleQueue(h);
          }
          await h.playRadioStream(
            stationId: 's',
            stationName: 's',
            streamUrl: 'https://radio.example/s',
          );
          await wait(100);
          final held = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          final resume = outcome(h.playFromMediaId('recent/resume'));
          await entered.future;
          final second = active().loadGate = Completer<void>();
          active().loadEntered = Completer<void>();
          final work = outcome(h.replaceQueue(fresh, expandMatchFlows: false));
          await wait(60);
          ends == 'fails'
              ? held.completeError(StateError('Loading interrupted'))
              : held.complete();
          await resume;
          await wait(20);
          second.complete();
          await work;
          await wait(1500);

          expect(h.snapshot.queueSongIds, fresh);
          expect(active().audibleSongId, 'song-5');
          expect(await diskIds(), fresh);
        });
      }
    }

    for (final command in ['Pause', 'Stop']) {
      test(
        '$command while Android Auto resumes the queue over a station wins',
        () async {
          await start();
          await h.playRadioStream(
            stationId: 's',
            stationName: 's',
            streamUrl: 'https://radio.example/s',
          );
          await wait(100);
          final held = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          final resume = outcome(h.playFromMediaId(AutoMediaRoot.resumeQueue));
          await entered.future;
          final work = outcome(command == 'Pause' ? h.pause() : h.stop());
          await wait(30);
          held.complete();
          await Future.wait([resume, work]);
          await quiet();

          expect(active().isPlaying, isFalse);
          expect(h.playbackState.value.playing, isFalse);
          await h.onTaskRemoved();
          expect(await diskIds(), old);
        },
      );
    }

    // D4: Stop, Play, then an edit while the stopped load unwinds.

    for (final ends in ['fails', 'finishes']) {
      for (final edit in ['add', 'add and remove']) {
        test('Stop, Play, $edit while a stopped load that $ends unwinds: Play '
            'loads the edited queue', () async {
          await start();
          final held = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          final coming = edit == 'add' ? ['song-6'] : ['song-5', 'song-6'];
          final work = outcome(
            h.replaceQueue(
              coming,
              startIndex: coming.length - 1,
              expandMatchFlows: false,
            ),
          );
          await entered.future;
          await h.stop();
          final play = outcome(h.play());
          await pumpEventQueue();
          final slow = rows.gate = Completer<void>();
          final edits = [
            outcome(h.addToQueue(['song-0'])),
            if (edit != 'add') outcome(h.removeAt(0)),
          ];
          await pumpEventQueue();
          ends == 'fails'
              ? held.completeError(StateError('interrupted'))
              : held.complete();
          await wait(30);
          await wait(30);
          slow.complete();
          await play;
          await Future.wait(edits);
          await work;
          await wait(1500);
          active().simulatedPosition = const Duration(seconds: 30);
          await h.onTaskRemoved();

          const now = ['song-6', 'song-0'];
          expect(h.snapshot.queueSongIds, now);
          expect(active().sourceIds, now);
          expect(active().audibleSongId, 'song-6');
          expect(active().isPlaying, isTrue);
          expect(await savedMs(), 30000);
        });
      }
    }

    // D1: a seek on a queue the player does not hold.

    for (final to in [Duration.zero, const Duration(seconds: 30)]) {
      test('a seek to ${to.inSeconds}s on a new queue that failed to load '
          'stays silent on its row', () async {
        await start();
        active().failLoadSongId = 'song-6';
        await outcome(
          h.replaceQueue(fresh, startIndex: 1, expandMatchFlows: false),
        );
        await wait();
        active().failLoadSongId = null;

        final watch = Stopwatch()..start();
        await h.seek(to);
        expect(watch.elapsedMilliseconds, lessThan(150));
        await wait();

        expect(h.snapshot.currentSongId, 'song-6');
        expect(h.snapshot.position, Duration.zero);
        expect(active().isPlaying, isFalse);
        expect(await diskSong(), 'song-6');
      });
    }

    test('a seek on a restored queue whose load failed keeps its row and saved '
        'place, silent', () async {
      final (held, play) = await loadingAt90();
      held.completeError(StateError('404'));
      await play;
      await wait();

      final watch = Stopwatch()..start();
      await h.seek(const Duration(seconds: 30));
      expect(watch.elapsedMilliseconds, lessThan(150));
      await wait();

      expect(h.snapshot.currentSongId, 'song-3');
      expect(active().isPlaying, isFalse);
      expect(await savedMs(), 90000);
    });

    test('a seek during a load that then fails does not skip on', () async {
      await start();
      final held = active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      final work = outcome(
        h.replaceQueue(fresh, startIndex: 1, expandMatchFlows: false),
      );
      await entered.future;
      final seek = outcome(h.seek(const Duration(seconds: 30)));
      await wait(30);
      held.completeError(StateError('404'));
      await work;
      await seek;
      await wait(700);

      expect(h.snapshot.currentSongId, 'song-6');
      expect(active().isPlaying, isFalse);
    });

    // D5: removing the only song of an unheld queue is Clear.

    for (final stop in ['slow', 'hung']) {
      for (final then in ['close', 'Play']) {
        test('removing the only unheld song with a $stop stop, then $then: it '
            'stays gone', () async {
          await start();
          await h.clearQueue();
          active().failLoadSongId = 'song-7';
          await outcome(h.replaceQueue(['song-7'], expandMatchFlows: false));
          await wait();
          active().failLoadSongId = null;
          final held = holdStop();
          final removed = outcome(h.removeAt(0));
          await wait(50);
          expect(await diskIds(), isEmpty);
          if (then == 'close') {
            final close = h.disposeHandler();
            closed = true;
            await wait(50);
            if (stop == 'slow') held.complete();
            await removed;
            await close;
          } else {
            final play = outcome(h.play());
            await wait(stop == 'slow' ? 50 : 500);
            if (stop == 'slow') held.complete();
            await removed;
            await play;
            await wait();
            expect(h.snapshot.queueSongIds, isNot(contains('song-7')));
            expect(active().audibleSongId, 'song-2');
          }

          expect(await diskIds(), isNot(contains('song-7')));
        });
      }
    }

    /// Lists [ids] without the player holding them, on their first row.
    Future<void> unheld(List<String> ids) async {
      await start();
      if (ids.length == 1) await h.clearQueue();
      active().failLoadSongId = ids.first;
      await outcome(h.replaceQueue(ids, expandMatchFlows: false));
      await wait();
      active().failLoadSongId = null;
    }

    test(
      'removing the only unheld song keeps an Add queued before it',
      () async {
        await unheld(['song-7']);
        final slow = rows.gate = Completer<void>();
        final added = outcome(h.addToQueue(['song-0']));
        await pumpEventQueue();
        final removed = outcome(h.removeAt(0));
        await wait(30);
        slow.complete();
        await added;
        await removed;
        await wait();

        expect(h.snapshot.queueSongIds, ['song-0']);
        expect(await diskIds(), ['song-0']);
      },
    );

    test('two queued removals that empty an unheld queue are Clear', () async {
      await unheld(['song-6', 'song-7']);
      final held = holdStop();
      final first = outcome(h.removeAt(0));
      final second = outcome(h.removeAt(0));
      await wait(100);
      expect(await diskIds(), isEmpty);
      final close = h.disposeHandler();
      closed = true;
      await wait(50);
      held.complete();
      await first;
      await second;
      await close;

      expect(await diskIds(), isEmpty);
    });

    test('Previous while a restored queue loads restarts its song', () async {
      final (held, play) = await loadingAt90();

      await h.skipToPrevious();
      held.complete();
      await play;
      await wait();

      // Past three seconds, Previous restarts the song.
      expect(h.snapshot.currentSongId, 'song-3');
    });

    for (final ends in ['finishes', 'fails']) {
      test('Next while a restored load that $ends is held goes to the next '
          'song at its start', () async {
        final (held, play) = await loadingAt90();
        final next = outcome(h.skipToNext());
        await wait(30);
        ends == 'fails'
            ? held.completeError(StateError('404'))
            : held.complete();
        await play;
        await next;
        await wait();
        await h.onTaskRemoved();

        expect(h.snapshot.currentSongId, 'song-4');
        expect(await diskSong(), 'song-4');
        expect(await savedMs(), lessThan(5000));
      });
    }

    // D6, D7, D9.

    test('a queue put back over a failed restore has one start row', () async {
      await restart(count: 200);
      active().failLoadSongId = 'song-3';
      await outcome(h.play());
      await wait();
      active().failLoadSongId = 'song-100';
      await outcome(
        h.replaceQueue(songs(200), startIndex: 100, expandMatchFlows: false),
      );
      await wait();
      final held = active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      active().failLoadSongId = null;
      final jump = outcome(h.playFromIndex(150));
      await entered.future;
      final read = rows.gate = Completer<void>();
      final next = outcome(h.replaceQueue(fresh, expandMatchFlows: false));
      await wait(30);
      held.completeError(StateError('interrupted'));
      await wait(50);
      read.completeError(StateError('read failed'));
      await jump;
      await next;
      await wait();
      for (var i = 0; i < 3; i++) {
        await outcome(h.removeAt(0));
      }
      await wait();

      expect(h.snapshot.currentSongId, 'song-100');
      expect(await diskSong(), 'song-100');
    });

    test('repeat pressed while a restored queue loads stays', () async {
      final (held, play) = await loadingAt90();
      await h.setRepeatMode(AudioServiceRepeatMode.all);
      held.complete();
      await play;
      await wait();

      expect(h.playbackState.value.repeatMode, AudioServiceRepeatMode.all);
    });

    test('Play Next on an unloaded shuffled queue keeps the song next in the '
        'original order', () async {
      await start();
      active().failLoadSongId = 'song-5';
      await outcome(h.replaceQueue(fresh, expandMatchFlows: false));
      await wait();
      await h.setShuffleMode(AudioServiceShuffleMode.all);
      await wait();
      // The start song last in play order: what Play Next adds is at the end.
      await h.reorderQueue(0, fresh.length);
      await wait();
      await h.playNext(['song-0']);
      await h.setShuffleMode(AudioServiceShuffleMode.none);
      await wait();

      final ids = h.snapshot.queueSongIds;
      expect(ids.indexOf('song-0'), ids.indexOf('song-5') + 1);
    });

    Future<void> expectEverywhere(String id) async {
      await h.onTaskRemoved();
      expect(h.snapshot.currentSongId, id);
      expect(h.mediaItem.value?.id, id);
      expect(await diskSong(), id);
    }

    for (final count in [9, 70]) {
      for (final jump in ['Next', 'a tap']) {
        for (final how in ['nothing', 'Stop', 'close']) {
          test('a failed jump ($jump, $how) while a restored queue of $count '
              'loads keeps the saved place', () async {
            final (held, play) = await loadingAt90(count: count);
            final failing = active().loadGate = Completer<void>();
            final entered = active().loadEntered = Completer<void>();
            final work = outcome(
              jump == 'Next' ? h.skipToNext() : h.playFromIndex(8),
            );
            await wait(30);
            held.complete();
            // The jump's own load is held: it is the one that fails.
            await entered.future.timeout(const Duration(seconds: 2));
            final reload = Completer<void>();
            final reloading = Completer<void>();
            if (how != 'nothing') {
              active().loadGate = reload;
              active().loadEntered = reloading;
            }
            failing.completeError(StateError('404'));
            // Stop or close lands while the old queue is loaded again.
            Future<void>? close;
            if (how != 'nothing') {
              await reloading.future.timeout(const Duration(seconds: 2));
              if (how == 'Stop') {
                await h.stop();
              } else {
                close = h.disposeHandler();
                closed = true;
              }
              await wait(30);
              reload.complete();
            }
            await play;
            await work;
            await close;
            await wait();
            expect(await savedMs(), 90000);
            if (how == 'close') return;
            if (how == 'Stop') await outcome(h.play());
            await wait();

            expect(active().audibleSongId, 'song-3');
            expect(active().position.inSeconds, inInclusiveRange(90, 93));
            await h.skipToNext();
            await settleQueue(h);
            await wait();
            await expectEverywhere('song-4');
          });
        }
      }
    }

    test('a failed jump under a queue that then fails keeps the old saved '
        'place', () async {
      final (held, play) = await loadingAt90(count: 70);
      final failing = active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      final jump = outcome(h.playFromIndex(8));
      await wait(30);
      held.complete();
      await entered.future;
      final read = rows.gate = Completer<void>();
      final next = outcome(h.replaceQueue(['song-8'], expandMatchFlows: false));
      await wait(30);
      failing.completeError(StateError('404'));
      await wait(50);
      read.completeError(StateError('read failed'));
      await play;
      await jump;
      await next;
      await wait();
      await h.onTaskRemoved();

      expect(await diskSong(), 'song-3');
      expect(await savedMs(), 90000);
    });

    for (final count in [9, 70]) {
      for (final by in ['Stop', 'a failed selection']) {
        for (final then in ['a tap', 'Next', 'a tap on the restored row']) {
          test('after $by ends a restored load of $count, $then lands on its '
              'song', () async {
            final (held, play) = await loadingAt90(count: count);
            if (by == 'Stop') {
              await outcome(h.stop());
            } else {
              final song = await db.libraryDao.getSongById('song-8');
              final selection = h.beginPlaybackSelection(
                'song-8',
                isExternal: false,
                song: song,
              );
              h.notePlaybackSelectionStage(
                selection,
                'provisionalPersistenceFailed',
              );
            }
            await wait(30);
            held.complete();
            await play;
            await wait(300);
            final id = switch (then) {
              'a tap' => 'song-5',
              'Next' => 'song-4',
              _ => 'song-3',
            };
            await outcome(switch (then) {
              'a tap' => h.playFromIndex(5),
              'Next' => h.skipToNext(),
              _ => h.playFromIndex(3),
            });
            await settleQueue(h);
            await wait();

            // Next after Stop moves without playing.
            expect(active().sourceIds[active().index!], id);
            if (then != 'Next') expect(active().audibleSongId, id);
            if (id == 'song-3') {
              expect(active().position.inSeconds, inInclusiveRange(90, 93));
            }
            await expectEverywhere(id);
          });
        }
      }
    }

    /// Nine songs on row 3, Keep Current pressed, its [cut]th removal held.
    Future<(Completer<void>, Future<Object?>)> cutting(int cut) async {
      await start();
      await h.replaceQueue(songs(9), startIndex: 3, expandMatchFlows: false);
      await settleQueue(h);
      await wait(400);
      active().simulatedPosition = const Duration(seconds: 30);
      var held = active().removeGate = Completer<void>();
      var entered = active().removeEntered = Completer<void>();
      final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
      await entered.future;
      if (cut == 2) {
        final next = active().removeGate = Completer<void>();
        entered = active().removeEntered = Completer<void>();
        held.complete();
        held = next;
        await entered.future;
      }
      return (held, keep);
    }

    Future<void> expectOnly(List<String> ids) async {
      await h.onTaskRemoved();
      expect(h.snapshot.queueSongIds, ids);
      expect([for (final item in h.queue.value) item.id], ids);
      expect(active().sourceIds, ids);
      expect(await diskIds(), ids);
    }

    for (final cut in [1, 2]) {
      for (final then in [
        'Next',
        'a tap',
        'Pause',
        'a queue that does not resolve',
        'Clear',
      ]) {
        test('$then during cut $cut of Keep Current loses nothing', () async {
          final (held, keep) = await cutting(cut);
          if (then == 'a queue that does not resolve') rows.failSong = true;
          final command = outcome(switch (then) {
            'Next' => h.skipToNext(),
            'a tap' => h.playFromIndex(0),
            'Pause' => h.pause(),
            'Clear' => h.clearQueue(),
            _ => h.replaceQueue(['song-8'], expandMatchFlows: false),
          });
          await wait(30);
          held.complete();
          await keep;
          await command;
          rows.failSong = false;
          await wait(1200);

          if (then == 'Clear') {
            expect(h.snapshot.queueSongIds, isEmpty);
            expect(await diskIds(), isEmpty);
            return;
          }
          await expectOnly(['song-3']);
          expect(active().isPlaying, then != 'Pause');
        });
      }

      for (final fault in ['throws', 'hangs']) {
        test('Keep Current whose cut $cut $fault leaves the player and the '
            'list agreeing', () async {
          final (held, keep) = await cutting(cut);
          if (fault == 'throws') held.completeError(StateError('cut failed'));
          await keep;
          await wait(1200);

          await expectOnly(['song-3']);
          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(30, 33));
        });
      }
    }

    for (final cut in [1, 2]) {
      for (final then in ['Next', 'a tap', 'a queue that does not resolve']) {
        test('$then while cut $cut of Keep Current hangs keeps the song in the '
            'player', () async {
          final (_, keep) = await cutting(cut);
          if (then == 'a queue that does not resolve') rows.failSong = true;
          final command = outcome(switch (then) {
            'Next' => h.skipToNext(),
            'a tap' => h.playFromIndex(5),
            _ => h.replaceQueue(['song-8'], expandMatchFlows: false),
          });
          await keep;
          await command;
          rows.failSong = false;
          await wait(1200);

          await expectOnly(['song-3']);
          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(30, 33));
        });
      }
    }

    for (final then in ['Next', 'a tap']) {
      test('$then while shuffle off cuts the history loses nothing', () async {
        await start();
        await h.replaceQueue(songs(9), startIndex: 3, expandMatchFlows: false);
        await settleQueue(h);
        await wait(400);
        await h.setShuffleMode(AudioServiceShuffleMode.all);
        await h.playFromIndex(4);
        await wait(400);
        final first = active().removeGate = Completer<void>();
        var entered = active().removeEntered = Completer<void>();
        final off = outcome(h.setShuffleMode(AudioServiceShuffleMode.none));
        await entered.future;
        final second = active().removeGate = Completer<void>();
        entered = active().removeEntered = Completer<void>();
        first.complete();
        await entered.future;
        final command = outcome(
          then == 'Next' ? h.skipToNext() : h.playFromIndex(0),
        );
        await wait(30);
        second.complete();
        await off;
        await command;
        await wait(1200);
        await h.onTaskRemoved();

        expect(h.snapshot.queueSongIds, songs(9));
        expect(await diskIds(), songs(9));
        expect(active().audibleSongId, h.snapshot.currentSongId);
      });
    }

    for (final cut in [1, 2]) {
      for (final fault in ['returns', 'hangs']) {
        test('only the kept song is shown during cut $cut of Keep Current, '
            'which then $fault', () async {
          final (held, keep) = await cutting(cut);
          expect(h.snapshot.queueSongIds, ['song-3']);
          expect(h.snapshot.currentIndex, 0);
          expect(h.snapshot.currentSongId, 'song-3');
          await h.onTaskRemoved();
          expect(await diskIds(), ['song-3']);
          if (fault == 'returns') held.complete();
          await keep;
          await quiet();

          await expectOnly(['song-3']);
          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(30, 33));
        });
      }
    }

    for (final fault in ['returns', 'throws']) {
      test('Keep Current of another song than the playing one, whose cut '
          '$fault, shows and plays that song', () async {
        await start();
        await h.replaceQueue(songs(9), startIndex: 3, expandMatchFlows: false);
        await settleQueue(h);
        await quiet();
        active().simulatedPosition = const Duration(seconds: 30);
        final held = active().removeGate = Completer<void>();
        final entered = active().removeEntered = Completer<void>();
        final keep = outcome(h.retainCurrentSongAsQueue('song-5'));
        await entered.future;
        expect(h.snapshot.queueSongIds, ['song-5']);
        expect(h.snapshot.currentIndex, 0);
        expect(h.snapshot.currentSongId, 'song-5');
        expect(h.mediaItem.value?.id, 'song-5');
        fault == 'returns'
            ? held.complete()
            : held.completeError(StateError('cut failed'));
        await keep;
        await quiet();

        await expectOnly(['song-5']);
        expect(h.snapshot.currentSongId, 'song-5');
        // Reloaded at its own start, not at the place of the song that was
        // playing. A cut that returns leaves the move to the player, which
        // the fake does not model.
        if (fault == 'throws') {
          expect(active().audibleSongId, 'song-5');
          expect(active().position.inSeconds, 0);
        }
      });
    }

    test('a hung Keep Current after a move whose index event is late keeps '
        'the place', () async {
      await start(deck: _LateIndexPlayer.new);
      await h.replaceQueue(songs(9), startIndex: 3, expandMatchFlows: false);
      await settleQueue(h);
      await quiet();
      (active() as _LateIndexPlayer).dropIndexEvents = true;
      await h.reorderQueue(0, 8);
      active().simulatedPosition = const Duration(seconds: 30);
      active().removeGate = Completer<void>();
      await outcome(h.retainCurrentSongAsQueue('song-3'));
      await wait(1200);

      await expectOnly(['song-3']);
      expect(active().audibleSongId, 'song-3');
      expect(active().position.inSeconds, inInclusiveRange(30, 33));
    });

    // Keep Current cancels the tap's load, and the first one is overtaken.
    for (final ios in [true, false]) {
      for (final then in ['Play', 'nothing', 'Pause']) {
        test('Keep Current that overtakes a load holds the kept song, then '
            '$then (iOS $ios)', () async {
          await start(ios: ios);
          final held = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          final load = outcome(
            h.replaceQueue(
              // Row 3 holds the start song again, as a queue with repeats.
              [
                for (final i in [3, 2, 1, 2, 3, 2, 7]) 'song-$i',
              ],
              startIndex: 1,
              expandMatchFlows: false,
            ),
          );
          await entered.future;
          final tap = outcome(h.playFromIndex(3));
          await wait(5);
          final keep = outcome(h.retainCurrentSongAsQueue('song-2'));
          await wait(5);
          final command = then == 'nothing'
              ? Future<void>.value()
              : outcome(then == 'Play' ? h.play() : h.pause());
          await wait(30);
          held.complete();
          await load;
          await tap;
          await keep;
          await command;
          await quiet();

          expect(h.snapshot.playing, then != 'Pause');
          expect(h.snapshot.isLoading, isFalse);
          if (then == 'Pause') {
            expect(active().isPlaying, isFalse);
            await h.play();
            await quiet();
          }
          await expectOnly(['song-2']);
          expect(active().isPlaying, isTrue);
          expect(active().audibleSongId, 'song-2');
          // The shown and saved place follow the player.
          active().simulatedPosition = const Duration(seconds: 40);
          final loads = active().sourceLoads;
          await h.pause();
          await h.play();
          await wait();
          expect(active().sourceLoads, loads);
          expect(active().position.inSeconds, inInclusiveRange(40, 43));
          await h.onTaskRemoved();
          expect(
            (await db.playQueueDao.getQueueState())!.positionMs,
            inInclusiveRange(40000, 43000),
          );
        });
      }
    }

    for (final (count, tapped) in [
      (9, false),
      (9, true),
      (70, false),
      (70, true),
    ]) {
      test('Keep Current while a queue of $count restored at 1:15 loads '
          '${tapped ? 'a tapped song plays it from the start' : 'keeps its place'}'
          '', () async {
        await restart(count: count, positionMs: 75000);
        final held = active().loadGate = Completer<void>();
        final entered = active().loadEntered = Completer<void>();
        final play = outcome(h.play());
        await entered.future;
        final id = tapped ? 'song-5' : 'song-3';
        final tap = tapped ? outcome(h.playFromIndex(5)) : Future<void>.value();
        final keep = outcome(h.retainCurrentSongAsQueue(id));
        await wait(30);
        held.complete();
        await play;
        await tap;
        await keep;
        await quiet();

        await expectOnly([id]);
        // The Play pressed during the restore still counts, at its place. A
        // tapped song plays from the start.
        expect(active().audibleSongId, id);
        expect(
          active().position.inSeconds,
          tapped ? inInclusiveRange(0, 3) : inInclusiveRange(75, 78),
        );
      });
    }

    for (final count in [9, 70]) {
      // Longer queues list a failed first song as unlanded on their own.
      for (final kept in [
        null,
        if (count == 9) ...[ProcessingState.idle, ProcessingState.loading],
      ]) {
        test('Keep Current while the load of a restored queue of $count fails '
            '${kept == null ? '' : 'with its sources in the ${kept.name} player '}'
            'keeps the song and its place', () async {
          await restart(count: count, positionMs: 75000);
          final gate = Completer<void>();
          final entered = Completer<void>();
          final failing = active();
          if (kept != null) {
            failing.loadedGate = gate;
          } else {
            failing
              ..loadGate = gate
              ..loadEntered = entered
              ..blockedLoadError = StateError('load failed');
          }
          final play = outcome(h.play());
          if (kept != null) {
            await wait(100);
            // The native player keeps the sources of a load that failed.
            failing.state = kept;
          } else {
            await entered.future;
          }
          final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
          await wait(30);
          if (kept != null) {
            gate.completeError(StateError('load failed'));
          } else {
            gate.complete();
          }
          await Future.wait([play, keep]);
          await quiet();
          await h.onTaskRemoved();

          expect(h.snapshot.queueSongIds, ['song-3']);
          expect(await diskIds(), ['song-3']);
          expect(h.snapshot.position.inSeconds, inInclusiveRange(75, 78));
          // The Play pressed during the load still counts.
          expect(active().audibleSongId, 'song-3');

          failing.blockedLoadError = null;
          await h.play();
          await quiet();
          expect(active().sourceIds, ['song-3']);
          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(75, 78));
        });
      }
    }

    for (final count in [9, 70]) {
      for (final save in ['running', 'failed', 'behind a held one']) {
        for (final row in [0, 5]) {
          test('Play after removing row $row of a restored queue of $count '
              'whose save is $save plays the edited queue', () async {
            await restart(count: count, positionMs: 75000);
            final held = Completer<void>();
            Future<void>? busy;
            Future<void>? repeat;
            if (save == 'running') saves.holdSave = held;
            if (save == 'failed') saves.failures = 1;
            if (save == 'behind a held one') {
              // Another writer (a sync) holds the database.
              busy = db.transaction(() => held.future);
              await wait(20);
              repeat = h.setRepeatMode(AudioServiceRepeatMode.all);
            }
            await h.removeAt(row);
            await wait(500);
            final play = outcome(h.play());
            await wait(50);
            if (!held.isCompleted) held.complete();
            await Future.wait([play, ?busy, ?repeat]);
            await settleQueue(h);
            await quiet();
            await h.onTaskRemoved();

            final expected = songs(count)..removeAt(row);
            expect(h.snapshot.queueSongIds, expected);
            expect(
              active().sourceIds,
              expected.take(active().sourceIds.length),
            );
            expect(await diskIds(), expected);
            expect(h.snapshot.currentSongId, 'song-3');
            expect(active().audibleSongId, 'song-3');
            expect(active().position.inSeconds, inInclusiveRange(75, 78));
            expect(await diskSong(), 'song-3');
          });
        }
      }

      test('an edit of a restored queue of $count whose save and load fail '
          'stays', () async {
        await restart(count: count, positionMs: 75000);
        saves.failures = 1;
        await h.removeAt(0);
        await wait(500);
        active().failLoadSongId = 'song-3';
        await outcome(h.play());
        await quiet();

        final expected = songs(count)..removeAt(0);
        expect(h.snapshot.queueSongIds, expected);
        expect(h.snapshot.currentSongId, 'song-3');
        expect(h.playbackState.value.playing, isFalse);
        await h.onTaskRemoved();
        expect(await diskIds(), expected);
        expect(await diskSong(), 'song-3');

        active().failLoadSongId = null;
        await h.play();
        await settleQueue(h);
        expect(h.snapshot.queueSongIds, expected);
        expect(active().audibleSongId, 'song-3');
        expect(active().position.inSeconds, inInclusiveRange(75, 78));
      });

      for (final gone in [1, 3, 7]) {
        test('edits of a restored queue of $count stay when song-$gone left '
            'the library', () async {
          await restart(count: count, positionMs: 75000);
          await db.customStatement('DELETE FROM songs WHERE id = ?', [
            'song-$gone',
          ]);
          await h.removeAt(5);
          await h.addToQueue(['song-0'], expandMatchFlows: false);
          await wait(500);

          // Closed before Play: the saved queue has the edits.
          final expected = [
            ...songs(count).where((id) => id != 'song-5' && id != 'song-$gone'),
            'song-0',
          ];
          final (current, from) = gone == 3 ? ('song-4', 0) : ('song-3', 75);
          expect(await diskIds(), expected);
          expect(await diskSong(), current);
          expect(
            (await db.playQueueDao.getQueueState())!.positionMs,
            from * 1000,
          );

          await h.play();
          await settleQueue(h);
          await h.onTaskRemoved();
          expect(h.snapshot.queueSongIds, expected);
          expect(active().audibleSongId, current);
          expect(active().position.inSeconds, inInclusiveRange(from, from + 3));
          expect(await diskIds(), expected);
          expect(await diskSong(), current);
        });
      }

      for (final during in ['source', 'rows']) {
        test('Keep Current while Play reads the $during of a restored queue of '
            '$count keeps and plays that song', () async {
          await restart(count: count, positionMs: 75000);
          final entered = Completer<void>();
          final held = Completer<void>();
          if (during == 'source') {
            gate
              ..blockedSongId = 'song-3'
              ..entered = entered
              ..release = held;
          } else {
            rows
              ..gate = held
              ..entered = entered;
          }
          final play = outcome(h.play());
          await entered.future;
          final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
          final add = outcome(
            h.addToQueue(['song-0'], expandMatchFlows: false),
          );
          await wait(30);
          held.complete();
          await Future.wait([play, keep, add]);
          await quiet();
          await h.onTaskRemoved();

          expect(h.snapshot.queueSongIds, ['song-3', 'song-0']);
          expect(active().sourceIds, ['song-3', 'song-0']);
          expect(await diskIds(), ['song-3', 'song-0']);
          expect(active().audibleSongId, 'song-3');
          expect(active().position.inSeconds, inInclusiveRange(75, 78));
        });
      }

      for (final (then, at) in [
        ('nothing', 75),
        ('nothing', 0),
        ('Next', 75),
        ('a tap', 75),
      ]) {
        test('Keep Current while prepare loads a queue of $count restored at '
            '$at s, then $then, leaves that song', () async {
          await restart(count: count, positionMs: at * 1000);
          final held = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          final prepare = outcome(h.prepare());
          await entered.future;
          final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
          await wait(30);
          final command = then == 'nothing'
              ? Future<void>.value()
              : outcome(then == 'Next' ? h.skipToNext() : h.playFromIndex(5));
          held.complete();
          await Future.wait([prepare, keep, command]);
          await quiet();

          await h.onTaskRemoved();
          expect(h.snapshot.queueSongIds, ['song-3']);
          expect(await diskIds(), ['song-3']);
          if (then != 'a tap') expect(active().isPlaying, isFalse);
          // Its load reached the player: cut there, not loaded again. Without a
          // saved place, or under a newer command, Play loads it.
          final cut = then == 'nothing' && at > 0;
          if (cut) expect(active().sourceIds, ['song-3']);
          await h.play();
          await quiet();
          await expectOnly(['song-3']);
          expect(active().audibleSongId, 'song-3');
          if (cut) expect(active().sourceLoads, 1);
          expect(active().position.inSeconds, inInclusiveRange(at, at + 3));
        });
      }

      test('Keep Current while prepare fails to load a restored queue of '
          '$count stays paused', () async {
        await restart(count: count, positionMs: 75000);
        final failing = active();
        final held = failing.loadGate = Completer<void>();
        final entered = failing.loadEntered = Completer<void>();
        failing.blockedLoadError = StateError('load failed');
        final prepare = outcome(h.prepare());
        await entered.future;
        final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
        await wait(30);
        held.complete();
        await Future.wait([prepare, keep]);
        await quiet();

        failing.blockedLoadError = null;
        expect(h.snapshot.queueSongIds, ['song-3']);
        expect(h.playbackState.value.playing, isFalse);
        expect(active().audibleSongId, isNull);
        await h.play();
        await quiet();
        await expectOnly(['song-3']);
        expect(active().audibleSongId, 'song-3');
        expect(active().position.inSeconds, inInclusiveRange(75, 78));
      });

      for (final (play, at) in [(true, null), (false, null), (true, 20)]) {
        test('an output switch loads a restored queue of $count '
            '(play $play, at $at) and later edits reach the deck', () async {
          await restart(count: count, positionMs: 75000);
          final deck = ControllableAudioPlayer();
          await h.switchOutput(
            () => deck,
            play: play,
            position: at == null ? null : Duration(seconds: at),
          );
          await h.removeAt(5);
          await settleQueue(h);
          await h.onTaskRemoved();

          final expected = songs(count)..removeAt(5);
          final from = at ?? 75;
          expect(h.snapshot.queueSongIds, expected);
          expect(deck.sourceIds, isNot(contains('song-5')));
          expect(deck.sourceIds[deck.index!], 'song-3');
          expect(deck.isPlaying, play);
          expect(deck.position.inSeconds, inInclusiveRange(from, from + 3));
          expect(await diskIds(), expected);
          expect(await diskSong(), 'song-3');
        });
      }
    }

    test('Keep Current during a second Play of a restored queue whose first '
        'load failed keeps and plays that song', () async {
      await restart(positionMs: 75000);
      active().failLoadSongId = 'song-3';
      await outcome(h.play());
      await quiet();
      active().failLoadSongId = null;
      final entered = Completer<void>();
      final held = Completer<void>();
      rows
        ..gate = held
        ..entered = entered;
      final play = outcome(h.play());
      await entered.future;
      final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
      await wait(30);
      held.complete();
      await Future.wait([play, keep]);
      await quiet();

      await expectOnly(['song-3']);
      expect(active().audibleSongId, 'song-3');
      expect(active().position.inSeconds, inInclusiveRange(75, 78));
    });

    test('Keep Current while Play reads the rows of a restored queue of one '
        'song plays it', () async {
      await restart(count: 1, row: 0, positionMs: 75000);
      final entered = Completer<void>();
      final held = Completer<void>();
      rows
        ..gate = held
        ..entered = entered;
      final play = outcome(h.play());
      await entered.future;
      final keep = outcome(h.retainCurrentSongAsQueue('song-0'));
      await wait(30);
      held.complete();
      await Future.wait([play, keep]);
      await quiet();

      await expectOnly(['song-0']);
      expect(active().audibleSongId, 'song-0');
      expect(active().position.inSeconds, inInclusiveRange(75, 78));
    });

    for (final count in [9, 70, 300]) {
      for (final edit in ['remove', 'add', 'Keep Current']) {
        test('$edit while Android Auto prepares a restored queue of $count '
            'applies to the whole queue', () async {
          await restart(count: count, positionMs: 75000);
          final held = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          final prepare = outcome(
            h.prepareFromMediaId(AutoMediaRoot.resumeQueue),
          );
          await entered.future;
          final work = outcome(switch (edit) {
            'remove' => h.removeAt(0),
            'add' => h.addToQueue(['song-0'], expandMatchFlows: false),
            _ => h.retainCurrentSongAsQueue('song-3'),
          });
          await wait(30);
          held.complete();
          await Future.wait([prepare, work]);
          await settleQueue(h);
          await quiet();
          await h.onTaskRemoved();

          final expected = switch (edit) {
            'remove' => songs(count)..removeAt(0),
            'add' => [...songs(count), 'song-0'],
            _ => ['song-3'],
          };
          expect(h.snapshot.queueSongIds, expected);
          expect(await diskIds(), expected);
          expect(h.snapshot.currentSongId, 'song-3');
          expect(active().sourceIds[active().index!], 'song-3');
          if (count < 300) expect(active().sourceIds, expected);
          expect(active().isPlaying, isFalse);
        });
      }
    }

    for (final count in [9, 70]) {
      for (final by in ['Play', 'prepare']) {
        test('an edit while $by loads a saved queue of $count that was not '
            'listed applies to the whole queue', () async {
          await restart(count: count);
          // As after a start-up restore that timed out.
          await h.clearQueue();
          await quiet();
          await db.playQueueDao.saveQueue(
            currentIndex: 3,
            songIds: songs(count),
            positionMs: 75000,
          );
          final held = active().loadGate = Completer<void>();
          final entered = active().loadEntered = Completer<void>();
          final load = outcome(by == 'Play' ? h.play() : h.prepare());
          await entered.future;
          final remove = outcome(h.removeAt(0));
          final add = outcome(
            h.addToQueue(['song-0'], expandMatchFlows: false),
          );
          await wait(30);
          held.complete();
          await Future.wait([load, remove, add]);
          await settleQueue(h);
          await quiet();
          await h.onTaskRemoved();

          final expected = [...songs(count).skip(1), 'song-0'];
          expect(h.snapshot.queueSongIds, expected);
          expect(active().sourceIds, expected);
          expect(await diskIds(), expected);
          expect(active().sourceIds[active().index!], 'song-3');
          expect(active().isPlaying, by == 'Play');
          expect(active().position.inSeconds, inInclusiveRange(75, 78));
        });
      }
    }

    for (final count in [9, 70]) {
      test('Keep Current while Play reads a source of a saved queue of $count '
          'that was not listed plays that song', () async {
        await restart(count: count);
        await h.clearQueue();
        await quiet();
        await db.playQueueDao.saveQueue(currentIndex: 3, songIds: songs(count));
        final entered = Completer<void>();
        final held = Completer<void>();
        gate
          ..blockedSongId = 'song-3'
          ..entered = entered
          ..release = held;
        final play = outcome(h.play());
        await entered.future;
        final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
        await wait(30);
        held.complete();
        await Future.wait([play, keep]);
        await quiet();

        await expectOnly(['song-3']);
        expect(active().audibleSongId, 'song-3');
        expect(
          h.playbackState.value.processingState,
          isNot(AudioProcessingState.error),
        );
      });
    }

    test('a song renamed by a sync stays saved when the queue is saved before '
        'it hears of the new name', () async {
      await restart(count: 10);
      // The library has the new song; the queue does not.
      await h.removeAt(9);
      await quiet();
      await h.onTaskRemoved();
      final held = active().loadGate = Completer<void>();
      final entered = active().loadEntered = Completer<void>();
      final play = outcome(h.play());
      await entered.future;
      // The rename waits behind the load.
      await h.applySongIdentityAliases({'song-5': 'song-9'});
      await db.customStatement(
        "UPDATE play_queue_items SET song_id = 'song-9' "
        "WHERE song_id = 'song-5'",
      );
      await db.customStatement("DELETE FROM songs WHERE id = 'song-5'");
      final close = h.disposeHandler();
      closed = true;
      await wait(30);
      held.complete();
      await Future.wait([play, close]);

      expect(await diskIds(), [
        for (final id in songs(9)) id == 'song-5' ? 'song-9' : id,
      ]);
    });

    test('a station started after the save of an edit failed gives the edited '
        'queue back', () async {
      await restart(positionMs: 75000);
      saves.failures = 1;
      await h.removeAt(0);
      await wait(500);
      await h.playRadioStream(
        stationId: 's',
        stationName: 's',
        streamUrl: 'https://radio.example/s',
      );
      await h.stopRadio();
      await quiet();

      expect(h.snapshot.queueSongIds, songs(9).sublist(1));
      expect(await diskIds(), songs(9).sublist(1));
      expect(h.snapshot.currentSongId, 'song-3');
    });

    test('Android Auto preparing a loaded queue whose edit was not saved keeps '
        'the edit', () async {
      await start();
      await h.pause();
      active().simulatedPosition = const Duration(seconds: 30);
      saves.failures = 9;
      await h.removeAt(0);
      await wait(500);
      await h.prepareFromMediaId(AutoMediaRoot.resumeQueue);
      saves.failures = 0;
      await settleQueue(h);
      await h.onTaskRemoved();

      expect(h.snapshot.queueSongIds, old.sublist(1));
      expect(active().sourceIds, old.sublist(1));
      expect(await diskIds(), old.sublist(1));
      expect(h.snapshot.currentSongId, 'song-3');
      expect(active().position.inSeconds, inInclusiveRange(30, 33));
    });

    int headLength() =>
        h.collectPlaybackDiagnostics()['deferredHeadLength']! as int;

    /// List, disk and player hold the same [ids] (in any order, as a rolled
    /// back shuffle leaves them) around one current song.
    /// Of a queue short enough to be loaded whole, the player holds everything
    /// after the deferred head: the songs a cut took out came back.
    Future<void> expectWhole(List<String> ids) async {
      await h.onTaskRemoved();
      final listed = h.snapshot.queueSongIds;
      expect(listed, unorderedEquals(ids));
      expect(await diskIds(), listed);
      final head = headLength();
      final native = active().sourceIds;
      final held = listed.skip(head);
      expect(
        native,
        listed.length <= loadedWhole
            ? held.toList()
            : held.take(native.length).toList(),
      );
      expect(listed[h.snapshot.currentIndex!], h.snapshot.currentSongId);
      expect(active().index! + head, h.snapshot.currentIndex);
      expect(await diskSong(), h.snapshot.currentSongId);
    }

    for (final count in [9, 70]) {
      for (final at in ['removal 1', 'removal 2', 'the insert']) {
        for (final fault in [
          'a task removal',
          'close',
          'throws',
          'hangs',
          'hangs, then Next',
          'hangs, then a tap',
          'Next',
          'Pause',
          'Clear',
          'a queue that does not resolve',
          'a new queue',
        ]) {
          test('shuffle off of $count songs keeps them through $fault during '
              '$at', () async {
            await start(count: count);
            final all = songs(count);
            await h.replaceQueue(all, startIndex: 3, expandMatchFlows: false);
            await settleQueue(h);
            await quiet();
            await h.setShuffleMode(AudioServiceShuffleMode.all);
            // A song with songs before it in the old order.
            await h.playFromIndex(
              h.snapshot.queueSongIds.indexWhere(
                (id) => int.parse(id.substring(5)) >= 6,
                4,
              ),
            );
            await quiet();
            final want = h.snapshot.currentSongId!;
            final deck = active();
            var held = Completer<void>();
            var entered = Completer<void>();
            void arm({required bool insert}) {
              held = Completer<void>();
              entered = Completer<void>();
              if (insert) {
                deck
                  ..insertGate = held
                  ..insertEntered = entered;
              } else {
                deck
                  ..removeGate = held
                  ..removeEntered = entered;
              }
            }

            arm(insert: at == 'the insert');
            final off = outcome(h.setShuffleMode(AudioServiceShuffleMode.none));
            await entered.future.timeout(const Duration(seconds: 2));
            if (at == 'removal 2') {
              final first = held;
              arm(insert: false);
              first.complete();
              await entered.future.timeout(const Duration(seconds: 2));
            }

            Future<void> expectSaved() async {
              expect(await diskIds(), unorderedEquals(all));
              expect(await diskSong(), want);
            }

            if (fault == 'close') {
              final close = h.disposeHandler();
              closed = true;
              await wait(40);
              held.complete();
              await close;
              await expectSaved();
              return;
            }
            if (fault == 'a task removal') {
              await h.onTaskRemoved();
              await expectSaved();
            }
            if (fault == 'a queue that does not resolve') rows.failSong = true;
            final command = outcome(switch (fault) {
              'Next' || 'hangs, then Next' => h.skipToNext(),
              'hangs, then a tap' => h.playFromIndex(0),
              'Pause' => h.pause(),
              'Clear' => h.clearQueue(),
              'a queue that does not resolve' || 'a new queue' =>
                h.replaceQueue(['song-8'], expandMatchFlows: false),
              _ => Future<void>.value(),
            });
            if (fault == 'throws') {
              held.completeError(StateError('native'));
            } else if (!fault.startsWith('hangs')) {
              await wait(30);
              held.complete();
            }
            await off;
            await command;
            rows.failSong = false;
            await (fault == 'Clear' ? wait(900) : quiet());

            if (fault == 'Clear') {
              expect(h.snapshot.queueSongIds, isEmpty);
              expect(await diskIds(), isEmpty);
              expect(active().sourceIds, isEmpty);
              return;
            }
            if (fault == 'a new queue') {
              await expectOnly(['song-8']);
              return;
            }
            await expectWhole(all);
            final moved = fault.contains('Next') || fault.contains('tap');
            if (!moved) expect(h.snapshot.currentSongId, want);
            expect(h.snapshot.isLoading, isFalse);
            expect(active().isPlaying, fault != 'Pause');
            expect(
              active().audibleSongId,
              fault == 'Pause' ? null : h.snapshot.currentSongId,
            );
            if (fault == 'Next' || fault == 'Pause' || fault == 'throws') {
              expect(h.snapshot.queueSongIds, all);
            }
          });
        }
      }
    }

    const releasing = NavisQueueWindow(
      deferThreshold: 8,
      ahead: 4,
      page: 2,
      lowWater: 2,
      nearJump: 4,
      behind: 2,
      trimSlack: 0,
    );

    /// [ids] playing on row 8, the songs long played released from the player.
    Future<void> releasePlayed(List<String> ids) async {
      await h.replaceQueue(ids, expandMatchFlows: false);
      await settleQueue(h);
      await h.playFromIndex(3);
      await quiet();
      await h.playFromIndex(8);
      await until(() => headLength() >= 3);
      await quiet();
      expect(headLength(), greaterThanOrEqualTo(3));
    }

    // The batch insert fails and the songs go in one by one.
    for (final by in ['shuffle off', 'Previous past the head']) {
      for (final fault in [
        'a task removal',
        'close',
        'throws',
        'hangs',
        'hangs, then Next',
      ]) {
        test('released songs inserted one by one by $by stay whole when the '
            'second $fault', () async {
          final previous = by != 'shuffle off';
          final all = songs(previous ? 20 : 9);
          await start(
            count: all.length,
            deck: _ScriptedInsertPlayer.new,
            window: previous ? releasing : null,
          );
          addTearDown(_ScriptedInsertPlayer.script.clear);
          if (previous) {
            await releasePlayed(all);
          } else {
            await h.replaceQueue(all, startIndex: 3, expandMatchFlows: false);
            await settleQueue(h);
            await quiet();
            await h.setShuffleMode(AudioServiceShuffleMode.all);
            await h.playFromIndex(
              h.snapshot.queueSongIds.indexWhere(
                (id) => int.parse(id.substring(5)) >= 6,
                4,
              ),
            );
            await quiet();
          }
          final head = headLength();
          final held = Completer<void>();
          final entered = Completer<void>();
          _ScriptedInsertPlayer.script.addAll([
            () async => throw StateError('batch'),
            () async {},
            () {
              entered.complete();
              return held.future;
            },
          ]);
          final command = outcome(
            previous
                ? h.playFromIndex(head - 1)
                : h.setShuffleMode(AudioServiceShuffleMode.none),
          );
          await entered.future.timeout(const Duration(seconds: 2));
          await h.onTaskRemoved();
          expect(await diskIds(), all, reason: 'during the second single');
          if (fault == 'close') {
            final close = h.disposeHandler();
            closed = true;
            await wait(40);
            held.complete();
            await close;
            expect(await diskIds(), all);
            return;
          }
          var next = Future<Object?>.value();
          if (fault == 'hangs, then Next') next = outcome(h.skipToNext());
          if (fault == 'throws') held.completeError(StateError('single'));
          if (fault == 'a task removal') held.complete();
          await command;
          await next;
          await quiet();

          final listed = h.snapshot.queueSongIds;
          if (fault == 'throws') {
            // That one song is skipped; the others keep their order.
            expect(listed, hasLength(all.length - 1));
            await expectWhole(listed);
            if (previous) expect(listed, [...all]..remove('song-${head - 2}'));
          } else {
            await expectWhole(all);
            if (fault == 'a task removal') expect(listed, all);
          }
        });
      }
    }

    for (final then in ['Clear', 'a new queue']) {
      for (final ends in ['returns', 'fails']) {
        test('$then while a release of played songs $ends stays', () async {
          await start(
            count: 20,
            deck: _ScriptedInsertPlayer.new,
            window: releasing,
          );
          addTearDown(_ScriptedInsertPlayer.script.clear);
          await releasePlayed(songs(20));
          final held = Completer<void>();
          final entered = Completer<void>();
          _ScriptedInsertPlayer.script.add(() {
            entered.complete();
            return held.future;
          });
          final previous = outcome(h.playFromIndex(headLength() - 1));
          await entered.future.timeout(const Duration(seconds: 2));
          final command = outcome(
            then == 'Clear'
                ? h.clearQueue()
                : h.replaceQueue(['song-18'], expandMatchFlows: false),
          );
          await wait(30);
          ends == 'returns'
              ? held.complete()
              : held.completeError(StateError('batch'));
          await previous;
          await command;
          await wait(900);

          if (then == 'a new queue') {
            await expectOnly(['song-18']);
            return;
          }
          await h.onTaskRemoved();
          expect(h.snapshot.queueSongIds, isEmpty);
          expect(await diskIds(), isEmpty);
          expect(active().sourceIds, isEmpty);
        });
      }
    }

    // The hang rebuilds the player on the kept song: a second removal by the
    // old rows would take exactly it when it was on row 1.
    for (final cut in ['Keep Current', 'shuffle off']) {
      test('$cut of the song on row 1 keeps it when a removal hangs on the '
          'second deck', () async {
        await start(crossfade: true);
        await h.replaceQueue(songs(9), startIndex: 1, expandMatchFlows: false);
        await settleQueue(h);
        await quiet();
        if (cut == 'shuffle off') {
          await h.setShuffleMode(AudioServiceShuffleMode.all);
          await h.playFromIndex(1);
          await quiet();
        }
        final want = h.snapshot.currentSongId!;
        final other = h.debugInactiveDeck! as ControllableAudioPlayer;
        other
          ..queuedSources.clear()
          ..queuedSources.addAll(active().queuedSources)
          ..index = active().index
          ..removeGate = Completer<void>();
        await outcome(
          cut == 'Keep Current'
              ? h.retainCurrentSongAsQueue(want)
              : h.setShuffleMode(AudioServiceShuffleMode.none),
        );
        await wait(1500);

        await expectWhole(cut == 'Keep Current' ? [want] : songs(9));
        expect(h.snapshot.currentSongId, want);
        expect(active().audibleSongId, want);
        // The recovery loaded the kept song once: no old row cut it again.
        if (cut == 'Keep Current') {
          expect(active().setAudioSourcesCounts, [1]);
        }
      });
    }

    for (final cut in ['Keep Current', 'shuffle off']) {
      for (final at in ['removal 1', 'removal 2', 'the insert']) {
        for (final second in [false, true]) {
          if (cut == 'Keep Current' && at == 'the insert') continue;
          test('$cut with cross-fade on keeps both decks on the list when $at '
              'hangs on deck ${second ? 2 : 1}', () async {
            await start(crossfade: true);
            await h.replaceQueue(
              songs(9),
              startIndex: 3,
              expandMatchFlows: false,
            );
            await settleQueue(h);
            await quiet();
            if (cut == 'shuffle off') {
              await h.setShuffleMode(AudioServiceShuffleMode.all);
              await h.playFromIndex(
                h.snapshot.queueSongIds.indexWhere(
                  (id) => int.parse(id.substring(5)) >= 6,
                  4,
                ),
              );
              await quiet();
            }
            final want = h.snapshot.currentSongId!;
            // The second deck as an earlier fade leaves it: on the same list.
            final other = h.debugInactiveDeck! as ControllableAudioPlayer;
            other
              ..queuedSources.clear()
              ..queuedSources.addAll(active().queuedSources)
              ..index = active().index;
            final deck = second ? other : active();
            var entered = Completer<void>();
            void arm() {
              entered = Completer<void>();
              if (at == 'the insert') {
                deck
                  ..insertGate = Completer<void>()
                  ..insertEntered = entered;
              } else {
                deck
                  ..removeGate = Completer<void>()
                  ..removeEntered = entered;
              }
            }

            if (at == 'removal 2') {
              final first = deck.removeGate = Completer<void>();
              entered = deck.removeEntered = Completer<void>();
              unawaited(
                entered.future.then((_) {
                  arm();
                  first.complete();
                }),
              );
            } else {
              arm();
            }
            await outcome(
              cut == 'Keep Current'
                  ? h.retainCurrentSongAsQueue(want)
                  : h.setShuffleMode(AudioServiceShuffleMode.none),
            );
            await quiet();
            expect(entered.isCompleted, isTrue, reason: 'the hang was reached');

            await expectWhole(cut == 'Keep Current' ? [want] : songs(9));
            expect(h.snapshot.currentSongId, want);
            expect(active().audibleSongId, want);
            final inactive = h.debugInactiveDeck as ControllableAudioPlayer?;
            expect(
              inactive?.sourceIds ?? const <String>[],
              anyOf(isEmpty, active().sourceIds),
            );
          });
        }
      }
    }

    for (final then in [
      'Next',
      'a tap',
      'Pause',
      'a queue that does not resolve',
    ]) {
      test('$then while the last removal of Keep Current hangs on the second '
          'deck keeps the song in the player', () async {
        await start(crossfade: true);
        await h.replaceQueue(songs(9), startIndex: 3, expandMatchFlows: false);
        await settleQueue(h);
        await quiet();
        active().simulatedPosition = const Duration(seconds: 30);
        final other = h.debugInactiveDeck! as ControllableAudioPlayer;
        other
          ..queuedSources.clear()
          ..queuedSources.addAll(active().queuedSources)
          ..index = active().index;
        final first = other.removeGate = Completer<void>();
        var entered = other.removeEntered = Completer<void>();
        final keep = outcome(h.retainCurrentSongAsQueue('song-3'));
        await entered.future;
        other.removeGate = Completer<void>();
        entered = other.removeEntered = Completer<void>();
        first.complete();
        await entered.future;
        if (then == 'a queue that does not resolve') rows.failSong = true;
        final command = outcome(switch (then) {
          'Next' => h.skipToNext(),
          'a tap' => h.playFromIndex(0),
          'Pause' => h.pause(),
          _ => h.replaceQueue(['song-8'], expandMatchFlows: false),
        });
        await keep;
        await command;
        rows.failSong = false;
        await quiet();

        await expectOnly(['song-3']);
        expect(active().isPlaying, then != 'Pause');
        // A tap on the kept song starts it again.
        expect(
          active().position.inSeconds,
          then == 'a tap' ? inInclusiveRange(0, 3) : inInclusiveRange(30, 33),
        );
      });
    }

    test('a queue that does not resolve while the last removal of shuffle off '
        'hangs on the second deck keeps the queue in the player', () async {
      await start(crossfade: true);
      await h.replaceQueue(songs(9), startIndex: 3, expandMatchFlows: false);
      await settleQueue(h);
      await quiet();
      await h.setShuffleMode(AudioServiceShuffleMode.all);
      await h.playFromIndex(
        h.snapshot.queueSongIds.indexWhere(
          (id) => int.parse(id.substring(5)) >= 6,
          4,
        ),
      );
      await quiet();
      final want = h.snapshot.currentSongId!;
      final other = h.debugInactiveDeck! as ControllableAudioPlayer;
      other
        ..queuedSources.clear()
        ..queuedSources.addAll(active().queuedSources)
        ..index = active().index;
      final first = other.removeGate = Completer<void>();
      var entered = other.removeEntered = Completer<void>();
      final off = outcome(h.setShuffleMode(AudioServiceShuffleMode.none));
      await entered.future;
      other.removeGate = Completer<void>();
      entered = other.removeEntered = Completer<void>();
      first.complete();
      await entered.future;
      rows.failSong = true;
      final command = outcome(
        h.replaceQueue(['song-8'], expandMatchFlows: false),
      );
      await off;
      await command;
      rows.failSong = false;
      await quiet();

      await expectWhole(songs(9));
      expect(h.snapshot.currentSongId, want);
      expect(active().audibleSongId, want);
    });

    for (final turn in ['turning shuffle on', 'the next shuffle pass']) {
      for (final at in ['a removal', 'the insert']) {
        for (final fault in [
          'a task removal',
          'close',
          'throws',
          'hangs',
          'hangs, then Next',
        ]) {
          test(
            '$turn of 70 songs keeps them through $fault during $at',
            () async {
              await start(count: 70);
              final all = songs(70);
              final pass = turn == 'the next shuffle pass';
              await h.replaceQueue(all, startIndex: 3, expandMatchFlows: false);
              await settleQueue(h);
              await quiet();
              if (pass) {
                await h.setRepeatMode(AudioServiceRepeatMode.all);
                await h.setShuffleMode(AudioServiceShuffleMode.all);
                await h.playFromIndex(69);
                await quiet();
              }
              final deck = active();
              final held = Completer<void>();
              final entered = Completer<void>();
              if (at == 'the insert') {
                deck
                  ..insertGate = held
                  ..insertEntered = entered
                  ..appendGate = held
                  ..appendEntered = entered;
              } else {
                deck
                  ..removeGate = held
                  ..removeEntered = entered;
              }
              final change = outcome(
                pass
                    ? h.skipToNext()
                    : h.setShuffleMode(AudioServiceShuffleMode.all),
              );
              await entered.future.timeout(const Duration(seconds: 2));
              if (fault == 'close') {
                final close = h.disposeHandler();
                closed = true;
                await wait(40);
                held.complete();
                await close;
                expect(await diskIds(), unorderedEquals(all));
                return;
              }
              if (fault == 'a task removal') {
                await h.onTaskRemoved();
                expect(await diskIds(), unorderedEquals(all));
                held.complete();
              }
              if (fault == 'throws') held.completeError(StateError('native'));
              final next = fault == 'hangs, then Next'
                  ? outcome(h.skipToNext())
                  : Future<Object?>.value();
              await change;
              await next;
              await quiet();
              await expectWhole(all);
            },
          );
        }
      }
    }

    test(
      'shuffle off with an earlier song offline keeps it, in order',
      () async {
        await start();
        final all = songs(9);
        await h.replaceQueue(all, startIndex: 3, expandMatchFlows: false);
        await settleQueue(h);
        await quiet();
        await h.setShuffleMode(AudioServiceShuffleMode.all);
        await h.playFromIndex(
          h.snapshot.queueSongIds.indexWhere(
            (id) => int.parse(id.substring(5)) >= 6,
            4,
          ),
        );
        await quiet();
        final want = h.snapshot.currentSongId!;
        gate
          ..blockedSongId = 'song-2'
          ..release = (Completer<void>()
            ..future.ignore()
            ..completeError(
              const PlaybackSourceTemporarilyUnavailableException('offline'),
            ));
        await h.setShuffleMode(AudioServiceShuffleMode.none);
        await quiet();

        await expectWhole(all);
        expect(h.snapshot.queueSongIds, all);
        expect(h.snapshot.currentSongId, want);
        expect(headLength(), greaterThanOrEqualTo(3));
        // Online again, Previous reaches it.
        gate.blockedSongId = null;
        await h.playFromIndex(2);
        await quiet();
        expect(active().audibleSongId, 'song-2');
        await expectWhole(all);
      },
    );

    for (final how in ['a failed save', 'a queue that does not resolve']) {
      test('the row moved by a tap overtaken by $how is saved', () async {
        await start();
        await h.replaceQueue(songs(3), expandMatchFlows: false);
        await settleQueue(h);
        await wait(800);
        final held = active().seekGate = Completer<void>();
        final entered = active().seekEntered = Completer<void>();
        final tap = outcome(h.playFromIndex(1));
        await entered.future;
        final song = await db.libraryDao.getSongById('song-8');
        final selection = h.beginPlaybackSelection(
          'song-8',
          isExternal: false,
          song: song,
        );
        await wait(10);
        held.complete();
        await wait(20);
        if (how == 'a failed save') {
          h.notePlaybackSelectionStage(
            selection,
            'provisionalPersistenceFailed',
          );
        } else {
          rows.failSong = true;
          await outcome(h.replaceQueue(['song-8'], expandMatchFlows: false));
          rows.failSong = false;
        }
        await tap;
        await wait(1500);

        expect(active().audibleSongId, 'song-1');
        expect(await diskSong(), 'song-1');
      });
    }

    for (final cmd in ['Stop', 'Pause']) {
      test(
        '$cmd while the earlier songs are added shows the start song',
        () async {
          await start(deck: _LateInsertPlayer.new);
          final player = active() as _LateInsertPlayer;
          final late = player.late = Completer<void>();
          final inserted = player.inserted = Completer<void>();
          final work = outcome(
            h.replaceQueue(songs(3), startIndex: 1, expandMatchFlows: false),
          );
          await inserted.future.timeout(const Duration(seconds: 3));
          await outcome(cmd == 'Stop' ? h.stop() : h.pause());
          late.complete();
          await work;
          await wait(1000);

          expect(h.playbackState.value.queueIndex, 1);
          await expectEverywhere('song-1');
        },
      );
    }

    for (final count in [9, 70]) {
      test('a seek during a restored load of $count that hangs leaves it '
          'paused', () async {
        final (_, play) = await loadingAt90(count: count);
        final seek = outcome(h.seek(const Duration(seconds: 100)));
        await play;
        await seek;
        await wait();

        expect(active().audibleSongId, isNull);
        expect(h.playbackState.value.playing, isFalse);
        expect(h.snapshot.playing, isFalse);
        expect(h.snapshot.queueSongIds, songs(count));
        await h.play();
        await settleQueue(h);
        expect(active().audibleSongId, 'song-3');
      });

      test(
        'Play after that seek wins for a restored queue of $count',
        () async {
          final (_, play) = await loadingAt90(count: count);
          final seek = outcome(h.seek(const Duration(seconds: 100)));
          await play;
          await outcome(h.play());
          await seek;
          await wait();

          expect(active().audibleSongId, 'song-3');
          expect(h.playbackState.value.playing, isTrue);
        },
      );
    }

    // The native index follows an edit late, and the current song is queued
    // twice: shuffle off leaves it on the row number it had.
    const twicePlay = [
      'song-0',
      'song-2',
      'song-1',
      'song-0',
      'song-3',
      'song-4',
    ];
    const twiceOriginal = [
      'song-0',
      'song-1',
      'song-2',
      'song-0',
      'song-3',
      'song-4',
    ];

    /// List, save and player name the same row and song.
    Future<void> expectRow(int row) async {
      await h.onTaskRemoved();
      expect(h.snapshot.currentIndex, row);
      expect((await db.playQueueDao.getQueueState())?.currentIndex, row);
      final song = h.snapshot.queueSongIds[row];
      expect(h.snapshot.currentSongId, song);
      expect(active().audibleSongId, song);
      expect(active().index! + headLength(), row);
    }

    for (final lag in [0, 5, 25]) {
      test('shuffle off of a song queued twice keeps its row '
          '(index ${lag}ms late)', () async {
        await start(deck: () => _LagIndexPlayer(lag));
        await h.replaceQueue(
          twicePlay,
          startIndex: 3,
          originalOrder: twiceOriginal,
          expandMatchFlows: false,
        );
        await settleQueue(h);
        await wait(400);
        await h.setShuffleMode(AudioServiceShuffleMode.none);
        await wait(900);
        expect(h.snapshot.queueSongIds, twiceOriginal);
        await expectRow(3);
        await h.skipToNext();
        await wait(400);
        await expectRow(4);
      });

      test('the next shuffle pass with cross-fade keeps a song queued twice on '
          'its row (index ${lag}ms late)', () async {
        await start(crossfade: true, deck: () => _LagIndexPlayer(lag));
        await h.replaceQueue(
          twicePlay,
          startIndex: 3,
          originalOrder: twiceOriginal,
          expandMatchFlows: false,
        );
        await settleQueue(h);
        await h.setRepeatMode(AudioServiceRepeatMode.all);
        await h.playFromIndex(5);
        await wait(600);
        await h.skipToNext();
        await wait(900);
        expect(h.snapshot.queueSongIds, unorderedEquals(twiceOriginal));
        await expectRow(h.snapshot.currentIndex!);
      });

      // With the index late, the target row is the one the player last
      // reported: a pin left there would keep naming the song before.
      for (final by in ['Previous past the head', 'a near jump back']) {
        test(
          '$by moves on from the pinned row (index ${lag}ms late)',
          () async {
            final all = songs(20);
            await start(
              count: 20,
              deck: () => _LagIndexPlayer(lag),
              window: releasing,
            );
            await releasePlayed(all);
            final head = headLength();
            final row = by == 'a near jump back' ? head - 1 : head;
            if (by == 'a near jump back') {
              await h.playFromIndex(row);
            } else {
              await h.playFromIndex(head);
              await wait(400);
              await h.skipToPrevious();
            }
            await wait(900);
            await expectRow(by == 'a near jump back' ? row : row - 1);
          },
        );
      }
    }

    test('Keep Current after a failed load stays silent', () async {
      await start();
      active().failLoadSongId = 'song-6';
      await outcome(
        h.replaceQueue(
          ['song-5', 'song-6', 'song-7'],
          startIndex: 1,
          expandMatchFlows: false,
        ),
      );
      await wait(1200);
      active().failLoadSongId = null;
      expect(h.snapshot.playing, isFalse);

      await outcome(h.retainCurrentSongAsQueue('song-6'));
      await wait(1500);

      expect(h.snapshot.queueSongIds, ['song-6']);
      expect(active().audibleSongId, isNull);
      expect(h.snapshot.playing, isFalse);
      await h.play();
      await wait();
      expect(active().audibleSongId, 'song-6');
    });

    test('Clear while played songs are prepared for release stays', () async {
      await start(count: 20, window: releasing);
      await releasePlayed(songs(20));
      final row = headLength() - 1;
      final held = gate.release = Completer<void>();
      final entered = gate.entered = Completer<void>();
      gate.blockedSongId = 'song-$row';
      final previous = outcome(h.playFromIndex(row));
      await entered.future.timeout(const Duration(seconds: 2));
      final clear = outcome(h.clearQueue());
      await wait(30);
      // Not for a moment do the cleared songs come back.
      final listed = <String>{};
      final snapshots = h.snapshotStream.listen(
        (snapshot) => listed.addAll(snapshot.queueSongIds),
      );
      addTearDown(snapshots.cancel);
      final inserts = active().batchMutationCount;
      held.complete();
      await previous;
      await clear;
      await wait(900);

      await h.onTaskRemoved();
      expect(h.snapshot.queueSongIds, isEmpty);
      expect(await diskIds(), isEmpty);
      expect(active().sourceIds, isEmpty);
      expect(listed, isEmpty);
      expect(active().batchMutationCount, inserts);
    });

    test('shuffle off names the current song while the player still reports '
        'the old row', () async {
      const lag = 1500;
      await start(deck: () => _LagIndexPlayer(lag));
      await h.replaceQueue(songs(9), startIndex: 3, expandMatchFlows: false);
      await settleQueue(h);
      await h.setShuffleMode(AudioServiceShuffleMode.all);
      await h.playFromIndex(
        h.snapshot.queueSongIds.indexWhere(
          (id) => int.parse(id.substring(5)) >= 6,
          4,
        ),
      );
      await wait(lag + 200);
      final want = h.snapshot.currentSongId!;

      await h.setShuffleMode(AudioServiceShuffleMode.none);

      expect(h.snapshot.queueSongIds, songs(9));
      expect(h.snapshot.currentSongId, want);
      expect(h.snapshot.queueSongIds[h.snapshot.currentIndex!], want);
    });

    /// A far jump to song 1 fails under a newer queue of [newer], which then
    /// fails too: the old queue of [count] is listed again, on [row].
    Future<void> failFarJumpAndNewer({
      required int count,
      required int row,
      required String newer,
      bool paused = false,
    }) async {
      // Any jump of two songs or more loads the queue anew.
      await start(
        count: count,
        window: const NavisQueueWindow(
          deferThreshold: 3,
          ahead: 1,
          lowWater: 1,
          page: 1,
          nearJump: 1,
          behind: 1,
        ),
      );
      await h.replaceQueue(
        songs(count),
        startIndex: row,
        expandMatchFlows: false,
      );
      await settleQueue(h);
      await quiet();
      active().simulatedPosition = const Duration(seconds: 30);
      gate
        ..blockedSongId = newer
        ..release = (Completer<void>()
          ..future.ignore()
          ..completeError(
            const PlaybackSourceTemporarilyUnavailableException('offline'),
          ));
      final player = active()..blockedLoadError = StateError('load failed');
      final held = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final jump = outcome(h.playFromIndex(1));
      await entered.future.timeout(const Duration(seconds: 2));
      if (paused) await h.pause();
      final newQueue = outcome(
        h.replaceQueue([newer], expandMatchFlows: false, autoPlay: !paused),
      );
      await wait(30);
      held.complete();
      await jump;
      await newQueue;
      await quiet();
    }

    for (final count in [9, 70]) {
      for (final offline in [true, false]) {
        for (final paused in [false, true]) {
          test(
            'Play loads the old queue of $count after a far jump and a new '
            'queue failed (offline song: $offline, paused: $paused)',
            () async {
              final all = songs(count);
              final row = count - 3;
              await failFarJumpAndNewer(
                count: count,
                row: row,
                newer: offline ? 'song-3' : 'song-8',
                paused: paused,
              );
              await h.onTaskRemoved();
              expect(h.snapshot.queueSongIds, all);
              expect(await diskIds(), all);
              expect(
                (await db.playQueueDao.getQueueState())?.currentIndex,
                row,
              );
              expect((await db.playQueueDao.getQueueState())?.positionMs, 0);
              // The newer song of the offline cases stays offline.
              if (!offline) gate.blockedSongId = null;

              await outcome(h.play());
              await quiet();
              await h.onTaskRemoved();

              expect(h.snapshot.queueSongIds, all);
              expect(await diskIds(), all);
              expect(h.snapshot.currentSongId, 'song-$row');
              expect(active().audibleSongId, 'song-$row');
              expect(active().position.inSeconds, inInclusiveRange(0, 3));
            },
          );
        }
      }

      test('a restart after a far jump and a new queue failed keeps the old '
          'queue of $count', () async {
        final row = count - 3;
        await failFarJumpAndNewer(count: count, row: row, newer: 'song-3');
        await h.onTaskRemoved();
        await h.disposeHandler();
        closed = true;

        final directory = await Directory.systemTemp.createTemp('navis-again-');
        addTearDown(() => directory.delete(recursive: true));
        final (again, _, _) = await createHandler(
          directory,
          count,
          sharedDatabase: db,
          rebuiltPlayers: <ControllableAudioPlayer>[],
        );
        addTearDown(again.disposeHandler);
        h = again;
        await wait(900);

        expect(h.snapshot.queueSongIds, songs(count));
        expect(h.snapshot.currentSongId, 'song-$row');
      });
    }
  });

  group('a manual relink of a queued song (#1837)', () {
    Future<List<String>> saved(NavisDatabase database) async => [
      for (final row
          in await database
              .customSelect(
                'SELECT song_id FROM play_queue_items ORDER BY sort_order',
              )
              .get())
        row.read<String>('song_id'),
    ];

    for (final edited in [false, true]) {
      test(
        'the queue is saved with the new id'
        '${edited ? ' after a save that left the old one out' : ''}',
        () async {
          final directory = await Directory.systemTemp.createTemp('relink-');
          final (handler, _, database) = await createHandler(directory, 4);
          addTearDown(() async {
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          // song-1 is queued twice.
          final rows = await database.libraryDao.getSongsByIds([
            'song-0',
            'song-1',
            'song-2',
          ]);
          await handler.replaceQueueWithData(
            [...rows, rows[1]],
            startIndex: 0,
            expandMatchFlows: false,
            autoPlay: false,
          );
          await Future<void>.delayed(const Duration(seconds: 1));
          await database.songIdentityDao.remapSongIdentity(
            oldSongId: 'song-1',
            canonicalSongId: 'song-3',
            matchReason: 'manualReview',
          );
          if (edited) {
            await handler.addQueueItem(
              const MediaItem(id: 'song-0', title: 'again'),
            );
            await Future<void>.delayed(const Duration(seconds: 3));
            expect(await saved(database), ['song-0', 'song-2', 'song-0']);
          }
          await handler.applySongIdentityAliases({'song-1': 'song-3'});
          await Future<void>.delayed(const Duration(seconds: 3));
          expect(await saved(database), [
            'song-0',
            'song-3',
            'song-2',
            'song-3',
            if (edited) 'song-0',
          ]);
        },
      );
    }

    test(
      'a relink during radio leaves the station published (#1850)',
      () async {
        final directory = await Directory.systemTemp.createTemp('relink-');
        final (handler, _, database) = await createHandler(directory, 4);
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        final rows = await database.libraryDao.getSongsByIds([
          'song-0',
          'song-1',
          'song-2',
        ]);
        await handler.replaceQueueWithData(
          rows,
          startIndex: 1,
          expandMatchFlows: false,
          autoPlay: false,
        );
        await Future<void>.delayed(const Duration(seconds: 1));
        await handler.playRadioStream(
          stationId: 'fixture',
          stationName: 'Fixture',
          streamUrl: 'https://radio.example.invalid/live',
        );
        await Future<void>.delayed(const Duration(seconds: 1));
        final station = [for (final item in handler.queue.value) item.id];
        expect(station, hasLength(1));

        await database.songIdentityDao.remapSongIdentity(
          oldSongId: 'song-1',
          canonicalSongId: 'song-3',
          matchReason: 'manualReview',
        );
        await handler.applySongIdentityAliases({'song-1': 'song-3'});
        await Future<void>.delayed(const Duration(seconds: 1));
        expect([for (final item in handler.queue.value) item.id], station);

        // Leaving the station brings the saved queue back, under the new id.
        await handler.stopRadio();
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(await saved(database), ['song-0', 'song-3', 'song-2']);
        expect(
          [for (final item in handler.queue.value) item.id],
          ['song-0', 'song-3', 'song-2'],
        );
      },
    );

    test('a queue fill goes on when the stored renames cannot be read '
        '(#1850)', () async {
      final directory = await Directory.systemTemp.createTemp('relink-');
      final (handler, _, database) = await createHandler(
        directory,
        12,
        wrapResolver: (base) =>
            GatedSourceResolver(base)..goneSongId = 'song-10',
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final ids = [for (var i = 0; i < 12; i++) 'song-$i'];
      final rows = await database.libraryDao.getSongsByIds(ids);
      await database.customStatement('DROP TABLE entity_identity_aliases');
      await handler.replaceQueueWithData(
        rows,
        expandMatchFlows: false,
        autoPlay: false,
      );
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(handler.snapshot.queueSongIds, [...ids]..removeAt(10));
    });

    for (final committed in [true, false]) {
      test('a row relinked while the queue fills stays queued'
          '${committed ? '' : ', the player not told yet'} (#1850)', () async {
        final directory = await Directory.systemTemp.createTemp('relink-');
        final (handler, player, database) = await createHandler(directory, 13);
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        // The usual relinked song: gone from the server, queued for its download.
        final download = File('${directory.path}/song-10.mp3');
        await download.writeAsBytes(const [1, 2, 3]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-10',
            filePath: download.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        await database.customStatement(
          "UPDATE songs SET server_deleted_at = 1 WHERE id = 'song-10'",
        );
        final ids = [for (var i = 0; i < 12; i++) 'song-$i'];
        final rows = await database.libraryDao.getSongsByIds(ids);
        final gate = Completer<void>();
        final entered = Completer<void>();
        player
          ..appendGate = gate
          ..appendEntered = entered;
        final replacing = handler.replaceQueueWithData(
          rows,
          expandMatchFlows: false,
          autoPlay: false,
        );
        await entered.future;
        Future<void> remap() => database.songIdentityDao.remapSongIdentity(
          oldSongId: 'song-10',
          canonicalSongId: 'song-12',
          matchReason: 'manualReview',
        );
        if (committed) {
          await remap();
          await handler.applySongIdentityAliases({'song-10': 'song-12'});
          gate.complete();
        } else {
          // The review screen: the batch resolves while the remap is open, and
          // the player hears of it after the commit.
          await database.transaction(() async {
            await remap();
            gate.complete();
            await Future<void>.delayed(const Duration(milliseconds: 500));
          });
          await replacing;
          await handler.applySongIdentityAliases({'song-10': 'song-12'});
        }
        await replacing;
        await Future<void>.delayed(const Duration(seconds: 3));
        final expected = [...ids]..[10] = 'song-12';
        expect(handler.snapshot.queueSongIds, expected);
        expect(await saved(database), expected);
      });
    }

    test('a remote copy relinked while the queue fills keeps its row '
        '(#1850)', () async {
      final directory = await Directory.systemTemp.createTemp('relink-');
      final (handler, player, database) = await createHandler(directory, 13);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      const copy = 'ext-deezer-song-1';
      final rows = await database.libraryDao.getSongsByIds([
        for (var i = 0; i < 12; i++) 'song-$i',
      ]);
      await database.libraryDao.upsertProvisionalSongs([
        SongsTableCompanion.insert(
          id: copy,
          title: 'Remote copy',
          duration: const Value(180),
          isExternal: const Value(true),
        ),
      ]);
      rows[10] = (await database.libraryDao.getSongById(copy))!;
      final gate = Completer<void>();
      final entered = Completer<void>();
      player
        ..appendGate = gate
        ..appendEntered = entered;
      final replacing = handler.replaceQueueWithData(
        rows,
        expandMatchFlows: false,
        autoPlay: false,
      );
      await entered.future;
      await database.customStatement("DELETE FROM songs WHERE id = '$copy'");
      // The fixture has no server, so the copy plays from a file.
      final download = File('${directory.path}/copy.mp3');
      await download.writeAsBytes(const [1, 2, 3]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: copy,
          filePath: download.path,
          fileSize: 3,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
      await handler.applySongIdentityAliases({copy: 'song-12'});
      gate.complete();
      await replacing;
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(handler.queue.value[10].id, 'song-12');
      expect(handler.queue.value[10].title, 'Remote copy');
    });

    test('the iOS preloaded next song follows a relink (#1850)', () async {
      final directory = await Directory.systemTemp.createTemp('relink-');
      final (handler, player, database) = await createHandler(
        directory,
        4,
        iosRuntimeOverride: true,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      final rows = await database.libraryDao.getSongsByIds([
        'song-0',
        'song-1',
        'song-2',
      ]);
      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'song-1',
        canonicalSongId: 'song-3',
        matchReason: 'manualReview',
      );
      // The player hears of it once the rows are already taken in.
      final replacing = handler.replaceQueueWithData(
        rows,
        expandMatchFlows: false,
        autoPlay: false,
      );
      await handler.applySongIdentityAliases({'song-1': 'song-3'});
      await replacing;
      await Future<void>.delayed(const Duration(seconds: 1));
      // Start and next loaded together: the next song's file is found.
      expect(player.lastSetAudioSourcesCount, 2);
      expect(handler.snapshot.queueSongIds, ['song-0', 'song-3', 'song-2']);
    });

    test('a restart with a stored cycle plays the song the library has '
        '(#1850)', () async {
      final directory = await Directory.systemTemp.createTemp('relink-');
      final (handler, _, database) = await createHandler(directory, 4);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      // As an older version stored a rename and then the rename back. The
      // retired id sorts last, the order that lost the live one.
      for (final (old, target) in [('song-1', 'zz-b'), ('zz-b', 'song-1')]) {
        await database
            .into(database.entityIdentityAliasTable)
            .insert(
              EntityIdentityAliasTableCompanion.insert(
                entityType: 'song',
                oldId: old,
                newId: target,
                matchReason: 'manualReview',
                matchedAt: DateTime.utc(2026),
              ),
            );
      }
      // What the app's start feeds the player.
      await handler.applySongIdentityAliases({
        for (final alias in await database.songIdentityDao.getAliases())
          alias.oldSongId: alias.canonicalSongId,
      });
      final rows = await database.libraryDao.getSongsByIds(['song-1']);
      await handler.replaceQueueWithData(
        rows,
        expandMatchFlows: false,
        autoPlay: false,
      );
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(handler.snapshot.currentSongId, 'song-1');
      expect(await saved(database), ['song-1']);
    });

    // #1850: the newest rename of an id wins.
    for (final (name, renames, plays) in [
      (
        'an id renamed and then back',
        [
          {'song-1': 'gone-b'},
          {'gone-b': 'song-1'},
        ],
        'song-1',
      ),
      (
        'an id renamed back, asked for under the retired one,',
        [
          {'song-1': 'gone-b'},
          {'gone-b': 'song-1'},
        ],
        'gone-b',
      ),
      (
        'an id that comes back after two renames',
        [
          {'song-1': 'gone-b'},
          {'gone-b': 'gone-c'},
          {'gone-c': 'song-1'},
        ],
        'song-1',
      ),
      (
        'a chain applied at once, its later rename first',
        [
          {'gone-b': 'song-1', 'gone-a': 'gone-b'},
        ],
        'gone-a',
      ),
      (
        'a chain over an older rename, its earlier rename first',
        [
          {'gone-b': 'gone-a'},
          {'gone-a': 'gone-b', 'gone-b': 'song-1'},
        ],
        'gone-a',
      ),
    ]) {
      test('$name plays the song the library has', () async {
        final directory = await Directory.systemTemp.createTemp('relink-');
        final (handler, _, database) = await createHandler(directory, 4);
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        for (final aliases in renames) {
          await handler.applySongIdentityAliases(aliases);
        }
        final row = (await database.libraryDao.getSongById('song-1'))!;
        await handler.replaceQueueWithData(
          [row.copyWith(id: plays)],
          startIndex: 0,
          expandMatchFlows: false,
          autoPlay: false,
        );
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(handler.snapshot.currentSongId, 'song-1');
        expect(await saved(database), ['song-1']);
      });
    }

    for (final scrobbled in [false, true]) {
      test('the playing song is ${scrobbled ? 'not sent twice' : 'finished'} '
          'under the new id', () async {
        final directory = await Directory.systemTemp.createTemp('relink-');
        final scrobbles = NoopScrobbleService();
        final (handler, player, database) = await createHandler(
          directory,
          4,
          scrobbleService: scrobbles,
          positionStreams: true,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        player.simulateProgress = true;
        await database.customStatement('UPDATE songs SET duration = 200');
        final rows = await database.libraryDao.getSongsByIds([
          'song-0',
          'song-1',
          'song-2',
        ]);
        await handler.replaceQueueWithData(
          rows,
          startIndex: 1,
          expandMatchFlows: false,
        );
        await Future<void>.delayed(const Duration(seconds: 1));
        Future<void> playTo(int seconds) async {
          player.simulatedPosition = Duration(seconds: seconds);
          player.emitPlayerEvent();
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }

        if (scrobbled) {
          await playTo(170);
          expect(scrobbles.submissions, ['song-1']);
        }
        await database.songIdentityDao.remapSongIdentity(
          oldSongId: 'song-1',
          canonicalSongId: 'song-3',
          matchReason: 'manualReview',
        );
        await handler.applySongIdentityAliases({'song-1': 'song-3'});
        await Future<void>.delayed(const Duration(seconds: 1));
        // A like is made on this id.
        expect(handler.snapshot.currentSongId, 'song-3');
        await playTo(175);
        expect(scrobbles.submissions, [if (scrobbled) 'song-1' else 'song-3']);
      });
    }
  });
}

class _ScriptedInsertPlayer extends ControllableAudioPlayer {
  static final script = <Future<void> Function()>[];

  @override
  Future<void> insertAudioSources(int at, List<AudioSource> sources) async {
    if (script.isNotEmpty) await script.removeAt(0)();
    await super.insertAudioSources(at, sources);
  }
}

/// Reports its row late after a removal or an insert: the edit is done, the
/// index event is not yet in. A seek brings it up to date.
class _LagIndexPlayer extends ControllableAudioPlayer {
  new(this.lag);

  final int lag;
  int? _reported;
  bool _lagging = false;
  int _edits = 0;

  @override
  int? get currentIndex => _lagging ? _reported : index;

  Future<void> _lagged(Future<void> Function() edit) async {
    if (!_lagging) _reported = index;
    _lagging = true;
    await edit();
    final mine = ++_edits;
    unawaited(
      Future<void>.delayed(Duration(milliseconds: lag), () {
        if (mine != _edits || indexEvents.isClosed) return;
        _lagging = false;
        indexEvents.add(index);
        playbackEvents.add(playbackEvent);
      }),
    );
  }

  @override
  Future<void> removeAudioSourceRange(int start, int end) =>
      _lagged(() => super.removeAudioSourceRange(start, end));

  @override
  Future<void> insertAudioSources(int at, List<AudioSource> sources) =>
      _lagged(() => super.insertAudioSources(at, sources));

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (index != null) {
      _edits++;
      _lagging = false;
    }
    await super.seek(position, index: index);
  }
}

class _LateInsertPlayer extends ControllableAudioPlayer {
  Completer<void>? late;
  Completer<void>? inserted;

  @override
  Future<void> insertAudioSources(int at, List<AudioSource> sources) async {
    await super.insertAudioSources(at, sources);
    if (late case final held?) {
      late = null;
      inserted!.complete();
      await held.future;
    }
  }
}

/// Like the native player: a move returns before the index event that follows
/// the playing item to its new slot. Back-to-back edits keep tracking the true
/// native index while the event is still pending.
class _LateIndexPlayer extends ControllableAudioPlayer {
  /// Never delivers the index event (the anchor must not stick).
  bool dropIndexEvents = false;

  /// Inserts before the playing row report its shifted index late too.
  bool lateInserts = false;

  int _outstanding = 0;
  int? _truth;

  int? get _playingNow => _outstanding > 0 ? _truth : index;

  void _later(int truth) {
    _truth = truth;
    _outstanding++;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 10), () {
        _outstanding--;
        if (dropIndexEvents) return;
        index = _truth;
        indexEvents.add(index);
        playbackEvents.add(playbackEvent);
      }),
    );
  }

  @override
  Future<void> insertAudioSources(int at, List<AudioSource> sources) async {
    if (!lateInserts) return super.insertAudioSources(at, sources);
    final playing = _playingNow;
    batchMutationCount++;
    queuedSources.insertAll(at, sources);
    if (playing == null || at > playing) return;
    _later(playing + sources.length);
  }

  @override
  Future<void> removeAudioSourceAt(int at) async {
    final playing = _playingNow;
    queuedSources.removeAt(at);
    if (playing == null || at >= playing) return;
    _later(playing - 1);
  }

  @override
  Future<void> moveAudioSource(int currentIndex, int newIndex) async {
    final playing = _playingNow;
    queuedSources.insert(newIndex, queuedSources.removeAt(currentIndex));
    if (playing == null) return;
    int moved = playing;
    if (playing == currentIndex) {
      moved = newIndex;
    } else if (currentIndex < playing && newIndex >= playing) {
      moved = playing - 1;
    } else if (currentIndex > playing && newIndex <= playing) {
      moved = playing + 1;
    }
    _later(moved);
  }
}

/// The vendored just_audio takes the new sequence at once and keeps it when
/// the load then fails. [loopGate] holds one loop-mode write.
class _KeepingPlayer extends ControllableAudioPlayer {
  Completer<void>? loopGate;
  Completer<void>? loopEntered;

  @override
  Future<void> setLoopMode(LoopMode value) async {
    final gate = loopGate;
    if (gate != null) {
      loopGate = null;
      loopEntered?.complete();
      await gate.future;
    }
    await super.setLoopMode(value);
  }

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    queuedSources = List.of(sources);
    index = sources.isEmpty ? null : initialIndex ?? 0;
    try {
      return await super.setAudioSources(
        sources,
        preload: preload,
        initialIndex: initialIndex,
        initialPosition: initialPosition,
      );
    } on Object {
      state = ProcessingState.idle;
      rethrow;
    }
  }
}

class _HoldingGate extends GatedSourceResolver {
  new(super.delegate);
  final holds = <String, Completer<void>>{};
  final entries = <String, Completer<void>>{};
  final fails = <String>{};
  final failsDirect = <String>{};
  final gone = <String>{};

  Completer<void> hold(String id) {
    entries[id] = Completer<void>();
    return holds[id] = Completer<void>();
  }

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    final entered = entries[song.id];
    if (entered != null && !entered.isCompleted) entered.complete();
    await holds[song.id]?.future;
    if (gone.contains(song.id)) {
      throw PlaybackSourceUnavailableException('gone ${song.id}');
    }
    if (fails.contains(song.id) ||
        !preferLockCaching && failsDirect.contains(song.id)) {
      throw PlaybackSourceTemporarilyUnavailableException('offline ${song.id}');
    }
    return await super.resolveForSong(
      song,
      preferLockCaching: preferLockCaching,
      allowStreaming: allowStreaming,
      transcodeOffset: transcodeOffset,
      fastSeekBridge: fastSeekBridge,
    );
  }
}

/// Holds the first rows read that asks for [holdFor] alone.
class _HeldRowsDao extends LibraryDao {
  new(super.attachedDatabase);

  String? holdFor;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<List<SongsTableData>> getSongsByIds(
    Iterable<String> songIds, {
    bool includeLocalOnly = true,
  }) async {
    if (songIds.length == 1 && songIds.single == holdFor) {
      holdFor = null;
      entered.complete();
      await release.future;
    }
    return await super.getSongsByIds(
      songIds,
      includeLocalOnly: includeLocalOnly,
    );
  }
}

mixin _Dies on ControllableAudioPlayer {
  bool dead = false;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    if (dead) throw StateError('nothing loads');
    return await super.setAudioSources(
      sources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
    );
  }
}

class _DeadPlayer extends ControllableAudioPlayer with _Dies {}

class _DeadKeepingPlayer extends _KeepingPlayer with _Dies {}

/// Holds the first read of the saved queue's [holdFor]: its `items` or its
/// `entries`.
class _HeldQueueDao extends PlayQueueDao {
  new(super.attachedDatabase);

  String? holdFor;
  final entered = Completer<void>();
  final release = Completer<void>();

  Future<void> _hold(String read) async {
    if (holdFor != read) return;
    holdFor = null;
    entered.complete();
    await release.future;
  }

  @override
  Future<List<SongsTableData>> getQueueItems() async {
    await _hold('items');
    return await super.getQueueItems();
  }

  @override
  Future<List<({SongsTableData song, int? originalOrder})>>
  getQueueEntries() async {
    await _hold('entries');
    return await super.getQueueEntries();
  }
}

/// Start-up cache maintenance that takes until [until].
class _SlowMaintenance extends RollingCacheManager {
  new(CacheDao dao, this.until) : super(cacheDao: dao);
  final Future<void> until;

  @override
  Future<void> pruneMissingFiles() async {
    await until;
    await super.pruneMissingFiles();
  }
}

class _SaveDao extends PlayQueueDao {
  new(super.attachedDatabase);

  /// Song saves made, and how many of the next ones fail.
  int calls = 0;
  int failures = 0;

  /// Holds the next song save.
  Completer<void>? holdSave;

  /// Holds the clears of the saved queue, as a locked database would.
  Completer<void>? holdClear;

  @override
  Future<void> clearQueue() async {
    await holdClear?.future;
    await super.clearQueue();
  }

  @override
  Future<bool> saveQueue({
    int? currentIndex,
    required List<String> songIds,
    ShuffleMode shuffleMode = ShuffleMode.off,
    RepeatMode repeatMode = RepeatMode.off,
    int positionMs = 0,
    List<int>? originalOrder,
  }) async {
    calls++;
    if (holdSave case final held?) {
      holdSave = null;
      await held.future;
    }
    if (failures > 0) {
      failures--;
      throw StateError('database is locked');
    }
    return await super.saveQueue(
      currentIndex: currentIndex,
      songIds: songIds,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: positionMs,
      originalOrder: originalOrder,
    );
  }
}

class _FailingRowsDao extends LibraryDao {
  new(super.attachedDatabase);

  bool failSong = false;
  bool failRows = false;
  int reads = 0;

  /// Holds the next row read.
  Completer<void>? gate;
  Completer<void>? entered;

  @override
  Future<SongsTableData?> getSongById(String id) {
    if (failSong) throw StateError('read failed');
    return super.getSongById(id);
  }

  @override
  Future<List<SongsTableData>> getSongsByIds(
    Iterable<String> songIds, {
    bool includeLocalOnly = true,
  }) async {
    reads++;
    if (failRows) throw StateError('read failed');
    if (gate case final held?) {
      gate = null;
      entered?.complete();
      await held.future;
    }
    return await super.getSongsByIds(
      songIds,
      includeLocalOnly: includeLocalOnly,
    );
  }
}
