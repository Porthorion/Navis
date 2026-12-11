import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/theme/artwork_shape.dart';

/// A square playlist cover: a device playlist tiles its songs' covers; a
/// server one keeps the server's own (Navidrome renders its mosaic).
///
/// [borderRadius] replaces the Artwork Shape corners; a cover inside a
/// clipping chip passes `BorderRadius.zero` so the chip draws the corners.
class PlaylistCoverThumb extends ConsumerWidget {
  const new({
    super.key,
    required this.playlist,
    required this.size,
    this.borderRadius,
  });

  final PlaylistsTableData playlist;
  final double size;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deviceCovers =
        (playlist.isLocal
            ? ref.watch(devicePlaylistCoverArtIdsProvider).value
            : null)?[playlist.id] ??
        const <String>[];
    return SizedBox(
      width: size,
      height: size,
      child: deviceCovers.isNotEmpty
          ? PlaylistCoverMosaic(
              coverArtIds: deviceCovers,
              size: size,
              borderRadius: borderRadius,
            )
          : CoverArtImage(
              coverArtId: playlist.coverArt,
              // A flush cover is a big card cover: the standard size, as albums.
              size: borderRadius == null ? 48 : kCoverArtStandardSize,
              width: size,
              height: size,
              shape: borderRadius == null ? ArtworkShapeRole.cover : null,
              borderRadius: borderRadius,
              semanticLabel: playlist.name,
            ),
    );
  }
}
