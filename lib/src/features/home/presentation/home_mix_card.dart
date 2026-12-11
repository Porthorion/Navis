import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artwork_scrim.dart';
import 'package:navis/src/common_widgets/content_shelf.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/player/presentation/play_song_in_collection.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_theme.dart';

/// The wide mix card is 1.6 : 1.
const double _mixCardAspectRatio = 1.6;

/// The scrim colour behind a mix card's text: the style's near-black with a
/// touch of the accent (the board's accent 24% over black). Neutral's scrim is
/// pure black, so [ArtworkScrim] alone would carry no accent.
Color mixCardScrim(BuildContext context) => Color.alphaBlend(
  NavisAccentColors.of(context).source.withValues(alpha: 0.24),
  NavisColorStyleData.of(context).artworkScrim,
);

/// Made for You: one wide card per weekly mix or Trending, on a shelf.
class HomeMixShelf extends ConsumerWidget {
  const new({
    required this.items,
    required this.padded,
    this.maxSlices = kMixCoverMaxSlices,
    super.key,
  });

  final List<PlaylistLibraryItem> items;

  /// Whether the shelf insets 16 on both sides (phones); tablet and desktop
  /// panes are already inset.
  final bool padded;
  final int maxSlices;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final inset = padded ? 16.0 : 0.0;
        final usableWidth = math.max<double>(0, width - inset * 2);
        final cardWidth = ContentLayout.mixCardWidth(width);
        final cardHeight = cardWidth / _mixCardAspectRatio;
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: ContentShelf(
            height: cardHeight + albumCardExtraHeight(context),
            extent: cardWidth,
            gap: ContentLayout.gap(usableWidth),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final virtual = item.virtualPlaylist;
              final songs = virtual != null
                  ? virtual.playableSongs
                  : <Song>[
                      ...?item.trendingTracks
                          ?.map((track) => track.resolvedSong)
                          .nonNulls,
                    ];
              return HomeMixCard(
                key: ValueKey<String>('homeMadeForYou-${item.id}'),
                title: virtual?.localizedTitle(l10n) ?? l10n.homeTrendingTitle,
                credit: virtual != null
                    ? <String>[
                        l10n.weeklyPlaylistServiceName,
                        l10n.playlistsSongCount(virtual.totalCount),
                      ].join(' • ')
                    : l10n.trendingPlaylistMeta(
                        item.trendingTracks?.length ?? 0,
                      ),
                coverArtIds:
                    virtual?.coverArtIds ??
                    <String>[for (final song in songs) ?song.coverArt],
                fallbackIcon: virtual != null
                    ? Icons.auto_awesome_outlined
                    : Icons.trending_up_rounded,
                songs: songs,
                onOpen: () => virtual != null
                    ? NavService.openListenBrainzWeeklyDetail(
                        context,
                        ref,
                        virtual.playlist.sourcePatch ?? '',
                      )
                    : NavService.openPlaylistDetail(context, ref, item.id),
                width: cardWidth,
                height: cardHeight,
                maxSlices: maxSlices,
              );
            },
          ),
        );
      },
    );
  }
}

/// A wide mix card: a strip of song covers, the title and credit at the
/// bottom-start over an accent scrim, and a Play button at the bottom-end
/// (only while [songs] has something to play). Under Flat text over artwork
/// the texts sit below the art instead, like an album card's.
class HomeMixCard extends ConsumerWidget {
  const new({
    required this.title,
    required this.credit,
    required this.coverArtIds,
    required this.fallbackIcon,
    required this.songs,
    required this.onOpen,
    required this.width,
    required this.height,
    this.maxSlices = kMixCoverMaxSlices,
    super.key,
  });

  final String title;
  final String credit;
  final List<String> coverArtIds;
  final IconData fallbackIcon;

  /// What Play queues.
  final List<Song> songs;
  final VoidCallback onOpen;

  /// The size of the art; the card is [width] wide and [height] tall.
  final double width;
  final double height;
  final int maxSlices;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final flatText = NavisColorStyleData.of(context).flatArtworkText;
    final hasPlay = songs.isNotEmpty;
    final scale = MediaQuery.textScalerOf(context).scale(18) / 18;
    final textTheme = Theme.of(context).textTheme;
    return AlbumCardCaptionLayout(
      width: width,
      aspectRatio: width / height,
      title: title,
      subtitle: credit,
      card: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: artworkBorderRadius(
            ref.watch(coverArtShapeProvider),
            extent: double.infinity,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            InkWell(
              onTap: onOpen,
              enableFeedback: false,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  ExcludeSemantics(
                    child: PlaylistCoverMosaic(
                      coverArtIds: coverArtIds,
                      size: width,
                      height: height,
                      maxSlices: maxSlices,
                      fallbackIcon: fallbackIcon,
                    ),
                  ),
                  if (!flatText) ...<Widget>[
                    ArtworkScrim(
                      color: mixCardScrim(context),
                      alphas: const <int>[0, 0, 224, 240],
                      stops: const <double>[0, 0.28, 0.62, 1],
                    ),
                    PositionedDirectional(
                      start: 14,
                      end: hasPlay ? 70 : 14,
                      top: 12,
                      bottom: 12,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              title,
                              maxLines: scale > 1.3 ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                color: Colors.white,
                                fontSize: 18,
                                height: 22 / 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            credit,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: Colors.white.withValues(alpha: 0.8),
                              fontSize: 12,
                              height: 16 / 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (hasPlay)
              // A control, not text: it stays on the art under Flat. A sibling
              // of the InkWell, so its tap never opens the card.
              PositionedDirectional(
                end: 10,
                bottom: 10,
                child: IconButton.filled(
                  style: NavisColorStyleData.playStyleOf(
                    context,
                    circular: true,
                  ),
                  tooltip: l10n.homeShowcasePlayTooltip(title),
                  iconSize: 26,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () => queueVirtualMix(ref, songs),
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
