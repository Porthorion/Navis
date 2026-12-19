import 'dart:io';

import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart' show SongsTableData;
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

import '../../../../helpers/damaged_database_fakes.dart';
import 'navis_audio_handler_navigation_harness.dart';

/// A damaged database stands the startup queue restore down quietly (the saved
/// queue is kept, never cleared) and the restore runs once the damage clears.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  test('startup restore stands down while damaged, then restores', () async {
    final damage = ValueNotifier<DatabaseDamage?>(
      DamagedDatabaseFake.testDamage(),
    );
    final directory = await Directory.systemTemp.createTemp('navis-damage-');
    final errors = await collectUncaught(() async {
      final (handler, _, database) = await createHandler(
        directory,
        2,
        savedQueueIndex: 0,
        damage: damage,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      expect(handler.snapshot.queueSongIds, isEmpty);
      expect(
        handler.collectPlaybackDiagnostics()['queueRestoreOutcome'],
        'deferred_damage',
      );
      // A retry while still damaged is a no-op.
      await handler.retryDeferredQueueRestore();
      expect(handler.snapshot.queueSongIds, isEmpty);

      damage.value = null;
      await handler.retryDeferredQueueRestore();
      expect(handler.snapshot.queueSongIds, ['song-0', 'song-1']);
      expect(
        (await database.playQueueDao.getQueueItems()).length,
        2,
        reason: 'the saved queue was never cleared',
      );
    });
    expect(errors, isEmpty);
  });

  test(
    'a two-phase restore hit by damage mid-flight settles quietly',
    () async {
      final damage = ValueNotifier<DatabaseDamage?>(null);
      final directory = await Directory.systemTemp.createTemp('navis-damage-');
      final errors = await collectUncaught(() async {
        final (handler, _, database) = await createHandler(
          directory,
          70,
          savedQueueIndex: 0,
          damage: damage,
          wrapResolver: (resolver) => _DamagingResolver(
            resolver,
            damage,
            DamagedDatabaseFake.testDamage(),
          ),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        // Startup restores lazily; the first Play prepares the 70-song queue
        // in two phases, and the damage lands while its start song resolves.
        await handler.play().then<void>((_) {}, onError: (Object _) {});
        final diagnostics = handler.collectPlaybackDiagnostics();
        expect(diagnostics['queueRestoreOutcome'], 'deferred_damage');
        expect(
          diagnostics['queueSettled'],
          isTrue,
          reason: 'the pending logical queue must not outlive the stand-down',
        );
        expect((await database.playQueueDao.getQueueItems()).length, 70);
      });
      expect(errors, isEmpty);
    },
  );

  test(
    'the first corruption error, before damage is confirmed, keeps the queue',
    () async {
      final damage = ValueNotifier<DatabaseDamage?>(null);
      final directory = await Directory.systemTemp.createTemp('navis-damage-');
      final errors = await collectUncaught(() async {
        final (handler, _, database) = await createHandler(
          directory,
          70,
          savedQueueIndex: 0,
          damage: damage,
          wrapResolver: (resolver) => _CorruptResolver(resolver),
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await database.close();
          await directory.delete(recursive: true);
        });
        await handler.play().then<void>((_) {}, onError: (Object _) {});
        expect(damage.value, isNull, reason: 'the executor has not confirmed');
        expect(
          handler.collectPlaybackDiagnostics()['queueRestoreOutcome'],
          'deferred_damage',
        );
        expect((await database.playQueueDao.getQueueItems()).length, 70);
      });
      expect(errors, isEmpty);
    },
  );
}

/// Fails like the first corruption error: the damage is not yet confirmed.
class _CorruptResolver extends GatedSourceResolver {
  _CorruptResolver(super.delegate);

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async => throw SqliteException(
    extendedResultCode: 11,
    message: 'database disk image is malformed',
  );
}

/// Sets the damage and fails like a connection closed under the restore.
class _DamagingResolver extends GatedSourceResolver {
  _DamagingResolver(super.delegate, this.damage, this.record);
  final ValueNotifier<DatabaseDamage?> damage;
  final DatabaseDamage record;

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    damage.value = record;
    throw StateError('Bad state: connection closed');
  }
}
