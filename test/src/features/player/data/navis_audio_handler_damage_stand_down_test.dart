import 'dart:io';

import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';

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
}
