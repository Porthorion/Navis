part of 'now_playing_screen.dart';

const _kSeekSemanticsStepMs = 10000;

class _SeekBar extends ConsumerStatefulWidget {
  const new({required this.playback});

  final PlaybackSnapshot playback;

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  double? _draggingValue;
  late final _seekDrag = SeekDragPreview(() => ref.read(audioHandlerProvider));

  @override
  void dispose() {
    _seekDrag.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(_SeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playback.currentSongId != oldWidget.playback.currentSongId ||
        widget.playback.currentIndex != oldWidget.playback.currentIndex) {
      _seekDrag.cancel();
      _draggingValue = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final position = watchDisplayedPlaybackPosition(ref, widget.playback);
    final seekOk = !ref.watch(castFeatureUnavailableProvider(CastFeature.seek));
    final bufferState =
        ref.watch(playbackBufferStateProvider).asData?.value ??
        const PlaybackBufferState.idle();
    final duration = widget.playback.duration;
    final durationMs = duration.inMilliseconds;
    final positionMs = position.inMilliseconds;

    final sliderValue =
        _draggingValue ??
        (durationMs > 0
            ? positionMs.toDouble().clamp(0, durationMs.toDouble())
            : 0.0);
    final sliderMax = durationMs > 0 ? durationMs.toDouble() : 1.0;
    final bufferedValue = resolveBufferedSeekValue(
      currentSongId: widget.playback.currentSongId,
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

    return Column(
      children: <Widget>[
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            trackShape: resolveAheadTrackShape(
              context,
              currentSongId: widget.playback.currentSongId,
              bufferState: bufferState,
              duration: duration,
              max: sliderMax,
            ),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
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
                    final handler = ref.read(audioHandlerProvider);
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
                    final handler = ref.read(audioHandlerProvider);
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
                sliderKey: const ValueKey('nowPlayingSeekSlider'),
                value: sliderValue.clamp(0, sliderMax),
                secondaryTrackValue: bufferedValue,
                secondaryActiveColor: resolveBufferedSeekColor(context),
                max: sliderMax,
                semanticFormatterCallback: (value) {
                  final pos = Duration(milliseconds: value.round());
                  return '${formatDuration(pos)} of ${formatDuration(widget.playback.duration)}';
                },
                onChanged: !seekOk
                    ? null
                    : (value) {
                        _seekDrag.changed(value);
                        setState(() => _draggingValue = value);
                      },
                onChangeEnd: (value) {
                  _seekDrag.finish();
                  setState(() => _draggingValue = null);
                  final handler = ref.read(audioHandlerProvider);
                  if (handler == null) {
                    return;
                  }
                  NavisHaptics.tick(HapticCategory.slidersAndRulers);
                  unawaited(
                    handler.seek(Duration(milliseconds: value.round())),
                  );
                },
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                formatDuration(
                  _draggingValue != null
                      ? Duration(milliseconds: _draggingValue!.round())
                      : position,
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                formatDuration(duration),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
