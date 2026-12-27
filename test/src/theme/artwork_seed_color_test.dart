import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:file/file.dart' show File;
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';
import 'package:navis/src/utils/connectivity.dart';

class _UnusedFileSystem implements FileSystem {
  @override
  Future<File> createFile(String name) => throw UnimplementedError();
}

class _RecordingCache extends DynamicAccentColorCache {
  new(this.answer);

  final int? answer;
  final Map<String, int> known = <String, int>{};

  @override
  int? peek(String source) => known[source];
  final List<String> sources = <String>[];

  @override
  Future<int?> resolve({
    required String source,
    required SourceFor sourceFor,
    required BaseCacheManager cacheManager,
  }) async {
    sources.add(source);
    return answer;
  }
}

/// Records the images a colour would be read from, and fetches nothing.
class _ImageCache extends DynamicAccentColorCache {
  final List<ImageProvider<Object>> images = <ImageProvider<Object>>[];

  @override
  Future<int?> extractSeed(ImageProvider<Object> image) async {
    images.add(image);
    return 0xFF112233;
  }
}

SubsonicApiClient _api({String idKey = ''}) => SubsonicApiClient(
  baseUrl: 'https://example.com',
  authConfig: const SubsonicAuthConfig(
    username: 'a',
    password: 'b',
    apiVersion: '1.16.1',
  ),
  enableLogging: false,
  idKey: idKey,
  readKnownIdKeys: () => {'key'},
);

const _request = (coverArtId: 'c1', size: 208);

ProviderContainer _container(
  DynamicAccentColorCache cache, {
  NetworkType network = NetworkType.wifi,
  bool prefetchOnMobileData = true,
  SubsonicApiClient? api,
  SourceFor? sourceFor,
  bool? metered,
  bool performanceActive = false,
}) {
  final container = ProviderContainer(
    overrides: <Override>[
      dynamicAccentColorCacheProvider.overrideWithValue(cache),
      performanceModeActiveProvider.overrideWithValue(performanceActive),
      coverArtCacheManagerProvider.overrideWithValue(
        CacheManager(
          Config(
            'navis-seed-test',
            repo: NonStoringObjectProvider(),
            fileSystem: _UnusedFileSystem(),
          ),
        ),
      ),
      subsonicApiProvider.overrideWithValue(api ?? _api()),
      if (sourceFor != null) sourceForProvider.overrideWithValue(sourceFor),
      networkTypeProvider.overrideWithValue(network),
      nativeNetworkMeteredProvider.overrideWith((ref) async => metered),
      appSettingsProvider.overrideWithValue(
        AsyncData(
          const AppSettingsModel.defaults().copyWith(
            prefetchNextOnMobileData: prefetchOnMobileData,
          ),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// The app's own cache, with a downloaded cover and another server
/// connected, or none when `connected` is false. Returns the seed read for `c1~key`.
Future<int?> _unownedSeed({required bool connected}) async {
  final directory = io.Directory.systemTemp.createTempSync('navis-seed-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xFFCC2222), BlendMode.src);
  final image = await recorder.endRecording().toImage(4, 4);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final file = io.File('${directory.path}/cover.png')
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
  final container = ProviderContainer(
    overrides: <Override>[
      subsonicApiProvider.overrideWithValue(connected ? _api() : null),
      permanentArtworkStoreProvider.overrideWithValue(_Downloaded(file)),
    ],
  );
  addTearDown(container.dispose);
  return await container
      .read(dynamicAccentColorCacheProvider)
      .resolve(
        source: 'id:c1~key@208',
        sourceFor: (_) => null,
        cacheManager: _UnusedCache(),
      );
}

/// A download whose index is not loaded yet, as after a cold start.
class _Downloaded extends PermanentArtworkStore {
  new(this.file)
    : super(
        readApplicationSupportDirectory: io.Directory.systemTemp.createTemp,
      );

  final io.File file;

  @override
  Future<io.File?> fileFor(String? coverArtId) async => file;
}

class _UnusedCache extends Fake implements CacheManager;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no owner: the colour is read from the downloaded cover', () async {
    expect(await _unownedSeed(connected: true), isNotNull);
  });

  test('no server at all: nothing is read', () async {
    expect(await _unownedSeed(connected: false), isNull);
  });

  group('artworkSeedColorProvider', () {
    test('reads no colour from a server that does not own the cover', () async {
      final cache = _ImageCache();
      final seed = await _container(
        cache,
        sourceFor: (_) => null,
      ).read(artworkSeedColorProvider(_request).future);
      expect(cache.images, isEmpty);
      expect(seed, isNull);
    });

    test('asks the owner with the raw id and keys by the full one', () async {
      final cache = _ImageCache();
      final api = _api(idKey: 'key');
      await _container(cache, sourceFor: (id) => sourceOf(id, api: api)).read(
        artworkSeedColorProvider((coverArtId: '12~key', size: 208)).future,
      );
      final image = cache.images.single as ResizeImage;
      final network = image.imageProvider as CachedNetworkImageProvider;
      expect(Uri.parse(network.url).queryParameters['id'], '12');
      expect(network.cacheKey, coverArtImageCacheKey('12~key', 208));
    });

    test('reads the cover at the size the card shows', () async {
      final cache = _RecordingCache(0xFF112233);
      final seed = await _container(cache)
          .read(artworkSeedColorProvider(_request).future);
      expect(seed, 0xFF112233);
      expect(cache.sources, <String>['id:c1@208']);
    });

    test('does not fetch while Performance Mode is active', () async {
      final cache = _RecordingCache(0xFF112233);
      final seed = await _container(
        cache,
        performanceActive: true,
      ).read(artworkSeedColorProvider(_request).future);
      expect(seed, isNull);
      expect(cache.sources, isEmpty);
    });

    test('does not fetch offline', () async {
      final cache = _RecordingCache(0xFF112233);
      final seed = await _container(
        cache,
        network: NetworkType.offline,
      ).read(artworkSeedColorProvider(_request).future);
      expect(seed, isNull);
      expect(cache.sources, isEmpty);
    });

    test('does not fetch on mobile data unless allowed', () async {
      final blocked = _RecordingCache(1);
      await _container(
        blocked,
        network: NetworkType.cellular,
        prefetchOnMobileData: false,
      ).read(artworkSeedColorProvider(_request).future);
      expect(blocked.sources, isEmpty);

      final metered = _RecordingCache(1);
      final meteredContainer = _container(
        metered,
        prefetchOnMobileData: false,
        metered: true,
      );
      await meteredContainer.read(nativeNetworkMeteredProvider.future);
      await meteredContainer.read(artworkSeedColorProvider(_request).future);
      expect(metered.sources, isEmpty);

      final allowed = _RecordingCache(1);
      await _container(
        allowed,
        network: NetworkType.cellular,
      ).read(artworkSeedColorProvider(_request).future);
      expect(allowed.sources, hasLength(1));
    });

    test('a colour the player already read costs no fetch', () async {
      final cache = _RecordingCache(null)..known['id:c1'] = 0xFFABCDEF;
      final seed = await _container(
        cache,
        network: NetworkType.offline,
      ).read(artworkSeedColorProvider(_request).future);
      expect(seed, 0xFFABCDEF);
      expect(cache.sources, isEmpty);
    });

    test('a cover that failed is asked again when read afresh', () async {
      final cache = _RecordingCache(null);
      final first = _container(cache);
      expect(
        await first.read(artworkSeedColorProvider(_request).future),
        isNull,
      );
      first.dispose();
      final second = _container(cache);
      expect(
        await second.read(artworkSeedColorProvider(_request).future),
        isNull,
      );
      expect(cache.sources, <String>['id:c1@208', 'id:c1@208']);
    });
  });
}
