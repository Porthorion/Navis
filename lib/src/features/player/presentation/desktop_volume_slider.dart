import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// A desktop volume slider with a floating percentage tooltip that tracks the
/// thumb position while the user is dragging.
///
/// The tooltip is a small rounded pill (e.g. "72 %") floating above the slider
/// thumb. It appears on interaction and fades out smoothly when the user
/// releases the slider.
class DesktopVolumeSlider extends StatefulWidget {
  const new({
    super.key,
    required this.volume,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onMuteToggle,
    required this.semanticLabel,
    required this.muteTooltip,
    required this.unmuteTooltip,
    this.compact = false,
    this.expanded = false,
    this.dense = false,
    this.enabled = true,
    this.disabledTooltip,
  });

  /// Current volume in the range [0, 1].
  final double volume;

  /// Fires continuously as the slider is dragged.
  final ValueChanged<double> onChanged;

  /// Fires once when the user finishes dragging.
  final ValueChanged<double> onChangeEnd;

  /// Fires when the mute/unmute icon button is tapped.
  final VoidCallback onMuteToggle;

  final String semanticLabel;
  final String muteTooltip;
  final String unmuteTooltip;

  /// When true, uses smaller sizing (for now-playing transport).
  final bool compact;

  /// When true, fills the available width instead of using a fixed preset.
  final bool expanded;

  /// When true, the mute button is 36 px square instead of 40 (short windows).
  final bool dense;

  /// When false the slider and mute button are inert (the volume is owned
  /// elsewhere, such as a cast receiver); [disabledTooltip] explains why.
  final bool enabled;
  final String? disabledTooltip;

  /// The mute button's glyph for [volume].
  static IconData iconFor(double volume) => volume <= 0.01
      ? Icons.volume_off_rounded
      : (volume < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded);

  @override
  State<DesktopVolumeSlider> createState() => _DesktopVolumeSliderState();
}

class _DesktopVolumeSliderState extends State<DesktopVolumeSlider>
    with SingleTickerProviderStateMixin {
  bool _isDragging = false;
  bool _isHovering = false;
  double _dragValue = 0;

  late final AnimationController _tooltipFade;

  @override
  void initState() {
    super.initState();
    _tooltipFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
  }

  @override
  void didUpdateWidget(DesktopVolumeSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A disabled slider never reports the end of a drag, so it ends here,
    // without sending anything.
    if (!widget.enabled && _isDragging) {
      _isDragging = false;
      _tooltipFade.value = 0;
    }
  }

  @override
  void dispose() {
    _tooltipFade.dispose();
    super.dispose();
  }

  void _onChangeStart(double value) {
    setState(() {
      _isDragging = true;
      _dragValue = value;
    });
    _tooltipFade.forward();
  }

  void _onChanged(double value) {
    setState(() {
      _dragValue = value;
    });
    widget.onChanged(value);
  }

  void _onChangeEnd(double value) {
    widget.onChangeEnd(value);
    setState(() => _isDragging = false);
    _tooltipFade.reverse();
  }

  void _onEnter() {
    if (!_isHovering) {
      setState(() => _isHovering = true);
    }
  }

  void _onExit() {
    if (_isHovering) {
      setState(() => _isHovering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = widget.compact;
    final displayVolume = _isDragging ? _dragValue : widget.volume;
    final percent = (displayVolume * 100).round();
    final trackHeight = compact ? 2.4 : 2.8;
    final thumbRadius = compact ? 4.8 : 5.5;
    final overlayRadius = compact ? 10.0 : 12.0;
    final sliderWidth = compact ? 140.0 : 188.0;

    final control = Row(
      children: <Widget>[
        IconButton(
          iconSize: compact ? 18 : 20,
          visualDensity: widget.dense
              ? VisualDensity.standard
              : VisualDensity.compact,
          style: widget.dense
              ? IconButton.styleFrom(
                  minimumSize: const Size.square(36),
                  maximumSize: const Size.square(36),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              : null,
          tooltip: !widget.enabled && widget.disabledTooltip != null
              ? widget.disabledTooltip
              : widget.volume <= 0.001
              ? widget.unmuteTooltip
              : widget.muteTooltip,
          onPressed: widget.enabled ? widget.onMuteToggle : null,
          icon: Icon(
            DesktopVolumeSlider.iconFor(widget.volume),
            color: colors.onSurfaceVariant,
          ),
        ),
        SizedBox(width: compact ? 0 : 2),
        Expanded(
          child: MouseRegion(
            onEnter: (_) => _onEnter(),
            onExit: (_) => _onExit(),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final trackWidth = constraints.maxWidth;
                // Horizontal offset of the thumb center relative to the track.
                final thumbOffset = trackWidth * displayVolume;
                // Disabled: the level is not known, so none is claimed.
                final showTooltip =
                    widget.enabled && (_isDragging || _isHovering);

                final slider = SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: trackHeight,
                    thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: thumbRadius,
                    ),
                    overlayShape: RoundSliderOverlayShape(
                      overlayRadius: overlayRadius,
                    ),
                  ),
                  child: Semantics(
                    label: widget.semanticLabel,
                    value: widget.enabled ? '$percent%' : null,
                    child: NavisSlider(
                      value: displayVolume,
                      min: 0,
                      max: 1,
                      semanticFormatterCallback: (value) =>
                          widget.enabled ? '${(value * 100).round()}%' : '',
                      onChangeStart: widget.enabled ? _onChangeStart : null,
                      onChanged: widget.enabled ? _onChanged : null,
                      onChangeEnd: widget.enabled ? _onChangeEnd : null,
                    ),
                  ),
                );
                final disabledReason = widget.enabled
                    ? null
                    : widget.disabledTooltip;

                return Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    if (disabledReason != null)
                      Tooltip(message: disabledReason, child: slider)
                    else
                      slider,
                    // Floating percentage tooltip.
                    if (showTooltip)
                      Positioned(
                        left: thumbOffset - 16,
                        top: -28,
                        child: IgnorePointer(
                          child: FadeTransition(
                            opacity: _isDragging
                                ? const AlwaysStoppedAnimation(1)
                                : _tooltipFade,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colors.inverseSurface,
                                borderRadius: NavisShapeData.of(context)
                                    .scaledAll(6),
                              ),
                              child: Text(
                                '$percent%',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: colors.onInverseSurface,
                                      height: 1.2,
                                    ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
    if (widget.expanded) {
      return control;
    }
    return SizedBox(width: sliderWidth, child: control);
  }
}
