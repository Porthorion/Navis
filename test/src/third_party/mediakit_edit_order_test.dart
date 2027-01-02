import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:just_audio_media_kit/mediakit_player.dart';
import 'package:just_audio_media_kit/src/icy_metadata.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';

class _Player extends Mock implements Player;

class _Streams extends Mock implements PlayerStream;

class _Properties implements IcyPropertySource {
  @override
  Future<String> read(String property) async => '';
  @override
  Future<void> observe(
    String property,
    Future<void> Function(String) listener,
  ) async {}
  @override
  Future<void> unobserve(String property) async {}
}

/// The audio chain needs a real mpv; the order of edits does not.
class _Adapter extends MediaKitPlayer {
  new(
    super.id, {
    super.player,
    super.icyPropertySource,
    super.positionReader,
    super.durationReader,
    super.entryIdReader,
    super.playingRowReader,
  });

  @override
  Future<platform.SetSpeedResponse> setSpeed(
    platform.SetSpeedRequest request,
  ) async => platform.SetSpeedResponse();

  @override
  Future<platform.SetPitchResponse> setPitch(
    platform.SetPitchRequest request,
  ) async => platform.SetPitchResponse();
}

class _Platform extends platform.JustAudioPlatform {
  new(this.create);
  final MediaKitPlayer Function(String id) create;

  @override
  Future<platform.AudioPlayerPlatform> init(
    platform.InitRequest request,
  ) async => create(request.id);

  @override
  Future<platform.DisposePlayerResponse> disposePlayer(
    platform.DisposePlayerRequest request,
  ) async => platform.DisposePlayerResponse();

  @override
  Future<platform.DisposeAllPlayersResponse> disposeAllPlayers(
    platform.DisposeAllPlayersRequest request,
  ) async => platform.DisposeAllPlayersResponse();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Media media(String name) => Media('https://stream.example.invalid/$name');

  for (final (edit, expected) in [
    ('an insert in front', (song: 's5', row: 4, seconds: 60, jumps: 0)),
    ('a removal in front', (song: 's5', row: 2, seconds: 60, jumps: 0)),
    // The next song takes over the index: nothing of the old one may stay.
    ('the removal of the song', (song: 's6', row: 3, seconds: 0, jumps: 1)),
    ('a removal as it ends', (song: 's6', row: 3, seconds: 0, jumps: 1)),
  ]) {
    test('$edit has reached the player a turn after it returns (#1898)', () async {
      registerFallbackValue(Playlist([media('x')]));
      registerFallbackValue(media('x'));
      registerFallbackValue(Duration.zero);
      registerFallbackValue(PlaylistMode.none);
      final native = _Player();
      final streams = _Streams();
      final playlists = StreamController<Playlist>.broadcast();
      final duration = StreamController<Duration>.broadcast();
      var state = const PlayerState(duration: Duration(minutes: 2));
      Media? playing;
      final moves = expected.jumps > 0;
      when(() => native.stream).thenReturn(streams);
      when(() => native.state).thenAnswer((_) => state);
      when(() => streams.audioParams).thenAnswer((_) => const Stream.empty());
      when(() => streams.duration).thenAnswer((_) => duration.stream);
      when(() => streams.position).thenAnswer((_) => const Stream.empty());
      when(() => streams.buffering).thenAnswer((_) => const Stream.empty());
      when(() => streams.buffer).thenAnswer((_) => const Stream.empty());
      when(() => streams.volume).thenAnswer((_) => const Stream.empty());
      when(() => streams.completed).thenAnswer((_) => const Stream.empty());
      when(() => streams.error).thenAnswer((_) => const Stream.empty());
      when(() => streams.playlist).thenAnswer((_) => playlists.stream);
      when(() => streams.playlistMode).thenAnswer((_) => const Stream.empty());
      when(() => streams.pitch).thenAnswer((_) => const Stream.empty());
      when(() => streams.rate).thenAnswer((_) => const Stream.empty());
      when(() => streams.log).thenAnswer((_) => const Stream.empty());
      Future<void> tick() =>
          Future<void>.delayed(const Duration(milliseconds: 4));
      // media_kit lists an edit before mpv has done it, and keeps its own row.
      void list(List<Media> medias) {
        final row = state.playlist.index;
        state = state.copyWith(playlist: Playlist(medias, index: row));
        playlists.add(state.playlist);
      }

      when(() => native.open(any(), play: any(named: 'play')))
          .thenAnswer((call) async {
            final opened = call.positionalArguments.single as Playlist;
            state = state.copyWith(playlist: opened);
            playing = opened.medias[opened.index];
            Timer.run(() => duration.add(state.duration));
          });
      when(native.play).thenAnswer((_) async {});
      when(() => native.setShuffle(any())).thenAnswer((_) async {});
      when(() => native.setVolume(any())).thenAnswer((_) async {});
      when(() => native.setRate(any())).thenAnswer((_) async {});
      when(() => native.setPitch(any())).thenAnswer((_) async {});
      when(() => native.setPlaylistMode(any())).thenAnswer((_) async {});
      when(native.pause).thenAnswer((_) async {});
      when(native.dispose).thenAnswer((_) async {});
      when(() => native.seek(any())).thenAnswer((_) async {});
      when(() => native.add(any())).thenAnswer((call) async {
        list([
          ...state.playlist.medias,
          call.positionalArguments.single as Media,
        ]);
        await tick();
      });
      when(() => native.move(any(), any())).thenAnswer((call) async {
        final medias = [...state.playlist.medias];
        final moved = medias.removeAt(call.positionalArguments[0] as int);
        list(medias..insert(call.positionalArguments[1] as int, moved));
        await tick();
      });
      when(() => native.remove(any())).thenAnswer((call) async {
        list(
          [...state.playlist.medias]
            ..removeAt(call.positionalArguments.single as int),
        );
        if (moves) {
          playing = state.playlist.medias.firstWhere(
            (media) => media.uri.endsWith('/s6'),
          );
        }
        await tick();
      });

      final previous = platform.JustAudioPlatform.instance;
      addTearDown(() => platform.JustAudioPlatform.instance = previous);
      platform.JustAudioPlatform.instance = _Platform(
        (id) => _Adapter(
          id,
          player: native,
          icyPropertySource: _Properties(),
          positionReader: (_) => null,
          durationReader: (_) => null,
          entryIdReader: (_, [row]) => null,
          playingRowReader: (_) =>
              state.playlist.medias.indexWhere((m) => identical(m, playing)),
        ),
      );
      final player = AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      );
      AudioSource source(String name) => AudioSource.uri(
        Uri.parse('https://stream.example.invalid/$name'),
        positionOffset: Duration(seconds: name == 's5' ? 60 : 0),
      );
      await player.setAudioSources([
        for (final name in ['s2', 's3', 's4', 's5', 's6', 's7']) source(name),
      ], initialIndex: 3);
      await pumpEventQueue();
      var jumps = 0;
      player.positionDiscontinuityStream.listen((_) => jumps++);

      await switch (edit) {
        'an insert in front' => player.insertAudioSource(1, source('s2file')),
        'the removal of the song' => player.removeAudioSourceAt(3),
        _ => player.removeAudioSourceAt(0),
      };
      // What the handler's _editIndexArrives waits for.
      await Future<void>.delayed(Duration.zero);

      final row = player.currentIndex!;
      final song = player.sequence[row] as UriAudioSource;
      expect((
        song: song.uri.pathSegments.last,
        row: row,
        seconds: player.position.inSeconds,
        jumps: jumps,
      ), expected);
    });
  }
}
