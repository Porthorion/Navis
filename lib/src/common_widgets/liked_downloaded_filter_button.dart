import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// Filters a song list to liked and/or downloaded songs.
///
/// A single button replaces an always-visible filter row; a badge shows how
/// many filters are active so a shortened list is never unexplained. The
/// optional keys let each page keep its own test handles.
class LikedDownloadedFilterButton extends StatelessWidget {
  const new({
    required this.likedOnly,
    required this.downloadedOnly,
    required this.onLikedOnlyChanged,
    required this.onDownloadedOnlyChanged,
    this.outlined = true,
    this.buttonKey,
    this.likedKey,
    this.downloadedKey,
    super.key,
  });

  final bool likedOnly;
  final bool downloadedOnly;
  final ValueChanged<bool> onLikedOnlyChanged;
  final ValueChanged<bool> onDownloadedOnlyChanged;
  final bool outlined;
  final Key? buttonKey;
  final Key? likedKey;
  final Key? downloadedKey;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activeCount = (likedOnly ? 1 : 0) + (downloadedOnly ? 1 : 0);
    return MenuAnchor(
      menuChildren: <Widget>[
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
        final icon = Badge(
          isLabelVisible: activeCount > 0,
          label: Text('$activeCount'),
          child: const Icon(Icons.filter_list),
        );
        final tooltip = l10n.albumDetailFilterLabel;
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
    super.key,
  });

  final bool likedOnly;
  final bool downloadedOnly;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final both = likedOnly && downloadedOnly;
    return EmptyState(
      title: both
          ? l10n.albumDetailFiltersEmptyTitle
          : downloadedOnly
          ? l10n.libraryDownloadedOnlyEmpty
          : l10n.albumDetailLikedTracksEmptyTitle,
      subtitle: both
          ? null
          : downloadedOnly
          ? l10n.libraryDownloadedOnlyEmptySubtitle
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
