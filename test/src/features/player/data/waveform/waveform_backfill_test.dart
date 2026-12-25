import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart'
    show SessionTransition, sessionTransitionProvider;
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart';
import 'package:navis/src/features/player/data/waveform/waveform_store.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../../helpers/test_database.dart';

WaveformPeaks _peaks() => WaveformPeaks(
  rms: Uint8List.fromList(List.filled(30, 7)),
  peak: Uint8List.fromList(List.filled(30, 9)),
  durationMs: 3000,
);

class _Flag extends Notifier<bool> {
  @override
  bool build() => false;
}

final _perf = NotifierProvider<_Flag, bool>(_Flag.new);
final _cast = NotifierProvider<_Flag, bool>(_Flag.new);

class _Upgrade extends Notifier<bool?> {
  @override
  bool? build() => false;
}

final _upgrade = NotifierProvider<_Upgrade, bool?>(_Upgrade.new);

const _config = ServerConfigModel(
  url: 'https://x.test',
  username: 'u',
  password: 'p',
  apiVersion: '1.16.1',
);

class _Cfg extends Notifier<AsyncValue<ServerConfigModel?>> {
  @override
  AsyncValue<ServerConfigModel?> build() => const AsyncData(_config);
}

final _cfg = NotifierProvider<_Cfg, AsyncValue<ServerConfigModel?>>(_Cfg.new);

/// The Now Playing controller, driven by hand.
class _Controller extends CurrentWaveform {
  @override
  WaveformState build() => const WaveformState(WaveformStatus.none);

  void put(WaveformStatus status) => state = WaveformState(status);
}

/// A store that counts [exists] calls, can hold one of them, and can fail
/// its writes.
class _SpyStore extends WaveformStore {
  _SpyStore({required super.readApplicationSupportDirectory});

  var existsCalls = 0;
  var writeCalls = 0;
  var failWrites = false;
  int? holdCall;
  final release = Completer<void>();

  @override
  Future<bool> exists(WaveformKey key) async {
    if (++existsCalls == holdCall) await release.future;
    return super.exists(key);
  }

  @override
  Future<bool> write(WaveformKey key, WaveformPeaks peaks) async {
    writeCalls++;
    return !failWrites && await super.write(key, peaks);
  }
}

/// Bound to this test's directory: a write still in flight when the test ends
/// must not land in the next one's.
Future<Directory> Function() _fixed(Directory dir) =>
    () async => dir;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;
  late WaveformStore store;
  late ProviderContainer c;
  late NavisDatabase db;
  late List<String> decoded;
  late List<Completer<void>> cancelled;
  late Map<String, Completer<WaveformPeaks?>> held;
  var concurrent = 0;
  var maxConcurrent = 0;
  late Set<String> failing;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    support = Directory.systemTemp.createTempSync('navis_wfb_');
    store = WaveformStore(readApplicationSupportDirectory: _fixed(support));
    decoded = [];
    cancelled = [];
    held = {};
    failing = {};
    concurrent = 0;
    maxConcurrent = 0;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    support.deleteSync(recursive: true);
  });

  Future<void> until(bool Function() done, {String? what}) async {
    final stop = DateTime.now().add(const Duration(seconds: 5));
    while (!done()) {
      if (DateTime.now().isAfter(stop)) fail('timed out: ${what ?? 'until'}');
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// Lets the event loop (drift included) go quiet for a moment.
  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 40));

  ProviderContainer build({String mode = 'wifi'}) {
    c = ProviderContainer(
      overrides: withTestDatabase(
        db = createTestDatabase(),
        overrides: [
          waveformStoreProvider.overrideWithValue(store),
          waveformBackfillGapProvider.overrideWithValue(Duration.zero),
          waveformBackfillDebounceProvider.overrideWithValue(Duration.zero),
          currentWaveformProvider.overrideWith(_Controller.new),
          performanceModeActiveProvider.overrideWith((ref) => ref.watch(_perf)),
          castActiveProvider.overrideWith((ref) => ref.watch(_cast)),
          cacheSystemUpgradeRequiredProvider.overrideWith(
            (ref) => ref.watch(_upgrade),
          ),
          networkTypeProvider.overrideWithValue(NetworkType.cellular),
          serverConfigStateProvider.overrideWith((ref) => ref.watch(_cfg)),
          waveformDecoderProvider.overrideWithValue(({
            required input,
            required duration,
            required cancel,
          }) async {
            decoded.add(input);
            concurrent++;
            if (concurrent > maxConcurrent) maxConcurrent = concurrent;
            final done = Completer<void>();
            cancelled.add(done);
            unawaited(cancel.then((_) => done.complete()));
            try {
              if (failing.contains(input)) return null;
              final hold = held[input];
              if (hold == null) return _peaks();
              return await Future.any<WaveformPeaks?>([
                hold.future,
                cancel.then((_) => null),
              ]);
            } finally {
              concurrent--;
            }
          }),
        ],
      ),
    );
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    c.listen(appSettingsProvider, (_, _) {});
    c.listen(currentWaveformProvider, (_, _) {});
    unawaited(db.appSettingsDao.updateWaveformSeekBar(mode));
    return c;
  }

  Future<void> download(
    String id, {
    CacheType type = CacheType.permanent,
    DownloadStatus status = DownloadStatus.complete,
    int? duration = 180,
  }) async {
    await db
        .into(db.songsTable)
        .insertOnConflictUpdate(
          SongsTableCompanion.insert(
            id: id,
            title: id,
            duration: Value(duration),
          ),
        );
    await db.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: id,
        filePath: '/x/$id.mp3',
        fileSize: 100,
        format: 'mp3',
        lastAccessedAt: DateTime(2026),
        cacheType: type,
        downloadStatus: status,
      ),
    );
  }

  WaveformKey key(String id) =>
      WaveformKey(songId: id, fileSize: 100, format: 'mp3');
  void start() => c.listen(waveformBackfillProvider, (_, _) {});
  _Controller controller() =>
      c.read(currentWaveformProvider.notifier) as _Controller;

  test('decodes each download without peaks once, one at a time', () async {
    build();
    await download('a');
    await download('b');
    await download('has');
    await store.write(key('has'), _peaks());
    await download('roll', type: CacheType.rolling);
    await download('part', status: DownloadStatus.downloading);
    start();
    await until(() => decoded.length == 2, what: 'two decodes');
    // A decode is listed before its peaks are written: wait for the pass end.
    await until(() => !c.read(waveformBackfillProvider).running);
    await quiet();
    expect(decoded.toSet(), {'/x/a.mp3', '/x/b.mp3'});
    expect(decoded, hasLength(2));
    expect(maxConcurrent, 1);
    expect(await store.exists(key('a')), isTrue);
    expect(await store.exists(key('b')), isTrue);
    expect(await store.exists(key('roll')), isFalse);
  });

  group('allowed', () {
    test('wifi mode runs on cellular', () async {
      build();
      await download('a');
      start();
      await until(() => decoded.length == 1);
    });

    for (final blocker in <String>['off', 'perf', 'cast', 'upgrade', 'out']) {
      test('$blocker blocks, lifting it starts', () async {
        build(mode: blocker == 'off' ? 'off' : 'wifi');
        await download('a');
        switch (blocker) {
          case 'perf':
            c.read(_perf.notifier).state = true;
          case 'cast':
            c.read(_cast.notifier).state = true;
          case 'upgrade':
            c.read(_upgrade.notifier).state = true;
          case 'out':
            c.read(_cfg.notifier).state = const AsyncData(null);
        }
        await quiet();
        start();
        await quiet();
        expect(decoded, isEmpty);
        switch (blocker) {
          case 'off':
            await db.appSettingsDao.updateWaveformSeekBar('always');
          case 'perf':
            c.read(_perf.notifier).state = false;
          case 'cast':
            c.read(_cast.notifier).state = false;
          case 'upgrade':
            c.read(_upgrade.notifier).state = false;
          case 'out':
            c.read(_cfg.notifier).state = const AsyncData(_config);
        }
        await until(() => decoded.length == 1, what: 'resumed');
      });
    }
  });

  group('controller priority', () {
    test('waits while the controller waits or decodes', () async {
      build();
      await download('a');
      controller().put(WaveformStatus.waiting);
      start();
      await quiet();
      controller().put(WaveformStatus.decoding);
      await quiet();
      expect(decoded, isEmpty);
      controller().put(WaveformStatus.ready);
      await until(() => decoded.length == 1, what: 'after idle');
    });

    test('a controller decode cancels the backfill decode, retried', () async {
      build();
      await download('a');
      held['/x/a.mp3'] = Completer();
      start();
      await until(() => decoded.length == 1);
      controller().put(WaveformStatus.decoding);
      await cancelled.first.future;
      await quiet();
      expect(await store.exists(key('a')), isFalse);
      held.clear();
      controller().put(WaveformStatus.ready);
      await until(() => decoded.length == 2, what: 'retry');
      await until(() => cancelled.length == 2);
      await until(() => !c.read(waveformBackfillProvider).running);
      expect(await store.exists(key('a')), isTrue);
    });
  });

  group('cancel and failure', () {
    test('iOS in the background stops the decode without failing the song, '
        'and it resumes on return', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      // The engine's own order: AppLifecycleListener asserts on a jump.
      void lifecycle(List<AppLifecycleState> states) =>
          states.forEach(binding.handleAppLifecycleStateChanged);
      const back = [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ];
      try {
        build();
        await download('a');
        held['/x/a.mp3'] = Completer();
        start();
        await until(() => decoded.length == 1);
        lifecycle(const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]);
        await cancelled.first.future;
        await quiet();
        expect(decoded, hasLength(1), reason: 'nothing starts while away');
        held.clear();
        lifecycle(back);
        await until(() => decoded.length == 2, what: 'not marked failed');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('a blocker mid decode cancels without failing the song', () async {
      build();
      await download('a');
      held['/x/a.mp3'] = Completer();
      start();
      await until(() => decoded.length == 1);
      c.read(_perf.notifier).state = true;
      await cancelled.first.future;
      await quiet();
      held.clear();
      c.read(_perf.notifier).state = false;
      await until(() => decoded.length == 2, what: 'not marked failed');
    });

    test('a failed decode is skipped for the session', () async {
      build();
      await download('a');
      failing.add('/x/a.mp3');
      start();
      await until(() => decoded.length == 1);
      await quiet();
      c.read(waveformBackfillProvider.notifier).trigger();
      await download('b');
      await until(() => decoded.contains('/x/b.mp3'));
      await quiet();
      expect(decoded.where((i) => i == '/x/a.mp3'), hasLength(1));
    });

    test('a song with no known duration is skipped, not decoded', () async {
      build();
      await download('a', duration: null);
      start();
      await quiet();
      expect(decoded, isEmpty);
    });
  });

  group('triggers', () {
    test('a download completing starts a pass', () async {
      build();
      start();
      await quiet();
      expect(decoded, isEmpty);
      await download('a');
      await until(() => decoded.length == 1, what: 'insert trigger');
    });

    test('triggers during a pass run exactly one more', () async {
      build();
      await download('a');
      held['/x/a.mp3'] = Completer();
      start();
      await until(() => decoded.length == 1);
      await download('b');
      final backfill = c.read(waveformBackfillProvider.notifier);
      backfill
        ..trigger()
        ..trigger();
      await quiet();
      held['/x/a.mp3']!.complete(_peaks());
      await until(() => decoded.length == 2, what: 'b decoded');
      await quiet();
      expect(decoded, ['/x/a.mp3', '/x/b.mp3']);
      await until(() => !c.read(waveformBackfillProvider).running);
    });
  });

  test('sign-out stops the pass and writes nothing after', () async {
    build();
    await download('a');
    await download('b');
    held['/x/a.mp3'] = Completer();
    start();
    await until(() => decoded.length == 1);
    c.read(_cfg.notifier).state = const AsyncData(null);
    await quiet();
    held['/x/a.mp3']!.complete(_peaks());
    await quiet();
    expect(decoded, hasLength(1));
    expect(await store.exists(key('a')), isFalse);
    expect(await store.exists(key('b')), isFalse);
  });

  group('fix round', () {
    test('wipe order: rows and peaks deleted, decode ends, then the config '
        'clears: nothing is written', () async {
      build();
      await download('a');
      held['/x/a.mp3'] = Completer();
      start();
      await until(() => decoded.length == 1);
      c
          .read(sessionTransitionProvider.notifier)
          .setTransition(SessionTransition.clearingData);
      await db.cacheDao.removeCachedTrack('a');
      await store.deleteAll();
      await quiet();
      held['/x/a.mp3']!.complete(_peaks());
      await quiet();
      c.read(_cfg.notifier).state = const AsyncData(null);
      await quiet();
      expect(await store.exists(key('a')), isFalse);
      expect(decoded, hasLength(1));
    });

    test('a session transition blocks, idle lets it start', () async {
      build();
      await download('a');
      c
          .read(sessionTransitionProvider.notifier)
          .setTransition(SessionTransition.stoppingSync);
      start();
      await quiet();
      expect(decoded, isEmpty);
      c
          .read(sessionTransitionProvider.notifier)
          .setTransition(SessionTransition.idle);
      await until(() => decoded.length == 1);
    });

    test(
      'a blocker arriving during the pre-decode awaits starts no decode',
      () async {
        final spy = _SpyStore(readApplicationSupportDirectory: _fixed(support))
          ..holdCall = 2; // The in-loop look-up, after the pass listing.
        store = spy;
        build();
        await download('a');
        start();
        await until(() => spy.existsCalls == 2, what: 'held exists');
        c.read(_perf.notifier).state = true;
        await quiet();
        spy.release.complete();
        await quiet();
        expect(decoded, isEmpty);
        c.read(_perf.notifier).state = false;
        await until(() => decoded.length == 1, what: 'retried after unblock');
      },
    );

    test('a failed write is recorded: no re-decode loop', () async {
      final spy = _SpyStore(readApplicationSupportDirectory: _fixed(support))
        ..failWrites = true;
      store = spy;
      build();
      await download('a');
      start();
      await until(() => decoded.length == 1);
      await quiet();
      c.read(waveformBackfillProvider.notifier).trigger();
      await quiet();
      await download('b');
      await until(() => decoded.contains('/x/b.mp3'));
      await quiet();
      expect(decoded.where((i) => i == '/x/a.mp3'), hasLength(1));
    });

    test('a download deleted mid decode leaves no file', () async {
      build();
      await download('a');
      held['/x/a.mp3'] = Completer();
      start();
      await until(() => decoded.length == 1);
      await db.cacheDao.removeCachedTrack('a');
      held['/x/a.mp3']!.complete(_peaks());
      await quiet();
      expect(await store.exists(key('a')), isFalse);
    });

    test('later passes only stat keys they have not verified', () async {
      final spy = _SpyStore(readApplicationSupportDirectory: _fixed(support));
      store = spy;
      build();
      await download('has');
      await store.write(key('has'), _peaks());
      await download('a');
      start();
      await until(() => decoded.length == 1);
      await until(() => !c.read(waveformBackfillProvider).running);
      final stats = spy.existsCalls;
      // A play touching the row, as touchTrack does on every play.
      await db.cacheDao.touchTrack('a');
      c.read(waveformBackfillProvider.notifier).trigger();
      await quiet();
      await until(() => !c.read(waveformBackfillProvider).running);
      expect(spy.existsCalls, stats);
      expect(decoded, hasLength(1));
      // A deleted and re-downloaded song is stat-ed again.
      await db.cacheDao.removeCachedTrack('a');
      c.read(waveformBackfillProvider.notifier).trigger();
      await quiet();
      await store.delete(key('a'));
      await download('a');
      c.read(waveformBackfillProvider.notifier).trigger();
      await until(() => decoded.length == 2, what: 're-decoded');
    });

    test('signed-out diagnostics do not build the backfill', () async {
      build();
      c.read(_cfg.notifier).state = const AsyncData(null);
      final diagnostics = c.read(waveformDiagnosticsProvider);
      expect(diagnostics['backfill'], {
        'running': false,
        'done': 0,
        'pending': 0,
      });
      // ignore: deprecated_member_use
      expect(c.exists(waveformBackfillProvider), isFalse);
    });

    test('skipped songs count as done', () async {
      build();
      await download('a', duration: null);
      await download('b');
      held['/x/b.mp3'] = Completer();
      start();
      await until(() => decoded.length == 1);
      expect(c.read(waveformBackfillProvider), (
        running: true,
        done: 1,
        pending: 1,
      ));
      held['/x/b.mp3']!.complete(_peaks());
    });
  });

  test('the sweep provider starts the backfill', () async {
    build();
    await download('a');
    c.listen(waveformSweepProvider, (_, _) {});
    await until(() => decoded.length == 1, what: 'via sweep');
  });
}
