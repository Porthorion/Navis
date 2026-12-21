import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/album_context_menu.dart';
import 'package:navis/src/common_widgets/artist_context_menu.dart';
import 'package:navis/src/common_widgets/artist_playback_action.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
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
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/format_utils.dart';

/// The best matches across artists, albums and songs under one header: the
/// first is a hero card (art inset in its own shape, Play, a second action and
/// More), the others are plain rows with 48 px art. On mobile the rows sit
/// under the card, on desktop they are a column beside it (3 : 2); a hero
/// alone fills the width.
class SearchTopResultsSection extends StatelessWidget {
  const new({required this.topResults, super.key, this.desktopMode = false});

  final List<SearchTopResult> topResults;
  final bool desktopMode;

  static const double _gap = 16;

  /// Narrower than this (the section's content width) the card and the
  /// relatives column do not fit side by side.
  static const double _rowLayoutMinWidth = 560;

  /// A lone hero at least this wide puts Play, the second action and More
  /// beside the title; narrower, they sit under it.
  static const double _inlineHeroMinWidth = 880;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    Widget hero({bool inline = false}) => KeyedSubtree(
      key: const ValueKey<String>('search-top-result-0'),
      child: _TopHero(result: topResults.first, inline: inline),
    );
    final rows = <Widget>[
      for (var i = 1; i < topResults.length && i <= 2; i++)
        KeyedSubtree(
          key: ValueKey<String>('search-top-result-$i'),
          child: _TopRow(result: topResults[i]),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        NavisSectionHeader(
          title: l10n.searchTopResultsSection,
          compact: true,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
        ),
        // The layout is picked by the section's own width: a tablet pane
        // beside a rail is desktopMode but too narrow for the row.
        LayoutBuilder(
          builder: (context, constraints) {
            const padding = EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8);
            final inner = constraints.maxWidth - padding.horizontal;
            // A lone hero has no relatives to share the row with: it fills it.
            if (desktopMode && rows.isEmpty) {
              return Padding(
                padding: padding,
                child: hero(inline: inner >= _inlineHeroMinWidth),
              );
            }
            if (desktopMode && inner >= _rowLayoutMinWidth) {
              return Padding(
                padding: padding,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(flex: 3, child: hero()),
                    const SizedBox(width: _gap),
                    Expanded(flex: 2, child: Column(children: rows)),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(padding: padding, child: hero()),
                ...rows,
              ],
            );
          },
        ),
      ],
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
    this.song,
  });

  final String title;
  final String subtitle;
  final String? coverArtId;
  final bool isRemote;

  /// The art, `extent` square, clipped in the shape its setting gives (round
  /// for an artist, rounded for an album or song).
  final Widget Function(double extent) cover;

  /// What a screen reader says: the indicator in the subtitle is not read.
  String semanticLabel(BuildContext context, {bool withArtist = false}) {
    final artist = withArtist ? song?.artist : null;
    final head = artist == null ? title : '$title, $artist';
    return isRemote
        ? '$head, $subtitle, ${AppLocalizations.of(context)!.externalSourceBadgeLabel}'
        : '$head, $subtitle';
  }

  final VoidCallback open;
  final void Function(Offset? anchor, BuildContext anchorContext) menu;

  /// A song's own lines for the hero card (null for an artist or album); blank
  /// values are null so the card leaves no gap.
  final _SongLines? song;
}

typedef _SongLines = ({String? artist, String? album, String? duration});

/// [value] trimmed, or null when it is missing or blank.
String? _text(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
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
        cover: (extent) => CoverArtImage(
          coverArtId: coverArt,
          size: _artSize(extent),
          width: extent,
          height: extent,
          shape: ArtworkShapeRole.artist,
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
        cover: (extent) => CoverArtImage(
          coverArtId: coverArt,
          size: _artSize(extent),
          width: extent,
          height: extent,
          shape: ArtworkShapeRole.cover,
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
      final album = _text(song.album) ?? '';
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
        song: (
          artist: _text(song.artist),
          album: _text(song.album),
          duration: seconds > 0 ? duration : null,
        ),
        coverArtId: song.coverArt,
        isRemote: isRemote,
        cover: (extent) => CoverArtImage(
          coverArtId: song.coverArt,
          size: _artSize(extent),
          width: extent,
          height: extent,
          shape: ArtworkShapeRole.cover,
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

/// Decode size for art [extent] wide: the hero's is the one its tint reads.
int _artSize(double extent) => extent > 48 ? kCoverArtStandardSize : 80;

Offset? _centerOf(BuildContext context) {
  final box = context.findRenderObject();
  return box is RenderBox
      ? box.localToGlobal(box.size.center(Offset.zero))
      : null;
}

class _TopSubtitle extends StatelessWidget {
  const new({required this.view, this.wraps = false});

  final _TopView view;

  /// A narrow row or hero (large text) moves the Remote label under the
  /// subtitle when the two do not fit side by side.
  final bool wraps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final metadata = Text(
      view.subtitle,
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
          // Scales down rather than overflow a very narrow row.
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

/// The song hero's text: a SONG overline, the title (two lines at most), the
/// artist, then the album with the duration. Missing lines are left out.
class _SongHeroText extends StatelessWidget {
  const new({required this.view});

  final _TopView view;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final lines = view.song!;
    final album = lines.album;
    final duration = lines.duration;
    final hasDetail = album != null || duration != null;
    // The album gives way first; the duration never takes more than half the
    // line, so a long time at large text cannot push the album out.
    Widget detail() => LayoutBuilder(
      builder: (context, constraints) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (album != null)
            Flexible(
              child: Text(
                album,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ),
          if (duration != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth / 2),
              child: Text(
                album == null ? duration : ' · $duration',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          l10n.searchTopSong.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: muted,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          view.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleLarge,
        ),
        if (lines.artist != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            lines.artist!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
        ],
        if (hasDetail || view.isRemote) ...<Widget>[
          const SizedBox(height: 2),
          if (!hasDetail)
            const RemoteSourceIndicator(
              variant: RemoteSourceIndicatorVariant.inline,
            )
          else if (!view.isRemote)
            detail()
          else
            // As _TopSubtitle: the Remote label drops under a long line, and
            // scales down rather than overflow a very narrow card.
            Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                detail(),
                const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: RemoteSourceIndicator(
                    variant: RemoteSourceIndicatorVariant.inline,
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

class _TopHero extends ConsumerWidget {
  const new({required this.result, this.inline = false});

  final SearchTopResult result;

  /// A card wide enough (a hero alone on a desktop) puts the actions beside
  /// the title instead of under it, so Play is not one stretched bar.
  final bool inline;

  /// The art is this square inset in the card; at text scale 2 or more it
  /// gives the text the room.
  double _art(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1) >= 2
      ? 64
      : result is TopSongResult
      ? 88
      : 104;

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
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Builder(
                builder: (context) {
                  final header = Semantics(
                    button: true,
                    container: true,
                    excludeSemantics: true,
                    label: view.semanticLabel(context, withArtist: true),
                    onTap: view.open,
                    onLongPress: () => view.menu(null, cardContext),
                    child: Row(
                      // A song's text is taller than its art: art stays on top.
                      crossAxisAlignment: view.song == null
                          ? CrossAxisAlignment.center
                          : CrossAxisAlignment.start,
                      children: <Widget>[
                        KeyedSubtree(
                          key: const ValueKey<String>('search-top-art'),
                          child: view.cover(_art(context)),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: view.song == null
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      view.title,
                                      style: theme.textTheme.titleLarge,
                                    ),
                                    const SizedBox(height: 4),
                                    _TopSubtitle(view: view, wraps: true),
                                  ],
                                )
                              : _SongHeroText(view: view),
                        ),
                      ],
                    ),
                  );
                  final play = FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 48),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(l10n.albumDetailPlayAction),
                    onPressed: () => _play(context, ref, view),
                  );
                  final more = Builder(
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
                  );
                  // A long press or right-click on a button is the button's
                  // own; the card's menu gestures reach only the space around
                  // them.
                  Widget actions({required bool stretchPlay}) => _OwnGestures(
                    child: Row(
                      mainAxisSize: stretchPlay
                          ? MainAxisSize.max
                          : MainAxisSize.min,
                      children: <Widget>[
                        if (stretchPlay) Expanded(child: play) else play,
                        const SizedBox(width: 8),
                        secondary,
                        const SizedBox(width: 8),
                        more,
                      ],
                    ),
                  );
                  if (inline) {
                    return Row(
                      children: <Widget>[
                        Expanded(child: header),
                        const SizedBox(width: 16),
                        actions(stretchPlay: false),
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      header,
                      const SizedBox(height: 16),
                      actions(stretchPlay: true),
                    ],
                  );
                },
              ),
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

/// A relative of the hero: an ordinary list row, 48 px art, title and subtitle
/// wrapping instead of truncating.
class _TopRow extends ConsumerWidget {
  const new({required this.result});

  final SearchTopResult result;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = _viewOf(context, ref, result);
    return Builder(
      builder: (rowContext) => GestureDetector(
        onSecondaryTapDown: (details) =>
            view.menu(details.globalPosition, rowContext),
        child: Semantics(
          button: true,
          container: true,
          excludeSemantics: true,
          label: view.semanticLabel(context, withArtist: true),
          onTap: view.open,
          onLongPress: () => view.menu(null, rowContext),
          child: ListTile(
            leading: KeyedSubtree(
              key: const ValueKey<String>('search-top-art'),
              child: view.cover(48),
            ),
            title: Text(view.title),
            subtitle: _TopSubtitle(view: view, wraps: true),
            onTap: view.open,
            enableFeedback: false,
            onLongPress: withLongPressHaptic(() => view.menu(null, rowContext)),
          ),
        ),
      ),
    );
  }
}
