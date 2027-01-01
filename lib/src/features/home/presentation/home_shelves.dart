import 'package:navis/src/theme/navis_color_style_data.dart';

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/album_context_menu.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/artist_context_menu.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/common_widgets/content_shelf.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/flush_art_row.dart';
import 'package:navis/src/common_widgets/marquee_text.dart'
    show textLineHeight, textMinIntrinsicWidth;
import 'package:navis/src/common_widgets/mouse_drag_scroll.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/features/player/presentation/radio_playback.dart';
import 'package:navis/src/features/playlists/presentation/playlist_cover_thumb.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// "Played 2 hours ago" for [playedAt]; null once it is over five weeks old.
// ponytail: computed at build, not ticking; the next Home rebuild refreshes it.
String? homePlayedAgo(AppLocalizations l10n, DateTime playedAt, DateTime now) {
  final ago = now.difference(playedAt);
  if (ago.inMinutes < 1) return l10n.homeJumpBackInPlayedJustNow;
  if (ago.inHours < 1) return l10n.homeJumpBackInPlayedMinutes(ago.inMinutes);
  if (ago.inDays < 1) return l10n.homeJumpBackInPlayedHours(ago.inHours);
  if (ago.inDays < 7) return l10n.homeJumpBackInPlayedDays(ago.inDays);
  if (ago.inDays < 35) {
    return l10n.homeJumpBackInPlayedWeeks(ago.inDays ~/ 7);
  }
  return null;
}

/// Jump Back In: the welcome-back card, one album with a Play pill. A close
/// button or a swipe dismisses it for an hour.
class HomeJumpBackInCard extends ConsumerWidget {
  const new({
    required this.album,
    required this.horizontalPadding,
    this.maxWidth = 560,
    super.key,
  });

  final AlbumsTableData album;
  final double horizontalPadding;

  /// The widest the card stretches; the wide Recently Played pair passes
  /// infinity so the card fills its half of the row.
  final double maxWidth;

  /// The art slot is this wide and the card at least this tall: square at
  /// the default text size.
  static const double _artWidth = 144;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final playedAt = ref.watch(homeAlbumLastPlayedAtProvider(album.id)).value;
    final caption = playedAt == null
        ? null
        : homePlayedAgo(l10n, playedAt, DateTime.now());
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Dismissible(
            key: const ValueKey<String>('homeJumpBackInSwipe'),
            onDismissed: (_) =>
                ref.read(homeJumpBackInDismissedAtProvider.notifier).dismiss(),
            child: Material(
              key: const ValueKey<String>('homeJumpBackInCard'),
              color: colors.surfaceContainer,
              borderRadius: NavisShapeData.of(context).lgAll,
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: <Widget>[
                  InkWell(
                    onTap: () =>
                        NavService.openAlbumDetail(context, ref, album.id),
                    enableFeedback: false,
                    onLongPress: withLongPressHaptic(
                      () => showAlbumContextMenu(context, ref, album.id),
                    ),
                    // The art fills the card's start edge, square up to the
                    // cap; the card's clip draws the corners, the text sets
                    // the height.
                    child: FlushArtRow(
                      artKey: const ValueKey<String>('homeJumpBackInArt'),
                      art: CoverArtImage(
                        coverArtId: album.coverArt,
                        revision: album.coverArtRevision ?? 0,
                        size: kCoverArtStandardSize,
                        borderRadius: BorderRadius.zero,
                      ),
                      artWidth: _artWidth,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              // Clear of the close button above.
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: 24,
                                ),
                                child: Text(
                                  album.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleLarge,
                                ),
                              ),
                              if (album.artistName != null)
                                Text(
                                  album.artistName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              if (caption != null)
                                Text(
                                  caption,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              const SizedBox(height: 8),
                              FilledButton.icon(
                                key: const ValueKey<String>(
                                  'homeJumpBackInPlay',
                                ),
                                onPressed: () => playAlbumById(ref, album.id),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text(l10n.albumDetailPlayAction),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    top: 0,
                    end: 0,
                    child: IconButton(
                      key: const ValueKey<String>('homeJumpBackInDismiss'),
                      tooltip: l10n.homeJumpBackInDismiss,
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => ref
                          .read(homeJumpBackInDismissedAtProvider.notifier)
                          .dismiss(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The widest a Quick Picks or genre tile stretches before the grid drops to
/// one row (more, narrower columns) to keep filling the width.
const double _kFillTileMax = 320;

/// The most a tile ever stretches, so a few tiles are not pane-wide slabs.
const double _kFillTileCap = 420;

/// Rows and tile width for a horizontal grid of [count] tiles in [available]
/// pixels: two rows when they fit at [minWidth], stretched to fill the width
/// (so the right edge meets the heading's "See All"); one row instead when
/// two would stretch past [_kFillTileMax] and one row still fits at
/// [minWidth]. When even two rows overflow, [minWidth] stays and the next
/// column peeks as the scroll cue. [fill] false (phones) never stretches
/// beyond what the phone layout already did: it keeps two rows at [minWidth].
({int rows, double tileWidth}) _fillGrid({
  required int count,
  required double available,
  required double minWidth,
  required double gap,
  bool fill = true,
}) {
  // The stretched width at [rows], or null when [rows] rows do not fit.
  double? stretched(int rows) {
    final columns = (count / rows).ceil();
    final slack = available - (columns - 1) * gap;
    return columns > 0 && columns * minWidth <= slack
        ? math.min(slack / columns, _kFillTileCap)
        : null;
  }

  if (!fill) return (rows: 2, tileWidth: minWidth);
  final two = stretched(2);
  if (two == null) return (rows: 2, tileWidth: minWidth);
  if (two > _kFillTileMax) {
    final one = stretched(1);
    if (one != null) return (rows: 1, tileWidth: one);
  }
  return (rows: count > 1 ? 2 : 1, tileWidth: two);
}

/// Quick Picks: a horizontal grid of compact tiles that fills the width (see
/// [_fillGrid]) and scrolls when there are more than fit.
class HomeQuickPicksGrid extends ConsumerWidget {
  const new({required this.picks, required this.horizontalPadding, super.key});

  final List<HomeQuickPick> picks;
  final double horizontalPadding;

  static const double _tileWidth = 164;
  static const double _minTileHeight = 56;
  static const double _gap = 8;

  static TextStyle? _titleStyle(ThemeData theme) =>
      theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Two lines of scaled title text plus padding, never below the art size.
    final tileHeight = math.max(
      _minTileHeight,
      2 * textLineHeight(context, _titleStyle(Theme.of(context))!) + 16,
    );
    // Tiles widen, rather than shrink the text, until the built-in labels fit
    // whole at this text size.
    final l10n = AppLocalizations.of(context)!;
    final chrome =
        math.min(tileHeight, _QuickPickTile._maxArtWidth) +
        _QuickPickTile._titleGap +
        _QuickPickTile._endGap;
    var minWidth = _tileWidth;
    for (final pick in picks) {
      final title = _QuickPickTile._builtInTitle(l10n, pick);
      if (title == null) continue;
      minWidth = math.max(
        minWidth,
        chrome +
            textMinIntrinsicWidth(
              context,
              title,
              _titleStyle(Theme.of(context))!,
            ).ceilToDouble(),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth - 2 * horizontalPadding;
        final grid = _fillGrid(
          count: picks.length,
          available: available,
          minWidth: math.min(minWidth, math.max(_tileWidth, available)),
          gap: _gap,
        );
        return SizedBox(
          height: tileHeight * grid.rows + _gap * (grid.rows - 1),
          child: MouseDragScroll(
            child: GridView.builder(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: grid.rows,
                mainAxisExtent: grid.tileWidth,
                mainAxisSpacing: _gap,
                crossAxisSpacing: _gap,
              ),
              itemCount: picks.length,
              itemBuilder: (context, index) =>
                  _QuickPickTile(pick: picks[index], extent: tileHeight),
            ),
          ),
        );
      },
    );
  }
}

class _QuickPickTile extends ConsumerWidget {
  const new({required this.pick, required this.extent});

  final HomeQuickPick pick;

  /// The tile height, which the art fills edge to edge.
  final double extent;

  /// The art stays this wide at large text sizes so the title keeps its room.
  static const double _maxArtWidth = 72;

  /// The space either side of the title.
  static const double _titleGap = 12;
  static const double _endGap = 8;

  /// How far a long word may shrink before it is ellipsized.
  static const double _minTitleScale = 0.85;

  /// The title of a built-in tile (Liked Songs, Downloaded), else null.
  static String? _builtInTitle(AppLocalizations l10n, HomeQuickPick pick) =>
      switch (pick.kind) {
        HomeQuickPickKind.liked => l10n.libraryLikedSongsSectionTitle,
        HomeQuickPickKind.downloaded => librarySectionLabel(
          l10n,
          LibrarySection.downloaded,
        ),
        _ => null,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = _builtInTitle(l10n, pick) ?? pick.title;
    final titleStyle = HomeQuickPicksGrid._titleStyle(theme)!;
    // Square: the tile's own clip draws the outer corners, so the art meets
    // the chip edge without a second, mismatched radius.
    const flush = BorderRadius.zero;
    final art = switch (pick.kind) {
      HomeQuickPickKind.liked => ColoredBox(
        color: colors.primaryContainer,
        child: Center(
          child: Icon(
            Icons.favorite_rounded,
            size: 24,
            color: colors.onPrimaryContainer,
          ),
        ),
      ),
      HomeQuickPickKind.downloaded => ColoredBox(
        color: colors.secondaryContainer,
        child: Center(
          child: Icon(
            librarySectionIcon(LibrarySection.downloaded),
            size: 24,
            color: colors.onSecondaryContainer,
          ),
        ),
      ),
      HomeQuickPickKind.playlist => PlaylistCoverThumb(
        playlist: pick.playlist!,
        size: extent,
        borderRadius: flush,
      ),
      HomeQuickPickKind.album => CoverArtImage(
        coverArtId: pick.coverArt,
        size: kCoverArtStandardSize,
        width: extent,
        height: extent,
        borderRadius: flush,
      ),
    };
    return Material(
      key: ValueKey<String>('homeQuickPick-${pick.kind.name}-${pick.id}'),
      color: colors.surfaceContainerHigh,
      borderRadius: NavisShapeData.of(context).mdAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => switch (pick.kind) {
          HomeQuickPickKind.liked => NavService.openLibrarySection(
            context,
            ref,
            LibrarySection.liked,
          ),
          HomeQuickPickKind.downloaded => NavService.openLibrarySection(
            context,
            ref,
            LibrarySection.downloaded,
          ),
          HomeQuickPickKind.playlist => NavService.openPlaylistDetail(
            context,
            ref,
            pick.id,
          ),
          HomeQuickPickKind.album => NavService.openAlbumDetail(
            context,
            ref,
            pick.id,
          ),
        },
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              key: const ValueKey<String>('homeQuickPickArt'),
              width: math.min(extent, _maxArtWidth),
              // Square up to the cap, then a centre crop of the full height.
              child: FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox.square(dimension: extent, child: art),
              ),
            ),
            const SizedBox(width: _titleGap),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  // A word never breaks: lay the title out wide enough for
                  // its longest one and scale the block down, to 85% at most;
                  // past that it ellipsizes on one line.
                  final longest = textMinIntrinsicWidth(
                    context,
                    title,
                    titleStyle,
                  ).ceilToDouble();
                  final width = longest.clamp(
                    box.maxWidth,
                    box.maxWidth / _minTitleScale,
                  );
                  return Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: width,
                        child: Text(
                          title,
                          maxLines: longest <= width ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: _endGap),
          ],
        ),
      ),
    );
  }
}

/// Your Artists: liked artists in one horizontal row, a fixed width per item.
class HomeArtistsRow extends ConsumerWidget {
  const new({
    required this.artists,
    required this.horizontalPadding,
    super.key,
  });

  final List<ArtistsTableData> artists;
  final double horizontalPadding;

  static const double _itemWidth = 96;
  static const double _gap = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ArtistCard.grid fills its cell, so the row needs a finite height: the
    // avatar, its gap and up to two lines of name at the current text scale.
    final height = _itemWidth + 6 + MediaQuery.textScalerOf(context).scale(34);
    return SizedBox(
      height: height,
      child: MouseDragScroll(
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          itemCount: artists.length,
          separatorBuilder: (context, index) => const SizedBox(width: _gap),
          itemBuilder: (context, index) {
            final artist = artists[index];
            return SizedBox(
              width: _itemWidth,
              child: ArtistCard.grid(
                key: ValueKey<String>('homeArtist-${artist.id}'),
                artist: artist,
                onTap: () =>
                    NavService.openArtistDetail(context, ref, artist.id),
                onLongPress: () =>
                    showArtistContextMenu(context, ref, artist.id),
                onSecondaryTapDown: (details) => showArtistContextMenu(
                  context,
                  ref,
                  artist.id,
                  anchor: details.globalPosition,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Browse by Genre: a horizontal grid of tinted genre tiles that fills the
/// width (see [_fillGrid]) and scrolls when there are more than fit.
class HomeGenreGrid extends ConsumerWidget {
  const new({
    required this.genres,
    required this.horizontalPadding,
    this.fillWidth = true,
    super.key,
  });

  final List<GenreSummary> genres;
  final double horizontalPadding;

  /// False on phones, which keep fixed-width tiles and scroll.
  final bool fillWidth;

  static const double _tileWidth = 150;
  static const double _gap = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Name line plus count line at the current text scale, plus padding.
    final tileHeight = math.max<double>(
      72,
      MediaQuery.textScalerOf(context).scale(36) + 16,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final grid = _fillGrid(
          count: genres.length,
          available: constraints.maxWidth - 2 * horizontalPadding,
          minWidth: _tileWidth,
          gap: _gap,
          fill: fillWidth,
        );
        return SizedBox(
          height: tileHeight * grid.rows + _gap * (grid.rows - 1),
          child: MouseDragScroll(
            child: GridView.builder(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: grid.rows,
                mainAxisExtent: grid.tileWidth,
                mainAxisSpacing: _gap,
                crossAxisSpacing: _gap,
              ),
              itemCount: genres.length,
              itemBuilder: (context, index) => _GenreTile(genre: genres[index]),
            ),
          ),
        );
      },
    );
  }
}

const List<double> _tileHues = <double>[2, 175, 280, 230, 75, 25];

/// The Genre and Radio tile gradient for [key]: one of six fixed dark hues
/// picked from the key alone (stable across rebuilds and launches), so white
/// text reads the same in Light, Dark and OLED.
LinearGradient homeTileGradient(String key) => LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: _tileColors(key),
);

/// The tile's fill: the gradient, or under Flat Surfaces its darker colour,
/// the one the white text reads best on.
BoxDecoration _tileDecoration(BuildContext context, String key) {
  final fill = NavisColorStyleData.of(context)
      .gradient(FlatArea.surfaces, homeTileGradient(key));
  return BoxDecoration(
    gradient: fill,
    color: fill == null ? _tileColors(key).last : null,
  );
}

List<Color> _tileColors(String key) {
  final sum = key.codeUnits.fold<int>(0, (total, unit) => total + unit);
  final hue = _tileHues[sum % _tileHues.length];
  return <Color>[
    HSLColor.fromAHSL(1, hue, 0.45, 0.32).toColor(),
    HSLColor.fromAHSL(1, hue, 0.45, 0.20).toColor(),
  ];
}

class _GenreTile extends ConsumerWidget {
  const new({required this.genre});

  final GenreSummary genre;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    const foreground = Colors.white;
    // Own clipped Material: Ink would paint on the ancestor Material and
    // escape the scroll viewport.
    return ClipRRect(
      key: ValueKey<String>('homeGenre-${genre.key}'),
      borderRadius: NavisShapeData.of(context).mdAll,
      child: DecoratedBox(
        decoration: _tileDecoration(context, genre.key),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: NavisShapeData.of(context).mdAll,
            onTap: () => NavService.openGenreDetail(context, ref, genre.key),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    genre.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    l10n.playlistsSongCount(genre.songCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: foreground.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// By Decade's chip row: one [ChoiceChip] per decade, scrolling sideways. The
/// selected chip is scrolled into view when the row first builds and whenever
/// the selection changes.
class HomeDecadeChips extends StatefulWidget {
  const new({
    required this.decades,
    required this.selected,
    required this.onSelected,
    required this.horizontalPadding,
    super.key,
  });

  final List<int> decades;
  final int selected;
  final ValueChanged<int> onSelected;
  final double horizontalPadding;

  @override
  State<HomeDecadeChips> createState() => _HomeDecadeChipsState();
}

class _HomeDecadeChipsState extends State<HomeDecadeChips> {
  final GlobalKey _selectedKey = GlobalKey();
  final ScrollController _controller = ScrollController();
  bool _first = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _revealSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _selectedKey.currentContext;
      if (!mounted || chip == null) return;
      // Only this row scrolls: Scrollable.ensureVisible would also move the
      // vertical Home list.
      final box = chip.findRenderObject();
      final viewport = _controller.hasClients
          ? _controller.position.context.storageContext.findRenderObject()
          : null;
      if (box is! RenderBox || viewport is! RenderBox) return;
      // Cleared only once the jump can happen, so a missed first frame
      // still gets the instant reveal.
      final first = _first;
      _first = false;
      final position = _controller.position;
      final chipStart = box.localToGlobal(Offset.zero, ancestor: viewport).dx;
      final target =
          (position.pixels +
                  chipStart +
                  box.size.width / 2 -
                  viewport.size.width / 2)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (first) {
        position.jumpTo(target);
      } else {
        position.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _revealSelected();
  }

  @override
  void didUpdateWidget(HomeDecadeChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) _revealSelected();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return MouseDragScroll(
      child: SingleChildScrollView(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
        child: Row(
          children: <Widget>[
            for (final decade in widget.decades)
              Padding(
                key: decade == widget.selected ? _selectedKey : null,
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: ChoiceChip(
                  key: ValueKey<String>('homeDecadeChip-$decade'),
                  label: Text(l10n.homeDecadeLabel('$decade')),
                  selected: decade == widget.selected,
                  onSelected: (_) => widget.onSelected(decade),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Radio: station tiles at the album-cover size, tinted by station.
class HomeRadioRow extends ConsumerWidget {
  const new({
    required this.stations,
    required this.horizontalPadding,
    this.compact = false,
    super.key,
  });

  final List<InternetRadioStation> stations;
  final double horizontalPadding;

  /// Home's compact density.
  final bool compact;

  static const double _nameGap = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playingId = ref.watch(currentRadioStationIdProvider);
    // Two name lines at the current text scale.
    final nameHeight = MediaQuery.textScalerOf(context).scale(40);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final extent = ContentLayout.shelfCardExtent(width, compact: compact);
        final usableWidth = (width - horizontalPadding * 2).clamp(
          0.0,
          double.infinity,
        );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: ContentShelf(
            height: extent + _nameGap + nameHeight,
            extent: extent,
            gap: ContentLayout.gap(usableWidth),
            itemCount: stations.length,
            itemBuilder: (context, index) {
              final station = stations[index];
              final playing = playingId == station.id;
              return _RadioTile(
                station: station,
                extent: extent,
                nameHeight: nameHeight,
                playing: playing,
                onTap: () => toggleRadioStation(
                  context,
                  ref,
                  station,
                  isPlaying: playing,
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _RadioTile extends StatelessWidget {
  const new({
    required this.station,
    required this.extent,
    required this.nameHeight,
    required this.playing,
    required this.onTap,
  });

  final InternetRadioStation station;
  final double extent;
  final double nameHeight;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const foreground = Colors.white;
    // One node: the station name, a button, selected while it plays.
    return Semantics(
      container: true,
      button: true,
      selected: playing,
      label: station.name,
      onTap: onTap,
      child: ExcludeSemantics(
        child: SizedBox(
          key: ValueKey<String>('homeRadioStation-${station.id}'),
          width: extent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox.square(
                dimension: extent,
                // Own clipped Material: Ink would escape the scroll clip.
                child: ClipRRect(
                  borderRadius: NavisShapeData.of(context).lgAll,
                  child: DecoratedBox(
                    decoration: _tileDecoration(
                      context,
                      '${station.id}${station.name}',
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: NavisShapeData.of(context).lgAll,
                        onTap: onTap,
                        child: Stack(
                          children: <Widget>[
                            Center(
                              child: Icon(
                                playing ? Icons.radio : Icons.radio_outlined,
                                size: extent * 0.28,
                                color: foreground,
                              ),
                            ),
                            PositionedDirectional(
                              bottom: 8,
                              start: 8,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  borderRadius: NavisShapeData.of(context)
                                      .smAll,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        Icons.circle,
                                        size: 6,
                                        color: colors.error,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        l10n.radioLive,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(color: foreground),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: HomeRadioRow._nameGap),
              SizedBox(
                height: nameHeight,
                child: Text(
                  station.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: playing ? colors.primary : colors.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Today", "Yesterday", the short weekday within the week, then the date.
String homePlayedDay(
  AppLocalizations l10n,
  String locale,
  DateTime playedAt,
  DateTime now,
) {
  // Counted in UTC: the day the clocks go forward has only 23 local hours.
  final days = DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(playedAt.year, playedAt.month, playedAt.day))
      .inDays;
  return switch (days) {
    <= 0 => l10n.homePlayedToday,
    1 => l10n.homePlayedYesterday,
    < 7 => DateFormat.E(locale).format(playedAt),
    _ => DateFormat.yMMMd(locale).format(playedAt),
  };
}

/// The compact album list beside Jump Back In on wide Home: a 40 px cover,
/// title, artist and the day each was last played.
class HomeRecentlyPlayedList extends ConsumerWidget {
  const new({required this.albums, super.key});

  final List<AlbumsTableData> albums;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final now = DateTime.now();
    return Column(
      children: <Widget>[
        for (final album in albums)
          InkWell(
            key: ValueKey<String>('homeRecentlyPlayedRow-${album.id}'),
            onTap: () => NavService.openAlbumDetail(context, ref, album.id),
            enableFeedback: false,
            onLongPress: withLongPressHaptic(
              () => showAlbumContextMenu(context, ref, album.id),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
              child: Row(
                children: <Widget>[
                  CoverArtImage(
                    coverArtId: album.coverArt,
                    revision: album.coverArtRevision ?? 0,
                    size: 80,
                    width: 40,
                    height: 40,
                    shape: ArtworkShapeRole.cover,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          album.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        if (album.artistName != null)
                          Text(
                            album.artistName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Consumer(
                    builder: (context, ref, _) {
                      final playedAt = ref
                          .watch(homeAlbumLastPlayedAtProvider(album.id))
                          .value;
                      if (playedAt == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsetsDirectional.only(start: 8),
                        child: Text(
                          homePlayedDay(l10n, locale, playedAt, now),
                          maxLines: 1,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
