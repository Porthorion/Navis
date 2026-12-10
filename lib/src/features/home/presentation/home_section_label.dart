import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/home/domain/home_section_ids.dart';

/// A Home section's name, as Settings and its preview show it; an unknown id
/// is its own label.
String homeSectionLabel(AppLocalizations l10n, String id) => switch (id) {
  HomeSectionIds.recentlyLikedAlbums => l10n.homeSectionRecentlyLikedAlbums,
  HomeSectionIds.likedTracks => l10n.homeSectionLikedTracks,
  HomeSectionIds.recentlyAdded => l10n.homeSectionRecentlyAdded,
  HomeSectionIds.randomAlbumList => l10n.homeSectionRandomAlbumList,
  HomeSectionIds.recentlyPlayed => l10n.homeSectionRecentlyPlayed,
  HomeSectionIds.randomAlbums => l10n.homeSectionRandomAlbums,
  HomeSectionIds.mostPlayed => l10n.homeSectionMostPlayed,
  HomeSectionIds.recentlyPlayedTracks => l10n.homeSectionRecentlyPlayedTracks,
  HomeSectionIds.frequentAlbums => l10n.homeSectionFrequentAlbums,
  HomeSectionIds.newReleases => l10n.homeSectionNewReleases,
  HomeSectionIds.quickActions => l10n.homeSectionQuickActions,
  HomeSectionIds.jumpBackIn => l10n.homeSectionJumpBackIn,
  HomeSectionIds.quickPicks => l10n.homeSectionQuickPicks,
  HomeSectionIds.yourArtists => l10n.homeSectionYourArtists,
  HomeSectionIds.browseByGenre => l10n.homeSectionBrowseByGenre,
  HomeSectionIds.madeForYou => l10n.playlistsSectionMadeForYou,
  HomeSectionIds.byDecade => l10n.homeSectionByDecade,
  HomeSectionIds.radio => l10n.homeSectionRadio,
  HomeSectionIds.onThisDay => l10n.homeSectionOnThisDay,
  _ => id,
};
