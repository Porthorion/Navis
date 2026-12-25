import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart'
    show NowPlayingInfoPage;
import 'package:navis/src/theme/navis_tokens.dart';

/// The fill of Track Info's rounded, outlined cards (this section and the
/// "Playing on" tile).
Color trackInfoCardColor(ColorScheme colors) =>
    colors.surfaceContainerHighest.withValues(alpha: 0.5);

/// The outline of Track Info's rounded, outlined cards.
ShapeBorder trackInfoCardShape(ColorScheme colors) => RoundedRectangleBorder(
  borderRadius: NavisRadius.mdAll,
  side: BorderSide(color: colors.outlineVariant),
);

// Row geometry: 16 dp gutters, a 24 dp icon, a 16 dp gap, and a 24 dp slot at
// the end that holds the chevron (and stays empty on a display-only row, so the
// values line up).
const double _gutter = 16;
const double _iconGap = 16;
const double _iconSlot = 24 + _iconGap;
const double _chevronSlot = 24;
const double _minRowHeight = 56;
// The inline rating strip: stars 20 dp wide drawn 43 dp apart, each hit area
// 48 dp wide (four pitches plus the last star's hit area).
const double _starIcon = 20;
const double _starPitch = 43;
const double _inlineStarsWidth = 4 * _starPitch + kMinInteractiveDimension;
// The last star's hit area has this much transparent room beside its icon; an
// inline row lets it reach into the end gutter, so the icon still sits a full
// gutter from the edge and 360 dp phones keep the row on one line.
const double _starInset = (kMinInteractiveDimension - _starIcon) / 2;
// The editor's bigger stars sit on their own line, a normal 48 dp apart.
const double _editorStarIcon = 28;
// The card's value text never takes more than this share of the row, nor the
// room the label's longest word needs.
const double _valueShare = 0.55;
// From this text scale the value stacks under its label.
const double _stackScale = 1.25;

/// Track Info's shortcut rows: the info lines (ReplayGain, Queue, Release
/// Date, Speed & Pitch, Rating) as one list card, in the order of [pages]. A
/// row with a tap target shows a chevron; the rating row carries its stars
/// inline and edits in place. Stateless and provider-free: the connector
/// supplies pages, rating and callbacks.
class TrackInfoChipSection extends StatelessWidget {
  const new({
    required this.pages,
    required this.rating,
    required this.onTap,
    this.onEditRating,
    this.editingRating = false,
    this.onRate,
    super.key,
  });

  /// The rows, in display order. The rating row shows [rating] as stars.
  final List<NowPlayingInfoPage> pages;

  /// The song's rating, for the stars.
  final int? rating;

  /// What tapping `page` does; null leaves the row display-only (no chevron).
  final VoidCallback? Function(NowPlayingInfoPage page) onTap;

  /// Opens (true) or closes (false) the rating editor: a hold on the rating
  /// row opens it, a tap on the row while it is open closes it. Null when the
  /// song cannot be rated.
  final ValueChanged<bool>? onEditRating;

  /// Whether the rating editor is open.
  final bool editingRating;

  /// Saves a rating picked from the stars; null draws them read-only.
  final ValueChanged<int>? onRate;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return Material(
      color: trackInfoCardColor(colors),
      shape: trackInfoCardShape(colors),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (var i = 0; i < pages.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 1, indent: _gutter + _iconSlot),
              if (pages[i].isRatingPage)
                _RatingRow(
                  page: pages[i],
                  rating: rating,
                  width: box.maxWidth,
                  editing: editingRating && onRate != null,
                  onEdit: onEditRating,
                  onRate: onRate,
                )
              else
                _ShortcutRow(
                  page: pages[i],
                  onTap: onTap(pages[i]),
                  width: box.maxWidth,
                  stacked: textScale >= _stackScale,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A label row: icon, label, the value at the end, and a chevron when it has a
/// tap target. At a large text scale the value stacks under the label.
class _ShortcutRow extends StatelessWidget {
  const new({
    required this.page,
    required this.onTap,
    required this.width,
    required this.stacked,
  });

  final NowPlayingInfoPage page;
  final VoidCallback? onTap;
  final double width;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final value = Text(
      page.value,
      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
      textAlign: stacked ? TextAlign.start : TextAlign.end,
      maxLines: stacked ? 2 : 3,
      overflow: TextOverflow.ellipsis,
    );
    // The label column keeps room for its longest word; the value takes the
    // rest and wraps.
    final valueMaxWidth = math.max<double>(
      0,
      math.min(
        width * _valueShare,
        width -
            2 * _gutter -
            _iconSlot -
            NavisSpace.xs -
            _chevronSlot -
            textMinIntrinsicWidth(
              context,
              page.semanticLabel,
              theme.textTheme.bodyLarge!,
            ).ceilToDouble(),
      ),
    );
    final label = Text(
      page.semanticLabel,
      style: theme.textTheme.bodyLarge,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    return Semantics(
      container: true,
      button: onTap != null,
      label: '${page.semanticLabel}: ${page.value}',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minRowHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _gutter,
              vertical: NavisSpace.xs,
            ),
            child: Row(
              children: <Widget>[
                Icon(page.icon, color: muted),
                const SizedBox(width: _iconGap),
                Expanded(
                  child: stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[label, value],
                        )
                      : label,
                ),
                if (!stacked) ...<Widget>[
                  const SizedBox(width: NavisSpace.xs),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: valueMaxWidth),
                    child: value,
                  ),
                ],
                SizedBox(
                  width: _chevronSlot,
                  child: onTap == null
                      ? null
                      : Icon(Icons.chevron_right, color: muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The rating row: the label with the stars inline on the right when the row
/// is wide enough, else under it (the value text lives in the semantics label
/// only). A hold opens the editor (bigger stars on their own line); picking a
/// star saves and the connector closes it, a tap on the row closes it without
/// saving.
class _RatingRow extends StatelessWidget {
  const new({
    required this.page,
    required this.rating,
    required this.width,
    required this.editing,
    required this.onEdit,
    required this.onRate,
  });

  final NowPlayingInfoPage page;
  final int? rating;
  final double width;
  final bool editing;
  final ValueChanged<bool>? onEdit;
  final ValueChanged<int>? onRate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final canEdit = onEdit != null && onRate != null;
    // The stars sit inline only when the label stays on one line beside them;
    // otherwise they move under it.
    double oneLine(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final w = painter.width;
      painter.dispose();
      return w;
    }

    final inline =
        !editing &&
        width - 2 * _gutter + _starInset - _iconSlot - _inlineStarsWidth >=
            oneLine(page.semanticLabel, theme.textTheme.bodyLarge);
    final text = Semantics(
      container: true,
      label: '${page.semanticLabel}: ${page.value}',
      excludeSemantics: true,
      child: Text(
        page.semanticLabel,
        style: theme.textTheme.bodyLarge,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
    final stars = KeyedSubtree(
      key: const ValueKey<String>('trackInfoRatingStars'),
      child: RatingWidget(
        rating: rating,
        onChanged: onRate,
        iconSize: _starIcon,
        starPitch: _starPitch,
      ),
    );
    final editor = KeyedSubtree(
      key: const ValueKey<String>('trackInfoRatingEditor'),
      child: RatingWidget(
        rating: rating,
        onChanged: onRate,
        iconSize: _editorStarIcon,
      ),
    );
    final head = Row(
      children: <Widget>[
        Icon(page.icon, color: muted),
        const SizedBox(width: _iconGap),
        Expanded(child: text),
        if (inline) stars,
      ],
    );
    return InkWell(
      // A tap closes the open editor; otherwise the row has nothing to do.
      onTap: editing && onEdit != null ? () => onEdit!(false) : null,
      onLongPress: canEdit && !editing
          ? withLongPressHaptic(() => onEdit!(true))
          : null,
      enableFeedback: false,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _minRowHeight),
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: _gutter,
            end: inline ? _gutter - _starInset : _gutter,
            // The 48 dp stars fill the 56 dp row, like the other rows.
            top: inline
                ? (_minRowHeight - kMinInteractiveDimension) / 2
                : NavisSpace.xs,
            bottom: inline
                ? (_minRowHeight - kMinInteractiveDimension) / 2
                : NavisSpace.xs,
          ),
          child: inline
              ? head
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    head,
                    // The first star's hit area has transparent room around
                    // its icon; pull it back so the icon lines up with the
                    // label.
                    Padding(
                      padding: EdgeInsetsDirectional.only(
                        start:
                            _iconSlot -
                            (kMinInteractiveDimension -
                                    (editing ? _editorStarIcon : _starIcon)) /
                                2,
                      ),
                      child: editing ? editor : stars,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
