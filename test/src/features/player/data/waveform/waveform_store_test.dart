import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/features/player/data/waveform/waveform_store.dart';

import '../../../../../helpers/test_database.dart';

WaveformPeaks _peaks(int count) => WaveformPeaks(
  rms: Uint8List.fromList(List.filled(count, 7)),
  peak: Uint8List.fromList(List.filled(count, 9)),
  durationMs: count * 100,
);

/// Reads its rows, then runs [afterRows] before returning them: a song that
/// turns complete while a sweep is already under way.
class _RacingCache extends CacheDao {
  _RacingCache(super.db, this.afterRows);

  final Future<void> Function() afterRows;

  @override
  Future<List<CachedTracksTableData>> getCachedTracks() async {
    final rows = await super.getCachedTracks();
    await afterRows();
    return rows;
  }
}

void main() {
  late Directory support;
  late WaveformStore store;

  setUp(() {
    support = Directory.systemTemp.createTempSync('navis_wfs_');
    store = WaveformStore(readApplicationSupportDirectory: () async => support);
  });
  tearDown(() => support.deleteSync(recursive: true));

  const key = WaveformKey(songId: 'al/1:2*3', fileSize: 1234, format: 'mp3');

  test('one root: <support>/waveforms, file name safe for every OS', () async {
    await store.write(key, _peaks(5));
    final files = Directory('${support.path}/waveforms').listSync();
    expect(files, hasLength(1));
    final name = files.single.uri.pathSegments.last;
    expect(name, endsWith('-1234-mp3.nwf'));
    expect(name, isNot(matches(RegExp(r'[/\\:*?"<>|]'))));
  });

  test('key differs by song id, size and format', () {
    final names = {
      key.fileName,
      const WaveformKey(
        songId: 'al/1:2*3',
        fileSize: 1235,
        format: 'mp3',
      ).fileName,
      const WaveformKey(
        songId: 'al/1:2*3',
        fileSize: 1234,
        format: 'flac',
      ).fileName,
      const WaveformKey(
        songId: 'al/1:2',
        fileSize: 1234,
        format: 'mp3',
      ).fileName,
    };
    expect(names, hasLength(4));
  });

  test('write then read round trips; atomic (no .tmp left)', () async {
    expect(await store.read(key), isNull);
    expect(await store.exists(key), isFalse);
    expect(await store.write(key, _peaks(30)), isTrue);
    expect(await store.exists(key), isTrue);
    final back = await store.read(key);
    expect(back?.count, 30);
    expect(back?.durationMs, 3000);
    final names = Directory('${support.path}/waveforms')
        .listSync()
        .map((e) => e.path);
    expect(names.where((n) => n.endsWith('.tmp')), isEmpty);
  });

  test('a file whose header names another song is not returned', () async {
    await store.write(key, _peaks(3));
    const other = WaveformKey(songId: 'x', fileSize: 1234, format: 'mp3');
    File('${support.path}/waveforms/${key.fileName}')
        .copySync('${support.path}/waveforms/${other.fileName}');
    expect(await store.read(other), isNull);
  });

  test('a corrupt file reads as null', () async {
    await store.write(key, _peaks(3));
    File('${support.path}/waveforms/${key.fileName}').writeAsBytesSync([1, 2]);
    expect(await store.read(key), isNull);
  });

  test('delete removes the file and tolerates a missing one', () async {
    await store.write(key, _peaks(3));
    await store.delete(key);
    expect(await store.exists(key), isFalse);
    await store.delete(key);
  });

  group('reconcile sweep', () {
    late NavisDatabase db;
    setUp(() => db = createTestDatabase());
    tearDown(() => db.close());

    Future<void> track(
      String id, {
      int size = 100,
      String format = 'mp3',
      DownloadStatus status = DownloadStatus.complete,
      CacheType type = CacheType.permanent,
    }) => db.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: id,
        filePath: '/x/$id',
        fileSize: size,
        format: format,
        lastAccessedAt: DateTime(2026),
        cacheType: type,
        downloadStatus: status,
      ),
    );
    WaveformKey k(String id, {int size = 100, String format = 'mp3'}) =>
        WaveformKey(songId: id, fileSize: size, format: format);

    test('deletes peaks with no complete row, keeps those with one', () async {
      await track('keep');
      await track('rolling', type: CacheType.rolling);
      await track('half', status: DownloadStatus.downloading);
      await track('resized', size: 200);
      for (final id in ['keep', 'rolling', 'half', 'gone']) {
        await store.write(k(id), _peaks(2));
      }
      await store.write(k('resized'), _peaks(2)); // size 100, row says 200
      final removed = await store.reconcile(db.cacheDao);
      expect(removed, 3);
      expect(await store.exists(k('keep')), isTrue);
      expect(await store.exists(k('rolling')), isTrue);
      expect(await store.exists(k('half')), isFalse);
      expect(await store.exists(k('gone')), isFalse);
      expect(await store.exists(k('resized')), isFalse);
    });

    test('skips when cached_tracks is empty (a wiped table)', () async {
      await store.write(k('keep'), _peaks(2));
      expect(await store.reconcile(db.cacheDao), 0);
      expect(await store.exists(k('keep')), isTrue);
    });

    test('rows that exist but none complete still sweep', () async {
      await track('queued', status: DownloadStatus.queued);
      await store.write(k('gone'), _peaks(2));
      expect(await store.reconcile(db.cacheDao), 1);
    });

    test('skips while a library reset or upgrade is running', () async {
      await track('keep');
      await store.write(k('gone'), _peaks(2));
      expect(await store.reconcile(db.cacheDao, resetRunning: true), 0);
      expect(await store.exists(k('gone')), isTrue);
      expect(await store.reconcile(db.cacheDao), 1);
    });

    test('removes junk files and stale .tmp, leaves fresh .tmp', () async {
      await track('keep');
      await store.write(k('keep'), _peaks(2));
      final dir = '${support.path}/waveforms';
      File('$dir/junk.nwf').writeAsBytesSync([1, 2, 3]);
      final stale = File('$dir/old.nwf.tmp')..writeAsBytesSync([1]);
      stale.setLastModifiedSync(
        DateTime.now().subtract(const Duration(hours: 3)),
      );
      final fresh = File('$dir/new.nwf.tmp')..writeAsBytesSync([1]);
      await store.reconcile(db.cacheDao);
      expect(File('$dir/junk.nwf').existsSync(), isFalse);
      expect(stale.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(await store.exists(k('keep')), isTrue);
    });

    test(
      'a file written for a row that turns complete mid-sweep survives',
      () async {
        await track('other');
        await store.write(k('other'), _peaks(2));
        final racing = _RacingCache(db, () async {
          await track('late');
          await store.write(k('late'), _peaks(2));
        });
        await store.reconcile(racing);
        expect(await store.exists(k('late')), isTrue);
      },
    );

    test(
      'stale desktop temp WAVs in waveforms/tmp go, fresh ones stay',
      () async {
        await track('keep');
        final tmp = Directory('${support.path}/waveforms/tmp')
          ..createSync(recursive: true);
        final stale = File('${tmp.path}/peaks-1.wav')..writeAsBytesSync([1]);
        stale.setLastModifiedSync(
          DateTime.now().subtract(const Duration(hours: 3)),
        );
        final fresh = File('${tmp.path}/peaks-2.wav')..writeAsBytesSync([1]);
        await store.reconcile(db.cacheDao);
        expect(stale.existsSync(), isFalse);
        expect(fresh.existsSync(), isTrue);
      },
    );

    test('no folder yet is a no-op', () async {
      await track('keep');
      expect(await store.reconcile(db.cacheDao), 0);
    });
  }, skip: !sqliteAvailable);

  test('deleteAll (wipe sign-out) removes the whole folder', () async {
    await store.write(key, _peaks(3));
    Directory('${support.path}/waveforms/tmp').createSync();
    await store.deleteAll();
    expect(Directory('${support.path}/waveforms').existsSync(), isFalse);
    await store.deleteAll(); // already gone is fine
  });
}
