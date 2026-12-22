import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart'
    show SessionTransition, sessionTransitionProvider;
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart';
import 'package:navis/src/features/player/data/waveform/waveform_store.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../../helpers/now_playing_harness.dart';

WaveformPeaks _peaks([int count = 30]) => WaveformPeaks(
  rms: Uint8List.fromList(List.filled(count, 7)),
  peak: Uint8List.fromList(List.filled(count, 9)),
  durationMs: count * 100,
);

PlaybackSnapshot _snap({
  String? id = 's1',
  bool playing = true,
  Duration? seek,
  bool radio = false,
  Duration duration = const Duration(seconds: 3),
}) => PlaybackSnapshot(
  queueSongIds: id == null ? const [] : [id],
  currentSongId: id,
  currentIndex: id == null ? null : 0,
  playing: playing,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: duration,
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
  pendingSeekPosition: seek,
  radioStation: radio
      ? const RadioStationMetadata(
          stationId: 'r',
          stationName: 'R',
          streamUrl: 'http://x',
        )
      : null,
);

final _perf = NotifierProvider<_Flag, bool>(_Flag.new);
final _cast = NotifierProvider<_Flag, bool>(_Flag.new);
final _net = NotifierProvider<_Net, NetworkType>(_Net.new);

class _Flag extends Notifier<bool> {
  @override
  bool build() => false;
}

class _Net extends Notifier<NetworkType> {
  @override
  NetworkType build() => NetworkType.wifi;
}

/// A store whose read finishes only when [release] completes.
class _SlowStore extends WaveformStore {
  _SlowStore(this.release, {required super.readApplicationSupportDirectory});

  final Completer<void> release;
  var reading = false;

  @override
  Future<WaveformPeaks?> read(WaveformKey key) async {
    reading = true;
    await release.future;
    return super.read(key);
  }
}

/// A store whose write finishes only when [release] completes.
class _SlowWriteStore extends WaveformStore {
  _SlowWriteStore(
    this.release, {
    required super.readApplicationSupportDirectory,
  });

  final Completer<void> release;
  var writing = false;

  @override
  Future<bool> write(WaveformKey key, WaveformPeaks peaks) async {
    writing = true;
    await release.future;
    return super.write(key, peaks);
  }
}

/// A store whose read throws something other than a FileSystemException.
class _ThrowingReadStore extends WaveformStore {
  _ThrowingReadStore({required super.readApplicationSupportDirectory});

  @override
  Future<WaveformPeaks?> read(WaveformKey key) async =>
      throw StateError('no support directory');
}

const _config = ServerConfigModel(
  url: 'https://x.test',
  username: 'u',
  password: 'p',
  apiVersion: '1.16.1',
);

final _cfg = NotifierProvider<_Cfg, AsyncValue<ServerConfigModel?>>(_Cfg.new);

class _Cfg extends Notifier<AsyncValue<ServerConfigModel?>> {
  @override
  AsyncValue<ServerConfigModel?> build() => const AsyncData(_config);
}

/// Bound to this test's directory: a write still in flight when the test ends
/// must not land in the next one's.
Future<Directory> Function() _fixed(Directory dir) =>
    () async => dir;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;
  late WaveformStore store;
  late int decodes;
  late List<Completer<void>> cancels;
  late Completer<WaveformPeaks?>? gate;
  late WaveformPeaks? result;
  late ProviderContainer c;
  late NavisDatabase db;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    support = Directory.systemTemp.createTempSync('navis_wfp_');
    store = WaveformStore(readApplicationSupportDirectory: _fixed(support));
    decodes = 0;
    cancels = [];
    gate = null;
    result = _peaks();
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    support.deleteSync(recursive: true);
  });

  Future<void> settle([int ms = 50]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
  }

  /// Waits on the condition, never on how long a loaded runner takes.
  Future<void> until(bool Function() done) async {
    final stop = DateTime.now().add(const Duration(seconds: 5));
    while (!done()) {
      if (DateTime.now().isAfter(stop)) fail('timed out in until');
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  Future<void> row(
    String id, {
    DownloadStatus status = DownloadStatus.complete,
    int size = 100,
  }) => db.cacheDao.upsertRollingCachedTrack(
    CachedTracksTableCompanion.insert(
      songId: id,
      filePath: '/x/$id',
      fileSize: size,
      format: 'mp3',
      lastAccessedAt: DateTime(2026),
      cacheType: CacheType.rolling,
      downloadStatus: status,
    ),
  );

  /// [appWiring]: nothing but the app shell's own listener (the sweep provider
  /// `AppShell` listens to) keeps the controller alive, as in the real app.
  ProviderContainer build({String mode = 'always', bool appWiring = false}) {
    final container = createNowPlayingContainer(
      plainSeekLine: false,
      overrides: [
        waveformStoreProvider.overrideWithValue(store),
        waveformStartDelayProvider.overrideWithValue(
          const Duration(milliseconds: 300),
        ),
        waveformDecoderProvider.overrideWithValue(({
          required input,
          required duration,
          required cancel,
        }) async {
          decodes++;
          final done = Completer<void>();
          cancels.add(done);
          unawaited(cancel.then((_) => done.complete()));
          final g = gate;
          if (g != null) {
            return Future.any<WaveformPeaks?>([
              g.future,
              cancel.then((_) => null),
            ]);
          }
          return result;
        }),
        performanceModeActiveProvider.overrideWith((ref) => ref.watch(_perf)),
        castActiveProvider.overrideWith((ref) => ref.watch(_cast)),
        networkTypeProvider.overrideWith((ref) => ref.watch(_net)),
        nativeNetworkMeteredProvider.overrideWith((ref) async => false),
        serverConfigStateProvider.overrideWith((ref) => ref.watch(_cfg)),
      ],
    );
    db = container.read(navisDatabaseProvider);
    if (appWiring) {
      container.listen(waveformSweepProvider, (_, _) {});
    } else {
      container.listen(currentWaveformProvider, (_, _) {});
      container.listen(waveformGateProvider, (_, _) {});
    }
    container.listen(appSettingsProvider, (_, _) {});
    unawaited(db.appSettingsDao.updateWaveformSeekBar(mode));
    return container;
  }

  WaveformStatus status() => c.read(currentWaveformProvider).status;
  WaveformGate gateNow() => c.read(waveformGateProvider);
  void play(PlaybackSnapshot s) => emitNowPlayingPlayback(c, s);

  const key = WaveformKey(songId: 's1', fileSize: 100, format: 'mp3');

  group('gate truth table', () {
    Future<WaveformGate> gateFor({
      String mode = 'always',
      NetworkType net = NetworkType.wifi,
      bool perf = false,
      bool radio = false,
      Duration duration = const Duration(seconds: 3),
    }) async {
      c = build(mode: mode);
      c.read(_net.notifier).state = net;
      c.read(_perf.notifier).state = perf;
      play(_snap(radio: radio, duration: duration));
      await settle();
      return gateNow();
    }

    test('always: shown and decodable off Wi-Fi', () async {
      final g = await gateFor(net: NetworkType.cellular);
      expect(g.showWaveform, isTrue);
      expect(g.decodeAllowed, isTrue);
    });

    test('a legacy wifi row reads as on, whatever the network', () async {
      final g = await gateFor(mode: 'wifi', net: NetworkType.offline);
      expect(g.showWaveform, isTrue);
      expect(g.decodeAllowed, isTrue);
    });

    test('off, Performance Mode, radio, zero duration: never', () async {
      expect((await gateFor(mode: 'off')).showWaveform, isFalse);
      c.dispose();
      expect((await gateFor(perf: true)).showWaveform, isFalse);
      c.dispose();
      expect((await gateFor(radio: true)).showWaveform, isFalse);
      c.dispose();
      expect((await gateFor(duration: Duration.zero)).showWaveform, isFalse);
    });

    test('casting: shown but decode not allowed', () async {
      c = build();
      c.read(_cast.notifier).state = true;
      play(_snap());
      await settle();
      expect(gateNow().decodeAllowed, isFalse);
    });

    test('iOS is not supported until the iOS engine lands', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final g = await gateFor();
      expect(g.showWaveform, isFalse);
      expect(g.decodeAllowed, isFalse);
    });
  });

  group('controller', () {
    test('store hit gives ready peaks and no decode', () async {
      c = build();
      await store.write(key, _peaks());
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.ready);
      expect(status(), WaveformStatus.ready);
      expect(c.read(currentWaveformProvider).peaks?.count, 30);
      await settle(500);
      expect(decodes, 0);
    });

    test('stored peaks never decode, even if the situation changes '
        'while the read is pending', () async {
      final release = Completer<void>();
      final slow = _SlowStore(
        release,
        readApplicationSupportDirectory: _fixed(support),
      );
      store = slow;
      c = build();
      await store.write(key, _peaks());
      await row('s1');
      play(_snap());
      await until(() => slow.reading);
      play(_snap(playing: false));
      await settle();
      play(_snap());
      // Longer than the start delay: a decode would begin here.
      await settle(500);
      release.complete();
      await until(() => status() == WaveformStatus.ready);
      expect(decodes, 0);
      expect(status(), WaveformStatus.ready);
    });

    test('a read that throws is a miss: the song still decodes', () async {
      store = _ThrowingReadStore(
        readApplicationSupportDirectory: _fixed(support),
      );
      c = build();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.ready);
      expect(decodes, 1);
      expect(status(), WaveformStatus.ready);
    });

    test('a pause during the store write re-reads the file, no second '
        'decode', () async {
      final release = Completer<void>();
      final slow = _SlowWriteStore(
        release,
        readApplicationSupportDirectory: _fixed(support),
      );
      store = slow;
      c = build();
      await row('s1');
      play(_snap());
      await until(() => slow.writing);
      expect(decodes, 1);
      play(_snap(playing: false));
      await until(() => status() == WaveformStatus.none);
      release.complete();
      await until(() => status() == WaveformStatus.ready);
      expect(decodes, 1);
      expect(status(), WaveformStatus.ready);
    });

    test('sign-out mid-decode stops the job and nothing is written', () async {
      c = build(appWiring: true);
      gate = Completer();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.decoding);
      expect(status(), WaveformStatus.decoding);
      c.read(_cfg.notifier).state = const AsyncData(null);
      await until(() => cancels.single.isCompleted);
      gate!.complete(_peaks());
      await settle(200);
      expect(await store.exists(key), isFalse);
      expect(status(), WaveformStatus.none);
    });

    test('a wipe sign-out cancels the job before the config clears, nothing '
        'is written', () async {
      c = build(appWiring: true);
      gate = Completer();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.decoding);
      expect(status(), WaveformStatus.decoding);
      // Wipe order: transition, peaks deleted, decode ends, then the config
      // clears (the row watch alone must not be what stops the job).
      c
          .read(sessionTransitionProvider.notifier)
          .setTransition(SessionTransition.clearingData);
      await store.deleteAll();
      await until(() => cancels.single.isCompleted);
      gate!.complete(_peaks());
      await settle(200);
      c.read(_cfg.notifier).state = const AsyncData(null);
      await settle(100);
      expect(await store.exists(key), isFalse);
    });

    test('no job before the start delay of playing', () async {
      c = build();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.waiting);
      expect(decodes, 0);
      await until(() => status() == WaveformStatus.ready);
      expect(decodes, 1);
      expect(status(), WaveformStatus.ready);
      expect(await store.exists(key), isTrue, reason: 'written via the store');
    });

    test('paused or a pending seek never starts the timer', () async {
      c = build();
      await row('s1');
      play(_snap(playing: false));
      await settle(500);
      expect(decodes, 0);
      play(_snap(seek: const Duration(seconds: 1)));
      await settle(500);
      expect(decodes, 0);
      play(_snap());
      await until(() => status() == WaveformStatus.ready);
      expect(decodes, 1);
    });

    test('song change cancels the job and drops peaks', () async {
      c = build();
      gate = Completer();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.decoding);
      expect(status(), WaveformStatus.decoding);
      play(_snap(id: 's2'));
      await until(() => cancels.single.isCompleted);
      expect(status(), isNot(WaveformStatus.decoding));
      expect(c.read(currentWaveformProvider).peaks, isNull);
      expect(await store.exists(key), isFalse, reason: 'nothing written');
    });

    test('a rolling row completing mid-song starts a job', () async {
      c = build();
      await row('s1', status: DownloadStatus.downloading);
      play(_snap());
      await settle(500);
      expect(decodes, 0);
      await row('s1');
      await until(() => status() == WaveformStatus.ready);
      expect(decodes, 1);
      expect(status(), WaveformStatus.ready);
    });

    test('missing row: no job', () async {
      c = build();
      play(_snap());
      await settle(500);
      expect(decodes, 0);
      expect(status(), WaveformStatus.none);
    });

    test('failure is not retried this session and does not write', () async {
      result = null;
      c = build();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.failed);
      expect(status(), WaveformStatus.failed);
      expect(decodes, 1);
      play(_snap(playing: false));
      await settle();
      play(_snap());
      await settle(600);
      expect(decodes, 1);
      expect(status(), WaveformStatus.failed);
      expect(await store.exists(key), isFalse);
    });

    test('cancel does not mark the key failed', () async {
      c = build();
      gate = Completer();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.decoding);
      expect(status(), WaveformStatus.decoding);
      c.read(_perf.notifier).state = true;
      await until(() => cancels.single.isCompleted);
      expect(status(), WaveformStatus.none);
      gate = null;
      c.read(_perf.notifier).state = false;
      await until(() => status() == WaveformStatus.ready);
      expect(decodes, 2, reason: 'the key was not marked failed');
      expect(status(), WaveformStatus.ready);
    });

    test('casting cancels and blocks decoding', () async {
      c = build();
      gate = Completer();
      await row('s1');
      c.read(_cast.notifier).state = true;
      play(_snap());
      await settle(600);
      expect(decodes, 0);
      gate = null;
    });

    test('app background cancels on mobile', () async {
      c = build();
      gate = Completer();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.decoding);
      expect(status(), WaveformStatus.decoding);
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await until(() => cancels.single.isCompleted);
      expect(status(), isNot(WaveformStatus.failed));
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    test('desktop does not cancel on background', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      c = build();
      gate = Completer();
      await row('s1');
      play(_snap());
      await until(() => status() == WaveformStatus.decoding);
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settle();
      expect(status(), WaveformStatus.decoding);
      expect(cancels.single.isCompleted, isFalse);
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    test(
      'runs with only the app-level listener (no seek bar on screen)',
      () async {
        c = build(appWiring: true);
        await row('s1', status: DownloadStatus.downloading);
        play(_snap());
        await settle(100);
        await row('s1');
        await until(() => status() == WaveformStatus.waiting);
        await until(() => status() == WaveformStatus.ready);
        expect(decodes, 1);
        expect(status(), WaveformStatus.ready);
      },
    );

    test(
      'diagnostics report the gate inputs beside effective and state',
      () async {
        c = build();
        await row('s1');
        play(_snap());
        await until(() => status() == WaveformStatus.ready);
        expect(c.read(waveformDiagnosticsProvider), {
          'effective': true,
          'state': 'ready',
          'eligible': true,
          'casting': false,
          'decodeAllowed': true,
          'songId': 's1',
          'downloadStatus': 'complete',
          'backfill': {'running': false, 'done': 0, 'pending': 0},
        });
      },
    );
  });
}
