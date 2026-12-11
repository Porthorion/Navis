import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// One entry of the optional sort section of [LikedDownloadedFilterButton].
class FilterSortOption {
  const new({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;
  final Key? key;
}

/// Filters a list to liked and/or downloaded items, with an optional sort.
///
/// A single button replaces an always-visible filter row; a badge shows how
/// many filters are active so a shortened list is never unexplained. The
/// optional keys let each page keep its own test handles. With [toolbar] it is
/// the bare funnel of a Library page toolbar: it fills with the accent colour
/// while a filter is active (the page lists them as chips) and has no badge.
/// [sortOptions] adds a sort section above the toggles; sort is not a filter.
/// A null [onLikedOnlyChanged] leaves the Liked toggle out.
class LikedDownloadedFilterButton extends StatelessWidget {
  const new({
    required this.likedOnly,
    required this.downloadedOnly,
    required this.onDownloadedOnlyChanged,
    this.onLikedOnlyChanged,
    this.outlined = true,
    this.toolbar = false,
    this.sortOptions = const <FilterSortOption>[],
    this.buttonKey,
    this.likedKey,
    this.downloadedKey,
    super.key,
  });

  final bool likedOnly;
  final bool downloadedOnly;
  final ValueChanged<bool>? onLikedOnlyChanged;
  final ValueChanged<bool> onDownloadedOnlyChanged;
  final bool outlined;
  final bool toolbar;
  final List<FilterSortOption> sortOptions;
  final Key? buttonKey;
  final Key? likedKey;
  final Key? downloadedKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activeCount = (likedOnly ? 1 : 0) + (downloadedOnly ? 1 : 0);
    final onLikedOnlyChanged = this.onLikedOnlyChanged;
    return MenuAnchor(
      style: MenuStyle(
        shape: WidgetStatePropertyAll(NavisShapeData.of(context).lgShape),
      ),
      menuChildren: <Widget>[
        for (final option in sortOptions)
          MenuItemButton(
            key: option.key,
            leadingIcon: Icon(option.selected ? Icons.check : null),
            onPressed: option.onSelected,
            child: Text(option.label),
          ),
        if (sortOptions.isNotEmpty) const Divider(height: 1),
        if (onLikedOnlyChanged != null)
          CheckboxMenuButton(
            key: likedKey,
            value: likedOnly,
            closeOnActivate: false,
            onChanged: (value) => onLikedOnlyChanged(value ?? false),
            child: Text(l10n.libraryLikedOnlyFilter),
          ),
        CheckboxMenuButton(
          key: downloadedKey,
          value: downloadedOnly,
          closeOnActivate: false,
          onChanged: (value) => onDownloadedOnlyChanged(value ?? false),
          child: Text(l10n.libraryDownloadedOnlyFilter),
        ),
      ],
      builder: (context, controller, _) {
        void toggle() =>
            controller.isOpen ? controller.close() : controller.open();
        final tooltip = l10n.albumDetailFilterLabel;
        if (toolbar) {
          return IconButton(
            key: buttonKey,
            tooltip: tooltip,
            onPressed: toggle,
            color: activeCount > 0
                ? Theme.of(context).colorScheme.primary
                : null,
            icon: Icon(
              activeCount > 0 ? Icons.filter_alt : Icons.filter_alt_outlined,
            ),
          );
        }
        final icon = Badge(
          isLabelVisible: activeCount > 0,
          label: Text('$activeCount'),
          child: Icon(
            activeCount > 0 ? Icons.filter_alt : Icons.filter_alt_outlined,
          ),
        );
        return outlined
            ? IconButton.outlined(
                key: buttonKey,
                tooltip: tooltip,
                isSelected: activeCount > 0,
                onPressed: toggle,
                icon: icon,
              )
            : IconButton(
                key: buttonKey,
                tooltip: tooltip,
                isSelected: activeCount > 0,
                onPressed: toggle,
                icon: icon,
              );
      },
    );
  }
}

/// What a song list shows when the Liked and/or Downloaded filters hide every
/// song: names the active filters and offers to clear them.
class LikedDownloadedEmptyState extends StatelessWidget {
  const new({
    required this.likedOnly,
    required this.downloadedOnly,
    required this.onShowAll,
    this.inPlaylist = false,
    super.key,
  });

  final bool likedOnly;
  final bool downloadedOnly;
  final VoidCallback onShowAll;

  /// Words the Liked empty state for a playlist instead of an album.
  final bool inPlaylist;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final both = likedOnly && downloadedOnly;
    return EmptyState(
      title: both
          ? l10n.albumDetailFiltersEmptyTitle
          : downloadedOnly
          ? l10n.libraryDownloadedOnlyEmpty
          : inPlaylist
          ? l10n.playlistDetailLikedTracksEmptyTitle
          : l10n.albumDetailLikedTracksEmptyTitle,
      subtitle: both
          ? null
          : downloadedOnly
          ? l10n.libraryDownloadedOnlyEmptySubtitle
          : inPlaylist
          ? l10n.playlistDetailLikedTracksEmptySubtitle
          : l10n.albumDetailLikedTracksEmptySubtitle,
      icon: likedOnly
          ? Icons.favorite_border_outlined
          : Icons.download_done_outlined,
      action: FilledButton.tonal(
        style: NavisColorStyleData.tonalStyleOf(context),
        onPressed: onShowAll,
        child: Text(l10n.albumDetailShowAllTracksAction),
      ),
    );
  }
}
