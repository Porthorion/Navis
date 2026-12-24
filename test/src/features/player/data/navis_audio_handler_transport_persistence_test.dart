import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'navis_audio_handler_navigation_harness.dart';

/// Transport saves (#1556): the engine re-emits the unchanged index with each
/// playback event, which must not keep the 250 ms save from running.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  test(
    'repeated same-index playback events do not postpone the transport save',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navis-transport-save-',
      );
      final (handler, player, database) = await createHandler(directory, 6);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });

      await handler.replaceQueue([
        for (var i = 0; i < 6; i++) 'song-$i',
      ], expandMatchFlows: false);
      await handler.debugFlushQueuePersistence();
      player.simulatedPosition = const Duration(seconds: 42);

      // 12 events about 50 ms apart span 600 ms, more than twice the 250 ms
      // save delay. A re-armed timer would never fire during this burst.
      for (var i = 0; i < 12; i++) {
        player.emitIndexAgain();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      final saved = await database.playQueueDao.getQueueState();
      expect(saved?.positionMs, 42000);
    },
  );
}
