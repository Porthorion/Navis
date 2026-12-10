import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/entity_meta_line.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/star_button.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Content width from which a touch list shows two columns.
const double kLibraryTwoColumnWidth = 900;

/// Height of a Library list row (it grows with the text scale).
const double kLibraryListRowHeight = 64;

/// Columns of a touch Library list at [width] (the content width).
int libraryListColumns(double width) => width >= kLibraryTwoColumnWidth ? 2 : 1;

/// Whether the Albums page shows a 'grid' or a 'list'. Session only: it is
/// not stored (there is no settings key), so it starts as a grid every launch.
class AlbumViewModeNotifier extends Notifier<String> {
  @override
  String build() => 'grid';

  String get mode => state;

  // ponytail: session-only; persisting needs an appSettings column + schema bump.
  set mode(String value) => state = value;
}

final albumViewModeProvider = NotifierProvider<AlbumViewModeNotifier, String>(
  AlbumViewModeNotifier.new,
);

/// [cells] side by side in [columns] equal columns (the last row may be short).
// ponytail: row-major pairs keep the list lazy; column-major (as in the board)
// would need the item count per column up front.
class LibraryListCellRow extends StatelessWidget {
  const new({required this.cells, required this.columns, super.key});

  final List<Widget> cells;
  final int columns;

  @override
  Widget build(BuildContext context) {
    if (columns == 1) return cells.first;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (var i = 0; i < columns; i++)
          Expanded(child: i < cells.length ? cells[i] : const SizedBox()),
      ],
    );
  }
}

/// The ⋯ button of a row: [onPressed] gets the button's centre, so the
/// desktop menu can anchor to it.
class LibraryMoreButton extends StatelessWidget {
  const new({required this.onPressed, super.key});

  final ValueChanged<Offset> onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.more_horiz),
    tooltip: MaterialLocalizations.of(context).showMenuTooltip,
    onPressed: () {
      final renderObject = context.findRenderObject();
      if (renderObject is! RenderBox) return;
      onPressed(
        renderObject.localToGlobal(renderObject.size.center(Offset.zero)),
      );
    },
  );
}

/// A touch Albums list row: cover, title and a second line with
/// "artist · year · N songs · length", then the ⋯ menu.
class AlbumListRow extends StatelessWidget {
  const new({
    required this.album,
    super.key,
    this.onTap,
    this.onLongPress,
    this.onMorePressed,
    this.onSecondaryTapDown,
  });

  final AlbumsTableData album;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<Offset>? onMorePressed;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final density = NavisDensityScope.of(context);
    final year = album.year;
    final songs = album.songCount;
    final seconds = album.duration ?? 0;
    final details = <String>[
      if (album.artistName case final artist? when artist.isNotEmpty) artist,
      if (year != null && year > 0) '$year',
      if (songs != null) l10n.playlistsSongCount(songs),
      if (seconds >= 60) formatCollectionDuration(l10n, seconds),
    ].join(' · ');
    final tile = ListTile(
      dense: density.compact,
      minTileHeight: density.compact ? null : kLibraryListRowHeight,
      // Two text lines plus this padding fill the 64 row.
      minVerticalPadding: density.compact ? null : 10,
      visualDensity: density.compact ? VisualDensity.compact : null,
      leading: CoverArtImage(
        coverArtId: album.coverArt,
        revision: album.coverArtRevision ?? 0,
        size: 96,
        width: density.compact ? 36 : 40,
        height: density.compact ? 36 : 40,
        shape: ArtworkShapeRole.cover,
        placeholderIcon: Icons.album_outlined,
        isExternalSource: album.isExternal,
      ),
      title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: details.isEmpty
          ? null
          : Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: onMorePressed == null
          ? null
          : LibraryMoreButton(onPressed: onMorePressed!),
      shape: NavisShapeData.of(context).mdShape,
      onTap: onTap,
      enableFeedback: false,
      onLongPress: withLongPressHaptic(onLongPress),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NavisSpace.sm),
      child: onSecondaryTapDown == null
          ? tile
          : GestureDetector(
              behavior: HitTestBehavior.translucent,
              onSecondaryTapDown: onSecondaryTapDown,
              child: tile,
            ),
    );
  }
}

/// One column of a [LibraryTableHeader] and its rows. Give it a [flex] or a
/// fixed [width] (scaled with the text). [onSort] makes the header clickable;
/// [sorted] marks the active column with an arrow.
class LibraryTableColumn {
  const new({
    required this.id,
    required this.label,
    this.flex = 1,
    this.width,
    this.numeric = false,
    this.sorted = false,
    this.sortDescending = false,
    this.onSort,
  });

  final String id;
  final String label;
  final int flex;
  final double? width;
  final bool numeric;
  final bool sorted;
  final bool sortDescending;
  final VoidCallback? onSort;
}

const double _kTableCover = 40;
const double _kTableGap = 12;

/// Width of a table's hover-actions slot: Play, Like and More (albums) or
/// More alone (artists).
const double kLibraryTableAlbumActions = 3 * 48;
const double kLibraryTableArtistActions = 48;

/// A fixed column's width, scaled so a scaled number still fits.
double _columnWidth(BuildContext context, LibraryTableColumn column) {
  final scaler = MediaQuery.textScalerOf(context);
  return scaler.scale(column.width!).clamp(column.width!, column.width! * 2);
}

Widget _cell(BuildContext context, LibraryTableColumn column, Widget child) {
  final aligned = Align(
    alignment: column.numeric
        ? AlignmentDirectional.centerEnd
        : AlignmentDirectional.centerStart,
    child: child,
  );
  return column.width != null
      ? SizedBox(width: _columnWidth(context, column), child: aligned)
      : Expanded(
          flex: column.flex,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: _kTableGap),
            child: aligned,
          ),
        );
}

/// The label row above a table: a click on a sortable [LibraryTableColumn]
/// calls its `onSort`; the arrow marks the sorted one.
class LibraryTableHeader extends StatelessWidget {
  const new({
    required this.columns,
    required this.actionsWidth,
    required this.padding,
    super.key,
  });

  final List<LibraryTableColumn> columns;
  final double actionsWidth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget label(LibraryTableColumn column) {
      final color = column.sorted
          ? theme.colorScheme.onSurface
          : theme.colorScheme.onSurfaceVariant;
      final text = Flexible(
        child: Text(
          column.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(color: color),
        ),
      );
      final content = Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          text,
          if (column.sorted) ...<Widget>[
            const SizedBox(width: 2),
            Icon(
              column.sortDescending ? Icons.arrow_downward : Icons.arrow_upward,
              size: 14,
              color: color,
            ),
          ],
        ],
      );
      if (column.onSort == null) return content;
      final l10n = AppLocalizations.of(context)!;
      return Semantics(
        button: true,
        selected: column.sorted,
        label: column.sorted
            ? '${column.label}, ${column.sortDescending ? l10n.libraryTableSortedDescending : l10n.libraryTableSortedAscending}'
            : column.label,
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey<String>('libraryTableHeader-${column.id}'),
          borderRadius: BorderRadius.circular(NavisRadius.sm),
          onTap: column.onSort,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: content,
          ),
        ),
      );
    }

    return Padding(
      padding: padding,
      child: Row(
        children: <Widget>[
          const SizedBox(width: _kTableCover + _kTableGap),
          for (final column in columns) _cell(context, column, label(column)),
          SizedBox(width: actionsWidth),
        ],
      ),
    );
  }
}

/// A desktop table row: [cover], one [cells] entry per [columns] and, while
/// the pointer is over the row (or focus is inside it), [actions]. Tap opens;
/// a right click calls [onSecondaryTapDown]. The actions slot keeps its width,
/// so hovering never shifts a column.
class LibraryTableRow extends StatefulWidget {
  const new({
    required this.cover,
    required this.columns,
    required this.cells,
    required this.actionsWidth,
    required this.actions,
    required this.padding,
    super.key,
    this.onTap,
    this.onSecondaryTapDown,
  });

  final Widget cover;
  final List<LibraryTableColumn> columns;
  final List<Widget> cells;
  final double actionsWidth;
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  State<LibraryTableRow> createState() => _LibraryTableRowState();
}

class _LibraryTableRowState extends State<LibraryTableRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final showActions = _hovered || _focused;
    final theme = Theme.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (value) => setState(() => _focused = value),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapDown: widget.onSecondaryTapDown,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              hoverColor: theme.colorScheme.onSurface.withValues(alpha: 0.06),
              child: Padding(
                padding: widget.padding,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: _kTableCover,
                        height: _kTableCover,
                        child: widget.cover,
                      ),
                      const SizedBox(width: _kTableGap),
                      for (var i = 0; i < widget.columns.length; i++)
                        _cell(context, widget.columns[i], widget.cells[i]),
                      SizedBox(
                        width: widget.actionsWidth,
                        child: showActions
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: widget.actions,
                              )
                            : null,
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
  }
}

/// Table text: one line, ellipsized.
class LibraryTableText extends StatelessWidget {
  const new(this.text, {super.key, this.muted = false});

  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: muted ? theme.colorScheme.onSurfaceVariant : null,
      ),
    );
  }
}

/// The Albums table's columns: cover 40, Title, Artist, Year, Songs, Duration.
/// Only Title, Artist and Year sort, through the page's existing sort order.
List<LibraryTableColumn> albumTableColumns(
  AppLocalizations l10n, {
  required String? sorted,
  required ValueChanged<String> onSort,
}) => <LibraryTableColumn>[
  LibraryTableColumn(
    id: 'title',
    label: l10n.trackColumnTitle,
    flex: 4,
    sorted: sorted == 'title',
    onSort: () => onSort('title'),
  ),
  LibraryTableColumn(
    id: 'artist',
    label: l10n.trackColumnArtist,
    flex: 3,
    sorted: sorted == 'artist',
    onSort: () => onSort('artist'),
  ),
  LibraryTableColumn(
    id: 'year',
    label: l10n.mediaInfoYear,
    width: 64,
    numeric: true,
    sorted: sorted == 'year',
    // Year sorts newest first.
    sortDescending: true,
    onSort: () => onSort('year'),
  ),
  LibraryTableColumn(
    id: 'songs',
    label: l10n.searchSongsSection,
    width: 72,
    numeric: true,
  ),
  LibraryTableColumn(
    id: 'duration',
    label: l10n.mediaInfoDuration,
    width: 104,
    numeric: true,
  ),
];

/// The Artists table's columns: Artist, Albums. Artists have no song count.
// ponytail: artists sort by name only and have no song count column; add both
// with a DAO sort/aggregate when the list needs them.
List<LibraryTableColumn> artistTableColumns(AppLocalizations l10n) =>
    <LibraryTableColumn>[
      LibraryTableColumn(
        id: 'artist',
        label: l10n.trackColumnArtist,
        flex: 4,
        sorted: true,
      ),
      LibraryTableColumn(
        id: 'albums',
        label: l10n.artistDetailAlbumsSection,
        width: 96,
        numeric: true,
      ),
    ];

/// A table row of an album: [onPlay], [onLikeToggled] and [onMore] show on hover.
class AlbumTableRow extends StatelessWidget {
  const new({
    required this.album,
    required this.columns,
    required this.padding,
    super.key,
    this.onTap,
    this.onSecondaryTapDown,
    this.onPlay,
    this.onLikeToggled,
    this.onMore,
  });

  final AlbumsTableData album;
  final List<LibraryTableColumn> columns;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback? onPlay;
  final VoidCallback? onLikeToggled;
  final ValueChanged<Offset>? onMore;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final year = album.year;
    final seconds = album.duration ?? 0;
    final id = album.id;
    return LibraryTableRow(
      padding: padding,
      onTap: onTap,
      onSecondaryTapDown: onSecondaryTapDown,
      cover: CoverArtImage(
        coverArtId: album.coverArt,
        revision: album.coverArtRevision ?? 0,
        size: 96,
        width: _kTableCover,
        height: _kTableCover,
        shape: ArtworkShapeRole.cover,
        placeholderIcon: Icons.album_outlined,
        isExternalSource: album.isExternal,
      ),
      columns: columns,
      cells: <Widget>[
        LibraryTableText(album.name),
        LibraryTableText(album.artistName ?? '', muted: true),
        LibraryTableText(year != null && year > 0 ? '$year' : '', muted: true),
        LibraryTableText(
          album.songCount == null ? '' : '${album.songCount}',
          muted: true,
        ),
        LibraryTableText(
          seconds >= 60 ? formatCollectionDuration(l10n, seconds) : '',
          muted: true,
        ),
      ],
      actionsWidth: kLibraryTableAlbumActions,
      actions: <Widget>[
        IconButton(
          key: ValueKey<String>('libraryTablePlay-$id'),
          tooltip: l10n.albumDetailPlayAction,
          icon: const Icon(Icons.play_arrow_rounded),
          onPressed: onPlay,
        ),
        StarButton(
          key: ValueKey<String>('libraryTableLike-$id'),
          isStarred: album.starred != null,
          compact: true,
          onPressed: onLikeToggled,
          tooltip: l10n.albumDetailStarAction,
        ),
        if (onMore != null)
          LibraryMoreButton(
            key: ValueKey<String>('libraryTableMore-$id'),
            onPressed: onMore!,
          ),
      ],
    );
  }
}

/// A table row of an artist: [onMore] shows on hover.
class ArtistTableRow extends StatelessWidget {
  const new({
    required this.artist,
    required this.columns,
    required this.padding,
    super.key,
    this.onTap,
    this.onSecondaryTapDown,
    this.onMore,
  });

  final ArtistsTableData artist;
  final List<LibraryTableColumn> columns;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final ValueChanged<Offset>? onMore;

  @override
  Widget build(BuildContext context) {
    return LibraryTableRow(
      padding: padding,
      onTap: onTap,
      onSecondaryTapDown: onSecondaryTapDown,
      cover: CoverArtImage(
        coverArtId: artist.coverArt,
        revision: artist.coverArtRevision ?? 0,
        size: 96,
        width: _kTableCover,
        height: _kTableCover,
        shape: ArtworkShapeRole.artist,
        placeholderIcon: Icons.person_outline,
        isExternalSource: artist.isExternal,
      ),
      columns: columns,
      cells: <Widget>[
        LibraryTableText(artist.name),
        LibraryTableText('${artist.albumCount ?? 0}', muted: true),
      ],
      actionsWidth: kLibraryTableArtistActions,
      actions: <Widget>[
        if (onMore != null)
          LibraryMoreButton(
            key: ValueKey<String>('libraryTableMore-${artist.id}'),
            onPressed: onMore!,
          ),
      ],
    );
  }
}
