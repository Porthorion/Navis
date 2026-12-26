// The real handler and real just_audio on a fake platform, no libmpv.
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    show JustAudioPlatform;
import 'package:navis/src/features/player/data/navis_player.dart';

import '../../../third_party/failed_load_then_clear_test.dart'
    show FailingPlatform;
import 'navis_audio_handler_navigation_harness.dart';

const album = ['song-2', 'song-3', 'song-4', 'song-5'];

NavisPlayer newDeck() =>
    LocalNavisPlayer(activateAudioSession: (_) async => true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  for (final desktop in [true, false]) {
    for (final what in ['album', 'radio', 'removed only song']) {
      test(
        '$what works after a saved queue could not load, desktop=$desktop',
        () async {
          final native = FailingPlatform();
          JustAudioPlatform.instance = native;
          final directory = await Directory.systemTemp.createTemp('np-ci-');
          final only = what == 'removed only song';
          final (handler, _, database) = await createHandler(
            directory,
            only ? 1 : 6,
            savedQueueIndex: 0,
            desktopRuntimeOverride: desktop,
            deckFactory: newDeck,
            crossfadeDeckFactory: newDeck,
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await database.close();
            await directory.delete(recursive: true);
          });
          // The songs are files here; the platform refuses them all the same.
          native
            ..refuse = true
            ..teardown = const Duration(milliseconds: 100);
          await handler.play().catchError((Object _) {});
          if (!only) native.refuse = false;
          if (only) {
            await handler.removeAt(0); // no exception
            return;
          }
          if (what == 'album') {
            await handler.replaceQueue(album, expandMatchFlows: false);
          } else {
            await handler.playRadioStream(
              stationId: 's',
              stationName: 'S',
              streamUrl: 'https://radio.example.invalid/live',
            );
          }
          await until(
            () => handler.debugActivePlayer.playing,
            reason: '$what plays',
          );
          if (what == 'album') {
            // The native playlist, which is what is heard, not the Dart copy.
            await until(
              () =>
                  native.players.last.songs
                      .map((uri) => Uri.parse(uri).pathSegments.last)
                      .join() ==
                  album.map((id) => '$id.mp3').join(),
              reason: 'the whole album arrives',
            );
          }
        },
      );
    }
  }
}
