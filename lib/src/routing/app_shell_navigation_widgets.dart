part of 'app_shell.dart';

class _ShellDestination {
  const new({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;

  /// Filled variant shown for the selected destination.
  final IconData selectedIcon;
  final String label;
}

class _CompactIconRail extends StatelessWidget {
  const new({
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<_ShellDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = destinations.length;
        final hitTargetWidth = constraints.maxWidth;
        // Keep rail width 20% wider than icon width in compact landscape.
        final iconSize = ((hitTargetWidth / 1.2) * 0.8).clamp(22.4, 38.4);

        return Column(
          mainAxisSize: MainAxisSize.max,
          children: <Widget>[
            for (var i = 0; i < count; i++)
              Expanded(
                child: SizedBox(
                  width: hitTargetWidth,
                  height: double.infinity,
                  child: Tooltip(
                    message: destinations[i].label,
                    waitDuration: const Duration(milliseconds: 400),
                    child: Semantics(
                      key: ValueKey<String>('compactRailNavTile-$i'),
                      container: true,
                      button: true,
                      label: destinations[i].label,
                      selected: i == selectedIndex,
                      onTap: () => onDestinationSelected(i),
                      child: ExcludeSemantics(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onDestinationSelected(i),
                          child: Center(
                            child: Icon(
                              i == selectedIndex
                                  ? destinations[i].selectedIcon
                                  : destinations[i].icon,
                              size: iconSize,
                              color: i == selectedIndex
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Width of the touch rail (tablets from 840 dp, board TD1Nav).
const double _kTouchRailWidth = 80;

/// The 80 px touch rail: icon over label in a 56x32 pill, Settings pinned to
/// the bottom. Tab switches are instant (no indicator animation).
class _TouchRail extends StatelessWidget {
  const new({
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<_ShellDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  Widget _tile(BuildContext context, int i) {
    final scheme = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    final selected = i == selectedIndex;
    final destination = destinations[i];
    final ink = selected
        ? colorStyle.onTonalControlFill(scheme)
        : scheme.onSurfaceVariant;
    final shape = NavisShapeData.of(context).controlShape;
    return Semantics(
      key: ValueKey<String>('railNavTile-$i'),
      container: true,
      button: true,
      selected: selected,
      label: destination.label,
      onTap: () => onDestinationSelected(i),
      child: ExcludeSemantics(
        child: InkWell(
          onTap: () => onDestinationSelected(i),
          child: SizedBox(
            width: _kTouchRailWidth,
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 56,
                    height: 32,
                    decoration: ShapeDecoration(
                      shape: shape,
                      color: selected
                          ? colorStyle.tonalControlFill(scheme)
                          : Colors.transparent,
                    ),
                    child: Icon(
                      selected ? destination.selectedIcon : destination.icon,
                      size: 24,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: SizedBox(
                      // The line box grows with text scale; FittedBox only
                      // shrinks the glyphs to the 72 px label width.
                      height: MediaQuery.textScalerOf(context).scale(16),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          destination.label,
                          maxLines: 1,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                height: 16 / 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.2,
                                color: ink,
                              ),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final last = destinations.length - 1;
    return CustomScrollView(
      slivers: <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Column(
              children: <Widget>[
                for (var i = 0; i < last; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: 8),
                  _tile(context, i),
                ],
                const Spacer(),
                _tile(context, last),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RailSidebar extends ConsumerWidget {
  const new({
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.showLibrarySubNavigation,
    this.allowScrollableRail = true,
    required this.selectedLibrarySection,
    required this.visibleLibrarySections,
    required this.onLibrarySectionSelected,
    this.navbarStyle = 'comfortable',
    this.navbarAutohide = false,
    this.onToggleAutohide,
    this.librarySectionsFit,
    this.showHistoryControls = false,
    this.peekStrip = false,
    this.peekCollapsed = false,
    this.showPlaylists = false,
    this.onPlaylistOpened,
  });

  final List<_ShellDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final bool showLibrarySubNavigation;
  final bool allowScrollableRail;

  /// The Library section to highlight; null on Library detail pages, where
  /// only the Library destination is selected.
  final LibrarySection? selectedLibrarySection;
  final List<LibrarySection> visibleLibrarySections;
  final ValueChanged<LibrarySection> onLibrarySectionSelected;
  final String navbarStyle;
  final bool navbarAutohide;
  final VoidCallback? onToggleAutohide;

  /// Receives whether the Library section links fit this sidebar's height,
  /// so the Library page can show its own section bar when they do not.
  final ValueNotifier<bool>? librarySectionsFit;

  /// Shows desktop Back/Forward history buttons above the destinations.
  final bool showHistoryControls;

  /// Auto-hide: this rail is clipped to a 72 px strip while closed. Icons and
  /// the lock are centred on the strip (x 36); Back/Forward and the labels
  /// start past it.
  final bool peekStrip;

  /// With [peekStrip], the rail is closed: what lies past the strip is
  /// clipped away, so it is also kept out of focus and semantics.
  final bool peekCollapsed;

  /// Lists the playlists under the destinations (desktop forms only, and only
  /// while Page Visibility shows Playlists).
  final bool showPlaylists;

  /// Called when a playlist row or the new-playlist button is used, so the
  /// auto-hide overlay can close.
  final VoidCallback? onPlaylistOpened;

  /// The glyph overlaid on the Settings tile's trailing end (the tile is 40 dp
  /// tall, the glyph 40): beside Settings, and no tile ever moves.
  Widget _withSettingsGlyph({required bool enabled, required Widget tile}) =>
      enabled
      ? Stack(
          children: <Widget>[
            tile,
            const PositionedDirectional(end: 0, top: 0, child: OfflineGlyph()),
          ],
        )
      : tile;

  Widget _autohideButton(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: IconButton(
        key: const ValueKey<String>('desktopNavbarAutohideToggle'),
        icon: Icon(
          navbarAutohide ? Icons.lock_open_rounded : Icons.lock_rounded,
          size: 18,
        ),
        tooltip: navbarAutohide
            ? AppLocalizations.of(context)!.desktopNavbarLockTooltip
            : AppLocalizations.of(context)!.desktopNavbarUnlockTooltip,
        onPressed: onToggleAutohide,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          minimumSize: const Size(40, 40),
          maximumSize: const Size(40, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final iconsOnly = navbarStyle == 'icons';
    final compact = navbarStyle == 'compact';
    // `compact` (240) and `icons` (72) are the desktop sidebar forms: 12 px
    // outer inset (given by the workspace), 40 px rows, 2 px gaps. Any other
    // style is the phone tall-landscape rail and keeps its original tiles.
    final desktopForm = iconsOnly || compact;
    final playlistsOn =
        desktopForm && showPlaylists && ref.watch(showPlaylistsPageProvider);
    return Padding(
      padding: desktopForm
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(2, 8, 2, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (iconsOnly)
            Column(
              children: <Widget>[
                if (showHistoryControls) const _HistoryButtons(vertical: true),
                if (showHistoryControls && onToggleAutohide != null)
                  const SizedBox(height: 4),
                if (onToggleAutohide != null) _autohideButton(context),
              ],
            )
          else if (peekStrip)
            Row(
              children: <Widget>[
                // Centres the 40 px lock on the strip: 12 inset + 4 + 20 = 36.
                const SizedBox(width: 4),
                if (onToggleAutohide != null) _autohideButton(context),
                // Back/Forward start at x 72, the strip's edge.
                const SizedBox(width: 16),
                if (showHistoryControls)
                  ExcludeFocus(
                    excluding: peekCollapsed,
                    child: ExcludeSemantics(
                      excluding: peekCollapsed,
                      child: const _HistoryButtons(),
                    ),
                  ),
              ],
            )
          else if (showHistoryControls || onToggleAutohide != null)
            Row(
              children: <Widget>[
                if (showHistoryControls) const _HistoryButtons(),
                const Spacer(),
                if (onToggleAutohide != null) _autohideButton(context),
              ],
            ),
          if (desktopForm) const SizedBox(height: 12),
          Expanded(
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Large text grows a tile by its label's extra line height
                      // (a nav tile's 24 px icon hides the label until it is taller
                      // than that); small text never shrinks a tile. Without this
                      // one more Library section overflows the rail.
                      final textScaler = MediaQuery.textScalerOf(context);
                      final textTheme = Theme.of(context).textTheme;
                      double lineHeight(
                        TextStyle? style, {
                        required bool scaled,
                      }) {
                        final size = style?.fontSize ?? 14;
                        return (scaled ? textScaler.scale(size) : size) *
                            (style?.height ?? 1.2);
                      }

                      final navLabel = compact
                          ? textTheme.labelLarge
                          : textTheme.bodyLarge;
                      final navTextGrowth = iconsOnly
                          ? 0.0
                          : math.max<double>(
                              0,
                              lineHeight(navLabel, scaled: true) -
                                  math.max<double>(
                                    24,
                                    lineHeight(navLabel, scaled: false),
                                  ),
                            );
                      final subLabel = compact
                          ? textTheme.labelLarge
                          : textTheme.bodyMedium;
                      final subTextGrowth = math.max<double>(
                        0,
                        lineHeight(subLabel, scaled: true) -
                            lineHeight(subLabel, scaled: false),
                      );
                      // Tile plus its gap: 48 + 12 on the phone rail, a 40 row + 2
                      // on the 240 sidebar, a 44 tile + 2 on the 72 rail.
                      final navTileEstimatedHeight =
                          (iconsOnly
                              ? 46.0
                              : compact
                              ? 42.0
                              : 64.0) +
                          navTextGrowth;
                      // A half pixel over: seven pages (Downloaded) overflowed by a pixel at
                      // 115 percent text when this was exactly 44.
                      final subNavTileEstimatedHeight =
                          (compact ? 42.0 : 44.5) + subTextGrowth;
                      final subNavTrailingGap = compact ? 0.0 : 6.0;
                      const railCutoffSlack = 4.0;
                      final librarySubSectionCount =
                          visibleLibrarySections.length;
                      final navViewportHeight = constraints.maxHeight.clamp(
                        0.0,
                        double.infinity,
                      );
                      final baseNavHeight =
                          destinations.length * navTileEstimatedHeight;
                      final inlineLibraryNavHeight =
                          baseNavHeight +
                          (librarySubSectionCount * subNavTileEstimatedHeight) +
                          subNavTrailingGap;
                      final librarySectionsFitHeight =
                          navViewportHeight >=
                          (inlineLibraryNavHeight + railCutoffSlack);
                      final sectionsFit = librarySectionsFit;
                      if (sectionsFit != null &&
                          sectionsFit.value != librarySectionsFitHeight) {
                        // Reported after layout; the notifier drives the Library
                        // page, which must not change while this sidebar lays out.
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          sectionsFit.value = librarySectionsFitHeight;
                        });
                      }
                      final showLibrarySectionsInline =
                          !iconsOnly &&
                          showLibrarySubNavigation &&
                          librarySectionsFitHeight;
                      final visibleNavContentHeight = showLibrarySectionsInline
                          ? inlineLibraryNavHeight
                          : baseNavHeight;
                      final useScrollableRail =
                          allowScrollableRail &&
                          navViewportHeight <
                              (visibleNavContentHeight + (railCutoffSlack * 3));

                      final navTiles = <Widget>[
                        for (
                          var i = 0;
                          i < destinations.length;
                          i++
                        ) ...<Widget>[
                          Padding(
                            padding: EdgeInsets.only(
                              bottom: desktopForm ? 2 : 12,
                            ),
                            child: _withSettingsGlyph(
                              enabled:
                                  compact && i == ShellBranch.settings.index,
                              tile: _RailNavTile(
                                key: ValueKey('railNavTile-$i'),
                                destination: destinations[i],
                                selected: i == selectedIndex,
                                onTap: () => onDestinationSelected(i),
                                iconsOnly: iconsOnly,
                                compact: compact,
                                peekStrip: peekStrip,
                                showBadge: false,
                              ),
                            ),
                          ),
                          if (showLibrarySectionsInline && i == 1) ...<Widget>[
                            for (final section in visibleLibrarySections)
                              _RailSubNavTile(
                                key: ValueKey<String>(
                                  'railLibrarySection-${section.name}',
                                ),
                                label: _librarySectionShellLabel(
                                  context,
                                  section,
                                ),
                                selected:
                                    selectedIndex ==
                                        ShellBranch.library.index &&
                                    selectedLibrarySection == section,
                                onTap: () => onLibrarySectionSelected(section),
                                desktop: compact,
                              ),
                            if (!compact) const SizedBox(height: 6),
                          ],
                        ],
                      ];

                      // Playlists take what the destinations (and, inline, the
                      // Library sections) leave over; they never count towards
                      // `librarySectionsFit`. Too little room, or a scrolling rail,
                      // omits the block.
                      final playlistRowHeight = iconsOnly
                          ? 42.0
                          : math.max<double>(
                                  40,
                                  lineHeight(
                                        textTheme.labelLarge,
                                        scaled: true,
                                      ) +
                                      16,
                                ) +
                                2;
                      final playlistBlockGap = iconsOnly ? 20.0 : 12.0;
                      final playlistHeaderHeight = iconsOnly ? 0.0 : 40.0;
                      final showPlaylistBlock =
                          playlistsOn &&
                          !useScrollableRail &&
                          navViewportHeight - visibleNavContentHeight >=
                              playlistBlockGap +
                                  playlistHeaderHeight +
                                  playlistRowHeight;

                      final navRegion = showPlaylistBlock
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                ...navTiles,
                                SizedBox(height: playlistBlockGap),
                                Expanded(
                                  child: _SidebarPlaylists(
                                    iconsOnly: iconsOnly,
                                    peekStrip: peekStrip,
                                    peekCollapsed: peekCollapsed,
                                    onOpened: onPlaylistOpened,
                                  ),
                                ),
                              ],
                            )
                          : useScrollableRail
                          ? SingleChildScrollView(
                              padding: EdgeInsets.only(
                                bottom: iconsOnly ? OfflineGlyph.reserve : 0,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: navTiles,
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[...navTiles, const Spacer()],
                            );

                      return navRegion;
                    },
                  ),
                ),
                // The 72 px rail has no room beside Settings: the glyph is
                // overlaid in the nav region's bottom corner, centred under
                // the icons (x 24); the lists keep it clear. The 240 sidebar
                // overlays it on the Settings tile's trailing end instead.
                if (iconsOnly)
                  const PositionedDirectional(
                    start: 4,
                    bottom: 0,
                    child: OfflineGlyph(labelTrailing: true),
                  ),
              ],
            ),
          ),
          if (desktopForm)
            ExcludeFocus(
              excluding: peekCollapsed,
              child: ExcludeSemantics(
                excluding: peekCollapsed,
                child: LibrarySyncSidebarRow(
                  iconsOnly: iconsOnly,
                  peekStrip: peekStrip,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The sidebar's Playlists block: yours, then others', with a new-playlist
/// button. Lazy and scrolling on its own; loading and error keep the last rows
/// (silent self-healing), so there is no spinner or notice.
class _SidebarPlaylists extends ConsumerWidget {
  const new({
    required this.iconsOnly,
    required this.peekStrip,
    required this.peekCollapsed,
    required this.onOpened,
  });

  final bool iconsOnly;
  final bool peekStrip;
  final bool peekCollapsed;
  final VoidCallback? onOpened;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final shape = NavisShapeData.of(context);
    // The Library › Playlists list: yours, then the server's mixes (weekly,
    // Trending) under Made for You, then others'. Watched only while this
    // block is built.
    final itemsAsync = ref.watch(playlistLibraryItemsProvider);
    final items = itemsAsync.value ?? const <PlaylistLibraryItem>[];
    final rows = playlistLibraryRows(items, headings: !iconsOnly);
    String nameOf(PlaylistLibraryItem item) =>
        item.isTrending ? l10n.homeTrendingTitle : item.name;
    Widget coverOf(PlaylistLibraryItem item, double size) {
      final virtual = item.virtualPlaylist;
      if (virtual != null) {
        return ListenBrainzPlaylistArtwork(playlist: virtual, size: size);
      }
      if (item.isTrending) {
        return PlaylistCoverMosaic(
          coverArtIds: <String>[
            ...?item.trendingTracks
                ?.map((track) => track.resolvedSong?.coverArt)
                .nonNulls,
          ],
          size: size,
          fallbackIcon: Icons.trending_up_rounded,
        );
      }
      return PlaylistCoverThumb(playlist: item.playlist!, size: size);
    }

    void open(PlaylistLibraryItem item) {
      NavService.openPlaylistDetail(context, ref, item.id);
      onOpened?.call();
    }

    void create() {
      onOpened?.call();
      unawaited(showCreatePlaylistDialog(context, ref));
    }

    // Under auto-hide the closed overlay clips everything past the 72 strip;
    // the covers that still show are decoration until it opens.
    Widget hideWhileClosed(Widget child) => ExcludeFocus(
      excluding: peekCollapsed,
      child: ExcludeSemantics(excluding: peekCollapsed, child: child),
    );

    if (iconsOnly) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          NavisTooltip(
            message: l10n.playlistsCreateAction,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Material(
                key: const ValueKey<String>('desktopSidebarNewPlaylist'),
                color: Colors.transparent,
                borderRadius: shape.mdAll,
                child: InkWell(
                  borderRadius: shape.mdAll,
                  onTap: create,
                  child: SizedBox(
                    height: 40,
                    child: Icon(
                      Icons.add,
                      size: 24,
                      semanticLabel: l10n.playlistsCreateAction,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: FocusTraversalGroup(
              child: ListView.builder(
                key: const ValueKey<String>('desktopSidebarPlaylists'),
                padding: const EdgeInsets.only(bottom: OfflineGlyph.reserve),
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final item = rows[index] as PlaylistLibraryItem;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: NavisTooltip(
                      message: nameOf(item),
                      child: Semantics(
                        label: nameOf(item),
                        button: true,
                        onTap: () => open(item),
                        excludeSemantics: true,
                        child: Material(
                          key: ValueKey<String>(
                            'desktopSidebarPlaylist-${item.id}',
                          ),
                          color: Colors.transparent,
                          borderRadius: shape.mdAll,
                          child: InkWell(
                            borderRadius: shape.mdAll,
                            onTap: () => open(item),
                            child: SizedBox(
                              height: 40,
                              child: Center(
                                child: SizedBox.square(
                                  dimension: 28,
                                  child: coverOf(item, 28),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      );
    }

    // Under auto-hide the label column starts at x 72 (strip edge): the
    // header text and row labels stay clipped while closed.
    final labelInset = peekStrip ? 60.0 : 12.0;
    final headerStyle = textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: colorScheme.onSurfaceVariant,
    );
    return hideWhileClosed(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: 40,
            child: Row(
              children: <Widget>[
                SizedBox(width: labelInset),
                Expanded(
                  child: Text(
                    l10n.navPlaylists,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: headerStyle,
                  ),
                ),
                SizedBox(
                  width: 40,
                  height: 40,
                  child: IconButton(
                    key: const ValueKey<String>('desktopSidebarNewPlaylist'),
                    icon: const Icon(Icons.add, size: 24),
                    tooltip: l10n.playlistsCreateAction,
                    onPressed: create,
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(40, 40),
                      maximumSize: const Size(40, 40),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: shape.mdAll),
                      foregroundColor: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: items.isEmpty && itemsAsync.hasValue
                ? Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(labelInset, 10, 12, 10),
                      child: Text(
                        l10n.playlistsEmpty,
                        style: headerStyle?.copyWith(
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  )
                : FocusTraversalGroup(
                    child: ListView.builder(
                      key: const ValueKey<String>('desktopSidebarPlaylists'),
                      padding: EdgeInsets.only(
                        bottom: iconsOnly ? OfflineGlyph.reserve : 0,
                      ),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        if (row is PlaylistLibrarySection) {
                          return Padding(
                            padding: EdgeInsets.fromLTRB(labelInset, 12, 12, 4),
                            child: Text(
                              playlistSectionTitle(l10n, row),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: headerStyle?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          );
                        }
                        final item = row as PlaylistLibraryItem;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Material(
                            key: ValueKey<String>(
                              'desktopSidebarPlaylist-${item.id}',
                            ),
                            color: Colors.transparent,
                            borderRadius: shape.mdAll,
                            child: InkWell(
                              borderRadius: shape.mdAll,
                              onTap: () => open(item),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 40,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      // The row's text names it; the cover
                                      // would read the name a second time.
                                      ExcludeSemantics(
                                        child: SizedBox.square(
                                          dimension: 24,
                                          child: coverOf(item, 24),
                                        ),
                                      ),
                                      // Label at x 72 under auto-hide, as the
                                      // destination rows.
                                      SizedBox(width: peekStrip ? 24 : 12),
                                      Expanded(
                                        child: Text(
                                          nameOf(item),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: textTheme.labelLarge?.copyWith(
                                            fontWeight: FontWeight.w500,
                                            color: colorScheme.onSurface,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

String _librarySectionShellLabel(BuildContext context, LibrarySection section) {
  final l10n = AppLocalizations.of(context)!;
  return switch (section) {
    LibrarySection.albums => l10n.libraryTabAlbums,
    LibrarySection.liked => l10n.libraryTabLiked,
    LibrarySection.artists => l10n.libraryTabArtists,
    LibrarySection.genres => l10n.libraryTabGenres,
    LibrarySection.playlists => l10n.navPlaylists,
    LibrarySection.radio => l10n.navRadio,
    LibrarySection.downloaded => l10n.downloadsTabDownloaded,
  };
}

class _RailNavTile extends StatelessWidget {
  const new({
    super.key,
    required this.destination,
    required this.selected,
    required this.onTap,
    this.iconsOnly = false,
    this.compact = false,
    this.showBadge = false,
    this.peekStrip = false,
  });

  final _ShellDestination destination;
  final bool selected;
  final VoidCallback onTap;
  final bool iconsOnly;
  final bool compact;
  final bool showBadge;

  /// Auto-hide: the rail is clipped to the 72 px strip while closed, so the
  /// label starts at the strip's edge instead of 12 px inside it.
  final bool peekStrip;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    final shape = NavisShapeData.of(context);
    final selectedInk = colorStyle.onTonalControlFill(colorScheme);
    final textTheme = Theme.of(context).textTheme;
    final textStyle = (compact ? textTheme.labelLarge : textTheme.bodyLarge)
        ?.copyWith(
          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          color: selected ? selectedInk : colorScheme.onSurfaceVariant,
        );
    // Desktop rows (240 and 72) are 40 / 44 px with 12 px sides and an mdAll
    // radius; the phone rail keeps its 16 x 14 tiles and lgAll radius.
    final desktopForm = iconsOnly || compact;
    final radius = desktopForm ? shape.mdAll : shape.lgAll;
    final tilePadding = iconsOnly
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
        : compact
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
        : const EdgeInsets.symmetric(horizontal: 16, vertical: 14);

    final tile = Material(
      color: selected
          ? colorStyle.tonalControlFill(colorScheme)
          : Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: tilePadding,
          child: Row(
            mainAxisAlignment: iconsOnly
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: <Widget>[
              Badge(
                isLabelVisible: showBadge,
                child: Icon(
                  selected ? destination.selectedIcon : destination.icon,
                  size: 24,
                  // Icons style has no text: the icon names the destination.
                  semanticLabel: iconsOnly ? destination.label : null,
                  color: selected ? selectedInk : colorScheme.onSurfaceVariant,
                ),
              ),
              if (!iconsOnly) ...<Widget>[
                // Under auto-hide the label starts at x 72 (the strip's edge):
                // clipped away while closed.
                SizedBox(width: peekStrip ? 24 : 12),
                Expanded(
                  child: Text(
                    destination.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textStyle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return iconsOnly
        ? NavisTooltip(message: destination.label, child: tile)
        : tile;
  }
}

class _RailSubNavTile extends StatelessWidget {
  const new({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.desktop = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// The 240 desktop sidebar: a 40 px row, label inset 48, 2 px gap.
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    final textTheme = Theme.of(context).textTheme;
    final textStyle = (desktop ? textTheme.labelLarge : textTheme.bodyMedium)
        ?.copyWith(
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected
              ? colorStyle.onTonalControlFill(colorScheme)
              : colorScheme.onSurfaceVariant,
        );

    return Padding(
      padding: desktop
          ? const EdgeInsets.only(bottom: 2)
          : const EdgeInsets.only(left: 16, right: 6, bottom: 6),
      child: Material(
        color: selected
            ? colorStyle.tonalControlFill(colorScheme)
            : Colors.transparent,
        borderRadius: NavisShapeData.of(context).mdAll,
        child: InkWell(
          borderRadius: NavisShapeData.of(context).mdAll,
          onTap: onTap,
          child: Padding(
            padding: desktop
                ? const EdgeInsets.fromLTRB(48, 10, 12, 10)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textStyle,
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop Back/Forward history buttons, enabled from history state.
class _HistoryButtons extends ConsumerWidget {
  const new({this.vertical = false});

  final bool vertical;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final (canGoBack, canGoForward) = ref.watch(
      navigationHistoryProvider.select(
        (history) => (history.canGoBack, history.canGoForward),
      ),
    );
    Widget button({
      required String key,
      required IconData icon,
      required String tooltip,
      required bool enabled,
      required bool forward,
    }) {
      return SizedBox(
        width: 40,
        height: 40,
        child: IconButton(
          key: ValueKey<String>(key),
          icon: Icon(icon, size: 20),
          tooltip: tooltip,
          onPressed: enabled
              ? () =>
                    unawaited(NavService.navigateHistory(ref, forward: forward))
              : null,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            minimumSize: const Size(40, 40),
            maximumSize: const Size(40, 40),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      );
    }

    final children = <Widget>[
      button(
        key: 'desktopHistoryBack',
        icon: Icons.arrow_back_rounded,
        tooltip: l10n.navigationBackTooltip,
        enabled: canGoBack,
        forward: false,
      ),
      // 8 px apart side by side, 4 px stacked.
      SizedBox(width: vertical ? 0 : 8, height: vertical ? 4 : 0),
      button(
        key: 'desktopHistoryForward',
        icon: Icons.arrow_forward_rounded,
        tooltip: l10n.navigationForwardTooltip,
        enabled: canGoForward,
        forward: true,
      ),
    ];
    return vertical
        ? Column(mainAxisSize: MainAxisSize.min, children: children)
        : Row(mainAxisSize: MainAxisSize.min, children: children);
  }
}
