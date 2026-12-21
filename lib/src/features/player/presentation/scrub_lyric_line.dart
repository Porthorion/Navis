import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/utils/format_utils.dart';

/// What the seek scrub shows for a lyric (#1422): the active line's text, or
/// a null [text] for a gap or the intro (drawn as a dim music note). A null
/// record means draw nothing: the setting is off, the lyrics are missing,
/// loading, failed, instrumental or not synced.
typedef ScrubLyric = ({String? text});

/// Resolves the lyric to show at [target] on [songId], watching the setting
/// and [lyricsProvider]. The position lookup is [lyricsActiveLine].
ScrubLyric? watchScrubLyric(WidgetRef ref, String songId, Duration target) {
  final enabled = ref.watch(
    appSettingsProvider.select(
      (s) => s.asData?.value.lyricWhileSeeking ?? true,
    ),
  );
  if (!enabled) return null;
  final resolution = ref.watch(lyricsProvider(songId)).asData?.value;
  if (resolution == null ||
      resolution.instrumental ||
      !lyricsAreSynced(resolution.lyrics)) {
    return null;
  }
  final text = lyricsActiveLine(resolution.lyrics, target)?.value?.trim();
  return (text: text == null || text.isEmpty ? null : text);
}

const _lineSize = 17.0;
const _lineHeight = 1.25;

/// The synced lyric line at [target] under the seek time (variant B): up to
/// two lines at 17 sp, w600, with the height of two lines reserved so the
/// readout does not jump as lines change length. A new line cross-fades in
/// 130 ms (instant under Reduce Motion). Takes no space when there is nothing
/// to show, see [watchScrubLyric]. [color] defaults to the text colour.
class ScrubLyricLine extends ConsumerWidget {
  const new({
    super.key,
    required this.songId,
    required this.target,
    this.color,
  });

  final String songId;
  final Duration target;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lyric = watchScrubLyric(ref, songId, target);
    if (lyric == null) return const SizedBox.shrink();
    final base = color ?? Theme.of(context).colorScheme.onSurface;
    final style = Theme.of(context).textTheme.titleMedium?.copyWith(
      color: base,
      fontSize: _lineSize,
      fontWeight: FontWeight.w600,
      height: _lineHeight,
    );
    final text = lyric.text;
    return ExcludeSemantics(
      child: SizedBox(
        width: double.infinity,
        height:
            MediaQuery.textScalerOf(context).scale(_lineSize) * _lineHeight * 2,
        child: Align(
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: MotionPolicy.of(context).scrubLine,
            child: KeyedSubtree(
              key: ValueKey<String>(text ?? '\u266A'),
              child: text == null
                  ? Text(
                      '\u266A',
                      key: const ValueKey<String>('scrubLyricGap'),
                      style: style?.copyWith(
                        color: base.withValues(alpha: 0.5),
                      ),
                    )
                  : Text(
                      text,
                      key: const ValueKey<String>('scrubLyricLine'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: style,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The time and the lyric line in a card, for the seek bars with no big
/// readout (desktop player bar, mini player, lyrics mode). With no line to
/// show it draws nothing, unless [alwaysShowTime] (the mini player has no
/// other readout while dragging).
class ScrubReadoutBubble extends ConsumerWidget {
  const new({
    super.key,
    required this.songId,
    required this.target,
    this.alwaysShowTime = false,
  });

  final String songId;
  final Duration target;
  final bool alwaysShowTime;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (watchScrubLyric(ref, songId, target) == null && !alwaysShowTime) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return ExcludeSemantics(
      child: Material(
        key: const ValueKey<String>('scrubLyricBubble'),
        color: theme.colorScheme.surfaceContainerHigh,
        elevation: 4,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                formatDuration(target, showHours: true),
                textDirection: TextDirection.ltr,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              ScrubLyricLine(songId: songId, target: target),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows a [ScrubReadoutBubble] above [child] (a seek slider) at the thumb
/// while [target] is set. The bubble lives in the [Overlay], so it neither
/// changes the bar's height nor is clipped by it, and it stays inside the
/// window at both ends. [inset] is the slider's horizontal track inset.
class ScrubBubbleAnchor extends StatefulWidget {
  const new({
    super.key,
    required this.songId,
    required this.target,
    required this.duration,
    required this.child,
    this.inset = 0,
    this.alwaysShowTime = false,
  });

  final String? songId;
  final Duration? target;
  final Duration duration;
  final double inset;
  final bool alwaysShowTime;
  final Widget child;

  @override
  State<ScrubBubbleAnchor> createState() => _ScrubBubbleAnchorState();
}

class _ScrubBubbleAnchorState extends State<ScrubBubbleAnchor> {
  final _portal = OverlayPortalController();
  final _slider = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Shown once, after the first frame (the portal is not attached before
    // it); the overlay child is empty while nothing is dragged.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _portal.show();
    });
  }

  Widget _bubble(BuildContext context) {
    final target = widget.target;
    final songId = widget.songId;
    final box = _slider.currentContext?.findRenderObject();
    if (target == null || songId == null || box is! RenderBox || !box.hasSize) {
      return const SizedBox.shrink();
    }
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final totalMs = widget.duration.inMilliseconds;
    final fraction = totalMs > 0
        ? (target.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;
    final x =
        origin.dx +
        widget.inset +
        fraction * math.max(0, box.size.width - 2 * widget.inset);
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _BubbleLayout(Offset(x, origin.dy)),
          child: ScrubReadoutBubble(
            songId: songId,
            target: target,
            alwaysShowTime: widget.alwaysShowTime,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _bubble,
    child: KeyedSubtree(key: _slider, child: widget.child),
  );
}

/// Centres the bubble on [anchor] (the thumb, at the slider's top edge),
/// above it, clamped inside the overlay.
class _BubbleLayout extends SingleChildLayoutDelegate {
  const _BubbleLayout(this.anchor);

  final Offset anchor;

  static const _margin = 8.0;
  static const _gap = 10.0;
  static const _maxWidth = 340.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.min(constraints.maxWidth - 2 * _margin, _maxWidth),
        maxHeight: constraints.maxHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = (anchor.dx - childSize.width / 2)
        .clamp(
          _margin,
          math.max(_margin, size.width - childSize.width - _margin),
        )
        .toDouble();
    return Offset(x, math.max(_margin, anchor.dy - childSize.height - _gap));
  }

  @override
  bool shouldRelayout(_BubbleLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}
