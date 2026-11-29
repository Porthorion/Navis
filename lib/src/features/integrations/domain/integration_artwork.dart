import 'package:navis/src/features/integrations/domain/integration_feature.dart';

/// The feature whose switches must be on before an image at [uri] loads, or
/// null when the image may always load because it comes from the user's own
/// server.
///
/// [serverHosts] are the hosts of the user's Subsonic server (one per
/// address). Everything else is
/// mapped by host:
///
/// - `dzcdn.net` and `deezer.com` (and subdomains): Deezer artist images.
/// - `last.fm`, `lastfm.*` and `audioscrobbler.com`: server-linked artwork,
///   because the URL came from the server's own metadata.
/// - `listenbrainz.org` and `coverartarchive.org`: ListenBrainz weekly
///   playlists.
/// - any other host: server-linked artwork.
///
/// Radio station art has arbitrary hosts, so it cannot be told apart by host;
/// callers pass `radio.nowPlaying` explicitly (see `ExternalArtworkImage`).
IntegrationFeature? integrationFeatureForArtworkUri(
  Uri uri, {
  required Set<String> serverHosts,
}) {
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return null;
  if (serverHosts.contains(host)) return null;
  if (_matches(host, 'dzcdn.net') || _matches(host, 'deezer.com')) {
    return IntegrationFeature.deezerArtistImages;
  }
  if (_matches(host, 'last.fm') ||
      _matches(host, 'audioscrobbler.com') ||
      _isLastFmHost(host)) {
    return IntegrationFeature.artworkServerLinked;
  }
  if (_matches(host, 'listenbrainz.org') ||
      _matches(host, 'coverartarchive.org')) {
    return IntegrationFeature.listenBrainzWeeklyPlaylists;
  }
  return IntegrationFeature.artworkServerLinked;
}

/// Whether an image at [uri] may load under [policy].
///
/// Only the master, service and feature switches matter; artwork needs no
/// credential, so this uses [IntegrationPolicy.isEnabled]. [feature]
/// overrides the host mapping, for callers that know why the URL exists
/// (radio station art).
bool integrationAllowsArtworkUri(
  IntegrationPolicy policy,
  Uri uri, {
  required Set<String> serverHosts,
  IntegrationFeature? feature,
}) {
  final mapped = integrationFeatureForArtworkUri(uri, serverHosts: serverHosts);
  if (mapped == null) return true;
  return policy.isEnabled(feature ?? mapped);
}

/// Feature-level check for the shared file service: [integrationAllowsArtworkUri]
/// for the feature the request named by [featureKey] (see
/// `coverArtFeatureHeader`). An unknown key is refused.
bool integrationAllowsArtworkFeatureKey(
  IntegrationPolicy policy,
  Uri uri,
  String featureKey, {
  required Set<String> serverHosts,
}) {
  final feature = IntegrationFeature.tryParse(featureKey);
  if (feature == null) return false;
  return integrationAllowsArtworkUri(
    policy,
    uri,
    serverHosts: serverHosts,
    feature: feature,
  );
}

/// Service-level variant used by the shared file service, which cannot know
/// why a URL is loaded: the master and service switches for the host's
/// service.
bool integrationAllowsArtworkHost(
  IntegrationPolicy policy,
  Uri uri, {
  required Set<String> serverHosts,
}) {
  final mapped = integrationFeatureForArtworkUri(uri, serverHosts: serverHosts);
  if (mapped == null) return true;
  return policy.isServiceEnabled(mapped.service);
}

bool _matches(String host, String domain) =>
    host == domain || host.endsWith('.$domain');

bool _isLastFmHost(String host) {
  final labels = host.split('.');
  return labels.any((label) => label == 'lastfm');
}

/// Whether [uri] is an `http` or `https` URL with a host.
bool isHostedHttpUri(Uri uri) =>
    (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;

/// The user's server is always allowed. External radio art needs both radio
/// metadata permission and the artwork host's service enabled.
bool integrationAllowsRadioArtworkUri(
  IntegrationPolicy policy,
  Uri uri, {
  required Set<String> serverHosts,
}) {
  // Only a hosted http(s) URL is ever fetched or published; a hostless
  // `file:` URI would otherwise pass as the user's own server.
  if (!isHostedHttpUri(uri)) return false;
  if (integrationFeatureForArtworkUri(uri, serverHosts: serverHosts) == null) {
    return true;
  }
  return policy.allows(IntegrationFeature.radioNowPlaying) &&
      integrationAllowsArtworkHost(policy, uri, serverHosts: serverHosts);
}
