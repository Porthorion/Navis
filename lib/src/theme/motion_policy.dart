import 'package:flutter/widgets.dart';

/// Semantic motion timings derived from the platform accessibility setting.
///
/// Reduced motion preserves navigation and state changes while removing
/// nonessential travel and fades. Callers should use these semantic values
/// rather than introduce new hard-coded animation durations.
@immutable
class MotionPolicy {
  const new _({required this.reduceMotion});

  factory of(BuildContext context) {
    return MotionPolicy._(
      reduceMotion: MediaQuery.maybeOf(context)?.disableAnimations ?? false,
    );
  }

  final bool reduceMotion;

  Duration get navigationForward =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 280);

  Duration get navigationReverse =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

  Duration get feedback =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 120);

  /// Colour change of an element whose colours arrive asynchronously.
  Duration get tint =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 200);

  Duration get surface =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 180);

  /// Tapped expand of the Now Playing sheet; drag release keeps [surface].
  Duration get surfaceOpen =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 300);

  /// Tapped collapse of the Now Playing sheet.
  Duration get surfaceClose =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 240);

  /// Ink fade of a synced lyric line as it becomes active or past; instant
  /// under Reduce Motion.
  Duration get lyricLine => Duration(milliseconds: reduceMotion ? 0 : 220);

  /// Cross-fade of the lyric line shown while the seek bar is dragged.
  Duration get scrubLine => Duration(milliseconds: reduceMotion ? 0 : 130);

  /// Line to waveform appear of the Now Playing seek bar: bars rise left to
  /// right over 560 ms; a 200 ms cross-fade under Reduce Motion.
  Duration get waveformAppear =>
      Duration(milliseconds: reduceMotion ? 200 : 560);

  /// Cover/title swap and the mini player's arrival. The first token whose
  /// reduced value is a crossfade, not zero: consumers drop travel and scale
  /// under reduce and keep only the opacity change.
  Duration get track => Duration(milliseconds: reduceMotion ? 120 : 240);
}
