import 'package:just_audio/just_audio.dart' show LoopMode;

/// Whether the current track may cross-fade into the next one.
///
/// A fade needs a current track of at least 2x [fade]; a song is its own album
/// so repeat-one only overlaps in Normal mode; a next track left as an offset
/// stream would fade in mid-song; Smart mode skips same-album neighbours
/// (unknown album ids never match).
bool crossfadePairAllowed({
  required Duration fade,
  required String type,
  required LoopMode loopMode,
  required Duration currentDuration,
  required String? currentAlbumId,
  required String? nextAlbumId,
  required Duration nextOffset,
}) {
  if (currentDuration < fade * 2) return false;
  if (loopMode == LoopMode.one && type != 'normal') return false;
  if (nextOffset > Duration.zero) return false;
  if (type == 'smart' &&
      currentAlbumId != null &&
      nextAlbumId != null &&
      currentAlbumId == nextAlbumId) {
    return false;
  }
  return true;
}
