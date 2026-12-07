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
                                fontSize: 12,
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
    this.largeTiles = false,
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

  /// Auto-hide: this rail is clipped to a 64 px strip while closed, so the
  /// lock and the icons sit inside the strip and Back/Forward and the labels
  /// start past it.
  final bool peekStrip;

  /// With [peekStrip], the rail is closed: what lies past the strip is
  /// clipped away, so it is also kept out of focus and semantics.
  final bool peekCollapsed;

  /// The Large desktop style: bigger labels in 52 px tiles.
  final bool largeTiles;

  Widget _autohideButton(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: IconButton(
        key: const ValueKey<String>('desktopNavbarAutohideToggle'),
        icon: Icon(
          navbarAutohide ? Icons.lock_open_rounded : Icons.lock_rounded,
          size: 16,
        ),
        tooltip: navbarAutohide
            ? AppLocalizations.of(context)!.desktopNavbarLockTooltip
            : AppLocalizations.of(context)!.desktopNavbarUnlockTooltip,
        onPressed: onToggleAutohide,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          minimumSize: const Size(32, 32),
          maximumSize: const Size(32, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final iconsOnly = navbarStyle == 'icons';
    final compact = navbarStyle == 'compact';
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (iconsOnly)
            Column(
              children: <Widget>[
                if (showHistoryControls) const _HistoryButtons(vertical: true),
                if (onToggleAutohide != null) _autohideButton(context),
              ],
            )
          else if (peekStrip)
            Row(
              children: <Widget>[
                // Centres the lock in the 64 px strip: 4 outer + 2 + 10 + 16.
                const SizedBox(width: 10),
                if (onToggleAutohide != null) _autohideButton(context),
                const SizedBox(width: 24),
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
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Large text grows a tile by its label's extra line height
                // (a nav tile's 24 px icon hides the label until it is taller
                // than that); small text never shrinks a tile. Without this
                // one more Library section overflows the rail.
                final textScaler = MediaQuery.textScalerOf(context);
                final textTheme = Theme.of(context).textTheme;
                double lineHeight(TextStyle? style, {required bool scaled}) {
                  final size = style?.fontSize ?? 14;
                  return (scaled ? textScaler.scale(size) : size) *
                      (style?.height ?? 1.2);
                }

                // The Large style's labels are 2 sp bigger (see _NavTile).
                final navBase = textTheme.bodyLarge;
                final navLabel = largeTiles
                    ? navBase?.copyWith(fontSize: (navBase.fontSize ?? 16) + 2)
                    : navBase;
                final navTextGrowth = math.max<double>(
                  0,
                  lineHeight(navLabel, scaled: true) -
                      math.max<double>(24, lineHeight(navLabel, scaled: false)),
                );
                final subLabel = textTheme.bodyMedium;
                final subTextGrowth = math.max<double>(
                  0,
                  lineHeight(subLabel, scaled: true) -
                      lineHeight(subLabel, scaled: false),
                );
                // Tile plus its 12 px gap: 44, 52 or 55 px of tile.
                final navTileEstimatedHeight =
                    (largeTiles
                        ? 68.0
                        : compact
                        ? 56.0
                        : 64.0) +
                    navTextGrowth;
                final subNavTileEstimatedHeight = 44.0 + subTextGrowth;
                const subNavTrailingGap = 6.0;
                const railCutoffSlack = 4.0;
                final librarySubSectionCount = visibleLibrarySections.length;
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
                  for (var i = 0; i < destinations.length; i++) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _RailNavTile(
                        key: ValueKey('railNavTile-$i'),
                        destination: destinations[i],
                        selected: i == selectedIndex,
                        onTap: () => onDestinationSelected(i),
                        iconsOnly: iconsOnly,
                        compact: compact,
                        peekStrip: peekStrip,
                        large: largeTiles,
                        showBadge: false,
                      ),
                    ),
                    if (showLibrarySectionsInline && i == 1) ...<Widget>[
                      for (final section in visibleLibrarySections)
                        _RailSubNavTile(
                          key: ValueKey<String>(
                            'railLibrarySection-${section.name}',
                          ),
                          label: _librarySectionShellLabel(context, section),
                          selected:
                              selectedIndex == ShellBranch.library.index &&
                              selectedLibrarySection == section,
                          onTap: () => onLibrarySectionSelected(section),
                        ),
                      const SizedBox(height: 6),
                    ],
                  ],
                ];

                final navRegion = useScrollableRail
                    ? SingleChildScrollView(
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
    this.large = false,
  });

  final _ShellDestination destination;
  final bool selected;
  final VoidCallback onTap;
  final bool iconsOnly;
  final bool compact;
  final bool showBadge;

  /// Auto-hide: the icon sits at the centre of the 64 px strip (4 + 2 outer
  /// rail insets + 14), whatever the style, and the label follows it.
  final bool peekStrip;

  /// Large: labels 2 sp bigger, which with the 14 px tile padding makes the
  /// tile at least 52 px tall.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    final selectedInk = colorStyle.onTonalControlFill(colorScheme);
    final base = Theme.of(context).textTheme.bodyLarge;
    final textStyle = base?.copyWith(
      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
      color: selected ? selectedInk : colorScheme.onSurfaceVariant,
      fontSize: large ? (base.fontSize ?? 16) + 2 : null,
    );
    final tilePadding = iconsOnly
        ? const EdgeInsets.symmetric(horizontal: 4, vertical: 12)
        : peekStrip
        ? EdgeInsets.symmetric(horizontal: 14, vertical: compact ? 10 : 14)
        : compact
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
        : const EdgeInsets.symmetric(horizontal: 16, vertical: 14);

    final tile = Material(
      color: selected
          ? colorStyle.tonalControlFill(colorScheme)
          : Colors.transparent,
      borderRadius: NavisShapeData.of(context).lgAll,
      child: InkWell(
        borderRadius: NavisShapeData.of(context).lgAll,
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
                // The label starts at the strip's edge: clipped away while closed.
                SizedBox(width: peekStrip ? 20 : 12),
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
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      color: selected
          ? colorStyle.onTonalControlFill(colorScheme)
          : colorScheme.onSurfaceVariant,
    );

    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 6, bottom: 6),
      child: Material(
        color: selected
            ? colorStyle.tonalControlFill(colorScheme)
            : Colors.transparent,
        borderRadius: NavisShapeData.of(context).mdAll,
        child: InkWell(
          borderRadius: NavisShapeData.of(context).mdAll,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
        width: 32,
        height: 32,
        child: IconButton(
          key: ValueKey<String>(key),
          icon: Icon(icon, size: 18),
          tooltip: tooltip,
          onPressed: enabled
              ? () =>
                    unawaited(NavService.navigateHistory(ref, forward: forward))
              : null,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            minimumSize: const Size(32, 32),
            maximumSize: const Size(32, 32),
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
