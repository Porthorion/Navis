/// @docImport 'package:navis/src/features/library/presentation/library_screen.dart';
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';

/// Incremented whenever the user taps the Library nav icon while already on
/// the Library screen. `LibraryScreen` watches this provider and scrolls the
/// active tab back to the top when the value changes.
class _LibraryScrollToTopNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

final libraryScrollToTopRequestProvider =
    NotifierProvider<_LibraryScrollToTopNotifier, int>(
      _LibraryScrollToTopNotifier.new,
    );

enum LibrarySection {
  albums,
  liked,
  artists,
  genres,
  playlists,
  radio,
  downloaded,
}

/// The page's name, as the Library header, its picker and Settings show it.
String librarySectionLabel(AppLocalizations l10n, LibrarySection section) =>
    switch (section) {
      LibrarySection.albums => l10n.libraryTabAlbums,
      LibrarySection.liked => l10n.libraryTabLiked,
      LibrarySection.artists => l10n.libraryTabArtists,
      LibrarySection.genres => l10n.libraryTabGenres,
      LibrarySection.playlists => l10n.navPlaylists,
      LibrarySection.radio => l10n.navRadio,
      LibrarySection.downloaded => l10n.downloadsTabDownloaded,
    };

/// The page's icon in the picker and the Settings preview.
IconData librarySectionIcon(LibrarySection section) => switch (section) {
  LibrarySection.albums => Icons.album_outlined,
  LibrarySection.liked => Icons.favorite_border_rounded,
  LibrarySection.artists => Icons.person_outline_rounded,
  LibrarySection.genres => Icons.sell_outlined,
  LibrarySection.playlists => Icons.queue_music_outlined,
  LibrarySection.radio => Icons.radio_outlined,
  LibrarySection.downloaded => Icons.download_done_outlined,
};

const List<LibrarySection> defaultLibraryPageOrder = <LibrarySection>[
  LibrarySection.albums,
  LibrarySection.liked,
  LibrarySection.artists,
  LibrarySection.genres,
  LibrarySection.playlists,
  LibrarySection.radio,
  LibrarySection.downloaded,
];

LibrarySection? librarySectionFromId(String id) {
  for (final section in LibrarySection.values) {
    if (section.name == id) {
      return section;
    }
  }
  return null;
}

/// Entry in the stored page order that switches the Downloaded page off.
/// The page has no setting column of its own (the 1.5 line cannot change the
/// schema), so its switch rides in the order list. Unknown ids are ignored by
/// [sanitizeLibraryPageOrder], so older builds skip it.
const String hiddenDownloadedPageMarker = '!downloaded';

bool isDownloadedPageHidden(List<String>? persistedOrder) =>
    persistedOrder?.contains(hiddenDownloadedPageMarker) ?? false;

/// The JSON stored for [order]; every writer of the order goes through here
/// so a reorder never drops the Downloaded switch.
String encodeLibraryPageOrder(
  List<LibrarySection> order, {
  required bool downloadedHidden,
}) => jsonEncode(<String>[
  for (final section in order) section.name,
  if (downloadedHidden) hiddenDownloadedPageMarker,
]);

List<LibrarySection> sanitizeLibraryPageOrder(List<String>? persistedOrder) {
  final seen = <LibrarySection>{};
  final ordered = <LibrarySection>[];
  if (persistedOrder != null) {
    for (final id in persistedOrder) {
      final section = librarySectionFromId(id);
      if (section != null && seen.add(section)) {
        ordered.add(section);
      }
    }
  }
  for (final section in defaultLibraryPageOrder) {
    if (!seen.add(section)) continue;
    // Genres arrived after the other pages: a saved order that predates it
    // gets it right after Artists instead of at the end.
    final artists = section == LibrarySection.genres
        ? ordered.indexOf(LibrarySection.artists)
        : -1;
    ordered.insert(artists < 0 ? ordered.length : artists + 1, section);
  }
  return ordered;
}

List<LibrarySection> visibleLibrarySections({
  required List<LibrarySection> orderedSections,
  required bool showAlbums,
  required bool showLiked,
  required bool showArtists,
  required bool showGenres,
  required bool showPlaylists,
  required bool showRadio,
  bool showDownloaded = true,
}) {
  return orderedSections
      .where((section) {
        return switch (section) {
          LibrarySection.albums => showAlbums,
          LibrarySection.liked => showLiked,
          LibrarySection.artists => showArtists,
          LibrarySection.genres => showGenres,
          LibrarySection.playlists => showPlaylists,
          LibrarySection.radio => showRadio,
          LibrarySection.downloaded => showDownloaded,
        };
      })
      .toList(growable: false);
}

class _LibrarySectionNotifier extends Notifier<LibrarySection> {
  @override
  LibrarySection build() => LibrarySection.albums;

  // Keep the existing method and callback call contract for callers.
  // ignore: use_setters_to_change_properties
  void setSection(LibrarySection section) {
    state = section;
  }
}

final librarySectionProvider =
    NotifierProvider<_LibrarySectionNotifier, LibrarySection>(
      _LibrarySectionNotifier.new,
    );

/// The pages whose type-to-filter session is currently active (the overlay
/// text is visible). Each page adds and removes only itself, so one page's
/// timer or disposal never clears another's session.
class LibraryTypeFilterOwners extends Notifier<Set<Object>> {
  @override
  Set<Object> build() => const <Object>{};

  void add(Object owner) {
    if (!state.contains(owner)) state = {...state, owner};
  }

  void remove(Object owner) {
    if (ref.mounted && state.contains(owner)) {
      state = {...state}..remove(owner);
    }
  }
}

final libraryTypeFilterOwnersProvider =
    NotifierProvider<LibraryTypeFilterOwners, Set<Object>>(
      LibraryTypeFilterOwners.new,
    );

/// Whether any page's type-to-filter session is active. While `true`,
/// transport shortcuts like space → play/pause are suppressed so they don't
/// interfere with filter input.
final libraryTypeFilterActiveProvider = Provider<bool>(
  (ref) => ref.watch(libraryTypeFilterOwnersProvider).isNotEmpty,
);

/// Clone-diagnostics command for exercising the production Library filter
/// without desktop input automation. It is ignored until [LibraryScreen]
/// subscribes and is never written by ordinary product flows.
class LibraryTypeFilterDiagnosticsController extends Notifier<String?> {
  @override
  String? build() => null;

  // Each assignment is a command: the UI may have cleared its local query
  // since the previous command with the same value.
  @override
  bool updateShouldNotify(String? previous, String? next) => true;

  void setQuery(String? query) => state = query ?? '';
}

final libraryTypeFilterDiagnosticsProvider =
    NotifierProvider<LibraryTypeFilterDiagnosticsController, String?>(
      LibraryTypeFilterDiagnosticsController.new,
    );

/// Clone-only diagnostics command, consumed by the mounted Albums or Liked scroll view.
class LibraryScrollDiagnosticsRequest {
  new(this.pixels);
  final double pixels;
  final completed = Completer<double>();
}

class LibraryScrollDiagnosticsController
    extends Notifier<LibraryScrollDiagnosticsRequest?> {
  @override
  LibraryScrollDiagnosticsRequest? build() => null;
  Future<double> scroll(double pixels) {
    final request = LibraryScrollDiagnosticsRequest(pixels);
    state = request;
    return request.completed.future.timeout(const Duration(seconds: 3));
  }
}

final libraryScrollDiagnosticsProvider =
    NotifierProvider<
      LibraryScrollDiagnosticsController,
      LibraryScrollDiagnosticsRequest?
    >(LibraryScrollDiagnosticsController.new);
