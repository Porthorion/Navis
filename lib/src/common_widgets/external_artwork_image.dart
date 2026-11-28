import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/features/integrations/domain/integration_artwork.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Shares a bounded decode identity between external-artwork display and prewarm.
ImageProvider<Object> externalArtworkImageProvider({
  required String url,
  required CacheManager cacheManager,
  IntegrationFeature? feature,
}) {
  final trimmedUrl = url.trim();
  return boundedDecode(
    CachedNetworkImageProvider(
      trimmedUrl,
      cacheManager: cacheManager,
      headers: feature == null ? null : coverArtFeatureHeaders(feature.key),
      // Tagged loads must retain the dispatch-time feature gate.
      cacheKey: feature == null
          ? null
          : coverArtFeatureCacheKey(feature.key, trimmedUrl),
    ),
  );
}

/// A network image whose URL may point anywhere but the user's own server:
/// artist photos, radio station art, Deezer and ListenBrainz covers.
///
/// It checks the integration policy first (see
/// [integrationAllowsArtworkUri]) and then loads through the shared cover-art
/// cache manager, which enforces the same policy again before any request.
/// While the policy refuses the URL, or when loading fails, it shows
/// [fallbackBuilder] instead, so callers keep their own placeholder.
///
/// Radio art needs `radio.nowPlaying` and the server-linked artwork service.
/// A [feature] is sent with the request, so the loader checks that feature's
/// switch again right before the download is dispatched.
class ExternalArtworkImage extends ConsumerStatefulWidget {
  const new({
    required this.url,
    required this.fallbackBuilder,
    this.width,
    this.height,
    this.fit,
    this.alignment = Alignment.center,
    this.feature,
    super.key,
  });

  final String url;

  /// What to show while the image is not allowed or cannot load.
  final WidgetBuilder fallbackBuilder;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final Alignment alignment;

  /// The feature the image belongs to, when the host does not say (radio
  /// station art). Overrides the host mapping.
  final IntegrationFeature? feature;

  @override
  ConsumerState<ExternalArtworkImage> createState() =>
      _ExternalArtworkImageState();
}

class _ExternalArtworkImageState extends ConsumerState<ExternalArtworkImage> {
  @override
  void initState() {
    super.initState();
    // Register the epoch listener before the image listener, so a policy
    // change clears deduplication before this image reports its refusal.
    ref.read(artworkCallRecorderProvider);
    ref.listenManual(integrationPolicyProvider, (_, _) => _recordRefusal());
    ref.listenManual(serverHostsProvider, (_, _) => _recordRefusal());
    _recordRefusal();
  }

  @override
  void didUpdateWidget(ExternalArtworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.feature != widget.feature) {
      _recordRefusal();
    }
  }

  void _recordRefusal() {
    final uri = Uri.tryParse(widget.url.trim());
    if (uri == null || !uri.hasScheme) return;
    ref
        .read(artworkCallRecorderProvider)
        .checkAllowed(
          uri,
          allowed: integrationAllowsArtworkUri(
            ref.read(integrationPolicyProvider),
            uri,
            serverHosts: ref.read(serverHostsProvider),
            feature: widget.feature,
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(widget.url.trim());
    if (uri == null || !uri.hasScheme) {
      return widget.fallbackBuilder(context);
    }
    final serverHosts = ref.watch(serverHostsProvider);
    final allowed = ref.watch(
      integrationPolicyProvider.select(
        (policy) => integrationAllowsArtworkUri(
          policy,
          uri,
          serverHosts: serverHosts,
          feature: widget.feature,
        ),
      ),
    );
    if (!allowed) {
      return widget.fallbackBuilder(context);
    }
    return Image(
      image: externalArtworkImageProvider(
        url: widget.url,
        cacheManager: ref.watch(coverArtCacheManagerProvider),
        feature: widget.feature,
      ),
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      alignment: widget.alignment,
      errorBuilder: (context, _, _) => widget.fallbackBuilder(context),
    );
  }
}
