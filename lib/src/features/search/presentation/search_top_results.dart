import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/album_context_menu.dart';
import 'package:navis/src/common_widgets/artist_context_menu.dart';
import 'package:navis/src/common_widgets/artist_playback_action.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
import 'package:navis/src/common_widgets/flush_art_row.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/features/library/presentation/artist_playback_controller.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/search/presentation/search_song_menu.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/format_utils.dart';

/// The best matches across artists, albums and songs under one header: the
/// first is a hero card with Play, a second action and More, the others are
/// tiles. On desktop all of them share one row (2 : 1 : 1), on mobile the
/// tiles sit side by side under the hero.
class SearchTopResultsSection extends StatelessWidget {
  const new({required this.topResults, super.key, this.desktopMode = false});

  final List<SearchTopResult> topResults;
  final bool desktopMode;

  static const double _gap = 12;

  /// Narrower than this the hero (two flex shares) cannot hold its art, a
  /// one-line title and its actions. Measured: see the I27b foldable tests.
  static const double _rowLayoutMinWidth = 560;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final hero = KeyedSubtree(
      key: const ValueKey<String>('search-top-result-0'),
      child: _TopHero(result: topResults.first),
    );
    // Missing tiles leave empty space, so the hero keeps its width.
    List<Widget> tiles({required bool stretched}) => <Widget>[
      for (var i = 1; i <= 2; i++)
        if (i < topResults.length)
          KeyedSubtree(
            key: ValueKey<String>('search-top-result-$i'),
            child: _TopTile(result: topResults[i], stretched: stretched),
          )
        else
          const SizedBox.shrink(),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        NavisSectionHeader(
          title: l10n.searchTopResultsSection,
          compact: true,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          // The row is picked by the section's own width: a tablet pane
          // beside a rail is desktopMode but too narrow for it.
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (desktopMode && constraints.maxWidth >= _rowLayoutMinWidth) {
                return _heroRow(
                  constraints.maxWidth,
                  hero,
                  tiles(stretched: true),
                );
              }
              final phoneTiles = tiles(stretched: false);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  hero,
                  if (topResults.length > 1) ...<Widget>[
                    const SizedBox(height: _gap),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Expanded(child: phoneTiles[0]),
                          const SizedBox(width: _gap),
                          Expanded(child: phoneTiles[1]),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// Hero and tiles at 2 : 1 : 1 in one row; the tiles take the hero's height.
  /// Stacked rather than an IntrinsicHeight row, because a tile's art slot
  /// measures its own height (a LayoutBuilder has no intrinsic size).
  static Widget _heroRow(double width, Widget hero, List<Widget> tiles) {
    final tileWidth = (width - 2 * _gap) / 4;
    return SizedBox(
      width: width,
      child: Stack(
        children: <Widget>[
          SizedBox(width: tileWidth * 2, child: hero),
          for (var i = 0; i < tiles.length; i++)
            PositionedDirectional(
              start: tileWidth * 2 + (i + 1) * _gap + i * tileWidth,
              width: tileWidth,
              top: 0,
              bottom: 0,
              child: tiles[i],
            ),
        ],
      ),
    );
  }
}

/// What a Top Result shows and does; the same handlers the result rows use.
class _TopView {
  const new({
    required this.title,
    required this.subtitle,
    required this.coverArtId,
    required this.isRemote,
    required this.cover,
    required this.open,
    required this.menu,
  });

  final String title;
  final String subtitle;
  final String? coverArtId;
  final bool isRemote;

  /// The art, square and filling its slot: the card's own clip draws the
  /// outer corners.
  final Widget Function() cover;

  /// What a screen reader says: the indicator in the subtitle is not read.
  String semanticLabel(BuildContext context) => isRemote
      ? '$title, $subtitle, ${AppLocalizations.of(context)!.externalSourceBadgeLabel}'
      : '$title, $subtitle';
  final VoidCallback open;
  final void Function(Offset? anchor, BuildContext anchorContext) menu;
}

_TopView _viewOf(BuildContext context, WidgetRef ref, SearchTopResult result) {
  final l10n = AppLocalizations.of(context)!;
  switch (result) {
    case TopArtistResult(:final artist):
      final isRemote = isExternalCatalogSource(
        id: artist.id,
        apiIsExternal: artist.isExternal,
      );
      final count = artist.albumCount ?? 0;
      final coverArt = _coverArtOf(
        artist.coverArt,
        id: artist.id,
        isRemote: isRemote,
        stored: () => ref.watch(artistByIdProvider(artist.id)).value?.coverArt,
      );
      return _TopView(
        title: artist.name,
        subtitle: count > 0
            ? l10n.searchTopArtistAlbums(count)
            : l10n.searchTopArtist,
        coverArtId: coverArt,
        isRemote: isRemote,
        cover: () => CoverArtImage(
          coverArtId: coverArt,
          size: kCoverArtStandardSize,
          borderRadius: BorderRadius.zero,
          placeholderIcon: Icons.person_outline,
          isExternalSource: isRemote,
          remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
        ),
        open: () => NavService.openArtistDetail(
          context,
          ref,
          artist.id,
          name: artist.name,
        ),
        menu: (anchor, _) => unawaited(
          showArtistContextMenu(context, ref, artist.id, anchor: anchor),
        ),
      );
    case TopAlbumResult(:final album):
      final isRemote = isExternalCatalogSource(
        id: album.id,
        apiIsExternal: album.isExternal,
      );
      final coverArt = _coverArtOf(
        album.coverArt,
        id: album.id,
        isRemote: isRemote,
        stored: () => ref.watch(albumProvider(album.id)).value?.album.coverArt,
      );
      final year = album.year;
      return _TopView(
        title: album.name,
        subtitle: year != null && year > 0
            ? l10n.searchTopAlbumYear('$year')
            : l10n.searchTopAlbum,
        coverArtId: coverArt,
        isRemote: isRemote,
        cover: () => CoverArtImage(
          coverArtId: coverArt,
          size: kCoverArtStandardSize,
          borderRadius: BorderRadius.zero,
          isExternalSource: isRemote,
          remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
        ),
        open: () => NavService.openAlbumDetail(
          context,
          ref,
          album.id,
          name: album.name,
          artistName: album.artist,
        ),
        menu: (anchor, _) => unawaited(
          showAlbumContextMenu(context, ref, album.id, anchor: anchor),
        ),
      );
    case TopSongResult(:final song):
      final isRemote = isExternalCatalogSource(
        id: song.id,
        apiIsExternal: song.isExternal,
      );
      final album = song.album?.trim() ?? '';
      final seconds = song.duration ?? 0;
      final duration = formatSeconds(seconds);
      return _TopView(
        title: song.title,
        subtitle: switch ((album.isNotEmpty, seconds > 0)) {
          (true, true) => l10n.searchTopSongAlbumDuration(album, duration),
          (true, false) => l10n.searchTopSongAlbum(album),
          (false, true) => l10n.searchTopSongDuration(duration),
          (false, false) => l10n.searchTopSong,
        },
        coverArtId: song.coverArt,
        isRemote: isRemote,
        cover: () => CoverArtImage(
          coverArtId: song.coverArt,
          size: kCoverArtStandardSize,
          borderRadius: BorderRadius.zero,
          isExternalSource: isRemote,
          remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
        ),
        open: () => unawaited(
          ref.read(queueProvider.notifier).replaceWithSongs(<Song>[song]),
        ),
        menu: (anchor, anchorContext) => showSearchSongMenu(
          context,
          ref,
          song,
          anchor: anchor,
          anchorContext: anchorContext,
        ),
      );
  }
}

/// The art id a Top Result shows: its own, else (an artist or album built from
/// a song's ids, which carries none) the one the library stored for it, the
/// way the item's page reads it, else a remote item's own id, which the server
/// serves as its cover. Null shows the placeholder until the library has it.
String? _coverArtOf(
  String? own, {
  required String id,
  required bool isRemote,
  required String? Function() stored,
}) {
  if (own != null && own.trim().isNotEmpty) return own;
  final fromLibrary = stored();
  if (fromLibrary != null && fromLibrary.trim().isNotEmpty) return fromLibrary;
  return isRemote ? id : null;
}

Offset? _centerOf(BuildContext context) {
  final box = context.findRenderObject();
  return box is RenderBox
      ? box.localToGlobal(box.size.center(Offset.zero))
      : null;
}

class _TopSubtitle extends StatelessWidget {
  const new({required this.view, this.wraps = false});

  final _TopView view;

  /// A narrow tile or hero (large text) moves the Remote label under the
  /// subtitle when the two do not fit side by side.
  final bool wraps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final metadata = Text(
      view.subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    if (wraps && view.isRemote) {
      return Wrap(
        spacing: 8,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          metadata,
          // Scales down rather than overflow a very narrow tile.
          const FittedBox(
            fit: BoxFit.scaleDown,
            child: RemoteSourceIndicator(
              variant: RemoteSourceIndicatorVariant.inline,
            ),
          ),
        ],
      );
    }
    return RemoteSourceMetadataLine(
      metadata: metadata,
      isRemote: view.isRemote,
      spacing: 8,
    );
  }
}

class _TopHero extends ConsumerWidget {
  const new({required this.result});

  final SearchTopResult result;

  /// The art slot is this wide and the header at least this tall: square at
  /// the default text size.
  static const double _artWidth = 120;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final view = _viewOf(context, ref, result);
    final base = theme.colorScheme.surfaceContainerHigh;
    // Flat tint of the cover's colour; the plain surface until it resolves,
    // for a cover without one, and for a remote cover. Keyed by cover, so a
    // new query never shows the previous hero's colour.
    final coverId = view.coverArtId?.trim() ?? '';
    final request = (coverArtId: coverId, size: kCoverArtStandardSize);
    final seed = coverId.isEmpty || view.isRemote
        ? null
        : ref.watch(artworkSeedColorProvider(request)).value ??
              ref.watch(dynamicAccentColorCacheProvider).peekArtwork(request);
    final color = seed == null
        ? base
        : Color.alphaBlend(Color(seed).withValues(alpha: 0.28), base);
    final radius = NavisShapeData.of(context).lgAll;
    final secondary = switch (result) {
      // A remote song's heart is shown disabled and explains itself on tap.
      TopSongResult(:final song) => SongHeartButton(
        songId: song.id,
        isRemote: view.isRemote,
        keyPrefix: 'search-top-song',
        outlined: true,
      ),
      TopArtistResult(:final artist) => IconButton.outlined(
        tooltip: l10n.albumDetailShuffleAction,
        icon: const Icon(Icons.shuffle_rounded),
        onPressed: () => unawaited(
          startArtistPlayback(
            ProviderScope.containerOf(context, listen: false),
            artist.id,
            ArtistPlaybackAction.shuffle,
          ),
        ),
      ),
      TopAlbumResult(:final album) => IconButton.outlined(
        tooltip: l10n.albumDetailShuffleAction,
        icon: const Icon(Icons.shuffle_rounded),
        onPressed: () => unawaited(playAlbumById(ref, album.id, shuffle: true)),
      ),
    };

    return AnimatedContainer(
      duration: MotionPolicy.of(context).tint,
      decoration: BoxDecoration(color: color, borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        // The whole card opens the result; Play, the second action and More
        // sit on it and take their own taps. The header below carries the
        // semantics, so the buttons stay separate nodes for a screen reader.
        child: Builder(
          builder: (cardContext) => InkWell(
            excludeFromSemantics: true,
            onTap: view.open,
            enableFeedback: false,
            onLongPress: withLongPressHaptic(
              () => view.menu(null, cardContext),
            ),
            onSecondaryTapDown: (details) =>
                view.menu(details.globalPosition, cardContext),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Semantics(
                  button: true,
                  container: true,
                  excludeSemantics: true,
                  label: view.semanticLabel(context),
                  onTap: view.open,
                  onLongPress: () => view.menu(null, cardContext),
                  child: FlushArtRow(
                    artKey: const ValueKey<String>('search-top-art'),
                    art: view.cover(),
                    artWidth: _artWidth,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        8,
                        16,
                        8,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              view.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 4),
                            _TopSubtitle(view: view, wraps: true),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // A long press or right-click on a button is the button's own;
                // the card's menu gestures reach only the space around them.
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 16),
                  child: _OwnGestures(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        FilledButton.icon(
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(l10n.albumDetailPlayAction),
                          onPressed: () => _play(context, ref, view),
                        ),
                        secondary,
                        Builder(
                          builder: (buttonContext) => IconButton(
                            key: result is TopSongResult
                                ? ValueKey<String>(
                                    'search-top-song-menu-'
                                    '${(result as TopSongResult).song.id}',
                                  )
                                : const ValueKey<String>('search-top-menu'),
                            tooltip: l10n.actionMore,
                            icon: const Icon(Icons.more_horiz_rounded),
                            // On touch the song menu anchors to the button instead.
                            onPressed: () => view.menu(
                              result is TopSongResult &&
                                      !resolveAdaptiveContextFor(buttonContext)
                                          .desktopRuntime
                                  ? null
                                  : _centerOf(buttonContext),
                              buttonContext,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _play(BuildContext context, WidgetRef ref, _TopView view) {
    switch (result) {
      case TopArtistResult(:final artist):
        unawaited(
          startArtistPlayback(
            ProviderScope.containerOf(context, listen: false),
            artist.id,
            ArtistPlaybackAction.play,
          ),
        );
      case TopAlbumResult(:final album):
        unawaited(playAlbumById(ref, album.id));
      case TopSongResult():
        view.open();
    }
  }
}

/// Takes the long press and right-click that land on [child]'s widgets, so the
/// card behind it does not also open its menu. It hit-tests only where a child
/// does: the empty space around the buttons still belongs to the card.
class _OwnGestures extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPress: () {},
    onSecondaryTapDown: (_) {},
    child: child,
  );
}

class _TopTile extends ConsumerWidget {
  const new({required this.result, this.stretched = false});

  final SearchTopResult result;

  /// The tile has the hero's height (desktop row): its art slot widens to a
  /// square, at most half the tile. Otherwise it keeps [_artwork] and the
  /// tile is as tall as its text.
  final bool stretched;

  static const double _artwork = 72;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final view = _viewOf(context, ref, result);
    final shape = NavisShapeData.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      shape: shape.lgShape,
      clipBehavior: Clip.antiAlias,
      child: Builder(
        builder: (cardContext) => Semantics(
          button: true,
          container: true,
          excludeSemantics: true,
          label: view.semanticLabel(context),
          onTap: view.open,
          onLongPress: () => view.menu(null, cardContext),
          child: InkWell(
            onTap: view.open,
            enableFeedback: false,
            onLongPress: withLongPressHaptic(
              () => view.menu(null, cardContext),
            ),
            onSecondaryTapDown: (details) =>
                view.menu(details.globalPosition, cardContext),
            child: _maybeSquare(
              (artWidth) => FlushArtRow(
                artKey: const ValueKey<String>('search-top-art'),
                art: view.cover(),
                artWidth: artWidth,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        // One line keeps the art square; the tooltip
                        // shows the full title on hover.
                        Tooltip(
                          message: view.title,
                          excludeFromSemantics: true,
                          child: Text(
                            view.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        const SizedBox(height: 2),
                        _TopSubtitle(view: view, wraps: true),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // A LayoutBuilder has no intrinsic size, so only a tile that is not under
  // the phone row's IntrinsicHeight uses one.
  Widget _maybeSquare(Widget Function(double artWidth) build) => stretched
      ? LayoutBuilder(
          builder: (context, constraints) => build(
            math.max(
              _artwork,
              math.min(constraints.maxHeight, constraints.maxWidth / 2),
            ),
          ),
        )
      : build(_artwork);
}
