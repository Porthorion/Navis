import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/external_artwork_image.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/artwork_shape.dart';

/// The art Now Playing and its backdrop show: a radio station's art while a
/// station plays, the media item's art otherwise.
String? nowPlayingArtUrl({
  required PlaybackSnapshot playback,
  MediaItem? mediaItem,
}) => playback.isRadioMode
    ? playback.radioStation?.nowPlayingArtUrl
    : mediaItem?.artUri?.toString();

/// The Now Playing cover, static: the swipe, the song-swap motion and the
/// lyrics switch stay with the screen that places it. Takes plain values, so
/// previews and other surfaces can build it from literals.
///
/// A song cover is a square of the slot it is given, so it fills the slot
/// whatever the image's size (a 48 px cover stayed 48 px on an iPad Pro, a
/// 600 px one filled the slot). [maxSize] only applies on an axis with no
/// bound at all. The phone layout's tight SizedBox.square still wins.
/// Branch order: radio, then a cover id, then an external art URL, then the
/// placeholder.
class NowPlayingCover extends StatelessWidget {
  const new({
    super.key,
    required this.coverArtId,
    required this.artUrl,
    required this.isRadio,
    required this.isExternal,
    required this.semanticLabel,
    required this.maxSize,
    this.ignoreArtShape = false,
  });

  final String? coverArtId;

  /// The station art when [isRadio], otherwise the media item's art.
  final String? artUrl;
  final bool isRadio;
  final bool isExternal;
  final String semanticLabel;
  final double maxSize;

  /// Cover First: square corners and no radio size clamp (the band crops).
  final bool ignoreArtShape;

  @override
  Widget build(BuildContext context) {
    final id = coverArtId;
    final url = artUrl;
    if (isRadio) {
      return _RadioCoverArt(
        artUrl: url,
        maxSize: maxSize,
        ignoreArtShape: ignoreArtShape,
      );
    }
    if (id != null && id.trim().isNotEmpty) {
      return _squareArt(
        _CoverArt(
          coverArtId: id,
          semanticLabel: semanticLabel,
          isExternalSource: isExternal,
          ignoreArtShape: ignoreArtShape,
        ),
      );
    }
    if (url != null && url.trim().isNotEmpty) {
      return _RadioCoverArt(
        artUrl: url,
        maxSize: maxSize,
        ignoreArtShape: ignoreArtShape,
      );
    }
    return _squareArt(
      _CoverArt(
        coverArtId: null,
        semanticLabel: semanticLabel,
        isExternalSource: isExternal,
        ignoreArtShape: ignoreArtShape,
      ),
    );
  }

  Widget _squareArt(Widget child) => LayoutBuilder(
    builder: (context, constraints) {
      final side = math.min(constraints.maxWidth, constraints.maxHeight);
      return SizedBox.square(
        dimension: side.isFinite ? side : maxSize,
        child: child,
      );
    },
  );
}

/// The Now Playing cover, shaped by the Now Playing Art Shape setting.
class _CoverArt extends StatelessWidget {
  const new({
    this.coverArtId,
    this.semanticLabel,
    this.isExternalSource = false,
    this.ignoreArtShape = false,
  });

  final String? coverArtId;
  final String? semanticLabel;
  final bool isExternalSource;
  final bool ignoreArtShape;

  @override
  Widget build(BuildContext context) {
    return CoverArtImage(
      coverArtId: coverArtId,
      size: kCoverArtStandardSize,
      shape: ignoreArtShape ? null : ArtworkShapeRole.nowPlaying,
      semanticLabel: semanticLabel,
      loadPriority: CoverArtLoadPriority.critical,
      isExternalSource: isExternalSource,
      remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
    );
  }
}

class _RadioCoverArt extends ConsumerWidget {
  const new({this.artUrl, this.maxSize, this.ignoreArtShape = false});

  final String? artUrl;
  final double? maxSize;
  final bool ignoreArtShape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final npShape = ref.watch(nowPlayingArtShapeProvider);
    final npRadius = ignoreArtShape
        ? BorderRadius.zero
        : artworkBorderRadius(npShape, extent: double.infinity);
    final explicitMaxSize = maxSize;
    if (explicitMaxSize != null) {
      final artSize = ignoreArtShape
          ? explicitMaxSize
          : explicitMaxSize.clamp(180.0, 680.0);
      if (artUrl != null) {
        return ClipRRect(
          borderRadius: npRadius,
          child: ExternalArtworkImage(
            url: artUrl!,
            width: artSize,
            height: artSize,
            fit: BoxFit.cover,
            feature: IntegrationFeature.radioNowPlaying,
            fallbackBuilder: (context) =>
                _radioPlaceholder(context, artSize, npRadius),
          ),
        );
      }
      return _radioPlaceholder(context, artSize, npRadius);
    }

    final mq = MediaQuery.of(context).size;
    final widthBased = mq.width - 48;
    final heightBased = mq.height * 0.52;
    final baseSize = (widthBased < heightBased ? widthBased : heightBased);
    final artSize = baseSize.clamp(180.0, 600.0);

    if (artUrl != null) {
      return ClipRRect(
        borderRadius: npRadius,
        child: ExternalArtworkImage(
          url: artUrl!,
          width: artSize,
          height: artSize,
          fit: BoxFit.cover,
          feature: IntegrationFeature.radioNowPlaying,
          fallbackBuilder: (context) =>
              _radioPlaceholder(context, artSize, npRadius),
        ),
      );
    }

    return _radioPlaceholder(context, artSize, npRadius);
  }

  Widget _radioPlaceholder(
    BuildContext context,
    double size,
    BorderRadius borderRadius,
  ) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: borderRadius,
      ),
      child: Icon(
        Icons.radio,
        size: size * 0.4,
        color: Theme.of(context).colorScheme.onPrimaryContainer,
      ),
    );
  }
}
