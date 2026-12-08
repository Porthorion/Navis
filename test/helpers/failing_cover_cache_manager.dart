import 'package:flutter_test/flutter_test.dart' show Fake;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// A cover cache manager whose every load fails: no network, no path_provider,
/// and widgets take their error/fallback path.
class FailingCoverCacheManager extends Fake implements CacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => Stream<FileResponse>.error(StateError('no network in tests'));
}
