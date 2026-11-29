import 'package:audio_service/audio_service.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/features/integrations/data/artwork_call_recorder.dart';
import 'package:navis/src/features/integrations/domain/integration_artwork.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';

/// Shares policy and cached files with the app's external artwork surfaces.
class GuardedSystemArtworkLoader {
  new({
    required this._readCacheManager,
    required this._readPolicy,
    required this._readServerHosts,
    this.artworkRecorder,
    this.rebaseOnActiveAddress,
  });

  final BaseCacheManager Function() _readCacheManager;
  final IntegrationPolicy Function() _readPolicy;
  final Set<String> Function() _readServerHosts;
  final ArtworkCallRecorder? artworkRecorder;

  /// Moves a server cover URI minted on the other address onto the active
  /// one; any other URI comes back unchanged.
  final Uri Function(Uri uri)? rebaseOnActiveAddress;

  bool _isRadio(MediaItem item) =>
      item.extras?['isRadio'] == true || item.id.startsWith('radio:');

  bool isAllowed(MediaItem item) {
    final uri = item.artUri;
    if (uri == null || !isHostedHttpUri(uri)) return false;
    final policy = _readPolicy();
    final serverHosts = _readServerHosts();
    return _isRadio(item)
        ? integrationAllowsRadioArtworkUri(
            policy,
            uri,
            serverHosts: serverHosts,
          )
        : integrationAllowsArtworkUri(policy, uri, serverHosts: serverHosts) &&
              integrationAllowsArtworkHost(
                policy,
                uri,
                serverHosts: serverHosts,
              );
  }

  Future<String?> fetch(MediaItem item) async {
    // Check even for a cache hit: refused art must not reach the OS session.
    final uri = item.artUri;
    if (uri == null) return null;
    final allowed = isAllowed(item);
    if (!(artworkRecorder?.checkAllowed(uri, allowed: allowed) ?? allowed)) {
      return null;
    }
    final url = uri.toString();
    // The cache key stays on the queued URI, so a host switch does not
    // duplicate the file; only the download moves to the active address.
    final fetchUrl = (rebaseOnActiveAddress?.call(uri) ?? uri).toString();
    final feature = _isRadio(item) ? IntegrationFeature.radioNowPlaying : null;
    final file = await _readCacheManager().getSingleFile(
      fetchUrl,
      key: feature == null ? url : coverArtFeatureCacheKey(feature.key, url),
      headers: feature == null
          ? const <String, String>{}
          : coverArtFeatureHeaders(feature.key),
    );
    // A queued download or cache lookup may outlive a policy change.
    return isAllowed(item) ? file.path : null;
  }
}
