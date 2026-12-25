import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';
import 'package:navis/src/features/player/presentation/playback_seek_bar_style.dart';
import 'package:navis/src/features/player/presentation/scrub_lyric_line.dart';
import 'package:navis/src/features/player/presentation/waveform_track_shape.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/utils/format_utils.dart';

/// The live progress a seek bar shows: a seek in flight, else the streamed
/// position, and the buffered ranges. A listenable, so a position tick
/// rebuilds the seek bar only.
typedef NowPlayingProgress = ({Duration position, PlaybackBufferState buffer});

/// A seek drag in progress, published for the art's scrub overlay (#1323):
/// where the drag is now.
typedef NowPlayingScrub = ({Duration target});

const _kSeekSemanticsStepMs = 10000;

/// What the waveform row needs, decided by the caller: the row is [height]
/// tall whenever this is non-null (even before [peaks] exist, so peaks
/// arriving never move the layout), [peaks] null keeps the line.
@immutable
class NowPlayingWaveform {
  const new({
    required this.height,
    this.peaks,
    this.style = 'bars',
    this.showHandle = false,
    this.bars = kWaveformBarsPhone,
  });

  final double height;

  /// How many bars the row draws, whatever its width.
  final int bars;
  final WaveformPeaks? peaks;

  /// `bars`, `mirrored` or `smooth`.
  final String style;

  /// Off: no thumb at all, also while dragging; the played part is the cue.
  final bool showHandle;
}

/// Peaks that arrive within this of a song starting were stored, not decoded
/// mid-song: they show without the sweep.
const _kStoredPeaksWindow = Duration(seconds: 1);

/// The Now Playing seek slider with its elapsed and total labels. Provider-free:
/// it reads [vm], [progress] and [readHandler] (null while no handler exists,
/// which makes a drag release silent).
class NowPlayingSeekBar extends StatefulWidget {
  const new({
    super.key,
    required this.vm,
    required this.progress,
    required this.readHandler,
    this.inlineTimes = false,
    this.showRemaining = false,
    this.unavailableReason,
    this.scrub,
    this.waveform,
    this.lyricBubble = false,
  });

  /// Null: the plain line.
  final NowPlayingWaveform? waveform;

  /// Shows the time and lyric line over the thumb while dragging (#1422), for
  /// a layout with no scrub veil.
  final bool lyricBubble;

  /// Receives the drag while it lasts (null otherwise), for the overlay a
  /// layout shows over its art.
  final ValueNotifier<NowPlayingScrub?>? scrub;

  /// One line between the times saying why the slider cannot be used (a cast
  /// receiver that cannot seek); null for a usable or a hidden bar.
  final String? unavailableReason;

  final NowPlayingViewModel vm;

  /// Puts the elapsed and total times at both ends of the slider, in a row
  /// (the desktop stage's strip), instead of under it.
  final bool inlineTimes;

  /// Shows the time left (`−2:31`) under the slider instead of the total, so
  /// the phone and tablet readout counts down like the board.
  final bool showRemaining;
  final ValueListenable<NowPlayingProgress> progress;
  final NavisPlaybackHandler? Function() readHandler;

  @override
  State<NowPlayingSeekBar> createState() => _NowPlayingSeekBarState();
}

class _NowPlayingSeekBarState extends State<NowPlayingSeekBar>
    with SingleTickerProviderStateMixin {
  late final _reveal = AnimationController(
    vsync: this,
    value: widget.waveform?.peaks == null ? 0 : 1,
  );
  Timer? _fresh;
  double? _draggingValue;

  /// The end the drag sits on: -1 at 0:00, 1 at the end, 0 between.
  int _edge = 0;
  late final _seekDrag = SeekDragPreview(() => widget.readHandler());

  @override
  void initState() {
    super.initState();
    _markFresh();
  }

  void _markFresh() {
    _fresh?.cancel();
    _fresh = Timer(_kStoredPeaksWindow, () => _fresh = null);
  }

  /// Peaks null to set on the same song appear, unless the song just started
  /// (they were stored); under reduced motion the appear is a short fade.
  void _syncReveal(NowPlayingSeekBar old) {
    final had = old.waveform?.peaks != null;
    final has = widget.waveform?.peaks != null;
    final songChanged = widget.vm.songId != old.vm.songId;
    if (songChanged) _markFresh();
    if (!has) {
      _reveal.value = 0;
    } else if (!had || songChanged) {
      final motion = MotionPolicy.of(context);
      if (songChanged || _fresh != null) {
        _reveal.value = 1;
      } else {
        _reveal.duration = motion.waveformAppear;
        unawaited(_reveal.forward(from: 0));
      }
    }
  }

  @override
  void dispose() {
    _fresh?.cancel();
    _reveal.dispose();
    _seekDrag.cancel();
    _clearScrub();
    super.dispose();
  }

  /// Ends the published drag. Deferred a frame: this runs from dispose and
  /// didUpdateWidget, where notifying the overlay would mark it dirty mid-build.
  void _clearScrub() {
    final scrub = widget.scrub;
    _edge = 0;
    if (scrub == null || scrub.value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scrub.value = null;
    });
  }

  @override
  void didUpdateWidget(NowPlayingSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncReveal(oldWidget);
    if (widget.vm.songId != oldWidget.vm.songId ||
        widget.vm.queueIndex != oldWidget.vm.queueIndex) {
      _seekDrag.drop();
      _draggingValue = null;
      _clearScrub();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.progress, _reveal]),
      builder: _buildBar,
    );
  }

  Widget _buildBar(BuildContext context, Widget? _) {
    final vm = widget.vm;
    final position = widget.progress.value.position;
    final bufferState = widget.progress.value.buffer;
    final seekOk = vm.canSeek;
    final duration = vm.duration;
    final durationMs = duration.inMilliseconds;
    final positionMs = position.inMilliseconds;

    final sliderValue =
        _draggingValue ??
        (durationMs > 0
            ? positionMs.toDouble().clamp(0, durationMs.toDouble())
            : 0.0);
    final sliderMax = durationMs > 0 ? durationMs.toDouble() : 1.0;
    final bufferedValue = resolveBufferedSeekValue(
      currentSongId: vm.songId,
      bufferState: bufferState,
      duration: duration,
    );
    final sliderCurrentMs = sliderValue.round();
    final increasedMs = (sliderCurrentMs + _kSeekSemanticsStepMs).clamp(
      0,
      durationMs,
    );
    final decreasedMs = (sliderCurrentMs - _kSeekSemanticsStepMs).clamp(
      0,
      durationMs,
    );

    final wave = widget.waveform;
    final motion = MotionPolicy.of(context);
    final ahead = resolveAheadTrackShape(
      context,
      currentSongId: vm.songId,
      bufferState: bufferState,
      duration: duration,
      max: sliderMax,
    );
    final base = SliderTheme.of(context);
    final sliderData = base.copyWith(
      // Thicker while dragging, so the thumb under the finger reads.
      trackHeight: _draggingValue != null && wave == null ? 8 : 4,
      trackShape: wave == null
          ? ahead
          : WaveformTrackShape(
              line:
                  ahead ??
                  base.trackShape ??
                  const RoundedRectSliderTrackShape(),
              peaks: wave.peaks,
              style: wave.style,
              bars: wave.bars,
              reveal: _reveal.value,
              stagger: !motion.reduceMotion,
              // The veiled cover under Artwork, else the plain surface (the
              // tint behind the controls is faint and fades into it).
              background:
                  NowPlayingArtworkLayerScope.backdropOf(context) ??
                  Theme.of(context).colorScheme.surface,
            ),
      thumbShape: wave == null
          ? RoundSliderThumbShape(
              enabledThumbRadius: _draggingValue != null ? 9 : 6,
            )
          : wave.showHandle
          ? PlayheadThumbShape(
              height: wave.height,
              outline: Theme.of(context).colorScheme.surface,
              // Full height on a plain line (no peaks); the 40 % morph is
              // only for an actual appear.
              appear: wave.peaks == null
                  ? 1
                  : motion.reduceMotion
                  ? _reveal.value
                  : (_reveal.value / 0.4).clamp(0.0, 1.0),
            )
          : SliderComponentShape.noThumb,
      overlayShape: wave == null
          ? const RoundSliderOverlayShape(overlayRadius: 14)
          : RowHeightOverlayShape(wave.height),
    );
    final slider = SliderTheme(
      data: sliderData,
      child: Semantics(
        container: true,
        slider: true,
        value:
            '${formatDuration(Duration(milliseconds: sliderValue.round()))} of ${formatDuration(duration)}',
        increasedValue:
            '${formatDuration(Duration(milliseconds: increasedMs))} of ${formatDuration(duration)}',
        decreasedValue:
            '${formatDuration(Duration(milliseconds: decreasedMs))} of ${formatDuration(duration)}',
        onIncrease: !seekOk
            ? null
            : () {
                final handler = widget.readHandler();
                if (handler == null) {
                  return;
                }
                final currentMs = (_draggingValue ?? sliderValue).round();
                final targetMs = (currentMs + _kSeekSemanticsStepMs).clamp(
                  0,
                  durationMs,
                );
                _seekDrag.cancel();
                setState(() => _draggingValue = null);
                unawaited(handler.seek(Duration(milliseconds: targetMs)));
              },
        onDecrease: !seekOk
            ? null
            : () {
                final handler = widget.readHandler();
                if (handler == null) {
                  return;
                }
                final currentMs = (_draggingValue ?? sliderValue).round();
                final targetMs = (currentMs - _kSeekSemanticsStepMs).clamp(
                  0,
                  durationMs,
                );
                _seekDrag.cancel();
                setState(() => _draggingValue = null);
                unawaited(handler.seek(Duration(milliseconds: targetMs)));
              },
        child: ExcludeSemantics(
          child: NavisSlider(
            // RenderSlider only repaints for a new theme: a new row height
            // needs a new render object to lay out again.
            key: ValueKey(wave?.height),
            sliderKey: const ValueKey('nowPlayingSeekSlider'),
            value: sliderValue.clamp(0, sliderMax),
            secondaryTrackValue: bufferedValue,
            secondaryActiveColor: resolveBufferedSeekColor(context),
            max: sliderMax,
            semanticFormatterCallback: (value) {
              final pos = Duration(milliseconds: value.round());
              return '${formatDuration(pos)} of ${formatDuration(duration)}';
            },
            onChangeStart: (_) => _seekDrag.start(),
            onChanged: !seekOk
                ? null
                : (value) {
                    if (_seekDrag.dropped) return;
                    _seekDrag.changed(value);
                    widget.scrub?.value = (
                      target: Duration(milliseconds: value.round()),
                    );
                    // One tick per arrival at either end, not one per frame.
                    final edge = value <= 0
                        ? -1
                        : value >= sliderMax
                        ? 1
                        : 0;
                    if (edge != 0 && edge != _edge) {
                      NavisHaptics.tick(HapticCategory.slidersAndRulers);
                    }
                    _edge = edge;
                    setState(() => _draggingValue = value);
                  },
            onChangeEnd: (value) {
              if (_seekDrag.dropped) return;
              _seekDrag.finish();
              _edge = 0;
              widget.scrub?.value = null;
              setState(() => _draggingValue = null);
              final handler = widget.readHandler();
              if (handler == null) {
                return;
              }
              NavisHaptics.tick(HapticCategory.slidersAndRulers);
              unawaited(handler.seek(Duration(milliseconds: value.round())));
            },
          ),
        ),
      ),
    );
    final dragging = _draggingValue;
    final seekBar = widget.lyricBubble
        ? ScrubBubbleAnchor(
            songId: widget.vm.songId,
            target: dragging == null
                ? null
                : Duration(milliseconds: dragging.round()),
            duration: duration,
            sliderTheme: sliderData,
            child: slider,
          )
        : slider;
    final elapsed = formatDuration(
      _draggingValue != null
          ? Duration(milliseconds: _draggingValue!.round())
          : position,
    );
    if (widget.inlineTimes) {
      // The desktop strip: the times flank the slider, and the shared
      // progress widget stacks them when the room is too small.
      return DesktopPlaybackProgress(
        elapsed: elapsed,
        total: formatDuration(duration),
        seekBar: seekBar,
        liveLabel: '',
      );
    }
    final shown = _draggingValue != null
        ? Duration(milliseconds: _draggingValue!.round())
        : position;
    final left = duration - shown;
    final trailing = widget.showRemaining && duration > Duration.zero
        ? '\u2212${formatDuration(left.isNegative ? Duration.zero : left)}'
        : formatDuration(duration);
    final reason = widget.unavailableReason;
    final bodySmall = Theme.of(context).textTheme.bodySmall;
    // The minus is one char wider than the total: scale down at huge text
    // instead of overflowing. LTR keeps the minus in front under RTL too.
    final total = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerEnd,
      child: Text(trailing, textDirection: TextDirection.ltr, style: bodySmall),
    );
    return Column(
      children: <Widget>[
        seekBar,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(elapsed, style: bodySmall),
              if (reason == null)
                Flexible(child: total)
              else ...<Widget>[
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      reason,
                      key: const ValueKey<String>('nowPlayingSeekReason'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 72),
                  child: total,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
