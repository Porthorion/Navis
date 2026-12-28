import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_media_kit/mediakit_player.dart';
import 'package:just_audio_media_kit/src/icy_metadata.dart';
import 'package:just_audio_media_kit/src/replay_gain_boost.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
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

/// Files on a Windows network share, `file://server/share/song.flac`: what mpv
/// is told to open, and the ReplayGain it finds by the path mpv then reports.
void main() {
  /// The path on Windows, and the same one as media_kit writes it.
  const shares = {
    r'\\MY-NAS\Music\Song 1.flac': '//my-nas/Music/Song 1.flac',
    r'\\192.168.1.5\Music\a.flac': '//192.168.1.5/Music/a.flac',
    r'\\nas\c$\100% #1 [x]\a.flac': r'//nas/c$/100% #1 [x]/a.flac',
    r'\\nas\Music\%20 %23 %3F.flac': '//nas/Music/%20 %23 %3F.flac',
    r'\\nas\Müsik\日本 é.flac': '//nas/Müsik/日本 é.flac',
  };

  late _Player player;
  late MediaKitPlayer adapter;
  late StreamController<String> errors;

  ProgressiveAudioSourceMessage source(String uri, {double? db}) =>
      ProgressiveAudioSourceMessage(
        id: uri,
        uri: uri,
        headers: null,
        replayGainDb: db,
      );

  ConcatenatingAudioSourceMessage queue(List<AudioSourceMessage> children) =>
      ConcatenatingAudioSourceMessage(
        id: 'queue',
        children: children,
        useLazyPreparation: false,
        shuffleOrder: [for (var i = 0; i < children.length; i++) i],
      );

  Future<void> load(AudioSourceMessage message) => adapter.load(
    LoadRequest(
      audioSourceMessage: message,
      initialIndex: 0,
      initialPosition: null,
    ),
  );

  setUpAll(() => registerFallbackValue(Media('/a.flac')));

  setUp(() async {
    player = _Player();
    final streams = _Streams();
    when(() => player.stream).thenReturn(streams);
    when(() => player.state).thenReturn(const PlayerState());
    when(() => streams.audioParams).thenAnswer((_) => const Stream.empty());
    when(() => streams.duration).thenAnswer((_) => const Stream.empty());
    when(() => streams.position).thenAnswer((_) => const Stream.empty());
    when(() => streams.buffering).thenAnswer((_) => const Stream.empty());
    when(() => streams.buffer).thenAnswer((_) => const Stream.empty());
    when(() => streams.volume).thenAnswer((_) => const Stream.empty());
    when(() => streams.completed).thenAnswer((_) => const Stream.empty());
    errors = StreamController<String>.broadcast();
    addTearDown(errors.close);
    when(() => streams.error).thenAnswer((_) => errors.stream);
    when(() => streams.playlist).thenAnswer((_) => const Stream.empty());
    when(() => streams.playlistMode).thenAnswer((_) => const Stream.empty());
    when(() => streams.pitch).thenAnswer((_) => const Stream.empty());
    when(() => streams.rate).thenAnswer((_) => const Stream.empty());
    when(() => streams.log).thenAnswer((_) => const Stream.empty());
    when(() => player.open(any(), play: any(named: 'play')))
        .thenAnswer((_) async {});
    when(() => player.add(any())).thenAnswer((_) async {});
    when(player.dispose).thenAnswer((_) async {});
    adapter = MediaKitPlayer(
      'test',
      player: player,
      icyPropertySource: _Properties(),
      playingRowReader: (_) => null,
      limiterSupported: false,
      commandSync: (_) => true,
      setPropertySync: (_, _) => true,
    );
    await adapter.ready();
  });

  tearDown(() => adapter.release());

  Playable opened() =>
      verify(() => player.open(captureAny(), play: any(named: 'play')))
              .captured
              .last
          as Playable;

  shares.forEach((path, expected) {
    final uri = '${Uri.file(path, windows: true)}';

    test('$path opens from its share', () async {
      await load(queue([source(uri)]));
      expect((opened() as Playlist).medias.single.uri, expected);

      await load(source(uri));
      expect((opened() as Media).uri, expected);
    });

    test(
      '$path that does not open asks for its stand-in, then fails',
      () async {
        // What mpv was given, and reports: media_kit turns the slashes back.
        final reported = Uri.parse(uri).toFilePath(windows: true);
        final asked = <String>[];
        JustAudioMediaKit.standInForFile = (path, _) async {
          asked.add(path);
          return null;
        };
        addTearDown(() => JustAudioMediaKit.standInForFile = null);
        late Future<String?> Function(String, bool Function()) findStandIn;
        final hooked = MediaKitPlayer(
          'hooked',
          player: player,
          icyPropertySource: _Properties(),
          playingRowReader: (_) => null,
          limiterSupported: false,
          commandSync: (_) => true,
          setPropertySync: (_, _) => true,
          openFallback: (_, find, _) {
            findStandIn = find;
            return (isOn: () => true, end: () {});
          },
        );
        addTearDown(hooked.release);
        await hooked.ready();
        final codes = <int?>[];
        final events = hooked.playbackEventMessageStream.listen(
          (event) => codes.add(event.errorCode),
        );
        addTearDown(events.cancel);
        when(() => player.state)
            .thenReturn(PlayerState(playlist: Playlist([Media(expected)])));
        await hooked.load(
          LoadRequest(
            audioSourceMessage: source(uri),
            initialIndex: 0,
            initialPosition: null,
          ),
        );
        codes.clear();

        // The error line is left to the hook.
        errors.add('Failed to open $reported.');
        await pumpEventQueue();
        expect(codes.nonNulls, isEmpty);

        expect(await findStandIn(reported, () => true), isNull);
        await pumpEventQueue();
        expect(asked, [reported]);
        expect(codes.nonNulls, [MediaKitPlayer.kUnopenedFileErrorCode]);
      },
    );

    test('$path is found by the path mpv reports', () {
      final reported = Uri.parse(uri).toFilePath(windows: true);
      expect(replayGainBoostKey(uri), expected);
      expect(replayGainBoostKey(reported), expected);
      expect(replayGainBoostKey(expected), expected);
    });
  });

  test('added and clipped songs open from the share, at their level', () async {
    const uri = 'file://nas/Music/a%20b.flac';
    await load(queue([source('file:///C:/first.flac')]));
    await adapter.concatenatingInsertAll(
      ConcatenatingInsertAllRequest(
        id: 'queue',
        index: 1,
        children: [
          source(uri, db: -7),
          ClippingAudioSourceMessage(
            id: 'clip',
            child: source(uri, db: -7),
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 2),
          ),
        ],
        shuffleOrder: const [0, 1, 2],
      ),
    );
    final added = verify(() => player.add(captureAny())).captured;
    expect(added.map((media) => (media as Media).uri), [
      '//nas/Music/a b.flac',
      '//nas/Music/a b.flac',
    ]);
    expect(
      adapter.replayGainFiltersForLoad(r'\\nas\Music\a b.flac'),
      contains('volume=-7.000dB'),
    );
  });

  test('every other address is opened as before', () async {
    const others = [
      'file:///C:/Music/100%25%20%231%20%C3%A9.flac',
      'file:///Z:/Music/a.flac',
      'file:///home/me/Music/100%25%20%231%20%C3%A9.flac',
      'file:////double/slash.flac',
      '/home/me/Music/a%20b.flac',
      r'\\?\C:\Music\a.flac',
      'http://nas/Music/a%20b.flac?id=1#x',
      'https://nas.example.invalid/rest/stream?id=1',
      'content://media/external/audio/1',
    ];
    await load(queue([for (final uri in others) source(uri)]));
    expect(
      (opened() as Playlist).medias.map((media) => media.uri),
      others.map(Media.normalizeURI),
    );
    for (final uri in others.where((uri) => !uri.startsWith(r'\\?\'))) {
      expect(replayGainBoostKey(uri), Media.normalizeURI(uri));
    }
  });
}
