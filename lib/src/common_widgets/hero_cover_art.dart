import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';

/// The album page's cover, the source of the cover-art viewer's zoom Hero. No
/// tile shares its tag, so there is no tile-to-page flight.
class HeroCoverArt extends StatelessWidget {
  const new({
    required this.coverArtId,
    required this.heroTag,
    super.key,
    this.size,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.placeholderIcon = Icons.album_outlined,
    this.borderRadius,
    this.loadPriority = CoverArtLoadPriority.visible,
    this.isExternalSource = false,
    this.remoteSourceIndicatorPolicy = RemoteSourceIndicatorPolicy.automatic,
    this.revision = 0,
  });

  final String? coverArtId;

  /// Targeted artwork refresh revision from the owning row (plan F2/F3).
  final int revision;
  final String heroTag;
  final int? size;
  final double? width;
  final double? height;
  final BoxFit fit;
  final IconData placeholderIcon;
  final BorderRadius? borderRadius;
  final CoverArtLoadPriority loadPriority;
  final bool isExternalSource;
  final RemoteSourceIndicatorPolicy remoteSourceIndicatorPolicy;

  @override
  Widget build(BuildContext context) {
    final hero = Hero(
      tag: heroTag,
      transitionOnUserGestures: true,
      flightShuttleBuilder:
          (
            flightContext,
            animation,
            flightDirection,
            fromHeroContext,
            toHeroContext,
          ) {
            // A destination Hero's shuttle takes precedence in Flutter. Read
            // the actual source Hero instead of this destination's dimensions,
            // otherwise a 600 px card can turn into a cold 300 px request
            // during its flight to the desktop detail header.
            final sourceContext = flightDirection == HeroFlightDirection.push
                ? fromHeroContext
                : toHeroContext;
            final sourceHero = sourceContext.widget;
            final sourceImage = sourceHero is Hero ? sourceHero.child : null;
            final sourceCoverArt = sourceImage is CoverArtImage
                ? sourceImage
                : null;

            // Preserve the exact source cache key for the entire flight. Only
            // fall back to the rendered size for a Hero whose source did not
            // have an explicit image size.
            var lockedSize = sourceCoverArt?.lockedSize ?? sourceCoverArt?.size;
            if (lockedSize == null) {
              final renderBox = sourceContext.findRenderObject();
              final pixelRatio =
                  MediaQuery.maybeDevicePixelRatioOf(flightContext) ?? 1.0;
              if (renderBox is RenderBox && renderBox.hasSize) {
                final longestSide = renderBox.size.longestSide;
                final pixels = (longestSide * pixelRatio).ceil();
                lockedSize = pixels.clamp(96, 2048);
              }
            }

            final sourceRadius =
                sourceCoverArt?.borderRadius ?? BorderRadius.zero;
            final destinationRadius = borderRadius ?? BorderRadius.zero;
            return AnimatedBuilder(
              animation: animation,
              builder: (context, child) {
                return ClipRRect(
                  borderRadius: BorderRadiusGeometry.lerp(
                    sourceRadius,
                    destinationRadius,
                    animation.value,
                  )!,
                  child: child,
                );
              },
              child: CoverArtImage(
                coverArtId: sourceCoverArt?.coverArtId ?? coverArtId,
                revision: revision,
                size: lockedSize,
                fit: sourceCoverArt?.fit ?? fit,
                placeholderIcon:
                    sourceCoverArt?.placeholderIcon ?? placeholderIcon,
                fadeInDuration: Duration.zero,
                lockedSize: lockedSize,
                useRequestedMemCacheSize: true,
                loadPriority: CoverArtLoadPriority.critical,
                isExternalSource:
                    sourceCoverArt?.isExternalSource ?? isExternalSource,
                remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
                gaplessPlayback: true,
              ),
            );
          },
      child: CoverArtImage(
        coverArtId: coverArtId,
        revision: revision,
        size: size,
        width: width,
        height: height,
        fit: fit,
        placeholderIcon: placeholderIcon,
        borderRadius: borderRadius,
        // A Hero must hand off to the destination's already-painted image.
        // A cached-network fade at either end briefly makes that image
        // translucent after the overlay disappears, which looks like flicker.
        fadeInDuration: Duration.zero,
        loadPriority: loadPriority,
        useRequestedMemCacheSize: true,
        isExternalSource: isExternalSource,
        remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
        gaplessPlayback: true,
      ),
    );
    return RemoteSourceArtworkOverlay(
      isRemote: isExternalSource,
      policy: remoteSourceIndicatorPolicy,
      width: width,
      height: height,
      child: hero,
    );
  }
}

String buildCoverArtHeroTag({
  required String? coverArtId,
  required String context,
  String? entityId,
}) {
  final normalizedEntityId = entityId?.trim();
  if (normalizedEntityId != null && normalizedEntityId.isNotEmpty) {
    return 'cover_art_${context}_$normalizedEntityId';
  }
  final id = coverArtId?.trim() ?? 'unknown';
  return 'cover_art_${context}_$id';
}
