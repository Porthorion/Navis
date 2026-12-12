import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:navis/src/routing/desktop_layout.dart';

enum GridArtworkSize {
  auto,
  small,
  medium,
  large;

  static GridArtworkSize parse(String value) =>
      values.firstWhere((size) => size.name == value, orElse: () => auto);
}

enum TrackRowMode { compact, medium, wide }

/// Geometry resolved from the content pane, after navigation and padding.
@immutable
class ContentGridGeometry {
  const new({required this.columns, required this.extent, required this.gap});

  factory bounded({
    required double width,
    required double minimum,
    required double maximum,
    required double gap,
  }) {
    assert(width.isFinite && width >= 0, 'Pane width must be finite.');
    final columns = math.max(1, ((width + gap) / (minimum + gap)).floor());
    return ContentGridGeometry(
      columns: columns,
      extent: math.min(maximum, (width - (columns - 1) * gap) / columns),
      gap: gap,
    );
  }
  final int columns;
  final double extent;
  final double gap;

  double get occupiedWidth => columns * extent + (columns - 1) * gap;
}

class ContentLayout {
  const new _();

  static double padding(double width) => width < kAdaptiveMediumWidth ? 12 : 24;
  static double gap(double width) => width < kAdaptiveMediumWidth ? 8 : 12;

  static ContentGridGeometry albums(double width, GridArtworkSize size) {
    final narrow = width < kAdaptiveMediumWidth;
    final bounds = switch (size) {
      GridArtworkSize.small => narrow ? (120.0, 152.0) : (152.0, 184.0),
      GridArtworkSize.auto ||
      GridArtworkSize.medium => narrow ? (148.0, 184.0) : (180.0, 220.0),
      GridArtworkSize.large => narrow ? (172.0, 216.0) : (220.0, 268.0),
    };
    return ContentGridGeometry.bounded(
      width: width,
      minimum: bounds.$1,
      maximum: bounds.$2,
      gap: gap(width),
    );
  }

  static ContentGridGeometry artists(double width, GridArtworkSize size) {
    final narrow = width < kAdaptiveMediumWidth;
    final bounds = switch (size) {
      // The avatar fills its cell. Maxima sit above 1.5x the minimum (less
      // the gap) so the columns always fill the pane with no side slack; the
      // narrow default minimum fits three columns on a 360 dp phone.
      GridArtworkSize.small => narrow ? (80.0, 124.0) : (120.0, 186.0),
      GridArtworkSize.auto ||
      GridArtworkSize.medium => narrow ? (96.0, 148.0) : (144.0, 222.0),
      GridArtworkSize.large => narrow ? (136.0, 208.0) : (176.0, 270.0),
    };
    return ContentGridGeometry.bounded(
      width: width,
      minimum: bounds.$1,
      maximum: bounds.$2,
      gap: gap(width),
    );
  }

  /// Uniform genre cards on wide panes: 220 px up to 336 px (two columns just
  /// below the third), about 220-266 px from five columns. The maximum
  /// sits above 1.5x the minimum (less the gap), so the columns always fill
  /// the pane and the grid never centres inside the page inset.
  static ContentGridGeometry genres(double width) =>
      ContentGridGeometry.bounded(
        width: width,
        minimum: 220,
        maximum: 340,
        gap: gap(width),
      );

  /// The square card size of a horizontal album shelf: Home's album
  /// carousels and an artist page's Missing Albums. [compact] is Home's
  /// compact section density.
  static double shelfCardExtent(double width, {bool compact = false}) {
    if (width < kAdaptiveMediumWidth) return compact ? 138 : 150;
    return compact ? 152 : 164;
  }

  /// The wide (1.6:1) Made for You mix card: on phones the section width less
  /// 84 so the next card peeks, at most 340; 296 from the medium width up. With
  /// the [count] of cards known, a wider pane whose cards all fit stretches them
  /// to fill the row, at most 440, so a few mixes are not left-bunched.
  static double mixCardWidth(double width, {int count = 0}) {
    if (width < kAdaptiveMediumWidth) return math.min(width - 84, 340);
    if (count < 1) return 296;
    final slack = width - (count - 1) * gap(width);
    return count * 296 <= slack ? math.min(slack / count, 440) : 296;
  }

  static int shelfLimit(double width, double extent) =>
      math.max(1, ((width + gap(width)) / (extent + gap(width))).ceil()) * 2;

  /// Whether a detail page's content pane is wide enough for its cover-left
  /// header row. The threshold is [trackMode]'s medium one, so the header and
  /// the track rows switch together; pass the same text-scaled width.
  static bool wideDetail(double paneWidth) => paneWidth >= 720;

  /// The widest a block of running text (lyrics, an artist biography) gets;
  /// wider panes centre or start-align it instead of stretching the lines.
  static const double readingWidth = 720;

  static TrackRowMode trackMode(double width, TextScaler scaler) {
    final effectiveWidth = width / math.max(1, scaler.scale(14) / 14);
    if (effectiveWidth >= 960) return TrackRowMode.wide;
    if (effectiveWidth >= 720) return TrackRowMode.medium;
    return TrackRowMode.compact;
  }

  static ContentGridGeometry radio(double width) => width < kAdaptiveMediumWidth
      ? ContentGridGeometry(columns: 1, extent: width, gap: 12)
      : ContentGridGeometry.bounded(
          width: width,
          minimum: 280,
          maximum: 360,
          gap: 12,
        );
}
