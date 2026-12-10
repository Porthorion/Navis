import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Whether an equal-share (non-scrollable) [TabBar] of [width] can show every
/// label in full: the widest label, its [horizontalLabelPadding] and the
/// indicator slack must fit in each tab's share. Measured at the current text
/// scale, so large text switches the bar to scrollable.
bool tabLabelsFit(
  BuildContext context,
  Iterable<String> labels,
  double width,
  double horizontalLabelPadding,
) {
  final labelStyle =
      Theme.of(context).tabBarTheme.labelStyle ??
      Theme.of(context).textTheme.titleSmall ??
      const TextStyle();
  final textDirection = Directionality.of(context);
  final textScaler = MediaQuery.textScalerOf(context);
  var widestLabel = 0.0;
  var count = 0;
  for (final label in labels) {
    count++;
    final painter = TextPainter(
      text: TextSpan(text: label, style: labelStyle),
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    widestLabel = math.max(widestLabel, painter.width);
  }
  return (widestLabel + horizontalLabelPadding + 4) * count <= width;
}
