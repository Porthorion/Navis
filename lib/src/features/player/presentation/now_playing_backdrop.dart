import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_background.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart'
    show
        nowPlayingCachedTintColor,
        nowPlayingVisualCacheKeyFor,
        prewarmNowPlayingVisuals,
        resolveNowPlayingImageProvider;
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// The Now Playing background: art-tinted surface, Artwork (blurred cover,
/// veil and [NowPlayingArtworkLayerScope]) or plain surface, following the
/// Now Playing Background setting, [NavisColorStyleData.flatNowPlaying] and
/// OLED rules.
///
/// Owns the tint lookup/prewarm and the backdrop image resolution, so the
/// Now Playing screen and the desktop lyrics view share one implementation.
class NowPlayingBackdrop extends ConsumerStatefulWidget {
  const new({
    required this.hasActivePlayback,
    required this.coverArtId,
    required this.coverArtRevision,
    required this.artUrl,
    required this.child,
    this.drawsSurface = true,
    this.forceArtwork = false,
    this.previewTint,
    this.artworkFailedKey,
    super.key,
  });

  final bool hasActivePlayback;

  /// Server cover id of the playing song; null for radio.
  final String? coverArtId;
  final int coverArtRevision;

  /// Art URL of the playing item (radio art or media-item art).
  final String? artUrl;

  /// False when another layer (the compact-wide shell backdrop) already draws
  /// the background behind this one: no surface, tint or artwork is painted,
  /// but the artwork scope still tells the content which colours to use.
  final bool drawsSurface;

  /// Paints the Artwork background whatever the stored Background is (the
  /// desktop stage's Immersive lyrics mode). Flat and no-art fallbacks apply
  /// as usual; the stored setting is never written.
  final bool forceArtwork;

  /// Settings previews: paints this tint as if it were the cover's, so the
  /// Flat Now Playing area can be shown without playback. Null (every other
  /// caller) keeps the playback-driven tint.
  final Color? previewTint;

  /// Shared between the shell backdrop and the pane in compact wide: a layer
  /// that draws the artwork reports the key of a cover that failed to load,
  /// and every layer listening adds it to its failed set. The pane draws no
  /// artwork when handed off, so it learns of a failure only through this.
  final ValueNotifier<String?>? artworkFailedKey;
  final Widget child;

  @override
  ConsumerState<NowPlayingBackdrop> createState() => _NowPlayingBackdropState();
}

class _NowPlayingBackdropState extends ConsumerState<NowPlayingBackdrop> {
  /// Dominant color extracted from the current cover art for tinting.
  Color? _artTintColor;
  Color? _lastStableTintColor;

  /// The cover art ID that [_artTintColor] was extracted from.
  String? _extractedCoverArtId;

  /// Small cover for the Artwork background, memoised per cover identity.
  String? _artworkBackdropKey;
  ImageProvider<Object>? _artworkBackdropImage;
  final Set<String> _failedArtworkBackdropKeys = <String>{};

  void _adoptSharedFailure() {
    final key = widget.artworkFailedKey?.value;
    if (key != null && _failedArtworkBackdropKeys.add(key) && mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    widget.artworkFailedKey?.addListener(_adoptSharedFailure);
    final key = widget.artworkFailedKey?.value;
    if (key != null) _failedArtworkBackdropKeys.add(key);
  }

  @override
  void didUpdateWidget(NowPlayingBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artworkFailedKey != widget.artworkFailedKey) {
      oldWidget.artworkFailedKey?.removeListener(_adoptSharedFailure);
      widget.artworkFailedKey?.addListener(_adoptSharedFailure);
      _adoptSharedFailure();
    }
  }

  @override
  void dispose() {
    widget.artworkFailedKey?.removeListener(_adoptSharedFailure);
    super.dispose();
  }

  /// Decodes the cached standard 600 px cover at a thumbnail width.
  ImageProvider<Object>? _artworkBackdropFor({
    required String? coverArtId,
    required String? artUrl,
    int revision = 0,
  }) {
    final trimmedId = coverArtId?.trim() ?? '';
    final trimmedUrl = artUrl?.trim() ?? '';
    // A transient metadata gap keeps the previous cover, like the tint does.
    if (trimmedId.isEmpty && trimmedUrl.isEmpty) return _artworkBackdropImage;
    ImageProvider<Object>? base;
    if (trimmedId.isNotEmpty) {
      final source = ref.watch(
        coverArtImageSourceProvider((
          trimmedId,
          kCoverArtStandardSize,
          revision,
        )),
      );
      // Keep the current layer mounted while the durable-store probe completes,
      // so it can crossfade once the next source has decoded.
      if (source.isLoading) return _artworkBackdropImage;
      base = source.asData?.value;
    } else {
      base = resolveNowPlayingImageProvider(
        ref: ref,
        artUrl: trimmedUrl,
        size: kCoverArtStandardSize,
      );
    }
    final key = nowPlayingArtworkImageKey(
      coverArtId: trimmedId,
      artUrl: trimmedUrl,
      revision: revision,
      source: base,
    );
    if (key == _artworkBackdropKey && _artworkBackdropImage != null) {
      return _artworkBackdropImage;
    }
    _artworkBackdropKey = key;
    return _artworkBackdropImage = base == null
        ? null
        : ResizeImage(base, width: kNowPlayingArtworkDecodeWidth);
  }

  Future<void> _extractArtColor({String? coverArtId, String? artUrl}) async {
    final brightness = Theme.of(context).brightness;
    final cacheKey = nowPlayingVisualCacheKeyFor(
      brightness: brightness,
      coverArtId: coverArtId,
      artUrl: artUrl,
    );
    if (cacheKey == _extractedCoverArtId) return;
    _extractedCoverArtId = cacheKey;

    if (cacheKey == null) {
      // Keep the previous tint during transient metadata gaps so the surface
      // does not flash back to default between track transitions.
      return;
    }
    final cachedTint = nowPlayingCachedTintColor(
      brightness: brightness,
      coverArtId: coverArtId,
      artUrl: artUrl,
    );
    if (cachedTint != null) {
      if (mounted) setState(() => _artTintColor = cachedTint);
      return;
    }

    await prewarmNowPlayingVisuals(
      context: context,
      ref: ref,
      brightness: brightness,
      coverArtId: coverArtId,
      artUrl: artUrl,
    );
    final warmedTint = nowPlayingCachedTintColor(
      brightness: brightness,
      coverArtId: coverArtId,
      artUrl: artUrl,
    );
    if (!mounted || _extractedCoverArtId != cacheKey) return;
    // A colourless cover has no tint: drop the previous cover's tint rather
    // than keep showing it (#1377).
    setState(() {
      _artTintColor = warmedTint;
      if (warmedTint == null) _lastStableTintColor = null;
    });
  }

  Widget _withArtworkBackground({
    required bool showArtworkLayer,
    required ImageProvider<Object>? image,
    required NavisColorStyleData colorStyle,
    required ColorScheme colors,
    required Duration fadeDuration,
    required Widget child,
  }) {
    final id = widget.coverArtId?.trim();
    final hasCoverId = id != null && id.isNotEmpty;
    final average = showArtworkLayer && hasCoverId
        ? (ref
                      .watch(
                        backgroundCoverColourFieldProvider((
                          id,
                          widget.coverArtRevision,
                        )),
                      )
                      .value ??
                  peekCoverColourField(id))
              ?.average
        : null;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: showArtworkLayer && widget.drawsSurface
              ? NowPlayingArtworkBackground(
                  key: const ValueKey<String>('nowPlayingArtworkBackground'),
                  imageKey: _artworkBackdropKey,
                  image: image,
                  coverAverage: average,
                  useCoverAverage: hasCoverId,
                  onAvailabilityChanged: (key, {required available}) {
                    if (!mounted || key != _artworkBackdropKey) return;
                    if (!available && _failedArtworkBackdropKeys.add(key)) {
                      setState(() {});
                      widget.artworkFailedKey?.value = key;
                    }
                  },
                  colorStyle: colorStyle,
                  surfaceColor: colors.surface,
                  onSurfaceColor: colors.onSurface,
                  accentColor: colors.primary,
                  onSurfaceVariantColor: colors.onSurfaceVariant,
                  fadeDuration: fadeDuration,
                )
              : const SizedBox.shrink(),
        ),
        NowPlayingArtworkLayerScope(
          active: showArtworkLayer,
          accent: average == null
              ? null
              : nowPlayingArtworkAccent(
                  colorStyle: colorStyle,
                  surface: colors.surface,
                  onSurface: colors.onSurface,
                  accent: colors.primary,
                  average: average,
                ),
          backdrop: average == null
              ? null
              : nowPlayingArtworkBackdrop(
                  colorStyle: colorStyle,
                  surface: colors.surface,
                  onSurface: colors.onSurface,
                  accent: colors.primary,
                  onSurfaceVariant: colors.onSurfaceVariant,
                  average: average,
                ),
          child: child,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final motion = MotionPolicy.of(context);
    final storedBackground = ref.watch(nowPlayingBackgroundProvider);
    final background = widget.forceArtwork
        ? NowPlayingBackground.artwork
        : storedBackground;
    final brightness = Theme.of(context).brightness;
    final colors = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    final hasActivePlayback = widget.hasActivePlayback;
    final coverArtId = widget.coverArtId;
    final activeArtUrl = widget.artUrl;
    // Artwork draws a blurred cover; Flat has no blur, and a cover that
    // cannot load falls back to the tinted look, so both still need a tint.
    ImageProvider<Object>? artworkImage;
    if (background == NowPlayingBackground.artwork && hasActivePlayback) {
      artworkImage = _artworkBackdropFor(
        coverArtId: coverArtId,
        artUrl: activeArtUrl,
        revision: widget.coverArtRevision,
      );
    } else {
      _artworkBackdropKey = null;
      _artworkBackdropImage = null;
    }
    final showArtworkLayer = nowPlayingShowsArtworkLayer(
      background: background,
      flat: colorStyle.flatNowPlaying,
      hasImage:
          artworkImage != null &&
          !_failedArtworkBackdropKeys.contains(_artworkBackdropKey),
    );
    final artTinted =
        background == NowPlayingBackground.tinted ||
        (background == NowPlayingBackground.artwork && !showArtworkLayer);
    final cachedTintColor = artTinted
        ? nowPlayingCachedTintColor(
            brightness: brightness,
            coverArtId: coverArtId,
            artUrl: activeArtUrl,
          )
        : null;

    // Trigger color extraction when art-tinted mode is on.
    if (artTinted) {
      if (!hasActivePlayback) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              (_artTintColor != null || _lastStableTintColor != null)) {
            setState(() {
              _artTintColor = null;
              _lastStableTintColor = null;
            });
          }
        });
      } else if (cachedTintColor == null) {
        // Schedule after build to avoid setState during build.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final id = coverArtId?.trim() ?? '';
          final url = activeArtUrl?.trim() ?? '';
          if (id.isNotEmpty) {
            unawaited(_extractArtColor(coverArtId: id));
          } else if (url.isNotEmpty) {
            unawaited(_extractArtColor(artUrl: url));
          }
        });
      }
    } else if (_artTintColor != null || _lastStableTintColor != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_artTintColor != null || _lastStableTintColor != null)) {
          setState(() {
            _artTintColor = null;
            _lastStableTintColor = null;
          });
        }
      });
    }

    final surfaceColor = colors.surface;
    final extractedTintColor = cachedTintColor ?? _artTintColor;
    if (artTinted &&
        hasActivePlayback &&
        extractedTintColor != null &&
        extractedTintColor != _lastStableTintColor) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _lastStableTintColor != extractedTintColor) {
          setState(() => _lastStableTintColor = extractedTintColor);
        }
      });
    }
    final tintColor =
        widget.previewTint ??
        (artTinted
            ? (extractedTintColor ??
                  (hasActivePlayback ? _lastStableTintColor : null))
            : null);

    if (!widget.drawsSurface) {
      return Material(
        type: MaterialType.transparency,
        child: _withArtworkBackground(
          showArtworkLayer: showArtworkLayer,
          image: artworkImage,
          colorStyle: colorStyle,
          colors: colors,
          fadeDuration: motion.track,
          child: widget.child,
        ),
      );
    }
    return Material(
      color: surfaceColor,
      child: AnimatedContainer(
        key: const ValueKey<String>('nowPlayingSurfaceTint'),
        duration: motion.track,
        curve: Easing.standard,
        decoration: nowPlayingSurfaceDecoration(
          tintColor: tintColor,
          colorStyle: colorStyle,
          surfaceColor: surfaceColor,
        ),
        child: _withArtworkBackground(
          showArtworkLayer: showArtworkLayer,
          image: artworkImage,
          colorStyle: colorStyle,
          colors: colors,
          fadeDuration: motion.track,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Matches prewarming and visible layers, including durable-source/revision changes.
String nowPlayingArtworkImageKey({
  required String? coverArtId,
  required String? artUrl,
  required int revision,
  required ImageProvider<Object>? source,
}) {
  final id = coverArtId?.trim() ?? '';
  return id.isNotEmpty
      ? 'id:$id:$revision:${source?.hashCode}'
      : 'url:${artUrl?.trim() ?? ''}:${source?.hashCode}';
}

/// Shell-owned warming runs even while the collapsed player listener is paused.
final nowPlayingArtworkPrewarmProvider = FutureProvider.autoDispose
    .family<void, (String, ImageProvider<Object>, String?)>((
      ref,
      request,
    ) async {
      final (key, source, coverRequestKey) = request;
      final cache = ref.read(nowPlayingArtworkCacheProvider);
      final interest = coverRequestKey == null
          ? null
          : ref
                .read(coverArtLoadCoordinatorProvider)
                .trackInterest(
                  coverRequestKey,
                  CoverArtLoadPriority.background,
                );
      ref.onDispose(() => interest?.dispose());
      try {
        await cache.prewarm(
          key,
          ResizeImage(source, width: kNowPlayingArtworkDecodeWidth),
          ImageConfiguration.empty,
        );
      } finally {
        interest?.dispose();
      }
    });
