import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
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
    store = WaveformStore(readApplicationSupportDirectory: () async => support);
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
    await quiet();
    expect(decoded.toSet(), {'/x/a.mp3', '/x/b.mp3'});
    expect(decoded, hasLength(2));
    expect(maxConcurrent, 1);
    expect(await store.exists(key('a')), isTrue);
    expect(await store.exists(key('b')), isTrue);
    expect(await store.exists(key('roll')), isFalse);
    expect(c.read(waveformBackfillProvider).running, isFalse);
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
      expect(c.read(waveformBackfillProvider).running, isFalse);
      expect(await store.exists(key('a')), isTrue);
    });
  });

  group('cancel and failure', () {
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
      expect(c.read(waveformBackfillProvider).running, isFalse);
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

  test('the sweep provider starts the backfill', () async {
    build();
    await download('a');
    c.listen(waveformSweepProvider, (_, _) {});
    await until(() => decoded.length == 1, what: 'via sweep');
  });
}
