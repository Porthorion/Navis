import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// Gap between the cover and every edge of the phone mini player card.
const double kMiniDockInset = 8;

/// How the phone mini player sits above the navigation bar. The stored key is
/// one of `AppSettingsModel.miniPlayerStyles`.
enum MiniDockStyle {
  /// A rounded card that floats above the navigation bar.
  floating,

  /// A full-width strip sitting on the navigation bar.
  docked,

  /// A slimmer floating card: cover, title and play.
  compact;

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

/// The geometry of [style]. [gestureFloor] is the extra bottom clearance a
/// floating card needs where no navigation bar covers the system gesture
/// area; docked ignores it.
MiniDockGeometry miniDockGeometry(
  MiniDockStyle style, {
  double gestureFloor = 0,
}) {
  if (style == MiniDockStyle.docked) {
    return (
      cardHeight: 64,
      coverExtent: 48,
      side: 0,
      top: 0,
      bottom: 0,
      slotHeight: 64,
    );
  }
  final compact = style == MiniDockStyle.compact;
  final card = compact ? 56.0 : 64.0;
  const top = 4.0;
  final bottom = math.max<double>(8, gestureFloor);
  return (
    cardHeight: card,
    coverExtent: compact ? 40 : 48,
    side: 12,
    top: top,
    bottom: bottom,
    slotHeight: card + top + bottom,
  );
}

/// Corner radius of the card around a [coverExtent] px cover drawn in
/// [coverShape]: the cover's own radius plus [kMiniDockInset], so the corners
/// stay concentric.
double miniDockCardRadius(String coverShape, double coverExtent) =>
    (coverShape == 'circle'
        ? coverExtent / 2
        : artworkBorderRadius(coverShape, extent: coverExtent).topLeft.x) +
    kMiniDockInset;

/// The surface of the floating and compact mini player: raised on the page
/// colour, a hairline ring on OLED, no shadow on OLED or Flat Surfaces. It
/// clips its child so ripples and the progress bar follow the corners.
class MiniDockCard extends StatelessWidget {
  const new({required this.radius, required this.child, super.key});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = NavisColorStyleData.of(context);
    final oled = style.oled;
    return Material(
      color: oled ? cs.surface : cs.surfaceContainerHigh,
      elevation: oled || style.flatSurfaces ? 0 : 3,
      shadowColor: cs.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: oled
            ? BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5))
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
