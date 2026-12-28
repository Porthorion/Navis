import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';

import '../../../../helpers/test_database.dart';
import 'navis_audio_handler_navigation_harness.dart';

const _station = 'radio:fixture';

class _Connectivity extends ConnectivityPlatform {
  final changes = StreamController<List<ConnectivityResult>>.broadcast();
  List<ConnectivityResult> answer = [ConnectivityResult.wifi];

  void set(ConnectivityResult result) {
    answer = [result];
    changes.add([result]);
  }

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [...answer];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => changes.stream;
}

/// Records when each load starts, and reports a refused load on the event
/// stream as well as by throwing, as a real player may.
class _Player extends ControllableAudioPlayer {
  final clock = Stopwatch()..start();
  final loadsAt = <Duration>[];
  Duration refusalTime = Duration.zero;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    if (sources.isNotEmpty) {
      loadsAt.add(clock.elapsed);
      if (failLoadSongId != null) {
        if (refusalTime > Duration.zero) {
          await Future<void>.delayed(refusalTime);
        }
        playbackEvents.addError(PlayerException(0, 'refused', null));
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

  void drop() {
    state = ProcessingState.idle;
    isPlaying = false;
    playbackEvents.addError(PlayerException(0, 'net', null));
  }
}

Future<void> _wait(int milliseconds) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AudioServicePlatform.instance = NoOpAudioService();

  late _Connectivity network;
  late bool serverUp;
  late int pings;

  setUp(() {
    serverUp = true;
    pings = 0;
    ConnectivityPlatform.instance = network = _Connectivity();
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  Future<(NavisAudioHandler, _Player, ProviderContainer)> make({
    bool songs = false,
    NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
  }) async {
    final appDatabase = createTestDatabase();
    final container = ProviderContainer(
      retry: navisProviderRetry,
      overrides: withTestDatabase(
        appDatabase,
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                id: 1,
                url: 'https://fixture.invalid',
                username: 'fixture',
                password: 'synthetic',
                apiVersion: '1.16.1',
              ),
            ),
          ),
          pingServerProvider.overrideWithValue(() async {
            pings++;
            await _wait(40);
            if (!serverUp) throw const SocketException('no route');
            return 'fixture';
          }),
        ],
      ),
    );
    final wiring = Provider<Stream<bool>>(watchRecoveredNetwork);
    final recovered = container.listen(wiring, (_, _) {}).read();
    final directory = await Directory.systemTemp.createTemp('navis-recover-');
    final player = _Player();
    final (handler, _, database) = await createHandler(
      directory,
      songs ? 1 : 3,
      initialPlayer: player,
      sidecarStreams: songs,
      timeouts: timeouts,
      readCanStream: container.read(canStreamProvider),
      reconcileNetwork: () => container.read(networkReconciliationProvider)(),
      checkDeviceConnected: () =>
          container.read(deviceConnectionCheckProvider)(),
      recoveredNetwork: recovered,
    );
    addTearDown(() async {
      await handler.disposeHandler();
      container.dispose();
      await database.close();
      await appDatabase.close();
      await directory.delete(recursive: true);
    });
    await _wait(300);
    return (handler, player, container);
  }

  Future<void> start(NavisAudioHandler handler) => handler.playRadioStream(
    stationId: 'fixture',
    stationName: 'Fixture',
    streamUrl: 'https://radio.example.invalid/live',
  );

  /// Starts the station, then has it refuse every load.
  Future<int> refuse(NavisAudioHandler handler, _Player player) async {
    await start(handler);
    await _wait(100);
    final loads = player.loadsAt.length;
    player
      ..failLoadSongId = _station
      ..drop();
    return loads;
  }

  test('a refused station is retried with the backoff pauses', () async {
    final (handler, player, _) = await make();
    await _wait(500);
    final resting = pings;
    await _wait(1000);
    final atRest = pings - resting;
    final before = pings;
    final loads = await refuse(handler, player);
    await _wait(12000);
    final attempts = player.loadsAt.length - loads;
    debugPrint(
      'RADIO attempts=$attempts pings=${pings - before} rest/s=$atRest',
    );
    // At once, then after 3 and 6 seconds.
    expect(attempts, lessThanOrEqualTo(3));
    expect(pings - before, lessThanOrEqualTo(attempts + 1));
  });

  test('a song whose stream keeps failing is not reloaded in a loop', () async {
    final (handler, player, _) = await make(songs: true);
    await handler.replaceQueue(['song-0'], expandMatchFlows: false);
    await _wait(300);
    final loads = player.loadsAt.length;
    final before = pings;
    player
      ..failLoadSongId = 'song-0'
      ..drop();
    await _wait(12000);
    debugPrint(
      'SONG attempts=${player.loadsAt.length - loads} pings=${pings - before}',
    );
    expect(player.loadsAt.length - loads, lessThanOrEqualTo(3));
  });

  test('the returning station is reconnected by the timer', () async {
    final (handler, player, _) = await make();
    final loads = await refuse(handler, player);
    await _wait(1000);
    player.failLoadSongId = null;
    await _wait(3000);
    expect(player.loadsAt.length - loads, 2);
    expect(player.playing, isTrue);
  });

  test('a device reconnect retries an old enough station at once', () async {
    final (handler, player, _) = await make();
    final loads = await refuse(handler, player);
    // Attempts at 0, 3 and 9 s; the next one is due at 21 s.
    await _wait(14000);
    player.failLoadSongId = null;
    network.set(ConnectivityResult.none);
    await _wait(100);
    network.set(ConnectivityResult.wifi);
    await _wait(500);
    expect(player.loadsAt.length - loads, 4);
    expect(player.playing, isTrue);
  });

  test('a switch from Wi-Fi to mobile retries the station at once', () async {
    final (handler, player, _) = await make();
    final loads = await refuse(handler, player);
    // As above, but the device never reads offline in between.
    await _wait(14000);
    player.failLoadSongId = null;
    network.set(ConnectivityResult.mobile);
    await _wait(500);
    expect(player.loadsAt.length - loads, 4);
    expect(player.playing, isTrue);
  });

  test('a flapping device leaves a pause after a slow failure', () async {
    final (handler, player, _) = await make();
    player.refusalTime = const Duration(seconds: 4);
    final loads = await refuse(handler, player);
    for (var i = 0; i < 20; i++) {
      network.set(ConnectivityResult.none);
      await _wait(100);
      network.set(ConnectivityResult.wifi);
      await _wait(200);
    }
    await _wait(4000);
    final times = player.loadsAt.sublist(loads);
    expect(times.length, greaterThan(1));
    // Four seconds of failing, then a pause.
    expect(times[1] - times[0], greaterThan(const Duration(seconds: 6)));
  });

  test('a reconnect during a slow attempt keeps the pause after it', () async {
    final (handler, player, _) = await make();
    player.refusalTime = const Duration(seconds: 4);
    final loads = await refuse(handler, player);
    await _wait(1200);
    network.set(ConnectivityResult.mobile);
    await _wait(7000);
    final times = player.loadsAt.sublist(loads);
    expect(times, hasLength(2));
    // Four seconds of failing, then a pause.
    expect(times[1] - times[0], greaterThan(const Duration(seconds: 6)));
  });

  test(
    'a device reconnect right after an attempt restarts the pauses',
    () async {
      final (handler, player, _) = await make();
      final loads = await refuse(handler, player);
      // The attempt at 9 s is 1 s old and the next one is due at 21 s.
      await _wait(10000);
      player.failLoadSongId = null;
      network.set(ConnectivityResult.none);
      await _wait(100);
      network.set(ConnectivityResult.wifi);
      await _wait(500);
      expect(player.loadsAt.length - loads, 3, reason: 'not at once');
      await _wait(3500);
      expect(player.loadsAt.length - loads, 4, reason: 'first backoff step');
      expect(player.playing, isTrue);
    },
  );

  test('a flapping device cannot restart the station without pause', () async {
    final (handler, player, _) = await make();
    final loads = await refuse(handler, player);
    // Flaps span the retry timer due at 3 s and the attempt it starts.
    for (var i = 0; i < 24; i++) {
      network.set(ConnectivityResult.none);
      await _wait(100);
      network.set(ConnectivityResult.wifi);
      await _wait(200);
    }
    await _wait(3500);
    final times = player.loadsAt.sublist(loads);
    debugPrint('FLAP $times');
    expect(times.length, greaterThan(1));
    for (var i = 1; i < times.length; i++) {
      expect(
        times[i] - times[i - 1],
        greaterThan(const Duration(milliseconds: 2500)),
      );
    }
  });

  test(
    'a reconnect just before the retry timer is not followed by it',
    () async {
      final (handler, player, _) = await make();
      final loads = await refuse(handler, player);
      // Attempt at 9 s; the next one is due at 21 s.
      await _wait(19000);
      network.set(ConnectivityResult.none);
      await _wait(100);
      network.set(ConnectivityResult.wifi);
      await _wait(3000);
      final times = player.loadsAt.sublist(loads);
      expect(times.length, greaterThanOrEqualTo(4));
      for (var i = 1; i < times.length; i++) {
        expect(
          times[i] - times[i - 1],
          greaterThan(const Duration(milliseconds: 2500)),
        );
      }
    },
  );

  for (final command in ['pause', 'stop']) {
    test('$command while waiting keeps the station quiet until Play', () async {
      final (handler, player, _) = await make();
      final loads = await refuse(handler, player);
      await _wait(500);
      await (command == 'pause' ? handler.pause() : handler.stop());
      player.failLoadSongId = null;
      serverUp = false;
      network.set(ConnectivityResult.none);
      await _wait(100);
      network.set(ConnectivityResult.wifi);
      serverUp = true;
      await _wait(4000);
      expect(player.loadsAt.length - loads, 1);
      await handler.play();
      await _wait(500);
      expect(player.loadsAt.length - loads, 2);
      expect(player.playing, isTrue);
    });
  }

  test('after the recovery limit only the person starts it again', () async {
    final (handler, player, _) = await make(
      timeouts: const NavisPlaybackTimeouts(
        radioRecovery: Duration(seconds: 5),
      ),
    );
    var notices = 0;
    final sub = handler.radioStreamErrorStream.listen((_) => notices++);
    addTearDown(sub.cancel);
    final loads = await refuse(handler, player);
    await _wait(6500);
    debugPrint(
      'LIMIT attempts=${player.loadsAt.length - loads} notices=$notices '
      'radio=${handler.snapshot.isRadioMode} '
      'queue=${handler.queue.value.map((i) => i.id).toList()} '
      'playing=${player.playing}',
    );
    expect(notices, 1);
    expect(handler.snapshot.isRadioMode, isFalse);
    player.failLoadSongId = null;
    final stopped = player.loadsAt.length;
    network.set(ConnectivityResult.none);
    await _wait(100);
    network.set(ConnectivityResult.wifi);
    await _wait(3500);
    expect(player.loadsAt.length, stopped);
    expect(player.playing, isFalse);
    await start(handler);
    await _wait(100);
    expect(player.loadsAt.length, stopped + 1);
    expect(player.playing, isTrue);
  });

  test('the server answering wakes a waiting song at once', () async {
    final (handler, player, container) = await make(songs: true);
    await handler.replaceQueue(['song-0'], expandMatchFlows: false);
    await _wait(300);
    serverUp = false;
    final loads = player.loadsAt.length;
    player.drop();
    // The retry timer fired at 3 s and is next due at 9 s.
    await _wait(4000);
    expect(player.loadsAt.length, loads);
    serverUp = true;
    await container
        .read(serverReachabilityControllerProvider.notifier)
        .retryNow();
    await _wait(500);
    expect(player.loadsAt.length, loads + 1);
    expect(handler.snapshot.currentSongId, 'song-0');
  });
}
