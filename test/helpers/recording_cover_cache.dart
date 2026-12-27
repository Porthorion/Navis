import 'dart:async';

import 'package:file/local.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Records what a prefetch asks for and serves nothing: [downloads] are
/// `downloadFile` calls, [loads] are image decodes, never answered.
class RecordingCoverCache extends Fake
    implements CacheManager, ImageCacheManager {
  final List<({String url, String? key})> downloads =
      <({String url, String? key})>[];
  final List<({String url, String? key})> loads =
      <({String url, String? key})>[];

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    downloads.add((url: url, key: key));
    // No prefetch reads the file it downloaded.
    return FileInfo(
      const LocalFileSystem().file('unused'),
      FileSource.Online,
      DateTime.now(),
      url,
    );
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) {
    loads.add((url: url, key: key));
    return StreamController<FileResponse>().stream;
  }

  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) => getFileStream(url, key: key);
}

/// A connected server with profile key [idKey]; `12~key` belongs to `key`,
/// so the default is a server that does not own it.
List<Override> connectedCoverServer(
  RecordingCoverCache cache, {
  String idKey = '',
}) {
  final api = SubsonicApiClient(
    baseUrl: 'https://example.com',
    authConfig: const SubsonicAuthConfig(
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    ),
    enableLogging: false,
  );
  return <Override>[
    subsonicApiProvider.overrideWithValue(api),
    sourceForProvider.overrideWithValue(
      (id) => sourceOf(id, api: api, idKey: idKey, knownIdKeys: {'key'}),
    ),
    coverArtCacheManagerProvider.overrideWithValue(cache),
  ];
}
