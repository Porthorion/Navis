/// @docImport 'package:navis/src/routing/app_shell.dart';
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/database/daos/library_dao.dart' show GenreSummary;
import 'package:navis/src/database/navis_database.dart' show PlaylistsTableData;
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/radio_playback.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// The desktop quick-search overlay lists at most this many rows.
const int kQuickSearchMaxRows = 5;

/// Height of a preview row (the pointer target stays well above 40).
const double kQuickSearchRowHeight = 56;

/// What the preview asks: the typed text and the overlay's chip.
typedef QuickSearchPreviewKey = ({String query, SearchResultType? filter});

/// The rows the [AppShell] quick-search overlay previews for a query: the
/// local library only, in the Search tab's order (artists, genres, albums,
/// songs, playlists, radio), at most [kQuickSearchMaxRows] of them. Each row
/// is an [Artist], [GenreSummary], [Album], [Song], [PlaylistsTableData] or
/// [InternetRadioStation].
///
/// Reads the same local search as the Search tab, but never its query or
/// filter state: closing the overlay leaves that tab as it was.
final quickSearchPreviewProvider = FutureProvider.autoDispose
    .family<List<Object>, QuickSearchPreviewKey>((ref, key) async {
      final query = key.query.trim();
      if (query.isEmpty) return const <Object>[];

      final settled = Completer<void>();
      final timer = Timer(const Duration(milliseconds: 150), settled.complete);
      ref.onDispose(timer.cancel);
      await settled.future;

      final filter = key.filter;
      final local = await searchLocalLibrary(ref, query, filter);
      if (!ref.mounted) return const <Object>[];
      final genres = await searchLocalGenres(ref, query, filter);
      if (!ref.mounted) return const <Object>[];
      final collections = matchSearchCollections(ref, query);
      return <Object>[
        ...local.artists,
        ...genres,
        ...local.albums,
        ...local.songs,
        if (filter == null || filter == SearchResultType.playlists)
          ...collections.playlists,
        if (filter == null || filter == SearchResultType.radio)
          ...collections.stations,
      ].take(kQuickSearchMaxRows).toList();
    });

/// Opens [hit] exactly as the same row does in the Search tab.
void openQuickSearchHit(BuildContext context, WidgetRef ref, Object hit) {
  switch (hit) {
    case Artist():
      NavService.openArtistDetail(context, ref, hit.id, name: hit.name);
    case GenreSummary():
      NavService.openGenreDetail(context, ref, hit.key);
    case Album():
      NavService.openAlbumDetail(
        context,
        ref,
        hit.id,
        name: hit.name,
        artistName: hit.artist,
      );
    case Song():
      unawaited(ref.read(queueProvider.notifier).replaceWithSongs(<Song>[hit]));
    case PlaylistsTableData():
      NavService.openPlaylistDetail(context, ref, hit.id);
    case InternetRadioStation():
      toggleRadioStation(
        context,
        ref,
        hit,
        isPlaying: ref.read(currentRadioStationIdProvider) == hit.id,
      );
  }
}

/// The preview rows under the overlay's chips, with a header where the group
/// changes. [selected] is the highlighted row; a tap calls [onOpen].
class QuickSearchPreviewList extends StatelessWidget {
  const new({
    required this.hits,
    required this.selected,
    required this.onOpen,
    super.key,
  });

  final List<Object> hits;
  final int selected;
  final void Function(Object hit) onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(top: 4),
      children: <Widget>[
        for (final (i, hit) in hits.indexed) ...<Widget>[
          if (i == 0 || _group(hits[i - 1]) != _group(hit))
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Text(
                _groupTitle(l10n, hit),
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          _row(context, l10n, colors, i, hit),
        ],
      ],
    );
  }

  Widget _row(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme colors,
    int index,
    Object hit,
  ) {
    final (title, subtitle) = _texts(l10n, hit);
    final shape = NavisShapeData.of(context).mdAll;
    return Material(
      key: ValueKey<String>('quickSearchRow-$index'),
      color: index == selected
          ? colors.primary.withValues(alpha: 0.12)
          : Colors.transparent,
      borderRadius: shape,
      child: InkWell(
        borderRadius: shape,
        onTap: () => onOpen(hit),
        child: SizedBox(
          height: kQuickSearchRowHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              spacing: 12,
              children: <Widget>[
                _leading(context, hit),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Widget _leading(BuildContext context, Object hit) {
    final coverArt = switch (hit) {
      Artist() => hit.coverArt,
      Album() => hit.coverArt,
      Song() => hit.coverArt,
      PlaylistsTableData() => hit.coverArt,
      _ => null,
    };
    return SizedBox(
      width: 40,
      height: 40,
      child: switch (hit) {
        GenreSummary() => const Icon(Icons.sell_outlined),
        InternetRadioStation() => const Icon(Icons.radio_outlined),
        _ => CoverArtImage(
          coverArtId: coverArt,
          size: 80,
          width: 40,
          height: 40,
          borderRadius: NavisShapeData.of(context).smAll,
          placeholderIcon: hit is Artist
              ? Icons.person_outline
              : Icons.album_outlined,
        ),
      },
    );
  }

  /// Rows of one kind sit under one header.
  static Type _group(Object hit) => hit.runtimeType;

  static String _groupTitle(AppLocalizations l10n, Object hit) => switch (hit) {
    Artist() => l10n.searchArtistsSection,
    GenreSummary() => l10n.searchGenresSection,
    Album() => l10n.searchAlbumsSection,
    Song() => l10n.searchSongsSection,
    PlaylistsTableData() => l10n.searchPlaylistsSection,
    _ => l10n.searchRadioSection,
  };

  static (String, String) _texts(AppLocalizations l10n, Object hit) =>
      switch (hit) {
        Artist() => (
          hit.name,
          hit.albumCount == null ? '' : l10n.searchAlbumCount(hit.albumCount!),
        ),
        GenreSummary() => (
          hit.name,
          '${l10n.playlistsSongCount(hit.songCount)} • '
              '${l10n.artistCardAlbumCount(hit.albumCount)}',
        ),
        Album() => (hit.name, hit.artist ?? ''),
        Song() => (hit.title, hit.artist ?? ''),
        PlaylistsTableData() => (
          hit.name,
          hit.songCount == null ? '' : l10n.playlistsSongCount(hit.songCount!),
        ),
        InternetRadioStation() => (
          hit.name,
          Uri.tryParse(hit.streamUrl)?.host ?? '',
        ),
        _ => ('', ''),
      };
}

/// The card's message when [query] matches nothing in the local library; the
/// same words as the Search tab's.
class QuickSearchNoResults extends StatelessWidget {
  const new({required this.query, super.key});

  final String query;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return EmptyState(
      title: l10n.searchNoResultsForQuery(query),
      subtitle: l10n.searchNoResultsSubtitle,
      icon: Icons.search_off,
    );
  }
}
