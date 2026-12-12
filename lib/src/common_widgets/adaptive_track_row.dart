import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';

class TrackRowModeScope extends InheritedWidget {
  const new({required this.mode, required super.child, super.key});
  final TrackRowMode mode;

  static TrackRowMode? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TrackRowModeScope>()?.mode;

  @override
  bool updateShouldNotify(TrackRowModeScope oldWidget) =>
      oldWidget.mode != mode;
}

/// Whether the enclosing track row is hovered or playing.
///
/// Desktop row actions stay quiet until their row is emphasized so dense
/// tables read as lists of songs rather than columns of icons. Long titles
/// and columns scroll only while their row is [hovered] (or playing).
class TrackRowEmphasisScope extends InheritedWidget {
  const new({
    required this.emphasized,
    required super.child,
    this.hovered = false,
    super.key,
  });

  final bool emphasized;

  /// Whether a pointer is over the row (always false on touch).
  final bool hovered;

  /// False outside a shared track row.
  static bool hoveredOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<TrackRowEmphasisScope>()
          ?.hovered ??
      false;

  /// Null outside a shared track row, where actions keep full emphasis.
  static bool? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<TrackRowEmphasisScope>()
      ?.emphasized;

  @override
  bool updateShouldNotify(TrackRowEmphasisScope oldWidget) =>
      oldWidget.emphasized != emphasized || oldWidget.hovered != hovered;
}

class _TrackRowHoverRegion extends StatefulWidget {
  const new({required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  State<_TrackRowHoverRegion> createState() => _TrackRowHoverRegionState();
}

class _TrackRowHoverRegionState extends State<_TrackRowHoverRegion> {
  bool _hovered = false;

  void _setHovered(bool value) {
    if (_hovered != value) setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) => _setHovered(true),
    onExit: (_) => _setHovered(false),
    child: TrackRowEmphasisScope(
      emphasized: _hovered || widget.selected,
      hovered: _hovered,
      child: widget.child,
    ),
  );
}

/// A row title: it rests with its version visible and scrolls only when its
/// row is hovered (looping) or playing (twice). A two-line title (phones)
/// wraps instead and never scrolls.
class _TrackTitle extends StatelessWidget {
  const new({
    required this.title,
    required this.style,
    required this.selected,
    this.maxLines = 1,
  });

  final String title;
  final TextStyle style;
  final bool selected;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final hovered = TrackRowEmphasisScope.hoveredOf(context);
    return MarqueeText(
      title,
      style: style,
      maxLines: maxLines,
      active: hovered || selected,
      passes: hovered ? null : 2,
    );
  }
}

/// An artist or album cell of a wide row: scrolls only while hovered.
class _TrackMetadata extends StatelessWidget {
  const new({required this.value, required this.style});

  final String value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => MarqueeText(
    value,
    style: style,
    active: TrackRowEmphasisScope.hoveredOf(context),
  );
}

/// Phone list gutter per side (up to 8 px) that still counts as edge to edge
/// for the square selected highlight.
const _edgeToEdgeSlack = 16.0;

double _durationWidth(BuildContext context) {
  final painter = TextPainter(
    text: TextSpan(
      text: '00:00:00',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width.ceilToDouble();
  painter.dispose();
  return width;
}

/// Whether a row [width] wide (inside its padding) lays out as a compact
/// touch row: the one layout whose titles take two lines.
bool _isCompactTouch(BuildContext context, double width) =>
    ContentLayout.trackMode(width, MediaQuery.textScalerOf(context)) ==
        TrackRowMode.compact &&
    !resolveAdaptiveContextFor(context).desktopRuntime;

/// The title style of a track row, as the row builds it.
TextStyle _rowTitleStyle(ThemeData theme) =>
    (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
      fontWeight: FontWeight.w600,
    );

/// Height of the text block of a compact touch song row: [titleLines] title
/// lines, the secondary line and, with a [badge], one more line. Lines are
/// measured with [textLineHeight], the way [MarqueeText] lays the title out.
double trackRowReservedContentHeight(
  BuildContext context, {
  bool badge = false,
  int titleLines = 2,
}) {
  final theme = Theme.of(context);
  final title = textLineHeight(context, _rowTitleStyle(theme));
  final secondary = textLineHeight(
    context,
    theme.textTheme.bodySmall ?? const TextStyle(),
  );
  return titleLines * title + secondary + (badge ? secondary : 0);
}

/// Height of a compact touch row: [trackRowReservedContentHeight] inside
/// [padding], at least [minHeight] (default the Density's row height). It
/// follows the text scale, so rows with short and long titles are equally
/// tall and lists do not jump when data loads.
double trackRowReservedHeight(
  BuildContext context, {
  required EdgeInsetsGeometry padding,
  bool badge = false,
  double? minHeight,
  int titleLines = 2,
}) => math.max(
  minHeight ?? NavisDensityScope.of(context).trackRowMinHeight,
  padding.resolve(Directionality.of(context)).vertical +
      trackRowReservedContentHeight(
        context,
        badge: badge,
        titleLines: titleLines,
      ),
);

/// The height a song skeleton row of [rowWidth] takes: that of a loaded
/// compact touch row, or null where rows keep their own height.
double? trackRowSkeletonHeight(
  BuildContext context,
  double rowWidth, {
  bool badge = false,
  EdgeInsets? padding,
}) {
  padding ??= NavisDensityScope.of(context).trackRowPadding;
  return _isCompactTouch(context, rowWidth - padding.horizontal)
      ? trackRowReservedHeight(context, padding: padding, badge: badge)
      : null;
}

/// Line 2 of a compact touch row: the download mark (which carries its own
/// gap, so a hidden one costs nothing), then [metadata] in the rest.
Widget _withDownloadStatus(Widget? status, Widget metadata) => status == null
    ? metadata
    : Row(
        children: [
          status,
          Flexible(child: metadata),
        ],
      );

Widget _columns(List<Widget> children) {
  final flexes = switch (children.length) {
    3 => const [45, 25, 30],
    2 => const [65, 35],
    _ => List<int>.filled(children.length, 1),
  };
  return Row(
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const SizedBox(width: 12),
        Expanded(flex: flexes[i], child: children[i]),
      ],
    ],
  );
}

/// Presentation-only row; callers retain playback and occurrence ownership.
class AdaptiveTrackRow extends StatelessWidget {
  const new({
    required this.title,
    this.artist,
    this.album,
    this.duration,
    this.leading,
    this.leadingExtent,
    this.leadingGap = 12,
    this.actionExtent,
    this.actions,
    this.downloadStatus,
    this.badge,
    this.isRemote = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.padding,
    this.showAlbumColumn = true,
    this.titleBadge,
    this.minHeight,
    this.twoLineTitle = true,
    this.reserveBadge = false,
    super.key,
  });

  final String title;
  final String? artist;
  final String? album;
  final int? duration;
  final Widget? leading;

  /// Width of the leading slot; null follows the Density cover size.
  final double? leadingExtent;
  final double leadingGap;
  final double? actionExtent;
  final Widget? actions;

  /// A non-interactive download-state mark. Compact touch rows draw it inline
  /// on line 2, before the artist, so the title, duration and [actions] never
  /// move and [actionExtent] is ignored (the mark carries its own gap and
  /// takes no width while it shows nothing). Wider touch rows keep it in a
  /// 48 dp box before [actions] inside [actionExtent], so the column header
  /// alignment never changes.
  final Widget? downloadStatus;
  final Widget? badge;
  final bool isRemote;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;

  /// Row padding; null follows the Density setting.
  final EdgeInsetsGeometry? padding;

  /// False on an album's own track list, where every row would repeat the
  /// same album name.
  final bool showAlbumColumn;

  /// A compact status shown after the title on the same line (for example
  /// "Not on server"), so it never adds a line to the row.
  final Widget? titleBadge;

  /// Rows sized for artwork follow the Density setting (64 comfortable, 52
  /// compact); numbered lists without artwork can be denser.
  final double? minHeight;

  /// Whether a compact touch row (phones) shows up to two title lines and
  /// reserves them, so every row is equally tall. False keeps one line, for
  /// lists with fixed-height rows (Home shelves).
  final bool twoLineTitle;

  /// Reserves the [badge] line when this row has none, for lists where only
  /// some rows have one (Artist top tracks), so every row is equally tall.
  final bool reserveBadge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final density = NavisDensityScope.of(context);
    final leadingExtent = this.leadingExtent ?? density.listCover;
    final padding = this.padding ?? density.trackRowPadding;
    final minHeight = this.minHeight ?? density.trackRowMinHeight;
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final insets = padding.resolve(Directionality.of(context));
        // A row within a phone list gutter (<= 8 per side) of the safe-area
        // edges reads as edge to edge: square highlight. Inset rows (rail,
        // side panel, columns, Downloads) keep the rounded one. The safe-area
        // padding (landscape cutout, side nav bar) is not an inset; viewPadding
        // survives a SafeArea above the list.
        final edgeToEdge =
            constraints.hasBoundedWidth &&
            MediaQuery.sizeOf(context).width -
                    MediaQuery.viewPaddingOf(context).horizontal -
                    constraints.maxWidth <=
                _edgeToEdgeSlack;
        final highlightRadius = edgeToEdge
            ? BorderRadius.zero
            : NavisShapeData.of(context).mdAll;
        final width = (constraints.maxWidth - insets.horizontal).clamp(
          0.0,
          double.infinity,
        );
        final mode = ContentLayout.trackMode(
          width,
          MediaQuery.textScalerOf(context),
        );
        final titleStyle = _rowTitleStyle(theme)
            .copyWith(color: selected ? theme.colorScheme.primary : null);
        Widget metadata(String? value) => _TrackMetadata(
          value: value?.trim().isNotEmpty == true ? value! : '—',
          style: style ?? const TextStyle(),
        );
        final secondary = switch (mode) {
          TrackRowMode.compact =>
            [artist, if (showAlbumColumn) album]
                .whereType<String>()
                .where((value) => value.trim().isNotEmpty)
                .join(' · '),
          TrackRowMode.medium => showAlbumColumn ? album ?? '' : '',
          TrackRowMode.wide => '',
        };
        // Without a secondary line the Remote badge rides on the title line,
        // so remote rows keep the height and title position of local rows.
        final remoteOnTitle = isRemote && secondary.isEmpty;
        final touchCompact = _isCompactTouch(context, width);
        // The mark rides on line 2 only: rows without secondary text show it
        // only when they are two-line rows (their height is reserved), and
        // remote rows never show it, whatever the caller passes.
        final inlineStatus =
            touchCompact && !isRemote && (secondary.isNotEmpty || twoLineTitle)
            ? downloadStatus
            : null;
        final titleColumn = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: RemoteSourceMetadataLine(
                    isRemote: remoteOnTitle,
                    metadata: _TrackTitle(
                      title: title,
                      style: titleStyle,
                      selected: selected,
                    ),
                  ),
                ),
                if (titleBadge case final badge?) ...[
                  const SizedBox(width: 6),
                  Flexible(child: badge),
                ],
              ],
            ),
            if (secondary.isNotEmpty)
              _withDownloadStatus(
                inlineStatus,
                RemoteSourceMetadataLine(
                  // One line, like the wider modes' columns: rows have a fixed
                  // minimum height, so a wrapped "Artist · Album" was clipped.
                  metadata: Text(
                    secondary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                  isRemote: isRemote,
                ),
              ),
            ?badge,
          ],
        );
        final information = mode == TrackRowMode.compact
            ? titleColumn
            : _columns([
                titleColumn,
                metadata(artist),
                if (mode == TrackRowMode.wide && showAlbumColumn)
                  metadata(album),
              ]);
        final durationWidget = SizedBox(
          width: _durationWidth(context),
          child: Text(
            formatSeconds(duration, showHours: true),
            textAlign: TextAlign.right,
            maxLines: 1,
            style: style?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        );
        // The mark is inline on compact touch rows; elsewhere it rides in a
        // 48 dp box before the actions, inside [actionExtent].
        final boxedStatus = touchCompact ? null : downloadStatus;
        // Inline mark: [actionExtent] still counts the status box callers
        // reserved, so the actions take their natural width instead.
        final naturalActions = touchCompact && downloadStatus != null;
        final estimatedActions = naturalActions
            ? (actions == null
                  ? 0.0
                  : math.max(48.0, (actionExtent ?? 96) - 48))
            : actionExtent ??
                  (actions == null
                      ? 0.0
                      : mode == TrackRowMode.wide
                      ? 144
                      : 48);
        final rowActions = boxedStatus == null
            ? actions
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(child: boxedStatus),
                  ),
                  ?actions,
                ],
              );
        final availableMetadata =
            width -
            leadingExtent -
            leadingGap -
            _durationWidth(context) -
            20 -
            estimatedActions;
        final crowded =
            mode == TrackRowMode.compact &&
            (availableMetadata < 160 ||
                MediaQuery.textScalerOf(context).scale(14) > 18.2);
        // Column rows reserve at least the action width AdaptiveTrackHeader
        // reserves; otherwise narrower actions widen the flex columns and
        // every value drifts right of its heading. Wider actions keep their
        // natural width rather than overflowing.
        // Compact desktop rows reserve it too: one row's More button next to
        // another row's empty action would otherwise shift its Time.
        final Widget? actionWidget;
        if (naturalActions) {
          actionWidget = rowActions;
        } else if (actionExtent != null) {
          actionWidget = SizedBox(
            width: actionExtent,
            child: Align(alignment: Alignment.centerRight, child: rowActions),
          );
        } else if (rowActions != null &&
            (mode != TrackRowMode.compact ||
                resolveAdaptiveContextFor(context).desktopRuntime)) {
          actionWidget = ConstrainedBox(
            constraints: BoxConstraints(minWidth: estimatedActions),
            child: Align(
              alignment: Alignment.centerRight,
              widthFactor: 1,
              child: rowActions,
            ),
          );
        } else {
          actionWidget = rowActions;
        }
        final compactMobile = touchCompact && (twoLineTitle || crowded);
        final twoLines = compactMobile && twoLineTitle;
        final mobileTextWidth =
            width -
            leadingExtent -
            leadingGap -
            (actionWidget == null ? 0 : estimatedActions + 8);
        final stackControls = compactMobile
            ? mobileTextWidth < MediaQuery.textScalerOf(context).scale(96)
            : crowded;
        final compactTitle = _TrackTitle(
          title: title,
          style: titleStyle,
          selected: selected,
          maxLines: twoLines ? 2 : 1,
        );
        // Next to the more button the end inset shrinks, so its glyph sits
        // 16 dp from the edge; explicit paddings keep theirs.
        final rowPadding = twoLines && actions != null && this.padding == null
            ? EdgeInsetsDirectional.fromSTEB(
                insets.left,
                insets.top,
                insets.right - 8,
                insets.bottom,
              )
            : padding;
        final reservesBadge = badge != null || reserveBadge;
        final rowMinHeight = twoLines
            ? trackRowReservedHeight(
                context,
                padding: rowPadding,
                badge: reservesBadge,
                minHeight: minHeight,
              )
            : minHeight;
        final rowInformation = compactMobile
            ? _CompactTrackInformation(
                title: compactTitle,
                status: titleBadge,
                downloadStatus: inlineStatus,
                secondary: secondary,
                duration: formatSeconds(duration, showHours: true),
                style: style,
                isRemote: isRemote,
                badge: badge,
                reservedHeight: twoLines
                    ? trackRowReservedContentHeight(
                        context,
                        badge: reservesBadge,
                      )
                    : null,
              )
            : information;
        final body = Row(
          children: [
            SizedBox(width: leadingExtent, child: leading),
            SizedBox(width: leadingGap),
            Expanded(child: rowInformation),
            if (!stackControls && !compactMobile) ...[
              const SizedBox(width: 12),
              durationWidget,
              if (actionWidget != null) ...[
                const SizedBox(width: 8),
                actionWidget,
              ],
            ],
            if (!stackControls && compactMobile && actionWidget != null) ...[
              const SizedBox(width: 8),
              actionWidget,
            ],
          ],
        );
        return TrackRowModeScope(
          mode: mode,
          child: _TrackRowHoverRegion(
            selected: selected,
            child: Material(
              color: selected
                  ? theme.colorScheme.primary.withValues(alpha: .08)
                  : Colors.transparent,
              borderRadius: highlightRadius,
              child: InkWell(
                onTap: onTap,
                enableFeedback: false,
                onLongPress: withLongPressHaptic(onLongPress),
                onSecondaryTapDown: onSecondaryTapDown,
                borderRadius: highlightRadius,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: rowMinHeight),
                  child: Padding(
                    padding: rowPadding,
                    // The row may be taller than its content (minHeight); the
                    // highlight is the whole row, so centre the content in it.
                    child: Align(
                      alignment: Alignment.centerLeft,
                      // Shrink-wrap the height, so only minHeight (above) makes
                      // the row taller than its content.
                      heightFactor: 1,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          body,
                          if (stackControls)
                            Row(
                              children: [
                                if (!compactMobile) durationWidget,
                                const Spacer(),
                                ?actionWidget,
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Keeps duration with metadata when mobile controls crowd the title area.
class _CompactTrackInformation extends StatelessWidget {
  const new({
    required this.title,
    required this.secondary,
    required this.duration,
    required this.style,
    required this.isRemote,
    required this.badge,
    this.reservedHeight,
    this.status,
    this.downloadStatus,
  });

  /// With two-line titles: the block's height whatever the title length
  /// (a short title is centred in it). A separate duration line adds its own,
  /// so rows stay equally tall however the controls stack or wrap.
  final double? reservedHeight;

  final Widget title;

  /// The row's title badge. Narrow rows have no room for it beside the
  /// title, so it takes the duration's place on the metadata line (rows with
  /// a status have no song, hence no duration).
  final Widget? status;

  /// The download mark, drawn before the artist on the metadata line.
  final Widget? downloadStatus;
  final String secondary;
  final String duration;
  final TextStyle? style;
  final bool isRemote;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final durationStyle = style?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    double measure(String text, TextStyle? textStyle) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: textStyle),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    final durationWidth = measure(duration, durationStyle);
    final remoteWidth = isRemote
        ? measure(
                AppLocalizations.of(context)!.remoteSourceLabel,
                Theme.of(context).textTheme.labelSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ) +
              22 // Globe, icon gap, and metadata gap.
        : 0.0;
    final durationLabel = Text(
      duration,
      textAlign: TextAlign.end,
      maxLines: 1,
      style: durationStyle,
    );
    final metadata = _withDownloadStatus(
      downloadStatus,
      RemoteSourceMetadataLine(
        metadata: Text(
          secondary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
        isRemote: isRemote,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final status = this.status;
        final separateDuration =
            status == null &&
            (secondary.isNotEmpty || isRemote) &&
            constraints.maxWidth - durationWidth - 8 - remoteWidth <
                MediaQuery.textScalerOf(context).scale(24);
        final reserved = reservedHeight;
        final column = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            if (separateDuration) ...[
              metadata,
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: durationLabel,
              ),
            ] else
              Row(
                children: [
                  Expanded(child: metadata),
                  const SizedBox(width: 8),
                  if (status != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.6,
                      ),
                      child: status,
                    )
                  else
                    SizedBox(width: durationWidth, child: durationLabel),
                ],
              ),
            ?badge,
          ],
        );
        if (reserved == null) return column;
        return ConstrainedBox(
          constraints: BoxConstraints(
            minHeight:
                reserved +
                (separateDuration
                    ? textLineHeight(
                        context,
                        durationStyle ?? const TextStyle(),
                      )
                    : 0),
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: column,
          ),
        );
      },
    );
  }
}

/// Column labels for full collections; short previews deliberately omit them.
class AdaptiveTrackHeader extends StatelessWidget {
  const new({
    this.numberColumnExtent,
    this.leadingExtent,
    this.leadingGap = 12,
    this.actionExtent,
    this.handleExtent = 0,
    this.padding = const EdgeInsets.fromLTRB(12, 8, 12, 8),
    this.showAlbumColumn = true,
    super.key,
  }) : assert(
         numberColumnExtent == null ||
             (numberColumnExtent > 0 &&
                 numberColumnExtent <= (leadingExtent ?? 40)),
         'Number column must fit inside the leading area.',
       );
  final double? numberColumnExtent;

  /// Width of the leading slot; null follows the Density cover size.
  final double? leadingExtent;
  final double leadingGap;
  final double? actionExtent;

  /// Extra trailing width the rows carry beyond their actions (a reorder
  /// handle), so the labels stay over their columns.
  final double handleExtent;
  final EdgeInsetsGeometry padding;

  /// Must match the rows' [AdaptiveTrackRow.showAlbumColumn].
  final bool showAlbumColumn;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final leadingExtent =
          this.leadingExtent ?? NavisDensityScope.of(context).listCover;
      final insets = padding.resolve(Directionality.of(context));
      final mode = ContentLayout.trackMode(
        (constraints.maxWidth - insets.horizontal).clamp(0.0, double.infinity),
        MediaQuery.textScalerOf(context),
      );
      if (mode == TrackRowMode.compact) return const SizedBox.shrink();
      final l10n = AppLocalizations.of(context)!;
      Widget label(String text) => Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium,
      );
      return Padding(
        padding: padding,
        child: Row(
          children: [
            SizedBox(
              width: leadingExtent + leadingGap,
              child: numberColumnExtent == null
                  ? null
                  : Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SizedBox(
                        width: numberColumnExtent,
                        child: Center(
                          child: Semantics(
                            header: true,
                            label: l10n.trackColumnNumberDescription,
                            excludeSemantics: true,
                            child: label(l10n.trackColumnNumber),
                          ),
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: _columns([
                label(l10n.trackColumnTitle),
                label(l10n.trackColumnArtist),
                if (mode == TrackRowMode.wide && showAlbumColumn)
                  label(l10n.trackColumnAlbum),
              ]),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: _durationWidth(context),
              child: Align(
                alignment: Alignment.centerRight,
                child: label(l10n.trackColumnDuration),
              ),
            ),
            SizedBox(
              width:
                  8 +
                  (actionExtent ?? (mode == TrackRowMode.wide ? 144 : 48)) +
                  handleExtent,
            ),
          ],
        ),
      );
    },
  );
}
