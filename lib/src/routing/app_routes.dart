/// The single source of truth for Navis route locations.
///
/// Feature code never writes route strings: it asks [NavService] to navigate,
/// and [NavService] builds locations here. [app_router.dart] declares its
/// routes from the same path segments so the two cannot drift apart.
library;

import 'package:navis/src/features/settings/presentation/settings_search.dart';

/// The persistent shell branches, in the order the router declares them.
///
/// The branch index is the enum index; the visible destination order in the
/// shell is the same.
enum ShellBranch {
  home(AppRoutes.home),
  library(AppRoutes.library),
  search(AppRoutes.search),
  settings(AppRoutes.settings);

  new(this.rootLocation);

  /// The branch's root location.
  final String rootLocation;

  /// Branch for a shell index, clamped to a valid branch.
  static ShellBranch fromIndex(int index) =>
      ShellBranch.values[index.clamp(0, ShellBranch.values.length - 1)];
}

/// Pages under Settings that can be opened directly.
enum SettingsPage {
  server(AppRoutes.settingsServerSegment),
  integrations(AppRoutes.settingsIntegrationsSegment),
  cache(AppRoutes.settingsCacheSegment),
  downloads(AppRoutes.settingsDownloadsSegment),
  sync(AppRoutes.settingsSyncSegment),
  playback(AppRoutes.settingsPlaybackSegment),
  equalizer(AppRoutes.settingsEqualizerSegment),
  appearance(AppRoutes.settingsAppearanceSegment),
  interface(AppRoutes.settingsInterfaceSegment),
  androidAuto(
    '${AppRoutes.settingsInterfaceSegment}/'
    '${AppRoutes.androidAutoSegment}',
  ),
  notifications(AppRoutes.settingsNotificationsSegment),
  haptics(AppRoutes.settingsHapticsSegment),
  about(AppRoutes.settingsAboutSegment),
  desktop(AppRoutes.settingsDesktopSegment),
  shortcuts(AppRoutes.settingsShortcutsSegment),
  unavailableItems(AppRoutes.settingsUnavailableItemsSegment);

  new(this.segment);

  final String segment;

  String get location => '${AppRoutes.settings}/$segment';
}

/// Pages under Settings > Appearance.
enum AppearancePage {
  colors,
  layout,
  shape;

  String get segment => name;

  String get location => '${SettingsPage.appearance.location}/$segment';
}

/// Service detail pages under Settings > Integrations, by URL slug.
enum IntegrationsPage {
  deezer('deezer'),
  lastFm('last-fm'),
  listenBrainz('listenbrainz'),
  lrclib('lrclib'),
  radio('radio'),
  linkedArtwork('linked-artwork'),
  updates('updates'),
  autoEq('autoeq');

  new(this.segment);

  final String segment;

  String get location => '${SettingsPage.integrations.location}/$segment';
}

abstract final class AppRoutes {
  // ---------------------------------------------------------------------------
  // Top-level flows
  // ---------------------------------------------------------------------------
  static const login = '/login';
  static const initialSync = '/initial-sync';
  static const libraryRebuild = '/library-rebuild';
  static const onboarding = '/onboarding';

  /// Query flag that opens onboarding as a review from Settings.
  static const onboardingReviewParam = 'review';

  static String get onboardingReview =>
      _withQuery(onboarding, <String, String>{onboardingReviewParam: '1'});

  // ---------------------------------------------------------------------------
  // Shell branch roots
  // ---------------------------------------------------------------------------
  static const home = '/';
  static const library = '/library';
  static const search = '/search';
  static const settings = '/settings';

  // ---------------------------------------------------------------------------
  // Library children (path segments relative to [library])
  // ---------------------------------------------------------------------------
  static const artistSegment = 'artists/:id';
  static const artistTopTracksSegment = 'top-tracks';
  static const albumSegment = 'albums/:id';
  static const genreSegment = 'genres/:key';
  static const playlistSegment = 'playlists/:id';
  static const listenBrainzSegment = 'listenbrainz/:sourcePatch';
  static const trendingSegment = 'trending';
  static const likedArtistsSegment = 'liked-artists';
  static const likedAlbumsSegment = 'liked-albums';

  /// Query parameter naming the Library section shown at [library].
  static const librarySectionParam = 'section';

  /// The Library root showing the section named [sectionName].
  static String librarySection(String sectionName) =>
      _withQuery(library, <String, String>{librarySectionParam: sectionName});

  /// Query parameters naming an album or artist page's entity before it is
  /// stored: a remote (`ext-…`) entity opened from a search result or a
  /// Deezer card. The page shows the name while it loads, and searches for it
  /// if the server cannot provide the entity.
  static const detailNameParam = 'name';
  static const detailArtistParam = 'artist';

  /// The album page; [name] and [artistName] are the caller's names for an
  /// album the library may not hold yet.
  static String album(String id, {String? name, String? artistName}) =>
      _withOptionalQuery('$library/albums/${_encode(id)}', <String, String?>{
        detailNameParam: name,
        detailArtistParam: artistName,
      });

  /// The artist page; [name] is the caller's name for an artist the library
  /// may not hold yet.
  static String artist(String id, {String? name}) => _withOptionalQuery(
    '$library/artists/${_encode(id)}',
    <String, String?>{detailNameParam: name},
  );
  static String artistTopTracks(String id) =>
      '$library/artists/${_encode(id)}/$artistTopTracksSegment';

  /// The page of one genre; [key] is its merge key (`genreKey`).
  static String genre(String key) => '$library/genres/${_encode(key)}';

  /// Query parameter naming the [SettingsSearchItem] a Settings page opens on.
  static const settingsFocusParam = 'focus';

  /// Query parameter naming the sub-key of a generated Settings entry (a
  /// shortcut action, an EQ preset id, a sheet option label) on [settingsFocusParam]'s row.
  static const settingsOptParam = 'opt';

  /// The page of [item], opened scrolled to its row and highlighted. [opt]
  /// names a generated entry on that row.
  static String settingsFocus(SettingsSearchItem item, {String? opt}) =>
      _withOptionalQuery(item.location, <String, String?>{
        settingsFocusParam: item.name,
        settingsOptParam: opt,
      });

  /// Interface settings opened on the Library pages group.
  static String get interfaceLibraryPages =>
      settingsFocus(SettingsSearchItem.libraryPages);

  /// Playback settings scrolled to the ReplayGain section.
  static String get playbackReplayGain =>
      settingsFocus(SettingsSearchItem.replayGain);

  static String playlist(String id) => '$library/playlists/${_encode(id)}';
  static String listenBrainzWeekly(String sourcePatch) =>
      '$library/listenbrainz/${_encode(sourcePatch)}';
  static const trending = '$library/$trendingSegment';
  static const likedArtists = '$library/$likedArtistsSegment';
  static const likedAlbums = '$library/$likedAlbumsSegment';

  // ---------------------------------------------------------------------------
  // Settings children (path segments relative to [settings])
  // ---------------------------------------------------------------------------
  static const settingsServerSegment = 'server';
  static const settingsIntegrationsSegment = 'integrations';
  static const settingsCacheSegment = 'cache';
  static const settingsDownloadsSegment = 'downloads';
  static const settingsSyncSegment = 'sync';
  static const settingsPlaybackSegment = 'playback';
  static const settingsEqualizerSegment = 'equalizer';
  static const settingsAppearanceSegment = 'appearance';
  static const settingsInterfaceSegment = 'interface';

  /// Relative to [settingsInterfaceSegment].
  static const androidAutoSegment = 'android-auto';
  static const settingsNotificationsSegment = 'notifications';
  static const settingsHapticsSegment = 'haptics';
  static const settingsAboutSegment = 'about';
  static const settingsDesktopSegment = 'desktop';
  static const settingsShortcutsSegment = 'shortcuts';
  static const settingsUnavailableItemsSegment = 'unavailable-items';
  static const castDeviceSettingsSegment = 'cast-device/:deviceId';
  static const downloadsManageSegment = 'manage';
  static const matchFlowSegment = 'match-flow';
  static const matchFlowSearchSegment = ':flowId/search';
  static const changelogSegment = 'changelog';
  static const privacySegment = 'privacy';
  static const licensesSegment = 'licenses';

  /// Retired Settings paths and the page each one now redirects to.
  static const retiredSettingsSegments = <String, SettingsPage>{
    'group-listening': SettingsPage.server,
    'external-services': SettingsPage.integrations,
    'themes': SettingsPage.appearance,
    'desktop-window': SettingsPage.desktop,
  };

  static String get equalizer => SettingsPage.equalizer.location;
  static String get unavailableItems => SettingsPage.unavailableItems.location;
  static String get downloadsManage =>
      '${SettingsPage.downloads.location}/$downloadsManageSegment';
  static String get matchFlow =>
      '${SettingsPage.playback.location}/$matchFlowSegment';
  static String matchFlowSearch(String flowId) =>
      '$matchFlow/${_encode(flowId)}/search';
  static String castDeviceSettings(String deviceId) =>
      '$settings/cast-device/${_encode(deviceId)}';
  static String get changelog =>
      '${SettingsPage.about.location}/$changelogSegment';
  static String get privacy => '${SettingsPage.about.location}/$privacySegment';
  static String get licenses =>
      '${SettingsPage.about.location}/$licensesSegment';

  static String _encode(String segment) => Uri.encodeComponent(segment);

  static String _withQuery(String path, Map<String, String> query) =>
      Uri(path: path, queryParameters: query).toString();

  /// [path] with the non-blank entries of [query], or [path] alone.
  static String _withOptionalQuery(String path, Map<String, String?> query) {
    final present = <String, String>{
      for (final MapEntry(:key, :value) in query.entries)
        if (value != null && value.trim().isNotEmpty) key: value.trim(),
    };
    return present.isEmpty ? path : _withQuery(path, present);
  }
}
