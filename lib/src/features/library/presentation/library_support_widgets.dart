part of 'library_screen.dart';

class _SectionRail extends StatelessWidget {
  const new({
    required this.labels,
    required this.activeLabel,
    required this.onLabelSelected,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    this.railKey,
    this.activeLabelKey,
    this.width = 36,
  });

  final Key? railKey;
  final Key? activeLabelKey;
  final double width;
  final List<String> labels;
  final String? activeLabel;
  final void Function(String label, {required bool animate}) onLabelSelected;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) {
      return const SizedBox.shrink();
    }

    final rail = SizedBox(
      key: railKey,
      width: width,
      child: LayoutBuilder(
        builder: (context, constraints) {
          void selectAtDy(double dy) {
            if (constraints.maxHeight <= 0) {
              return;
            }
            final normalized = ((dy / constraints.maxHeight) * labels.length)
                .clamp(0, labels.length - 0.0001);
            final index = normalized.floor().clamp(0, labels.length - 1);
            onLabelSelected(labels[index], animate: false);
          }

          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (details) {
              onInteractionStart();
              selectAtDy(details.localPosition.dy);
            },
            onPointerMove: (details) => selectAtDy(details.localPosition.dy),
            onPointerUp: (details) {
              selectAtDy(details.localPosition.dy);
              onInteractionEnd();
            },
            onPointerCancel: (_) => onInteractionEnd(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: NavisShapeData.of(context).mdAll,
              ),
              child: Column(
                children: labels
                    .map(
                      (label) => Expanded(
                        child: Center(
                          child: Text(
                            label,
                            key: label == activeLabel ? activeLabelKey : null,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: label == activeLabel
                                      ? Theme.of(context).colorScheme.primary
                                      : null,
                                  fontWeight: label == activeLabel
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                          ),
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ),
          );
        },
      ),
    );
    // The rail floats at the right edge: stay clear of a system strip there
    // (the iPhone Duo cover screen).
    return Padding(
      padding: EdgeInsets.only(right: sectionRailEndGap(context)),
      child: rail,
    );
  }
}

/// Space between the right edge of the page and a [_SectionRail]: a system
/// strip the rail must clear, and beside one the shell already cleared, the
/// page's 12 dp side margin. Lists and grids that reserve end space for the
/// rail add it to their reserve, so the rail never overlaps their content.
double sectionRailEndGap(BuildContext context) =>
    rightSystemInsetFor(context) + (ConsumedRightInset.of(context) ? 12 : 0);

class _RailOverlay extends StatelessWidget {
  const new({required this.overlayKey, required this.label});

  final Key overlayKey;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: DecoratedBox(
            key: overlayKey,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh
                  .withValues(alpha: 0.92),
              borderRadius: NavisShapeData.of(context).mdAll,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Text(
                label,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

@immutable
class _ArtistListItem {
  const new _({required this.letter, this.artist, this.second});

  const new header(String letter) : this._(letter: letter);

  const new artist(
    String letter,
    ArtistsTableData artist, [
    ArtistsTableData? second,
  ]) : this._(letter: letter, artist: artist, second: second);

  final String letter;
  final ArtistsTableData? artist;

  /// The right-hand artist of a two-column list row.
  final ArtistsTableData? second;
}

class _YearListItem {
  new header({
    required this.label,
    required this.isUnknownYear,
    this.decadeStart,
  }) : albums = const [];

  new albumRow(AlbumsTableData left, [AlbumsTableData? right])
    : label = '',
      isUnknownYear = false,
      decadeStart = null,
      albums = right != null ? [left, right] : [left];

  final String label;
  final bool isUnknownYear;
  final int? decadeStart;
  final List<AlbumsTableData> albums;

  bool get isHeader => albums.isEmpty;
}

/// The downloaded-only chip and sort pill above a Library list; shared
/// with the genre pages.
class LibrarySortFilterRow<T> extends StatelessWidget {
  const new({
    required this.sortLabel,
    required this.sortValue,
    required this.sortItems,
    required this.onSortChanged,
    required this.downloadedOnly,
    required this.onDownloadedOnlyChanged,
    this.likedOnly = false,
    this.onLikedOnlyChanged,
    this.sortKey = const ValueKey<String>('libraryAlbumSortControl'),
    this.alignWithGrid = true,
  });

  final Key sortKey;

  /// The full name of the sort ("Sort Albums By"), read out with the pill.
  final String sortLabel;
  final T sortValue;
  final List<NavisMenuOption<T>> sortItems;
  final ValueChanged<T> onSortChanged;
  final bool downloadedOnly;
  final ValueChanged<bool> onDownloadedOnlyChanged;
  final bool likedOnly;
  final ValueChanged<bool>? onLikedOnlyChanged;

  /// Insets by `ContentLayout.padding` to match a grid below. Pass false above
  /// a track or album list, whose rows sit on the fixed 12 px list inset.
  final bool alignWithGrid;

  Widget _sortPicker(AppLocalizations l10n) {
    return NavisMenuPicker<T>(
      key: sortKey,
      label: l10n.sortPillLabel,
      semanticsLabel:
          '$sortLabel: ${sortItems.where((o) => o.value == sortValue).firstOrNull?.label ?? ''}',
      value: sortValue,
      options: sortItems,
      onSelected: onSortChanged,
    );
  }

  List<Widget> _chips(AppLocalizations l10n) => <Widget>[
    FilterChip(
      label: Text(l10n.libraryDownloadedOnlyFilter),
      selected: downloadedOnly,
      onSelected: onDownloadedOnlyChanged,
      avatar: Icon(
        downloadedOnly ? Icons.download_done : Icons.download_outlined,
        size: 18,
      ),
    ),
    if (onLikedOnlyChanged != null)
      FilterChip(
        label: Text(l10n.libraryLikedOnlyFilter),
        selected: likedOnly,
        onSelected: onLikedOnlyChanged,
        avatar: Icon(
          likedOnly ? Icons.favorite : Icons.favorite_border_outlined,
          size: 18,
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return LayoutBuilder(
      builder: (context, outer) {
        // The grids below inset by `ContentLayout.padding`; use the same so
        // the chip lines up with the first card and the sort with the last.
        final inset = alignWithGrid
            ? ContentLayout.padding(outer.maxWidth)
            : 12.0;
        final width = outer.maxWidth - inset * 2;
        // At large system text the two controls still fit geometrically,
        // but each loses enough width to truncate its state label. Stack
        // them before that happens so both the active filter and sort stay
        // legible and directly actionable.
        final useStackedLayout =
            width < 320 || MediaQuery.textScalerOf(context).scale(1) > 1.3;

        final filters = Wrap(spacing: 8, runSpacing: 8, children: _chips(l10n));

        return Padding(
          padding: EdgeInsets.fromLTRB(inset, 8, inset, 12),
          child: useStackedLayout
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    filters,
                    const SizedBox(height: 8),
                    _sortPicker(l10n),
                  ],
                )
              // A fixed-width sort at the trailing edge: it must not share
              // the row's flex with the filters, or it starts mid-row.
              : Row(
                  children: <Widget>[
                    Expanded(child: filters),
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: width * 0.45),
                      child: _sortPicker(l10n),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _LoadingListPlaceholder extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ShimmerPlaceholder(height: 18, width: 180),
          SizedBox(height: 8),
          ShimmerPlaceholder(height: 14, width: 120),
        ],
      ),
    );
  }
}
