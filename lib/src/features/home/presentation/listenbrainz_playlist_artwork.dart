import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/external_artwork_image.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/artwork_shape.dart';

/// A weekly playlist's cover, shaped by the Artwork Shape setting:
/// ListenBrainz's own image when it has one, else [PlaylistCoverMosaic].
class ListenBrainzPlaylistArtwork extends ConsumerWidget {
  const new({required this.playlist, required this.size, super.key});

  final ListenBrainzDiscoverPlaylist playlist;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final borderRadius = artworkBorderRadius(
      ref.watch(coverArtShapeProvider),
      extent: size,
    );
    final image = playlist.playlist.image;
    if (image != null && Uri.tryParse(image)?.hasAbsolutePath == true) {
      return ClipRRect(
        borderRadius: borderRadius,
        child: ExternalArtworkImage(
          url: image,
          width: size,
          height: size,
          fit: BoxFit.cover,
          feature: IntegrationFeature.listenBrainzWeeklyPlaylists,
          fallbackBuilder: (_) => PlaylistCoverMosaic(
            coverArtIds: playlist.coverArtIds,
            size: size,
          ),
        ),
      );
    }
    return PlaylistCoverMosaic(coverArtIds: playlist.coverArtIds, size: size);
  }
}

/// How many distinct song covers a Made for You mix card shows side by side.
/// Three: at 236-340 px wide each strip still shows over half of its cover,
/// where four crop to about 40% and two read as a split in half (compared in
/// home_mix_card_test.dart with NAVIS_MFY_SLICE_SHOTS).
const int kMixCoverMaxSlices = 3;

/// A virtual playlist's cover: up to four distinct song covers in a grid
/// (one fills it), shaped by the Artwork Shape setting, or [fallbackIcon]
/// on the secondary container when there are none. Weekly playlists and
/// Trending Now share it.
///
/// With [maxSlices] it is a [size] x [height] strip instead: that many
/// distinct covers side by side, each a centre crop (one fills it). Null
/// [height] keeps the square [size] cover.
class PlaylistCoverMosaic extends ConsumerWidget {
  const new({
    required this.coverArtIds,
    required this.size,
    this.height,
    this.maxSlices,
    this.fallbackIcon = Icons.auto_awesome_outlined,
    this.borderRadius,
    super.key,
  });

  final Iterable<String> coverArtIds;
  final double size;
  final double? height;
  final int? maxSlices;
  final IconData fallbackIcon;

  /// Replaces the Artwork Shape corners (zero inside a clipping chip).
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extentY = height ?? size;
    final borderRadius =
        this.borderRadius ??
        artworkBorderRadius(ref.watch(coverArtShapeProvider), extent: size);
    final covers = coverArtIds
        .where((id) => id.trim().isNotEmpty)
        .toSet()
        .take(maxSlices ?? 4)
        .toList(growable: false);
    final theme = Theme.of(context);
    if (covers.isEmpty) {
      return Container(
        width: size,
        height: extentY,
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: borderRadius,
        ),
        child: Icon(
          fallbackIcon,
          color: theme.colorScheme.onSecondaryContainer,
          size: math.min(size, extentY) * 0.36,
        ),
      );
    }
    return ClipRRect(
      borderRadius: borderRadius,
      child: SizedBox(
        width: size,
        height: extentY,
        child: maxSlices != null
            // The same thumbs the album cards request, so strips hit the cache.
            // ponytail: ids are deduped by cover id; per-song ids of one
            // album repeat a strip, dedupe by album id if real data shows it.
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final coverArt in covers)
                    Expanded(
                      child: CoverArtImage(
                        coverArtId: coverArt,
                        size: kCoverArtStandardSize,
                        fit: BoxFit.cover,
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                ],
              )
            : GridView.count(
                crossAxisCount: covers.length == 1 ? 1 : 2,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                children: covers
                    .map(
                      (coverArt) => CoverArtImage(
                        coverArtId: coverArt,
                        size: size.round(),
                        borderRadius: BorderRadius.zero,
                      ),
                    )
                    .toList(growable: false),
              ),
      ),
    );
  }
}
