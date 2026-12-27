import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file/local.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:path/path.dart' as p;

class _CacheManager extends Fake implements CacheManager;

/// Holds [cached] by cache key and never loads anything.
class _StoreOnlyCacheManager extends Fake implements CacheManager {
  new([this.cached = const <String, String>{}]);

  final Map<String, String> cached;

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    final path = cached[key];
    return path == null
        ? null
        : FileInfo(
            const LocalFileSystem().file(path),
            FileSource.Cache,
            DateTime.now(),
            key,
          );
  }
}

/// A container with no downloaded artwork and a connected server.
ProviderContainer _container(
  SubsonicApiClient api,
  CacheManager manager, {
  SourceFor? sourceFor,
}) {
  final container = ProviderContainer(
    overrides: [
      subsonicApiProvider.overrideWithValue(api),
      if (sourceFor != null) sourceForProvider.overrideWithValue(sourceFor),
      coverArtCacheManagerProvider.overrideWithValue(manager),
      permanentArtworkStoreProvider.overrideWithValue(
        PermanentArtworkStore(
          readApplicationSupportDirectory: () async => Directory('/nowhere'),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<ImageProvider<Object>?> _image(ProviderContainer container, String id) {
  final provider = coverArtImageSourceProvider((id, 600, 0));
  addTearDown(container.listen(provider, (_, _) {}).close);
  return container.read(provider.future);
}

void main() {
  final api = SubsonicApiClient(
    idKey: '',
    baseUrl: 'https://example.test',
    authConfig: const SubsonicAuthConfig(
      username: 'test',
      password: 'test',
      apiVersion: '1.16.1',
    ),
    enableLogging: false,
  );
  test(
    'downloaded artwork resolves from the permanent store offline',
    () async {
      final support = Directory.systemTemp.createTempSync('cover_source');
      addTearDown(() => support.deleteSync(recursive: true));
      final file = File(
        p.join(support.path, 'artwork', 'permanent', 'cover.png'),
      );
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync([1]);
      final container = ProviderContainer(
        overrides: [
          subsonicApiProvider.overrideWithValue(null),
          coverArtCacheManagerProvider.overrideWithValue(_CacheManager()),
          permanentArtworkStoreProvider.overrideWithValue(
            PermanentArtworkStore(
              readApplicationSupportDirectory: () async => support,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      for (final revision in [0, 2]) {
        final image = await container.read(
          coverArtImageSourceProvider(('cover', 600, revision)).future,
        );
        expect(image, isA<FileImage>());
        expect((image! as FileImage).file.path, file.path);
      }
    },
  );

  test('no owner gives no image, though another server is connected', () async {
    final container = _container(
      api,
      _StoreOnlyCacheManager(),
      sourceFor: (_) => null,
    );
    expect(await _image(container, 'cover'), isNull);
  });

  test('no owner gives the cached image', () async {
    final container = _container(
      api,
      _StoreOnlyCacheManager({
        coverArtImageCacheKey('cover', 600): '/cached.png',
      }),
      sourceFor: (_) => null,
    );
    final image = await _image(container, 'cover');
    expect((image! as FileImage).file.path, '/cached.png');
  });

  test('with one server the address and key carry the id as it is', () async {
    final container = _container(api, _StoreOnlyCacheManager());
    for (final id in ['cover', '12~key']) {
      final image =
          (await _image(container, id))! as CachedNetworkImageProvider;
      expect(Uri.parse(image.url).queryParameters['id'], id);
      expect(image.cacheKey, coverArtImageCacheKey(id, 600));
    }
  });

  test('refresh revision selects the revisioned key while connected', () {
    final permanent = File('cover.png');
    final manager = _CacheManager();
    expect(
      coverArtImageProviderFor(
        coverArtId: 'cover',
        size: 600,
        source: (api: api, rawId: 'cover'),
        cacheManager: manager,
        permanentFile: permanent,
      ),
      isA<FileImage>(),
    );
    final image = coverArtImageProviderFor(
      coverArtId: 'cover',
      size: 600,
      source: (api: api, rawId: 'cover'),
      cacheManager: manager,
      permanentFile: permanent,
      revision: 2,
    );
    expect(image, isA<CachedNetworkImageProvider>());
    expect(
      (image! as CachedNetworkImageProvider).cacheKey,
      coverArtImageCacheKey('cover', 600, revision: 2),
    );
    expect((image as CachedNetworkImageProvider).cacheManager, same(manager));
  });
}
