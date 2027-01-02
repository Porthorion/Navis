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

/// A [player] on the adapter over a fake mpv, on s5 in s2..s7. [moves]: a
/// removal takes mpv on to s6. [duringEdit] runs while mpv does an edit.
class _Edits {
  late final AudioPlayer player;
  late final MediaKitPlayer adapter;
  final errors = StreamController<String>.broadcast();
  bool moves = false;
  Future<void> Function()? duringEdit;
  int jumps = 0;

  AudioSource source(String name) => AudioSource.uri(
    Uri.parse('https://stream.example.invalid/$name'),
    positionOffset: Duration(seconds: name == 's5' ? 60 : 0),
  );

  ({String song, int row, int seconds, int jumps}) get heard {
    final row = player.currentIndex!;
    final song = player.sequence[row] as UriAudioSource;
    return (
      song: song.uri.pathSegments.last,
      row: row,
      seconds: player.position.inSeconds,
      jumps: jumps,
    );
  }

  Future<void> start() async {
    Media media(String name) => Media('https://stream.example.invalid/$name');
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
    when(() => native.stream).thenReturn(streams);
    when(() => native.state).thenAnswer((_) => state);
    when(() => streams.audioParams).thenAnswer((_) => const Stream.empty());
    when(() => streams.duration).thenAnswer((_) => duration.stream);
    when(() => streams.position).thenAnswer((_) => const Stream.empty());
    when(() => streams.buffering).thenAnswer((_) => const Stream.empty());
    when(() => streams.buffer).thenAnswer((_) => const Stream.empty());
    when(() => streams.volume).thenAnswer((_) => const Stream.empty());
    when(() => streams.completed).thenAnswer((_) => const Stream.empty());
    when(() => streams.error).thenAnswer((_) => errors.stream);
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
      await duringEdit?.call();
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
      await duringEdit?.call();
      await tick();
    });

    final previous = platform.JustAudioPlatform.instance;
    addTearDown(() => platform.JustAudioPlatform.instance = previous);
    platform.JustAudioPlatform.instance = _Platform(
      (id) => adapter = _Adapter(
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
    player = AudioPlayer(
      handleInterruptions: false,
      handleAudioSessionActivation: false,
    );
    await player.setAudioSources([
      for (final name in ['s2', 's3', 's4', 's5', 's6', 's7']) source(name),
    ], initialIndex: 3);
    await pumpEventQueue();
    player.positionDiscontinuityStream.listen((_) => jumps++);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_Edits> started({bool moves = false}) async {
    final edits = _Edits()..moves = moves;
    await edits.start();
    return edits;
  }

  for (final (edit, expected) in [
    ('an insert in front', (song: 's5', row: 4, seconds: 60, jumps: 0)),
    ('a removal in front', (song: 's5', row: 2, seconds: 60, jumps: 0)),
    // The next song takes over the index: nothing of the old one may stay.
    ('the removal of the song', (song: 's6', row: 3, seconds: 0, jumps: 1)),
    ('a removal as it ends', (song: 's6', row: 3, seconds: 0, jumps: 1)),
  ]) {
    test('$edit has reached the player once it returns (#1898)', () async {
      final edits = await started(moves: expected.jumps > 0);
      final player = edits.player;

      await switch (edit) {
        'an insert in front' => player.insertAudioSource(
          1,
          edits.source('s2file'),
        ),
        'the removal of the song' => player.removeAudioSourceAt(3),
        _ => player.removeAudioSourceAt(0),
      };

      expect(edits.heard, expected);
    });
  }

  test('a song that fails during an edit is reported on its new row '
      '(#1898)', () async {
    final edits = await started(moves: true);
    const url = 'https://stream.example.invalid/s6';
    // mpv opens the next song while the edit runs, and it does not open.
    edits.duringEdit = () async {
      edits.adapter.writeLoadChain(url, index: 3);
      edits.errors.add('Failed to open $url.');
    };

    final codes = <int?>[];
    edits.player.errorStream.listen((error) => codes.add(error.code));

    await edits.player.removeAudioSourceAt(3);

    expect(edits.heard, (song: 's6', row: 3, seconds: 0, jumps: 1));
    await pumpEventQueue();
    expect(codes, [MediaKitPlayer.kErrorCode]);
  });

  test('a refused edit still throws and holds no later event back '
      '(#1898)', () async {
    final edits = await started(moves: true);
    edits.duringEdit = () async => throw StateError('refused');
    await expectLater(
      edits.player.insertAudioSource(1, edits.source('s2file')),
      throwsStateError,
    );
    edits.duringEdit = null;
    // mpv still has the refused entry, behind every row just_audio knows.
    await edits.player.removeAudioSourceAt(3);

    // A counter left up would keep s5 and its position on the unchanged row.
    expect((edits.heard.seconds, edits.heard.jumps), (0, 1));
  });

  for (final end in ['stop', 'dispose']) {
    test('$end while an edit waits for its event ends both (#1898)', () async {
      final edits = await started();
      final player = edits.player;
      var returned = false;
      Future<void>? ending;
      player.currentIndexStream.where((row) => row == 4).take(1).listen((_) {
        expect(returned, isFalse);
        ending = end == 'stop' ? player.stop() : player.dispose();
      });

      await player
          .insertAudioSource(1, edits.source('s2file'))
          .then((_) => returned = true)
          .timeout(const Duration(seconds: 5));

      await ending!.timeout(const Duration(seconds: 5));
    });
  }
}
