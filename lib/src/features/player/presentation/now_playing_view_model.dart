import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/utils/song_id_utils.dart';

/// What the Now Playing parts show, with no position and no buffer: those
/// are a listenable (`NowPlayingProgress`) so a ticking position never
/// rebuilds the transport or the action row. Built by `map` from the
/// playback snapshot and the cast and queue state the connector watches.
@immutable
class NowPlayingViewModel {
  const new({
    required this.songId,
    required this.queueIndex,
    required this.isRadio,
    required this.playing,
    required this.loading,
    required this.duration,
    required this.repeatMode,
    required this.canSeek,
    required this.isLiked,
    required this.likeUnavailableRemote,
    required this.shuffleOn,
    required this.showCastButton,
    required this.castDeviceName,
  });

  /// The model for [playback] and its [song] (null while it loads).
  factory map({
    required PlaybackSnapshot playback,
    required SongsTableData? song,
    required bool castingEnabled,
    required bool castSeekUnavailable,
    required String? castDeviceName,
    required bool shuffleOn,
  }) {
    final songId = playback.currentSongId;
    final isRadio = playback.isRadioMode;
    return NowPlayingViewModel(
      songId: songId,
      queueIndex: playback.currentIndex,
      isRadio: isRadio,
      playing: playback.playing,
      loading: shouldShowRemotePlaybackLoading(
        playback: playback,
        currentIsExternal: !isRadio && (song?.isExternal ?? false),
      ),
      duration: playback.duration,
      repeatMode: playback.repeatMode,
      canSeek: !isRadio && !castSeekUnavailable,
      isLiked: playback.isCurrentSongLiked,
      likeUnavailableRemote:
          songId != null &&
          isRemoteSong(id: songId, isExternal: song?.isExternal),
      shuffleOn: shuffleOn,
      showCastButton: castingEnabled,
      castDeviceName: castDeviceName,
    );
  }

  final String? songId;

  /// The queue position: a seek drag resets on it, so the same song queued
  /// twice still drops the drag.
  final int? queueIndex;
  final bool isRadio;
  final bool playing;
  final bool loading;
  final Duration duration;
  final AudioServiceRepeatMode repeatMode;
  final bool canSeek;
  final bool isLiked;
  final bool likeUnavailableRemote;
  final bool shuffleOn;
  final bool showCastButton;
  final String? castDeviceName;
}
