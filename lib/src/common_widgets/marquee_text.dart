import 'dart:async';

import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/utils/metadata_normalization.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// Calm travel speed of a scrolling title, in logical pixels per second.
const double kMarqueeSpeed = 35;

/// How long a scrolling title rests at its start before moving.
const Duration kMarqueeStartPause = Duration(milliseconds: 1750);

/// How long a scrolling title rests at its end before jumping back.
const Duration kMarqueeEndPause = Duration(milliseconds: 800);

/// A single-line [Text] that scrolls sideways when it is wider than the space
/// it gets.
///
/// A title that fits is a plain [Text]. A longer one rests at its start,
/// scrolls to its end at [kMarqueeSpeed], rests again, snaps back and repeats.
/// The ticker runs only while the title is on screen (a covered route or tab
/// mutes it through [TickerMode]; [VisibilityDetector] stops it when scrolled
/// away), and the full title is always the semantics label.
///
/// Whenever it is not moving (inactive, reduced motion, the pause before each
/// pass and after the last one) a truncated title shows its *still form*: the
/// base ellipsized and the trailing version kept whole, such as
/// "Song Name That Is L… (Radio Edit)", split by [splitTitleVersion] on the
/// same line. With Keep Song Versions Visible off
/// ([NavisDensityScope.keepTitleVersionOf]) the still form is one plain
/// ellipsis at the end, as for a credit.
///
/// With [maxLines] 2 the title wraps instead and never scrolls: a truncated
/// one fills two lines and ends in one ellipsis, keeping a long version whole
/// at the end of line 2 by the same rule. Phone rows use it; their height is
/// reserved by `trackRowReservedHeight`.
///
/// [passes] limits how many times it scrolls before resting (null repeats for
/// as long as it is shown), for text that stays on screen for long stretches.
/// An inactive title ([active] false) never scrolls and creates no ticker, so
/// long lists only move the rows that are hovered or playing.
class MarqueeText extends StatelessWidget {
  const new(
    this.text, {
    required this.style,
    this.passes,
    this.active = true,
    this.maxLines = 1,
    this.textAlign = TextAlign.start,
    this.strutStyle,
    super.key,
  }) : assert(maxLines == 1 || maxLines == 2, 'One or two lines.');

  final String text;
  final TextStyle style;
  final int? passes;
  final bool active;

  /// 1 (scrolls when [active]) or 2 (wraps, never scrolls).
  final int maxLines;

  /// Alignment of a title that fits; a truncated one fills its width.
  final TextAlign textAlign;
  final StrutStyle? strutStyle;

  @override
  Widget build(BuildContext context) {
    final still = _VersionKeepingLine(
      text: text,
      style: style,
      textAlign: textAlign,
      strutStyle: strutStyle,
      maxLines: maxLines,
      keepVersion: NavisDensityScope.keepTitleVersionOf(context),
    );
    if (maxLines > 1 || !active || MotionPolicy.of(context).reduceMotion) {
      return still;
    }
    final painter = _painter(context, text, style, strutStyle)..layout();
    final textWidth = painter.width.ceilToDouble();
    final lineHeight = painter.height;
    painter.dispose();
    return LayoutBuilder(
      builder: (context, constraints) {
        final overflow = textWidth - constraints.maxWidth;
        if (!constraints.hasBoundedWidth || overflow <= 0) {
          return _oneLine(text, style, textAlign, strutStyle);
        }
        return Semantics(
          label: text,
          excludeSemantics: true,
          child: SizedBox(
            height: lineHeight,
            child: _MarqueeScroller(
              text: text,
              style: style,
              strutStyle: strutStyle,
              textWidth: textWidth,
              overflow: overflow,
              passes: passes,
              still: still,
            ),
          ),
        );
      },
    );
  }
}

/// The direction of [text]'s first strong character, [fallback] when it has
/// none (digits, punctuation): a line follows its own script, not the app's.
TextDirection firstStrongDirection(String text, TextDirection fallback) =>
    Bidi.startsWithRtl(text)
    ? TextDirection.rtl
    : Bidi.startsWithLtr(text)
    ? TextDirection.ltr
    : fallback;

TextPainter _painter(
  BuildContext context,
  String text,
  TextStyle style,
  StrutStyle? strutStyle, [
  int? maxLines = 1,
]) => TextPainter(
  text: TextSpan(
    text: text,
    style: DefaultTextStyle.of(context).style.merge(style),
  ),
  textDirection: Directionality.of(context),
  textScaler: MediaQuery.textScalerOf(context),
  strutStyle: strutStyle,
  maxLines: maxLines,
);

/// Height of one line of [style] in [context], measured like [MarqueeText]
/// lays it out (ambient style merge, text scale, strut).
double textLineHeight(
  BuildContext context,
  TextStyle style, [
  StrutStyle? strutStyle,
]) {
  final painter = _painter(context, 'A', style, strutStyle)..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

/// Width of the longest unbreakable run (word) of [text]: a column at least
/// this wide never breaks a word across two lines.
double textMinIntrinsicWidth(
  BuildContext context,
  String text,
  TextStyle style,
) {
  final painter = _painter(
    context,
    text,
    MediaQuery.boldTextOf(context)
        ? style.copyWith(fontWeight: FontWeight.bold)
        : style,
    null,
    // One line would report the whole string as unbreakable.
    null,
  )..layout();
  final width = painter.minIntrinsicWidth;
  painter.dispose();
  return width;
}

Text _oneLine(
  String text,
  TextStyle style,
  TextAlign textAlign,
  StrutStyle? strutStyle, [
  TextDirection? textDirection,
]) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: style,
  textAlign: textAlign,
  strutStyle: strutStyle,
  textDirection: textDirection,
);

/// The title at rest. Without a version, when it fits, with a credit
/// ("feat. X", "From X") or with a version over [_maxSuffixShare] of the
/// width, a plain [Text] with one ellipsis; otherwise a truncated title
/// ellipsizes only its base and keeps its version whole.
class _VersionKeepingLine extends StatelessWidget {
  const new({
    required this.text,
    required this.style,
    required this.textAlign,
    required this.strutStyle,
    required this.maxLines,
    required this.keepVersion,
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final StrutStyle? strutStyle;
  final int maxLines;

  /// The Keep Song Versions Visible setting; off is always the plain form.
  final bool keepVersion;

  /// Share of the width a version may take before the whole title gets one
  /// plain ellipsis instead.
  static const double _maxSuffixShare = 0.55;

  @override
  Widget build(BuildContext context) {
    final plain = maxLines > 1
        ? Text(
            text,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: style,
            textAlign: textAlign,
            strutStyle: strutStyle,
          )
        : _oneLine(text, style, textAlign, strutStyle);
    if (!keepVersion) return plain;
    final (:base, :suffix) = splitTitleVersion(text);
    if (suffix.isEmpty || isTitleCredit(suffix)) return plain;
    if (maxLines > 1) return _twoLines(context, plain, base, suffix);
    final painter = _painter(context, text, style, strutStyle)..layout();
    final textWidth = painter.width.ceilToDouble();
    painter.dispose();
    final suffixPainter = _painter(context, suffix, style, strutStyle)
      ..layout();
    final suffixWidth = suffixPainter.width.ceilToDouble();
    suffixPainter.dispose();
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth ||
            textWidth <= constraints.maxWidth ||
            suffixWidth > constraints.maxWidth * _maxSuffixShare) {
          return plain;
        }
        // Follow the base's first strong character, not the surrounding
        // layout or a foreign-script version word.
        final direction = firstStrongDirection(
          base,
          Directionality.of(context),
        );
        return Semantics(
          label: text,
          excludeSemantics: true,
          child: Row(
            textDirection: direction,
            children: [
              Flexible(
                child: _oneLine(
                  base,
                  style,
                  TextAlign.start,
                  strutStyle,
                  direction,
                ),
              ),
              _oneLine(suffix, style, TextAlign.start, strutStyle, direction),
            ],
          ),
        );
      },
    );
  }

  /// Two lines: a title that fits wraps as is; otherwise the base is cut at
  /// the largest grapheme count whose "base… version" still lays out in two
  /// lines, so the version ends line 2 whole. Laying candidates out (rather
  /// than reading line geometry) is right for RTL, emoji and clusters.
  Widget _twoLines(
    BuildContext context,
    Widget plain,
    String base,
    String suffix,
  ) {
    final suffixPainter = _painter(context, suffix, style, strutStyle)
      ..layout();
    final suffixWidth = suffixPainter.width.ceilToDouble();
    suffixPainter.dispose();
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (!constraints.hasBoundedWidth ||
            suffixWidth > maxWidth * _maxSuffixShare) {
          return plain;
        }
        final painter = _painter(context, text, style, strutStyle, maxLines);
        bool fits(String candidate) {
          painter
            ..text = TextSpan(
              text: candidate,
              style: DefaultTextStyle.of(context).style.merge(style),
            )
            ..layout(maxWidth: maxWidth);
          return !painter.didExceedMaxLines;
        }

        final graphemes = base.characters;
        final cut = fits(text)
            ? null
            // ponytail: binary search per build, cache per width if row-build
            // cost shows up in profiling.
            : () {
                var low = 0;
                var high = graphemes.length;
                while (low < high) {
                  final mid = (low + high + 1) ~/ 2;
                  if (fits('${_cut(graphemes, mid)}$suffix')) {
                    low = mid;
                  } else {
                    high = mid - 1;
                  }
                }
                return '${_cut(graphemes, low)}$suffix';
              }();
        painter.dispose();
        if (cut == null) return plain;
        // Follow the base's first strong character, not the surrounding
        // layout or a foreign-script version word.
        final direction = firstStrongDirection(
          base,
          Directionality.of(context),
        );
        return Semantics(
          label: text,
          excludeSemantics: true,
          child: Text(
            cut,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: style,
            textAlign: TextAlign.start,
            strutStyle: strutStyle,
            textDirection: direction,
          ),
        );
      },
    );
  }

  static String _cut(Characters base, int count) =>
      '${base.take(count).toString().trimRight()}…';
}

class _MarqueeScroller extends StatefulWidget {
  const new({
    required this.text,
    required this.style,
    required this.strutStyle,
    required this.textWidth,
    required this.overflow,
    required this.passes,
    required this.still,
  });

  final String text;
  final TextStyle style;
  final StrutStyle? strutStyle;
  final double textWidth;

  /// Shown at rest: the start pause and after the last pass.
  final Widget still;

  /// How far the text must travel to show its end.
  final double overflow;

  final int? passes;

  @override
  State<_MarqueeScroller> createState() => _MarqueeScrollerState();
}

class _MarqueeScrollerState extends State<_MarqueeScroller>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  final Key _visibilityKey = UniqueKey();
  bool _visible = true;
  bool _done = false;
  Duration _travel = Duration.zero;

  @override
  void initState() {
    super.initState();
    _configure();
  }

  @override
  void didUpdateWidget(_MarqueeScroller oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.overflow != widget.overflow ||
        oldWidget.text != widget.text ||
        oldWidget.passes != widget.passes) {
      _configure();
    }
  }

  void _configure() {
    _travel = Duration(
      microseconds: (widget.overflow / kMarqueeSpeed * 1e6).round(),
    );
    _controller.duration = kMarqueeStartPause + _travel + kMarqueeEndPause;
    _controller.value = 0;
    _done = false;
    _sync();
  }

  void _sync() {
    if (_visible) {
      if (_done || _controller.isAnimating) return;
      final passes = widget.passes;
      if (passes == null) {
        _controller.repeat();
      } else {
        unawaited(
          _controller.repeat(count: passes).orCancel.then((_) {
            if (!mounted) return;
            // Rest at the start, where the text begins.
            _done = true;
            _controller.value = 0;
          }, onError: (Object _) {}),
        );
      }
    } else {
      _controller.stop();
    }
  }

  void _visibilityChanged(VisibilityInfo info) {
    if (!mounted) return;
    _visible = info.visibleFraction > 0;
    _sync();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Distance scrolled at [t] in 0..1 of the cycle: rest, travel, rest.
  double _offsetAt(double t) {
    final total = _controller.duration!.inMicroseconds;
    final elapsed = t * total;
    final start = kMarqueeStartPause.inMicroseconds;
    final travel = _travel.inMicroseconds;
    if (elapsed <= start) return 0;
    if (elapsed >= start + travel) return widget.overflow;
    return (elapsed - start) / travel * widget.overflow;
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return VisibilityDetector(
      key: _visibilityKey,
      onVisibilityChanged: _visibilityChanged,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          // The full text is built once; only the offset changes per frame.
          child: Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: widget.style,
            strutStyle: widget.strutStyle,
          ),
          builder: (context, full) {
            final offset = _offsetAt(_controller.value);
            // At rest the version-keeping line; the end of the full text, and
            // so the version, is in view whenever it moves or pauses at its end.
            if (offset == 0) return widget.still;
            return ClipRect(
              child: OverflowBox(
                alignment: AlignmentDirectional.centerStart,
                minWidth: 0,
                maxWidth: widget.textWidth,
                child: Transform.translate(
                  offset: Offset((rtl ? 1 : -1) * offset, 0),
                  child: full,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
