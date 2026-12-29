// #1774: an insert the native player refused left the refused songs in the Dart
// list, which then no longer matched what the player held.
import 'dart:async';

import 'package:flutter/services.dart';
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

  AudioSource song(int id) =>
      AudioSource.uri(Uri.parse('https://music.example.invalid/$id'));
  List<String> songs() => [
    for (final source in player.sequence) (source as UriAudioSource).uri.path,
  ];
  void refuse() =>
      native.player.onEdit = (_) async =>
          throw PlatformException(code: 'refused');

  setUp(() async {
    original = platform.JustAudioPlatform.instance;
    platform.JustAudioPlatform.instance = native = FakeJustAudioPlatform();
    player = AudioPlayer(activateAudioSession: (_) async => true);
    await player.setAudioSources([song(0), song(1), song(2)], initialIndex: 1);
    await player.setShuffleModeEnabled(true);
    await player.shuffle();
  });
  tearDown(() async {
    await player.dispose();
    platform.JustAudioPlatform.instance = original;
  });

  final calls = <String, Future<void> Function()>{
    'add': () => player.addAudioSource(song(7)),
    'insert': () => player.insertAudioSource(1, song(7)),
    'addAll': () => player.addAudioSources([song(7), song(8)]),
    'insertAll': () => player.insertAudioSources(1, [song(7), song(8)]),
  };
  for (final MapEntry(key: name, value: call) in calls.entries) {
    test('a refused $name leaves the list as it was', () async {
      final before = songs();
      final order = [...player.shuffleIndices];
      final children = [...player.audioSources];
      refuse();

      await expectLater(call(), throwsA(isA<PlatformException>()));

      expect(songs(), before);
      expect(player.audioSources, children);
      expect(player.shuffleIndices, order);
      expect(player.sequenceState.shuffleIndices, order);

      native.player.onEdit = null;
      await call();
      expect(
        songs(),
        hasLength(before.length + (name.endsWith('All') ? 2 : 1)),
      );
      expect(player.shuffleIndices.toSet(), {
        for (var i = 0; i < songs().length; i++) i,
      });
    });
  }

  test('a late refusal from a replaced native player keeps the list the new '
      'one loads', () async {
    final old = native.player..insertGate = Completer<void>();
    refuse();
    final adding = player.addAudioSource(song(7));
    final refused = expectLater(adding, throwsA(isA<PlatformException>()));
    await pumpEventQueue();
    await player.stop();
    await player.play().timeout(
      const Duration(milliseconds: 200),
      onTimeout: () {},
    );
    expect(native.player, isNot(old));
    old.insertGate!.complete();
    await refused;

    expect(songs(), ['/0', '/1', '/2', '/7']);
  });

  test('a late refusal from a disposed player is still that error', () async {
    final old = native.player..insertGate = Completer<void>();
    refuse();
    final adding = player.addAudioSource(song(7));
    final refused = expectLater(adding, throwsA(isA<PlatformException>()));
    await pumpEventQueue();
    await player.dispose();
    old.insertGate!.complete();
    await refused;
  });

  // Nothing has loaded the list yet, so the retry must not find the song in it.
  test(
    'refused after Stop, no new Play: the retry lists the song once',
    () async {
      final old = native.player..insertGate = Completer<void>();
      old.onEdit = (_) async => throw PlatformException(code: 'refused');
      final added = song(7);
      final refused = expectLater(
        player.addAudioSource(added),
        throwsA(isA<PlatformException>()),
      );
      await pumpEventQueue();
      await player.stop();
      old.insertGate!.complete();
      await refused;
      await player.addAudioSource(added);

      expect(songs(), ['/0', '/1', '/2', '/7']);
    },
  );

  test('refused before the current song, which ends meanwhile', () async {
    final old = native.player..insertGate = Completer<void>();
    old.onEdit = (_) async => throw PlatformException(code: 'refused');
    final refused = expectLater(
      player.insertAudioSource(1, song(7)),
      throwsA(isA<PlatformException>()),
    );
    await pumpEventQueue();
    old.emit(index: 2);
    await pumpEventQueue();
    old.insertGate!.complete();
    await refused;

    expect(songs(), ['/0', '/1', '/2']);
    expect(player.currentIndex, 2);
    expect(
      (player.sequenceState.currentSource! as UriAudioSource).uri.path,
      '/2',
    );
  });
}
