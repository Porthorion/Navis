import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/library/presentation/genre_providers.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';

/// A Library page's total, unfiltered (no downloaded, liked or type filter),
/// for the page picker and the Settings preview. Null while loading or failed.
final librarySectionCountProvider = Provider.autoDispose
    .family<int?, LibrarySection>((ref, section) {
      return switch (section) {
        LibrarySection.albums => ref.watch(albumCountProvider).asData?.value,
        LibrarySection.liked =>
          ref.watch(likedSongsProvider).asData?.value.length,
        LibrarySection.artists =>
          ref.watch(artistsProvider).asData?.value.length,
        LibrarySection.genres =>
          ref
              .watch(
                genreListProvider((
                  query: '',
                  sort: GenreSortOrder.songs,
                  downloadedOnly: false,
                )),
              )
              .asData
              ?.value
              .length,
        LibrarySection.playlists =>
          ref.watch(playlistLibraryItemsProvider).asData?.value.length,
        LibrarySection.radio => () {
          final local = ref.watch(localRadioStationsProvider).asData?.value;
          final server = ref.watch(radioStationsProvider).asData?.value;
          return local == null ? null : local.length + (server?.length ?? 0);
        }(),
        LibrarySection.downloaded =>
          ref.watch(permanentCachedTracksProvider).asData?.value.length,
      };
    });
