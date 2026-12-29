// #1774: Play while the old native player is closing, then a new list. The
// activation Play started must outlive the load it was about to make.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;

import 'fake_just_audio_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late platform.JustAudioPlatform original;
  late FakeJustAudioPlatform native;
  late AudioPlayer player;
  // Audio focus: null grants at once.
  Completer<bool>? focus;
  late Future<void> stopping;

  AudioSource song(int id) =>
      AudioSource.uri(Uri.parse('https://music.example.invalid/$id'));
  String loaded(platform.LoadRequest load) =>
      ((load.audioSourceMessage as platform.ConcatenatingAudioSourceMessage)
                  .children
                  .single
              as platform.UriAudioSourceMessage)
          .uri;

  setUp(() async {
    original = platform.JustAudioPlatform.instance;
    platform.JustAudioPlatform.instance = native = FakeJustAudioPlatform();
    focus = null;
    player = AudioPlayer(
      activateAudioSession: (_) => focus?.future ?? Future.value(true),
    );
    await player.setAudioSources([song(0), song(1), song(2)], initialIndex: 2);
  });
  tearDown(() async {
    native.disposeGate = null;
    await player.dispose();
    platform.JustAudioPlatform.instance = original;
  });

  /// Stops the player and holds the close.
  Future<void> startClose() async {
    native
      ..disposeGate = Completer<void>()
      ..closing = Completer<void>();
    stopping = player.stop();
    await native.closing!.future;
  }

  Future<void> playDuringClose() async {
    unawaited(player.play());
    await pumpEventQueue();
  }

  Future<void> release() async {
    native.disposeGate!.complete();
    await stopping;
    await pumpEventQueue();
  }

  test('the new list loads and the player keeps working', () async {
    await startClose();
    await playDuringClose();
    final load = player.setAudioSources([song(5)]);
    await release();
    await load;

    // One load, of the new list at its row: never song 5 at the old row 2.
    expect(loaded(native.player.loads.single), endsWith('/5'));
    expect(native.player.loads.single.initialIndex ?? 0, 0);
    expect(player.playing, isTrue);
    expect(native.player.transport.last, 'play');
    await player.setVolume(0.5);
    await player.insertAudioSource(0, song(6));
    await player.pause();
  });

  test('two newer lists: only the last one loads', () async {
    await startClose();
    await playDuringClose();
    final first = expectLater(
      player.setAudioSources([song(5)]),
      throwsA(isA<PlayerInterruptedException>()),
    );
    await pumpEventQueue();
    final second = player.setAudioSources([song(6)]);
    await release();
    await first;
    await second;
    expect(loaded(native.player.loads.single), endsWith('/6'));
    await player.setVolume(0.5);
  });

  test('a list set without preload loads, as Play asked', () async {
    await startClose();
    await playDuringClose();
    final load = player.setAudioSources([song(5)], preload: false);
    await release();
    await load;
    expect(loaded(native.player.loads.single), endsWith('/5'));
    await player.setVolume(0.5);
  });

  test('an empty list leaves a player that takes the next one', () async {
    await startClose();
    await playDuringClose();
    final empty = player.setAudioSources(const []);
    await release();
    await empty;
    expect(player.processingState, isNot(ProcessingState.loading));
    native.player.emit(state: platform.ProcessingStateMessage.ready);
    await pumpEventQueue();
    expect(player.processingState, ProcessingState.ready);
    await player.setAudioSources([song(5)]);
    expect(loaded(native.player.loads.last), endsWith('/5'));
  });

  test('Pause after that Play makes no sound', () async {
    await startClose();
    await playDuringClose();
    final load = player.setAudioSources([song(5)]);
    final pausing = player.pause();
    await release();
    await load;
    await pausing;
    expect(player.playing, isFalse);
    expect(native.player.transport.where((c) => c == 'play'), isEmpty);
  });

  test('Stop after that Play leaves no native player playing', () async {
    await startClose();
    await playDuringClose();
    final load = player
        .setAudioSources([song(5)])
        .then<void>((_) {}, onError: (_) {});
    await pumpEventQueue();
    final stoppedAgain = player.stop();
    await release();
    await load;
    await stoppedAgain;
    expect(player.playing, isFalse);
    expect(player.processingState, ProcessingState.idle);
  });

  test('audio focus granted after the new list arrived', () async {
    await startClose();
    focus = Completer<bool>();
    unawaited(player.play());
    final load = player.setAudioSources([song(5)]);
    await release();
    focus!.complete(true);
    await load;
    await pumpEventQueue();
    expect(loaded(native.player.loads.last), endsWith('/5'));
    expect(native.player.transport.last, 'play');
    await player.setVolume(0.5);
  });

  test('dispose during the close still ends', () async {
    await startClose();
    await playDuringClose();
    final load = player
        .setAudioSources([song(5)])
        .then<void>((_) {}, onError: (_) {});
    final disposing = player.dispose();
    await release();
    await load;
    await disposing;
    expect(player.playing, isFalse);
  });
}
