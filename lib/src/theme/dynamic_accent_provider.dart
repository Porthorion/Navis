import 'dart:io' show File;
import 'dart:async';

import 'package:audio_service/audio_service.dart'
    show AudioServiceRepeatMode, AudioServiceShuffleMode;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/features/integrations/domain/integration_artwork.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

/// Whether the app theme follows the cover: the stored setting, off while
/// Performance Mode is active.
final dynamicAccentEnabledProvider = Provider<bool>((ref) {
  return ref.watch(effectiveDynamicAlbumColorProvider);
});

/// Sentinel source: the playing song's row is still loading, so the seed
/// provider holds its previous value instead of resolving.
const _pendingDynamicAccentSource = 'pending';

/// Source of the playing cover's colour (`id:<cover>`, `url:<radio art>`,
/// the pending sentinel, or `null` for nothing usable), whatever the settings.
/// The accent gate sits in [_dynamicAccentSourceProvider].
final playingArtworkSourceProvider = Provider<String?>((ref) {
  final playback = ref.watch(
    playerStateProvider.select(
      (snapshot) => (
        isRadioMode: snapshot.isRadioMode,
        currentSongId: snapshot.currentSongId,
        radioArtUrl: snapshot.radioStation?.nowPlayingArtUrl,
      ),
    ),
  );

  if (playback.isRadioMode) {
    final url = playback.radioArtUrl?.trim() ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null || url.isEmpty) {
      return null;
    }
    // Radio art is an external image: no accent from it while the policy
    // refuses it.
    final serverHosts = ref.watch(serverHostsProvider);
    final allowed = ref.watch(
      integrationPolicyProvider.select(
        (policy) => integrationAllowsArtworkUri(
          policy,
          uri,
          serverHosts: serverHosts,
          feature: IntegrationFeature.radioNowPlaying,
        ),
      ),
    );
    return allowed ? 'url:$url' : null;
  }

  final currentSongId = playback.currentSongId?.trim() ?? '';
  if (currentSongId.isEmpty) {
    return null;
  }

  final songValue = ref.watch(songByIdProvider(currentSongId));
  if (songValue.isLoading && !songValue.hasValue) {
    return _pendingDynamicAccentSource;
  }
  final coverArtId = songValue.asData?.value?.coverArt?.trim() ?? '';
  return coverArtId.isEmpty ? null : 'id:$coverArtId';
});

final _dynamicAccentSourceProvider = Provider<String?>((ref) {
  if (!ref.watch(dynamicAccentEnabledProvider)) {
    return null;
  }
  return ref.watch(playingArtworkSourceProvider);
});

final dynamicAccentColorCacheProvider = Provider<DynamicAccentColorCache>((
  ref,
) {
  return DynamicAccentColorCache(
    // With no server at all nothing is looked up.
    downloaded: (coverArtId) async => ref.read(subsonicApiProvider) == null
        ? null
        : await ref.read(permanentArtworkStoreProvider).fileFor(coverArtId),
  );
});

final _dynamicAccentCachedSeedProvider = Provider<int?>((ref) {
  final source = ref.watch(_dynamicAccentSourceProvider);
  if (source == null || source == _pendingDynamicAccentSource) {
    return null;
  }
  return ref.watch(dynamicAccentColorCacheProvider).peek(source);
});

/// Seed color extracted from currently playing cover art/radio art.
///
/// Returns `null` when dynamic accent is disabled or art is unavailable.
final dynamicAccentSeedColorProvider = FutureProvider<int?>((ref) async {
  final source = ref.watch(_dynamicAccentSourceProvider);
  if (source == null) {
    return null;
  }
  if (source == _pendingDynamicAccentSource) {
    // Stay loading so `.value` keeps the previous album's seed.
    return await Completer<int?>().future;
  }

  final cache = ref.watch(dynamicAccentColorCacheProvider);
  final sourceFor = ref.watch(sourceForProvider);
  return await cache.resolve(
    source: source,
    sourceFor: sourceFor,
    cacheManager: ref.watch(coverArtCacheManagerProvider),
  );
});

/// Whether a cover may be fetched only to read its colour: the same
/// offline and metered rule as the audio handler's next-song prefetch, and
/// never while Performance Mode is active.
final _coverColourFetchAllowedProvider = Provider<bool>(
  (ref) =>
      !ref.watch(performanceModeActiveProvider) &&
      nextSongPrefetchAllowed(
        setting: ref.watch(
          appSettingsProvider.select(
            (settings) =>
                settings.asData?.value.prefetchNextOnMobileData ??
                const AppSettingsModel.defaults().prefetchNextOnMobileData,
          ),
        ),
        networkType: ref.watch(networkTypeProvider),
        nativeMetered: ref.watch(nativeNetworkMeteredProvider).asData?.value,
      ),
);

/// The song that plays after the current one, using the order and repeat mode
/// the player itself follows (the logical queue, wrapping only on repeat all).
/// Null for radio, repeat one, the end of the queue, or a queue the snapshot
/// has not caught up with, and for the last item of a shuffled repeat-all
/// queue (the handler reshuffles there, so `ids.first` would be a wrong guess).
String? _nextSongId(PlaybackSnapshot snapshot) {
  final ids = snapshot.queueSongIds;
  final index = snapshot.currentIndex;
  if (snapshot.isRadioMode ||
      index == null ||
      index < 0 ||
      index >= ids.length ||
      ids[index] != snapshot.currentSongId ||
      snapshot.repeatMode == AudioServiceRepeatMode.one) {
    return null;
  }
  if (index + 1 < ids.length) return ids[index + 1];
  if (snapshot.repeatMode != AudioServiceRepeatMode.all ||
      (snapshot.shuffleMode == AudioServiceShuffleMode.all && ids.length > 1)) {
    return null;
  }
  return ids.first;
}

/// Cover source of the next queue item, under the same enabled guard as
/// [_dynamicAccentSourceProvider] and the same metered/offline rule as the
/// audio handler's next-song prefetch. Null when there is nothing worth warming,
/// including when the next cover is the current one (same album).
final _dynamicAccentNextSourceProvider = Provider<String?>((ref) {
  if (!ref.watch(dynamicAccentEnabledProvider)) {
    return null;
  }
  final allowed = ref.watch(_coverColourFetchAllowedProvider);
  if (!allowed) {
    return null;
  }
  final nextId = ref.watch(
    playerStateProvider.select(
      (snapshot) => _nextSongId(snapshot)?.trim() ?? '',
    ),
  );
  if (nextId.isEmpty) {
    return null;
  }
  final coverArtId =
      ref.watch(songByIdProvider(nextId)).asData?.value?.coverArt?.trim() ?? '';
  if (coverArtId.isEmpty) {
    return null;
  }
  final source = 'id:$coverArtId';
  return source == ref.watch(_dynamicAccentSourceProvider) ? null : source;
});

/// Resolves the next queue item's album colour into
/// [DynamicAccentColorCache] while the current track plays, so a normal track
/// change finds it cached and the theme fade starts at once. Watched by the
/// app root.
///
/// Bounded by design: only the single next item is ever requested, it starts
/// only after the current track's own colour has resolved (so it never
/// competes with it), and the cache shares any in-flight extraction, so
/// rapid skipping cannot stack up work. Failures are ignored: the normal
/// path still resolves on demand.
final dynamicAccentNextPrefetchProvider = Provider<void>((ref) {
  final source = ref.watch(_dynamicAccentNextSourceProvider);
  if (source == null || ref.watch(dynamicAccentSeedColorProvider).isLoading) {
    return;
  }
  final cache = ref.watch(dynamicAccentColorCacheProvider);
  if (cache.peek(source) != null) {
    return;
  }
  unawaited(
    cache
        .resolve(
          source: source,
          sourceFor: ref.watch(sourceForProvider),
          cacheManager: ref.watch(coverArtCacheManagerProvider),
        )
        .then<void>((_) {}, onError: (Object _) {}),
  );
});

/// A cover and the pixel size the screen shows it at.
typedef ArtworkSeedRequest = ({String coverArtId, int size});

/// Seed colour of the server cover in [ArtworkSeedRequest], for a flat tint
/// behind a card. It follows the player's album colour cache, and does not
/// follow the Dynamic Album Color setting (that one replaces the app accent).
///
/// A colour the player already read is reused. Otherwise the cover is read at
/// the size the card shows, so it is served by the image cache rather than
/// downloaded again, and only where [_coverColourFetchAllowedProvider] allows.
/// A cover that failed is asked for again when the card is shown again.
/// `null` while it resolves, or when the cover has no usable colour.
final artworkSeedColorProvider = FutureProvider.autoDispose
    .family<int?, ArtworkSeedRequest>((ref, request) {
      final cache = ref.watch(dynamicAccentColorCacheProvider);
      final known = cache.peekArtwork(request);
      if (known != null) return Future<int?>.value(known);
      if (!ref.watch(_coverColourFetchAllowedProvider)) {
        return Future<int?>.value();
      }
      final source = DynamicAccentColorCache.artworkSource(request);
      return cache.resolve(
        source: source,
        sourceFor: ref.watch(sourceForProvider),
        cacheManager: ref.watch(coverArtCacheManagerProvider),
      );
    });

/// Effective app theme seed: dynamic art-based seed with user-selected fallback.
final effectiveColorSchemeSeedProvider = Provider<int?>((ref) {
  final selectedSeed = ref.watch(colorSchemeSeedProvider);
  // `.value` keeps the previous seed while the next one loads (Riverpod
  // copies the last data into AsyncLoading), so a track change does not flash
  // the selected scheme in between. On error that retained data is stale, so
  // fall back instead of pinning the old album colour forever.
  final seed = ref.watch(dynamicAccentSeedColorProvider);
  final dynamicSeed =
      (seed.hasError ? null : seed.value) ??
      ref.watch(_dynamicAccentCachedSeedProvider);
  return dynamicSeed ?? selectedSeed;
});

class DynamicAccentColorCache {
  new({this.downloaded});

  /// The downloaded file of a cover no connected server owns.
  final Future<File?> Function(String coverArtId)? downloaded;

  final Map<String, int> _seedBySource = <String, int>{};

  int? peek(String source) => _seedBySource[source];

  /// Source of a cover read at `ArtworkSeedRequest.size` pixels, the size the
  /// visible image uses (`id:<cover>` reads the 128 px thumbnail).
  static String artworkSource(ArtworkSeedRequest request) =>
      'id:${request.coverArtId}@${request.size}';

  /// The seed of the cover in [request], from either source.
  int? peekArtwork(ArtworkSeedRequest request) =>
      peek('id:${request.coverArtId}') ?? peek(artworkSource(request));

  /// Extractions under way, so concurrent callers for one source (the current
  /// track, a next-track prefetch and a skip onto it) share a single decode
  /// and quantisation. An entry lives only until its extraction ends, so
  /// failures and `null` results are never remembered.
  final Map<String, Future<int?>> _pending = <String, Future<int?>>{};

  /// The seed for [source]. A finished seed is cached; concurrent callers of
  /// the same source share one [extract]. A `null` result (or a throw) is not
  /// cached, so a later call retries.
  Future<int?> resolve({
    required String source,
    required SourceFor sourceFor,
    required BaseCacheManager cacheManager,
  }) {
    final cached = _seedBySource[source];
    if (cached != null) {
      return Future<int?>.value(cached);
    }
    return _pending[source] ??= _extractOnce(source, sourceFor, cacheManager);
  }

  Future<int?> _extractOnce(
    String source,
    SourceFor sourceFor,
    BaseCacheManager cacheManager,
  ) async {
    try {
      final seed = await extract(
        source: source,
        sourceFor: sourceFor,
        cacheManager: cacheManager,
      );
      if (seed != null) _seedBySource[source] = seed;
      return seed;
    } finally {
      unawaited(_pending.remove(source));
    }
  }

  /// Reads the colour from the artwork; `null` when there is none. The one
  /// seam [resolve] dedupes around.
  @visibleForTesting
  Future<int?> extract({
    required String source,
    required SourceFor sourceFor,
    required BaseCacheManager cacheManager,
  }) async {
    final found = _toImageProvider(
      source: source,
      sourceFor: sourceFor,
      cacheManager: cacheManager,
    );
    if (found == null) {
      return null;
    }

    try {
      // Only a downloaded file is awaited: an owned cover is read at once.
      final image = found is Future<ImageProvider<Object>?>
          ? await found
          : found;
      return image == null ? null : await extractSeed(image);
    } on Object {
      return null;
    }
  }

  /// Decodes [image] and returns the seed colour for it, or `null` when the
  /// image has no usable colour. Overridden in tests.
  @protected
  @visibleForTesting
  Future<int?> extractSeed(ImageProvider<Object> image) async {
    final scheme = await artworkColorScheme(
      provider: image,
      brightness: Brightness.light,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    return scheme?.primary.toARGB32();
  }

  FutureOr<ImageProvider<Object>?> _toImageProvider({
    required String source,
    required SourceFor sourceFor,
    required BaseCacheManager cacheManager,
  }) {
    if (source.startsWith('url:')) {
      final url = source.substring(4).trim();
      if (url.isEmpty) {
        return null;
      }
      // A `url:` source exists only for radio now-playing art.
      return boundedDecode(
        CachedNetworkImageProvider(
          url,
          cacheManager: cacheManager,
          cacheKey: coverArtFeatureCacheKey(
            IntegrationFeature.radioNowPlaying.key,
            url,
          ),
          headers: coverArtFeatureHeaders(
            IntegrationFeature.radioNowPlaying.key,
          ),
        ),
        width: kPaletteDecodeEdge,
        height: kPaletteDecodeEdge,
      );
    }

    if (source.startsWith('id:')) {
      final id = source.substring(3).trim();
      if (id.isEmpty) {
        return null;
      }
      // `id:<cover>@<size>` is a cover read at the size a screen shows it.
      final at = id.lastIndexOf('@');
      final size = at < 0 ? null : int.tryParse(id.substring(at + 1));
      final cover = size == null ? id : id.substring(0, at);
      final pixels = size ?? 128;
      final owner = sourceFor(cover);
      if (owner == null) {
        return downloaded
            ?.call(cover)
            .then(
              (file) => file == null
                  ? null
                  : boundedDecode(
                      FileImage(file),
                      width: kPaletteDecodeEdge,
                      height: kPaletteDecodeEdge,
                    ),
            );
      }
      return boundedDecode(
        CachedNetworkImageProvider(
          owner.api.getCoverArtUrl(id: owner.rawId, size: pixels).toString(),
          cacheManager: cacheManager,
          cacheKey: coverArtImageCacheKey(cover, pixels),
        ),
        width: kPaletteDecodeEdge,
        height: kPaletteDecodeEdge,
      );
    }

    return null;
  }
}
