import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Shared cover source selection: durable artwork first, revisioned cache next.
///
/// A refresh revision requests fresh bytes when connected. Offline it still
/// uses the permanent cover, matching CoverArtImage's offline behaviour.
/// [source] is the owner of [coverArtId]: it is asked with its raw id, and the
/// cache keys keep the full one.
ImageProvider<Object>? coverArtImageProviderFor({
  required String coverArtId,
  required int? size,
  required SubsonicApiClient? source,
  required CacheManager cacheManager,
  File? permanentFile,
  int revision = 0,
}) {
  final id = coverArtId.trim();
  if (id.isEmpty) return null;
  if (permanentFile != null && (revision == 0 || source == null)) {
    return FileImage(permanentFile);
  }
  if (source == null) return null;
  return CachedNetworkImageProvider(
    source.getCoverArtUrl(id: id, size: size).toString(),
    cacheManager: cacheManager,
    cacheKey: coverArtImageCacheKey(id, size, revision: revision),
  );
}

/// Resolves the existing durable store before selecting a cover image source.
final coverArtImageSourceProvider = FutureProvider.autoDispose
    .family<ImageProvider<Object>?, (String, int, int)>((ref, key) async {
      final (id, size, revision) = key;
      final source = ref.watch(sourceForProvider)(id.trim());
      // Another server is connected: it is not asked, the cache still is.
      final foreign = source == null && ref.watch(subsonicApiProvider) != null;
      final cacheManager = ref.watch(coverArtCacheManagerProvider);
      final store = ref.watch(permanentArtworkStoreProvider);
      final permanent = await store.fileFor(id);
      if (foreign && permanent == null && id.trim().isNotEmpty) {
        final cached = await cacheManager.getFileFromCache(
          coverArtImageCacheKey(id.trim(), size, revision: revision),
        );
        return cached == null ? null : FileImage(cached.file);
      }
      return coverArtImageProviderFor(
        coverArtId: id,
        size: size,
        revision: revision,
        source: source,
        cacheManager: cacheManager,
        permanentFile: permanent,
      );
    });
