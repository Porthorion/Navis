import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'navis_audio_handler_navigation_harness.dart';

/// A mix started from a song just tapped in Search keeps that song where it
/// is: no reload, seek or pause, playing or still buffering (#1035).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  // Why the mix may follow the replace: it does not return while loading.
  test('replacing the queue returns only once the song loaded', () async {
    final directory = await Directory.systemTemp.createTemp('navis-mix-');
    final (handler, player, database) = await createHandler(directory, 3);
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
    });
    final gate = Completer<void>();
    final entered = Completer<void>();
    player
      ..loadGate = gate
      ..loadEntered = entered;
    var replaced = false;
    final replace = handler
        .replaceQueue(['song-0'])
        .then((_) => replaced = true);
    await entered.future;
    await pumpEventQueue(times: 50);
    expect(replaced, isFalse);
    gate.complete();
    await replace;
  });

  for (final loading in [false, true]) {
    test('the first similar songs arrive while it '
        '${loading ? 'still buffers' : 'plays'}', () async {
      final directory = await Directory.systemTemp.createTemp('navis-mix-');
      final (handler, player, database) = await createHandler(directory, 3);
      addTearDown(() async {
        await handler.disposeHandler();
        await database.close();
        await directory.delete(recursive: true);
      });
      await handler.replaceQueue(['song-0']);
      // The mix starts once the replace returned; the song may still buffer.
      if (loading) player.state = ProcessingState.buffering;
      final loads = player.sourceLoads;
      final seeks = player.seekCalls;

      await handler.retainCurrentSongAsQueue('song-0');
      await handler.addToQueue(['song-1']);
      await pumpEventQueue(times: 50);

      expect(handler.snapshot.queueSongIds, ['song-0', 'song-1']);
      expect(handler.snapshot.currentSongId, 'song-0');
      expect(player.sourceLoads, loads);
      expect(player.seekCalls, seeks);
      expect(player.playing, isTrue);
    });
  }
}
