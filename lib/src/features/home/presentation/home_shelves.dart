import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/album_context_menu.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/artist_context_menu.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/mouse_drag_scroll.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_cover_thumb.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_tokens.dart';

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

/// Jump Back In: the last played album as one hero card with a Play pill.
class HomeJumpBackInCard extends ConsumerWidget {
  const new({required this.album, required this.horizontalPadding, super.key});

  final AlbumsTableData album;
  final double horizontalPadding;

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
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            key: const ValueKey<String>('homeJumpBackInCard'),
            color: colors.surfaceContainer,
            borderRadius: NavisRadius.lgAll,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => NavService.openAlbumDetail(context, ref, album.id),
              enableFeedback: false,
              onLongPress: withLongPressHaptic(
                () => showAlbumContextMenu(context, ref, album.id),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: <Widget>[
                    CoverArtImage(
                      coverArtId: album.coverArt,
                      revision: album.coverArtRevision ?? 0,
                      size: 192,
                      width: 96,
                      height: 96,
                      shape: ArtworkShapeRole.cover,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            album.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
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
                            key: const ValueKey<String>('homeJumpBackInPlay'),
                            onPressed: () => playAlbumById(ref, album.id),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(l10n.albumDetailPlayAction),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Quick Picks: a two-row horizontal grid of compact tiles. Wider panes show
/// more columns, never bigger tiles.
class HomeQuickPicksGrid extends ConsumerWidget {
  const new({required this.picks, required this.horizontalPadding, super.key});

  final List<HomeQuickPick> picks;
  final double horizontalPadding;

  static const double _tileWidth = 160;
  static const double _tileHeight = 48;
  static const double _gap = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      height: _tileHeight * 2 + _gap,
      child: MouseDragScroll(
        child: GridView.builder(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: _tileWidth,
            mainAxisSpacing: _gap,
            crossAxisSpacing: _gap,
          ),
          itemCount: picks.length,
          itemBuilder: (context, index) => _QuickPickTile(pick: picks[index]),
        ),
      ),
    );
  }
}

class _QuickPickTile extends ConsumerWidget {
  const new({required this.pick});

  final HomeQuickPick pick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const cover = 40.0;
    final title = pick.kind == HomeQuickPickKind.liked
        ? l10n.libraryLikedSongsSectionTitle
        : pick.title;
    final art = switch (pick.kind) {
      HomeQuickPickKind.liked => SizedBox(
        width: cover,
        height: cover,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: NavisRadius.smAll,
          ),
          child: Icon(
            Icons.favorite_rounded,
            size: 20,
            color: colors.onPrimaryContainer,
          ),
        ),
      ),
      HomeQuickPickKind.playlist => PlaylistCoverThumb(
        playlist: pick.playlist!,
        size: cover,
      ),
      HomeQuickPickKind.album => CoverArtImage(
        coverArtId: pick.coverArt,
        size: 80,
        width: cover,
        height: cover,
        shape: ArtworkShapeRole.cover,
      ),
    };
    return Material(
      key: ValueKey<String>('homeQuickPick-${pick.kind.name}-${pick.id}'),
      color: colors.surfaceContainerHigh,
      borderRadius: NavisRadius.mdAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => switch (pick.kind) {
          HomeQuickPickKind.liked => NavService.openLibrarySection(
            context,
            ref,
            LibrarySection.liked,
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
          children: <Widget>[
            const SizedBox(width: 4),
            art,
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ),
            const SizedBox(width: 8),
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

/// Browse by Genre: a two-row horizontal grid of tinted genre tiles.
class HomeGenreGrid extends ConsumerWidget {
  const new({required this.genres, required this.horizontalPadding, super.key});

  final List<GenreSummary> genres;
  final double horizontalPadding;

  static const double _tileWidth = 150;
  static const double _gap = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Name line plus count line at the current text scale, plus padding.
    final tileHeight = [
      56.0,
      MediaQuery.textScalerOf(context).scale(36) + 16,
    ].reduce((a, b) => a > b ? a : b);
    return SizedBox(
      height: tileHeight * 2 + _gap,
      child: MouseDragScroll(
        child: GridView.builder(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: _tileWidth,
            mainAxisSpacing: _gap,
            crossAxisSpacing: _gap,
          ),
          itemCount: genres.length,
          itemBuilder: (context, index) => _GenreTile(genre: genres[index]),
        ),
      ),
    );
  }
}

/// The tile tint for [genreKey]: one of three container colours, picked from
/// the key alone so it never changes between rebuilds or launches.
(Color, Color) homeGenreTint(ColorScheme colors, String genreKey) {
  final sum = genreKey.codeUnits.fold<int>(0, (total, unit) => total + unit);
  return switch (sum % 3) {
    0 => (colors.primaryContainer, colors.onPrimaryContainer),
    1 => (colors.secondaryContainer, colors.onSecondaryContainer),
    _ => (colors.tertiaryContainer, colors.onTertiaryContainer),
  };
}

class _GenreTile extends ConsumerWidget {
  const new({required this.genre});

  final GenreSummary genre;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final (background, foreground) = homeGenreTint(
      theme.colorScheme,
      genre.key,
    );
    return Material(
      key: ValueKey<String>('homeGenre-${genre.key}'),
      color: background,
      borderRadius: NavisRadius.mdAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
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
                style: theme.textTheme.titleSmall?.copyWith(color: foreground),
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
    );
  }
}
