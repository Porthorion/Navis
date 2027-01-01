import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// Gap between the cover and every edge of the phone mini player card.
const double kMiniDockInset = 8;

/// How the phone mini player sits above the navigation bar. The stored key is
/// one of `AppSettingsModel.miniPlayerStyles` (floating, compact or docked).
enum MiniDockStyle {
  /// A rounded card that floats above the navigation bar.
  floating,

  /// A full-width strip sitting on the navigation bar.
  docked,

  /// A slimmer floating card: cover, title and play.
  compact;

  /// Sits full width on the navigation bar: a phone Mini Player Style choice,
  /// also used by desktop, rail and compact-wide strips.
  bool get isDocked => this == docked;

  /// The slimmer floating card.
  bool get isCompact => this == compact;

  /// The style stored under [key]; an unknown key reads as [floating].
  static MiniDockStyle fromKey(String key) =>
      values.asNameMap()[key] ?? floating;
}

/// Pure layout numbers of a [MiniDockStyle]: the card, the cover inside it,
/// the margins around it and the `slotHeight` the sheet and page reserve.
typedef MiniDockGeometry = ({
  double cardHeight,
  double coverExtent,
  double side,
  double top,
  double bottom,
  double slotHeight,
});

/// Widest tablet card; a pane wider than this plus the side margins centres it.
const double kTabletDockMaxWidth = 760;

/// The geometry of [style]. [gestureFloor] is the extra bottom clearance a
/// floating card needs where no navigation bar covers the system gesture
/// area; docked ignores it. A non-null [paneWidth] is a tablet (wide) card:
/// taller, 16 px above the bar and at most [kTabletDockMaxWidth] wide,
/// centred in the pane. [merged] is the player row of the merged nav + player
/// object (#1325): the same card with no margin above or below, because the
/// object's own surface surrounds it.
MiniDockGeometry miniDockGeometry(
  MiniDockStyle style, {
  double gestureFloor = 0,
  double? paneWidth,
  bool merged = false,
}) {
  final compact = style.isCompact;
  if (style.isDocked) {
    return (
      cardHeight: 64,
      coverExtent: 48,
      side: 0,
      top: 0,
      bottom: 0,
      slotHeight: 64,
    );
  }
  final wide = paneWidth != null;
  final card = compact ? 56.0 : (wide ? 72.0 : 64.0);
  final top = merged ? 0.0 : 4.0;
  final bottom = merged ? 0.0 : math.max<double>(wide ? 16 : 8, gestureFloor);
  return (
    cardHeight: card,
    coverExtent: compact ? 40 : (wide ? 56 : 48),
    // 24 is ContentLayout.padding at >= 600.
    side: wide
        ? math.max<double>(24, (paneWidth - kTabletDockMaxWidth) / 2)
        : 12,
    top: top,
    bottom: bottom,
    slotHeight: card + top + bottom,
  );
}

double _coverRadius(String coverShape, double extent) => coverShape == 'circle'
    ? extent / 2
    : artworkBorderRadius(coverShape, extent: extent).topLeft.x;

/// Corner radius of the card around a [coverExtent] px cover drawn in
/// [coverShape]: the cover's own radius plus [kMiniDockInset], so the corners
/// stay concentric.
double miniDockCardRadius(String coverShape, double coverExtent) =>
    _coverRadius(coverShape, coverExtent) + kMiniDockInset;

/// Centreline radius of the Cover Ring around an [art] px cover: the cover's
/// own radius plus a 2.5 px gap and half the stroke.
double miniCoverRingRadius(String coverShape, double art) =>
    _coverRadius(coverShape, art) + 2.5 + kMiniRingStroke / 2;

/// The mini player card's fill: raised on the page colour. On OLED it is the
/// scheme's own top surface (#121212 in Neutral) so the card reads off the
/// black page, next to its hairline. Popovers and cards that sit beside the
/// dock reuse it.
Color miniDockFill(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return NavisColorStyleData.of(context).oled
      ? cs.surfaceContainerHighest
      : cs.surfaceContainerHigh;
}

/// The fill of the Docked strip and of the flat page block above it (one tone,
/// so OLED shows no seam): the surface the strip has always had.
Color dockedStripFill(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return NavisColorStyleData.of(context).oled
      ? cs.surface
      : cs.surfaceContainerHigh;
}

/// Tells the [MiniDockCard] below it that a page card is drawn under it (the
/// "one dock" of Settings and Search, S-M1): the mini player then paints no
/// fill, shadow or ring of its own and the page card owns the whole surface.
class MiniDockSeam extends InheritedWidget {
  const new({required this.merged, required super.child, super.key});

  final bool merged;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MiniDockSeam>()?.merged ??
      false;

  @override
  bool updateShouldNotify(MiniDockSeam oldWidget) => merged != oldWidget.merged;
}

/// The surface of the floating and compact mini player: raised on the page
/// colour, with a hairline ring on OLED and an outline on Flat Surfaces, which
/// both drop the shadow. It clips its child so ripples and the progress bar
/// follow the corners. Under a merged [MiniDockSeam] it is transparent (shape
/// and clip unchanged). [flat] is the Docked page block.
class MiniDockCard extends StatelessWidget {
  const new({
    required this.radius,
    required this.child,
    this.flat = false,
    this.shadow = true,
    super.key,
  });

  final double radius;
  final Widget child;

  /// The Docked page block: full width, no corners, no shadow, the strip's
  /// fill and a hairline on top ([dockedStripFill]).
  final bool flat;

  /// Off for a copy laid over an already raised card: two shadows would add up.
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = NavisColorStyleData.of(context);
    final oled = style.oled;
    final shape = BorderRadius.circular(radius);
    if (flat) {
      return Material(
        color: dockedStripFill(context),
        elevation: 0,
        shape: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: child,
      );
    }
    if (MiniDockSeam.of(context)) {
      return Material(
        type: MaterialType.transparency,
        shape: RoundedRectangleBorder(borderRadius: shape),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
    }
    return Material(
      color: miniDockFill(context),
      elevation: !shadow || oled || style.flatSurfaces ? 0 : 3,
      shadowColor: cs.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: shape,
        // Flat: outlined like the other flat panels, so rows scrolling under
        // the card stay apart from it without the halo and lift.
        side: style.flatSurfaces
            ? BorderSide(color: cs.outlineVariant)
            : oled
            ? BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5))
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// What Player Separation draws inside the merged nav + player object
/// (#1325), as children of a [Stack] the size of the object: `plate` is a
/// tonal plate inset in the [playerRow] (dp tall), `divider` a hairline under
/// it that fades with [both] (0..1, how much of the two rows shows), `none`
/// nothing. [radius] is the object's corner radius. The shell and the
/// Appearance preview share it.
List<Widget> mergedDockSeparation(
  ColorScheme cs, {
  required String separation,
  required double radius,
  required double playerRow,
  double both = 1,
}) => <Widget>[
  if (separation == 'plate')
    Positioned(
      key: const ValueKey<String>('mergedDockPlate'),
      left: 4,
      right: 4,
      top: 4,
      height: math.max(0, playerRow - 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(math.max(radius - 4, 0)),
        ),
      ),
    ),
  if (separation == 'divider' && both > 0)
    Positioned(
      key: const ValueKey<String>('mergedDockDivider'),
      left: radius,
      right: radius,
      top: playerRow - 0.5,
      height: 1,
      child: ColoredBox(color: cs.outlineVariant.withValues(alpha: 0.5 * both)),
    ),
];

/// Where the phone mini player shows the song position. The stored key is one
/// of `AppSettingsModel.miniPlayerProgressStyles`.
enum MiniProgressStyle {
  /// A thin ring around the play button.
  ring,

  /// A line along the bottom edge of the card (the bar of every other strip).
  edgeLine,

  /// The card fills with the accent from the start edge.
  fill,

  /// A ring around the cover.
  coverRing,

  /// No progress.
  off;

  /// The style stored under [key]; an unknown key reads as [ring].
  static MiniProgressStyle fromKey(String key) =>
      values.asNameMap()[key] ?? ring;
}

/// The played share of a song, 0..1; an unknown or zero [dur] reads as 0.
double miniProgressFraction(Duration pos, Duration dur) => dur <= Duration.zero
    ? 0
    : (pos.inMicroseconds / dur.inMicroseconds).clamp(0.0, 1.0);

/// Stroke of the progress rings.
const double kMiniRingStroke = 2.5;

/// The rounded-rectangle outline of [r] with corner [radius], starting at the
/// top centre and running clockwise. A circle box with `radius` = half its
/// side is a circle.
Path miniProgressRingPath(Rect r, double radius) {
  final k = math.min(radius, math.min(r.width, r.height) / 2);
  const quarter = math.pi / 2;
  Rect corner(double l, double t) => Rect.fromLTWH(l, t, 2 * k, 2 * k);
  return Path()
    ..moveTo(r.center.dx, r.top)
    ..lineTo(r.right - k, r.top)
    ..arcTo(corner(r.right - 2 * k, r.top), -quarter, quarter, false)
    ..lineTo(r.right, r.bottom - k)
    ..arcTo(corner(r.right - 2 * k, r.bottom - 2 * k), 0, quarter, false)
    ..lineTo(r.left + k, r.bottom)
    ..arcTo(corner(r.left, r.bottom - 2 * k), quarter, quarter, false)
    ..lineTo(r.left, r.top + k)
    ..arcTo(corner(r.left, r.top), math.pi, quarter, false)
    ..close();
}

/// A progress ring filling its box clockwise from the top: the full [track],
/// then [color] up to [value]. The stroke centreline sits half a stroke inside
/// the box; [cornerRadius] is that centreline's radius. The value is drawn
/// as given (a skip must jump, not sweep back).
class MiniProgressRingPainter extends CustomPainter {
  const new({
    required this.value,
    required this.cornerRadius,
    required this.track,
    required this.color,
  });

  final double value;
  final double cornerRadius;
  final Color track;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = miniProgressRingPath(
      (Offset.zero & size).deflate(kMiniRingStroke / 2),
      cornerRadius,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = kMiniRingStroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, paint..color = track);
    if (value <= 0) return;
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * value.clamp(0.0, 1.0)),
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(MiniProgressRingPainter old) =>
      old.value != value ||
      old.cornerRadius != cornerRadius ||
      old.track != track ||
      old.color != color;
}

/// Alpha of the Fill variant's tint, the largest the artist line (onSurface
/// at 60 %) survives: dark and OLED keep 4.5:1, Light loses at most 0.15 of
/// its own contrast (test-enforced over every seed and colour style).
double miniProgressFillAlpha(Brightness brightness) =>
    brightness == Brightness.light ? 0.06 : 0.05;

/// The Fill variant: [color] from the start edge to [value] of the width,
/// with a 2 px [edge] at the leading end.
class MiniProgressFillPainter extends CustomPainter {
  const new({
    required this.value,
    required this.color,
    required this.edge,
    required this.textDirection,
  });

  final double value;
  final Color color;
  final Color edge;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (value <= 0) return;
    final w = size.width * value.clamp(0.0, 1.0);
    final rtl = textDirection == TextDirection.rtl;
    final left = rtl ? size.width - w : 0.0;
    canvas.drawRect(
      Rect.fromLTWH(left, 0, w, size.height),
      Paint()..color = color,
    );
    final edgeLeft = rtl ? left : left + w - 2;
    canvas.drawRect(
      Rect.fromLTWH(edgeLeft, 0, 2, size.height),
      Paint()..color = edge,
    );
  }

  @override
  bool shouldRepaint(MiniProgressFillPainter old) =>
      old.value != value ||
      old.color != color ||
      old.edge != edge ||
      old.textDirection != textDirection;
}
