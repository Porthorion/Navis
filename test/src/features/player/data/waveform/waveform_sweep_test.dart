import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart';
import 'package:navis/src/features/player/data/waveform/waveform_store.dart';

import '../../../../../helpers/test_database.dart';

class _Recording extends WaveformStore {
  _Recording() : super(readApplicationSupportDirectory: _none);
  static Future<Directory> _none() async => Directory.systemTemp;
  final calls = <bool>[];

  @override
  Future<int> reconcile(CacheDao cache, {bool resetRunning = false}) async {
    calls.add(resetRunning);
    return 0;
  }
}

class _IdleWaveform extends CurrentWaveform {
  @override
  WaveformState build() => const WaveformState(WaveformStatus.none);
}

class _IdleBackfill extends WaveformBackfill {
  @override
  BackfillStatus build() => (running: false, done: 0, pending: 0);
}

void main() {
  late NavisDatabase db;
  late _Recording store;

  ProviderContainer build(bool? upgrade) {
    db = createTestDatabase();
    store = _Recording();
    final c = ProviderContainer(
      overrides: withTestDatabase(
        db,
        overrides: [
          waveformStoreProvider.overrideWithValue(store),
          // The sweep also keeps the controller alive; stub it out here.
          currentWaveformProvider.overrideWith(_IdleWaveform.new),
          // Its debounce timer would outlive a widget test.
          waveformBackfillProvider.overrideWith(_IdleBackfill.new),
          cacheSystemUpgradeRequiredProvider.overrideWithValue(upgrade),
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                url: 'https://x.test',
                username: 'u',
                password: 'p',
                apiVersion: '1.16.1',
              ),
            ),
          ),
        ],
      ),
    );
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    c.listen(waveformSweepProvider, (_, _) {});
    return c;
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
  }

  Future<void> insert(String id) => db.cacheDao.upsertRollingCachedTrack(
    CachedTracksTableCompanion.insert(
      songId: id,
      filePath: '/x/$id',
      fileSize: 1,
      format: 'mp3',
      lastAccessedAt: DateTime(2026),
      cacheType: CacheType.rolling,
      downloadStatus: DownloadStatus.complete,
    ),
  );

  testWidgets('startup sweep runs after the first frame', (tester) async {
    build(false);
    expect(store.calls, isEmpty, reason: 'not on the startup path');
    await wait(tester);
    expect(store.calls, [false]);
  });

  testWidgets('unknown or pending upgrade: no startup sweep', (tester) async {
    build(null);
    await wait(tester);
    expect(store.calls, isEmpty);
  });

  testWidgets('a cached_tracks delete sweeps once for a batch', (tester) async {
    build(false);
    await wait(tester);
    await tester.runAsync(() async {
      await insert('a');
      await insert('b');
    });
    await wait(tester);
    expect(store.calls, hasLength(1), reason: 'inserts never sweep');
    await tester.runAsync(
      () => db.cacheDao.deleteCachedTracksBySongIds(['a', 'b']),
    );
    await wait(tester);
    expect(store.calls, hasLength(2));
  });

  testWidgets('the guard flag reaches the store while an upgrade is pending', (
    tester,
  ) async {
    build(true);
    await tester.runAsync(() async {
      await insert('a');
      await db.cacheDao.deleteCachedTracksBySongIds(['a']);
    });
    await wait(tester);
    expect(store.calls, [true]);
  });
}
