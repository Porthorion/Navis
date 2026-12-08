import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2'],
  currentSongId: 'song-1',
  currentIndex: 1,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration(seconds: 42),
  duration: Duration(minutes: 3, seconds: 30),
  bufferedPosition: Duration(minutes: 1),
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.one,
  isCurrentSongLiked: true,
);

SongsTableData _song({String id = 'song-1', bool isExternal = false}) =>
    SongsTableData(
      id: id,
      title: 'Midnight Drive',
      artistName: 'The Night Owls',
      albumName: 'City Lights',
      duration: 210,
      isProvisional: false,
      isExternal: isExternal,
    );

NowPlayingViewModel _map(
  PlaybackSnapshot playback, {
  SongsTableData? song,
  bool castingEnabled = false,
  bool castSeekUnavailable = false,
  String? castDeviceName,
  bool shuffleOn = false,
}) => NowPlayingViewModel.map(
  playback: playback,
  song: song,
  castingEnabled: castingEnabled,
  castSeekUnavailable: castSeekUnavailable,
  castDeviceName: castDeviceName,
  shuffleOn: shuffleOn,
);

const _radio = RadioStationMetadata(
  stationId: 'radio-1',
  stationName: 'Night Drive FM',
  streamUrl: 'https://example.com/radio',
  nowPlayingTitle: 'Midnight Drive',
  nowPlayingArtist: 'The Night Owls',
);

void main() {
  test('a local song maps every field', () {
    final vm = _map(_playback, song: _song(), shuffleOn: true);
    expect(vm.songId, 'song-1');
    expect(vm.queueIndex, 1);
    expect(vm.isRadio, isFalse);
    expect(vm.playing, isTrue);
    expect(vm.loading, isFalse);
    expect(vm.duration, const Duration(minutes: 3, seconds: 30));
    expect(vm.repeatMode, AudioServiceRepeatMode.one);
    expect(vm.canSeek, isTrue);
    expect(vm.isLiked, isTrue);
    expect(vm.likeUnavailableRemote, isFalse);
    expect(vm.shuffleOn, isTrue);
    expect(vm.showCastButton, isFalse);
    expect(vm.castDeviceName, isNull);
  });

  test('radio cannot seek and never loads', () {
    final radio = _playback.copyWith(
      radioStation: _radio,
      isLoading: true,
      loadingSongId: 'song-1',
      processingState: AudioProcessingState.loading,
    );
    final vm = _map(radio, song: _song(isExternal: true));
    expect(vm.isRadio, isTrue);
    expect(vm.canSeek, isFalse);
    expect(vm.loading, isFalse);
  });

  test('an external song still loading shows the loading state', () {
    final loading = _playback.copyWith(
      isLoading: true,
      loadingSongId: 'song-1',
      processingState: AudioProcessingState.loading,
    );
    expect(_map(loading, song: _song(isExternal: true)).loading, isTrue);
    expect(_map(loading, song: _song()).loading, isFalse);
  });

  test('a remote catalogue id cannot be liked', () {
    final remote = _playback.copyWith(currentSongId: 'ext-deezer-track');
    expect(_map(remote).likeUnavailableRemote, isTrue);
    expect(_map(_playback, song: _song()).likeUnavailableRemote, isFalse);
    expect(
      _map(_playback, song: _song(isExternal: true)).likeUnavailableRemote,
      isTrue,
    );
  });

  test('no current song leaves the like state unavailable-free', () {
    final vm = _map(const PlaybackSnapshot.idle());
    expect(vm.songId, isNull);
    expect(vm.likeUnavailableRemote, isFalse);
  });

  test('casting on and idle shows the cast button with no device', () {
    final vm = _map(_playback, song: _song(), castingEnabled: true);
    expect(vm.showCastButton, isTrue);
    expect(vm.castDeviceName, isNull);
    final named = _map(
      _playback,
      song: _song(),
      castingEnabled: true,
      castDeviceName: 'Living Room TV',
    );
    expect(named.castDeviceName, 'Living Room TV');
  });

  test('a receiver without seek makes the model unseekable', () {
    CastSessionState session({required bool seek}) => CastSessionState(
      status: CastStatus.casting,
      device: CastDevice(
        id: 'tv',
        name: 'Living Room TV',
        kind: CastDeviceKind.upnp,
        lastSeen: DateTime(2026),
      ),
      capabilities: CastCapabilities(seek: seek, volume: true),
      volume: 0.4,
      volumeStep: 5,
      streamMode: CastStreamMode.proxy,
      queueOnReceiver: false,
    );

    bool canSeek({required bool flag}) {
      final fake = FakeCastController()..forceSession(session(seek: false));
      addTearDown(fake.dispose);
      final container = ProviderContainer(
        overrides: [
          castingEnabledProvider.overrideWithValue(flag),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      addTearDown(container.dispose);
      return _map(
        _playback,
        song: _song(),
        castSeekUnavailable: container.read(
          castFeatureUnavailableProvider(CastFeature.seek),
        ),
      ).canSeek;
    }

    expect(canSeek(flag: true), isFalse);
    expect(canSeek(flag: false), isTrue);
  });
}
