import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_media_kit/mediakit_player.dart';
import 'package:just_audio_media_kit/src/icy_metadata.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';

class _Player extends Mock implements Player;

class _Streams extends Mock implements PlayerStream;

class _Native extends Mock implements NativePlayer;

class _Props implements IcyPropertySource {
  @override
  Future<String> read(String property) async => '';
  @override
  Future<void> observe(String p, Future<void> Function(String) l) async {}
  @override
  Future<void> unobserve(String property) async {}
}

const _uri = 'https://music.example.invalid/a';

EqualizerConfigurationMessage _preset() => EqualizerConfigurationMessage(
  enabled: true,
  preampDb: -1,
  autoHeadroom: false,
  filters: const [
    EqualizerFilterMessage(
      type: 'peaking',
      frequencyHz: 1000,
      gainDb: 3,
      q: 1,
      enabled: true,
    ),
    EqualizerFilterMessage(
      type: 'lowShelf',
      frequencyHz: 120,
      gainDb: 4,
      q: 0.7,
      enabled: true,
    ),
  ],
);

void main() {
  late _Player player;
  late _Native native;
  late Map<String, String> props;
  late MediaKitPlayer adapter;

  /// The local player's final `af`/`speed` for the given settings.
  Future<({String af, String? speed})> local({
    required double rgDb,
    double speed = 1,
    double pitch = 1,
    EqualizerConfigurationMessage? eq,
    bool limiter = false,
  }) async {
    final streams = _Streams();
    when(() => player.stream).thenReturn(streams);
    when(() => player.state)
        .thenReturn(PlayerState(playlist: Playlist([Media(_uri)])));
    when(() => streams.audioParams)
        .thenAnswer((_) => Stream.value(AudioParams(sampleRate: 44100)));
    when(() => streams.duration)
        .thenAnswer((_) => const Stream<Duration>.empty());
    when(() => streams.position)
        .thenAnswer((_) => const Stream<Duration>.empty());
    when(() => streams.buffering).thenAnswer((_) => const Stream<bool>.empty());
    when(() => streams.buffer)
        .thenAnswer((_) => const Stream<Duration>.empty());
    when(() => streams.volume).thenAnswer((_) => const Stream<double>.empty());
    when(() => streams.completed).thenAnswer((_) => const Stream<bool>.empty());
    when(() => streams.error).thenAnswer((_) => const Stream<String>.empty());
    when(() => streams.playlist)
        .thenAnswer((_) => const Stream<Playlist>.empty());
    when(() => streams.playlistMode)
        .thenAnswer((_) => const Stream<PlaylistMode>.empty());
    when(() => streams.pitch).thenAnswer((_) => const Stream<double>.empty());
    when(() => streams.rate).thenAnswer((_) => const Stream<double>.empty());
    when(() => streams.log).thenAnswer((_) => const Stream<PlayerLog>.empty());
    when(() => player.open(any(), play: any(named: 'play')))
        .thenAnswer((_) async {});
    when(player.dispose).thenAnswer((_) async {});
    adapter = MediaKitPlayer(
      't',
      player: player,
      equalizer: eq,
      icyPropertySource: _Props(),
      limiterSupported: limiter,
      commandSync: (_) => true,
      setPropertySync: (n, v) {
        props[n] = v;
        return true;
      },
    );
    await adapter.ready();
    await adapter.load(
      LoadRequest(
        audioSourceMessage: ConcatenatingAudioSourceMessage(
          id: 'q',
          children: [
            ProgressiveAudioSourceMessage(
              id: 'a',
              uri: _uri,
              headers: null,
              replayGainDb: rgDb,
            ),
          ],
          useLazyPreparation: false,
          shuffleOrder: const [0],
        ),
        initialIndex: 0,
        initialPosition: null,
      ),
    );
    adapter.replayGainFiltersForLoad(_uri);
    if (eq != null) await adapter.setEqualizer(eq);
    if (speed != 1) await adapter.setSpeed(SetSpeedRequest(speed: speed));
    if (pitch != 1) await adapter.setPitch(SetPitchRequest(pitch: pitch));
    return (af: adapter.replayGainFiltersForLoad(_uri), speed: props['speed']);
  }

  setUp(() {
    player = _Player();
    native = _Native();
    props = {};
    when(() => player.platform).thenReturn(native);
    when(() => native.onLoadHooks).thenReturn([]);
    when(() => native.observeProperty(any(), any())).thenAnswer((_) async {});
    when(() => native.command(any())).thenAnswer((_) async {});
    when(() => native.setProperty(any(), any())).thenAnswer((c) async {
      props[c.positionalArguments[0] as String] = '${c.positionalArguments[1]}';
    });
    when(
      () => native.getProperty(any()),
    ).thenAnswer((c) async => props[c.positionalArguments[0] as String] ?? '');
    registerFallbackValue(Playlist(const []));
    registerFallbackValue(Media(_uri));
  });
  tearDown(() => adapter.release());

  final cases =
      <String, ({double rg, double speed, double pitch, bool eq, bool lim})>{
        'RG -6': (rg: -6, speed: 1, pitch: 1, eq: false, lim: false),
        'EQ preset + RG -6': (rg: -6, speed: 1, pitch: 1, eq: true, lim: false),
        'speed 1.25': (rg: 0, speed: 1.25, pitch: 1, eq: false, lim: false),
        'pitch 1.1': (rg: 0, speed: 1, pitch: 1.1, eq: false, lim: false),
        'EQ + speed 1.25 + pitch 1.1': (
          rg: -3,
          speed: 1.25,
          pitch: 1.1,
          eq: true,
          lim: false,
        ),
        'RG +6 with limiter': (rg: 6, speed: 1, pitch: 1, eq: false, lim: true),
      };
  for (final e in cases.entries) {
    test('render af equals the local player chain: ${e.key}', () async {
      final c = e.value;
      final eq = c.eq ? _preset() : null;
      final got = await local(
        rgDb: c.rg,
        speed: c.speed,
        pitch: c.pitch,
        eq: eq,
        limiter: c.lim,
      );
      final mine = renderAf(
        rgDb: c.rg,
        speed: c.speed,
        pitch: c.pitch,
        sampleRate: 44100,
        eq: eq,
        limiterSupported: c.lim,
      );
      final unity = c.speed == 1 && c.pitch == 1;
      // The local chain always carries scaletempo; the render drops it at
      // unity (scale=1 is not an identity), everything else is identical.
      expect(
        mine.af,
        unity
            ? got.af.replaceFirst(
                RegExp('@navis_tempo:scaletempo:scale=[^,]*,?'),
                '',
              )
            : got.af,
      );
      expect(mine.af.contains('scaletempo'), !unity);
      expect(mine.speed, got.speed ?? '1.0');
    });
  }

  test('RG > 0 without alimiter clamps to 0 dB, like the local fallback', () {
    final r = renderAf(
      rgDb: 6,
      speed: 1,
      pitch: 1,
      sampleRate: 44100,
      limiterSupported: false,
    );
    expect(r.af, '@navis_rg:lavfi=[volume=0.000dB:precision=float]');
  });
}
