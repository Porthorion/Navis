import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/song_sheet_header.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/compact_collection_header.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';
import 'package:navis/src/common_widgets/error_state.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/type_to_filter.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/common_widgets/navis_refresh_indicator.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/features/library/presentation/detail_load_states.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/track_list_tile.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/player/presentation/play_song_in_collection.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/domain/playlist_ownership.dart';
import 'package:navis/src/features/playlists/presentation/add_to_playlist_sheet.dart';
import 'package:navis/src/features/playlists/presentation/playlist_actions_menu.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  const new({required this.playlistId, super.key});

  final String playlistId;

  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

enum _PlaylistSongContextAction {
  playNow,
  addToQueue,
  playNext,
  openArtist,
  openAlbum,
  addToPlaylist,
  download,
  deleteDownload,
  removeFromPlaylist,
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen>
    with
        TypeToFilter<PlaylistDetailScreen>,
        DebouncedSearch<PlaylistDetailScreen> {
  /// The active filter: the typed query on desktop, else the touch field.
  String get _filterQuery => activeFilterQuery(query);

  void _clearFilter() {
    clearSearch();
    clearTypeFilter();
  }

  /// Whether [song] passes the in-page text filter (title, artist or album).
  bool _matchesFilter(SongsTableData song) {
    final normalized = normalizeSearchText(_filterQuery);
    return normalized.isEmpty ||
        searchTextMatches(normalized, [
          song.title,
          ...songArtistSearchFields(song.artists, song.artistName),
          song.albumName,
        ]);
  }

  /// Liked / Downloaded filters, local to this page. Downloaded starts from
  /// the library-wide switch and then never writes it back; leaving and
  /// reopening the page resets both to that seed.
  bool _likedOnly = false;
  late bool _downloadedOnly;

  /// The single rule for which rows show, used by the list, the header
  /// actions and Play Now from the song menu so they never disagree.
  List<({SongsTableData song, int playlistIndex})> _visibleEntries(
    List<SongsTableData> songs,
    Set<String> downloadedSongIds,
  ) => songs.indexed
      .where(
        (entry) =>
            (!_likedOnly || entry.$2.starred != null) &&
            (!_downloadedOnly || downloadedSongIds.contains(entry.$2.id)) &&
            _matchesFilter(entry.$2),
      )
      .map((entry) => (song: entry.$2, playlistIndex: entry.$1))
      .toList(growable: false);

  /// The loaded playlist when the signed-in user may change its songs, else
  /// null. Set once per build: read-only and other users' playlists show no
  /// drag handles and no Remove action.
  PlaylistsTableData? _editable;

  bool get _canEdit => _editable != null;

  /// The song order the page shows while moves wait for the server, and after
  /// them until the stored rows catch up.
  List<String>? _pendingOrder;
  int _movesRunning = 0;

  /// The last move sent or waiting; false when it, or one before it, failed.
  /// What the user does next is built on its order, so it waits for it.
  Future<bool>? _lastMove;

  /// [stored] in [_pendingOrder], while both hold exactly the same songs.
  List<SongsTableData> _inPendingOrder(List<SongsTableData> stored) {
    final order = _pendingOrder;
    if (order == null ||
        !listEquals(
          [...order]..sort(),
          [for (final song in stored) song.id]..sort(),
        )) {
      return stored;
    }
    final rows = {for (final song in stored) song.id: song};
    return [for (final id in order) rows[id]!];
  }

  /// The rows the page shows now.
  List<SongsTableData> _shownSongs() => _inPendingOrder(
    ref.read(playlistSongsProvider(widget.playlistId)).asData?.value ??
        const <SongsTableData>[],
  );

  /// The last page built, shown again while the popped route animates out: a
  /// row that vanishes then (this page's own delete) must not change it.
  Widget? _page;

  bool get _closing => ModalRoute.of(context)?.isActive == false;

  /// The first hydration has not answered within [kDetailHydrationTimeout]
  /// (a late answer still fills the page, as on the album page).
  bool _hydrationTimedOut = false;
  Timer? _hydrationTimeout;

  @override
  void initState() {
    super.initState();
    _downloadedOnly = ref.read(downloadedOnlyFilterProvider);
    // Trigger server sync for this playlist's songs
    unawaited(
      Future.microtask(
        () => ref.invalidate(playlistDetailSyncProvider(widget.playlistId)),
      ),
    );
    _startHydrationTimeout();
  }

  @override
  void dispose() {
    _hydrationTimeout?.cancel();
    super.dispose();
  }

  void _startHydrationTimeout() {
    _hydrationTimeout?.cancel();
    _hydrationTimeout = Timer(kDetailHydrationTimeout, () {
      if (mounted) setState(() => _hydrationTimedOut = true);
    });
  }

  void _retryHydration() {
    setState(() => _hydrationTimedOut = false);
    _startHydrationTimeout();
    ref.invalidate(playlistDetailSyncProvider(widget.playlistId));
  }

  @override
  Widget build(BuildContext context) {
    if (_closing) {
      if (_page case final page?) return page;
    }
    final l10n = AppLocalizations.of(context)!;
    final playlistAsync = ref.watch(playlistByIdProvider(widget.playlistId));
    final songsAsync = ref.watch(playlistSongsProvider(widget.playlistId));
    final downloadedSongIds = _downloadedOnly
        ? ref.watch(downloadedSongIdsProvider).asData?.value ?? const <String>{}
        : const <String>{};
    // Keep sync alive; its first run decides whether empty stored rows mean
    // "still loading" or "really empty".
    final syncAsync = ref.watch(playlistDetailSyncProvider(widget.playlistId));
    // A device playlist uploaded to the server: continue on the server copy.
    ref.listen(
      playlistMovedToServerProvider.select((moved) => moved[widget.playlistId]),
      (_, serverId) {
        if (serverId != null && (ModalRoute.of(context)?.isCurrent ?? false)) {
          NavService.replacePlaylistDetail(context, serverId);
        }
      },
    );

    // The stored rows have caught up with the last move.
    ref.listen(playlistSongsProvider(widget.playlistId), (_, _) {
      if (_movesRunning == 0) _pendingOrder = null;
    });

    // Deleted or synced away while open: ask the server again. The answer
    // from before says nothing about that.
    ref.listen(
      playlistByIdProvider(widget.playlistId)
          .select((row) => row.asData?.value != null),
      (had, has) {
        if ((had ?? false) && !has && !_closing) _retryHydration();
      },
    );

    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final playlistBody = playlistAsync.when(
      data: (playlist) {
        if (playlist == null) {
          _editable = null;
          // A device playlist has no server to ask.
          final gone =
              widget.playlistId.startsWith('local:') ||
              (!syncAsync.isLoading &&
                  syncAsync.error is PlaylistGoneException);
          if (!gone) {
            if (!_hydrationTimedOut &&
                (syncAsync.isLoading || !syncAsync.hasError)) {
              // No answer yet, or the stored row is not out of the database.
              return const ShimmerListPage(count: 8);
            }
            return DetailLoadFailedView(
              title: l10n.playlistDetailLoadError,
              artwork: const CoverArtImage(
                coverArtId: null,
                width: kDetailStateArtworkExtent,
                height: kDetailStateArtworkExtent,
                shape: ArtworkShapeRole.cover,
                placeholderIcon: Icons.queue_music_outlined,
              ),
              onRetry: _retryHydration,
            );
          }
          return EmptyState(
            title: l10n.playlistDetailNotFound,
            subtitle: l10n.playlistDetailNotFoundSubtitle,
            icon: Icons.queue_music_outlined,
            action: OutlinedButton.icon(
              key: const ValueKey<String>('playlist-detail-back-to-library'),
              onPressed: () => NavService.returnToLibrary(context, ref),
              icon: const Icon(Icons.library_music_outlined),
              label: Text(l10n.detailUnavailableBackToLibrary),
            ),
          );
        }

        return songsAsync.when(
          data: (stored) {
            final songs = _inPendingOrder(stored);
            // The stored rows are empty until the server answers: not "No
            // Tracks" yet. Only the first run counts (a refresh of a loaded
            // playlist keeps what it shows); device playlists have no server.
            final hydrating =
                songs.isEmpty && !playlist.isLocal && !syncAsync.hasValue;
            if (hydrating && syncAsync.isLoading && !_hydrationTimedOut) {
              return _buildContent(
                context,
                playlist,
                songs,
                isLoading: true,
                downloadedSongIds: downloadedSongIds,
              );
            }
            if (hydrating && (syncAsync.hasError || _hydrationTimedOut)) {
              return ErrorState(
                title: l10n.playlistDetailLoadError,
                onRetry: _retryHydration,
              );
            }
            return _buildContent(
              context,
              playlist,
              songs,
              downloadedSongIds: downloadedSongIds,
            );
          },
          loading: () => _buildContent(
            context,
            playlist,
            const [],
            isLoading: true,
            downloadedSongIds: downloadedSongIds,
          ),
          error: (error, _) => ErrorState(
            title: l10n.playlistDetailLoadError,
            onRetry: () =>
                ref.invalidate(playlistDetailSyncProvider(widget.playlistId)),
          ),
        );
      },
      loading: () => const ShimmerListPage(count: 8),
      error: (error, _) => ErrorState(
        title: l10n.playlistDetailLoadError,
        onRetry: () =>
            ref.invalidate(playlistDetailSyncProvider(widget.playlistId)),
      ),
    );
    return _page = Scaffold(
      appBar: AppBar(
        title: Text(l10n.playlistDetailTitle),
        // Hidden once the playlist is known to be missing or failed to load.
        actions: <Widget>[
          const OfflineGlyph(),
          if (playlistAsync.isLoading || playlistAsync.asData?.value != null)
            LikedDownloadedFilterButton(
              buttonKey: const ValueKey<String>('playlist-filter-button'),
              likedKey: const ValueKey<String>('playlist-filter-liked'),
              downloadedKey: const ValueKey<String>(
                'playlist-filter-downloaded',
              ),
              outlined: false,
              toolbar: true,
              likedOnly: _likedOnly,
              downloadedOnly: _downloadedOnly,
              onLikedOnlyChanged: (value) => setState(() => _likedOnly = value),
              onDownloadedOnlyChanged: (value) =>
                  setState(() => _downloadedOnly = value),
            ),
          if (_editable case final playlist?)
            Builder(
              builder: (buttonContext) => IconButton(
                key: const ValueKey<String>('playlist-detail-more'),
                icon: const Icon(Icons.more_horiz),
                tooltip: l10n.actionMore,
                onPressed: () {
                  Offset? anchor;
                  if (desktopMode) {
                    final box = buttonContext.findRenderObject();
                    if (box is! RenderBox) return;
                    anchor = box.localToGlobal(box.size.center(Offset.zero));
                  }
                  showPlaylistActions(
                    context,
                    ref,
                    playlist,
                    anchor: anchor,
                    onDeleted: () =>
                        NavService.back(context, fallback: AppRoutes.library),
                  );
                },
              ),
            ),
        ],
      ),
      body: typeFilterFrame(
        desktopMode
            ? DesktopFrame(
                layoutClass: resolveDesktopLayoutClass(
                  MediaQuery.sizeOf(context).width,
                ),
                padding: EdgeInsets.zero,
                child: playlistBody,
              )
            : playlistBody,
      ),
    );
  }

  /// One removable pill per active Liked / Downloaded filter, or null.
  Widget? _filterPills(AppLocalizations l10n) {
    if (!_likedOnly && !_downloadedOnly) return null;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: <Widget>[
        if (_likedOnly)
          InputChip(
            key: const ValueKey<String>('playlist-filter-pill-liked'),
            label: Text(l10n.libraryLikedOnlyFilter),
            deleteButtonTooltipMessage: l10n.playlistDetailRemoveFilter(
              l10n.libraryLikedOnlyFilter,
            ),
            onDeleted: () => setState(() => _likedOnly = false),
          ),
        if (_downloadedOnly)
          InputChip(
            key: const ValueKey<String>('playlist-filter-pill-downloaded'),
            label: Text(l10n.libraryDownloadedOnlyFilter),
            deleteButtonTooltipMessage: l10n.playlistDetailRemoveFilter(
              l10n.libraryDownloadedOnlyFilter,
            ),
            onDeleted: () => setState(() => _downloadedOnly = false),
          ),
      ],
    );
  }

  /// The header cover: a device playlist tiles its songs' covers, a server
  /// one keeps the server's own (Navidrome renders its mosaic).
  Widget _headerCover(
    PlaylistsTableData playlist,
    List<SongsTableData> songs,
    double size,
  ) {
    final covers = playlist.isLocal
        ? [for (final song in songs) ?song.coverArt]
        : const <String>[];
    return covers.isNotEmpty
        ? PlaylistCoverMosaic(coverArtIds: covers, size: size)
        : CoverArtImage(
            coverArtId: playlist.coverArt,
            size: kCoverArtStandardSize,
            height: size,
            shape: ArtworkShapeRole.cover,
            placeholderIcon: Icons.queue_music,
          );
  }

  Widget _buildContent(
    BuildContext context,
    PlaylistsTableData playlist,
    List<SongsTableData> songs, {
    bool isLoading = false,
    required Set<String> downloadedSongIds,
  }) {
    final l10n = AppLocalizations.of(context)!;
    _editable = canEditPlaylist(playlist, ref.watch(playlistViewerProvider))
        ? playlist
        : null;
    final visibleEntries = _visibleEntries(songs, downloadedSongIds);
    final visibleSongs = visibleEntries
        .map((entry) => entry.song)
        .toList(growable: false);
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final desktopMode = adaptiveContext.useDesktopShell;
    // Scaled like ContentLayout.trackMode, so header and rows switch together.
    final textScale = max(1, MediaQuery.textScalerOf(context).scale(14) / 14);
    // A filtered list is a plain list: no reordering while a filter is on.
    final filtering = _filterQuery.isNotEmpty;
    final plainList = _likedOnly || _downloadedOnly || filtering;
    final metaOwner = playlist.isLocal
        ? l10n.playlistsOnDevice
        : playlist.owner ?? '';
    // "2 of 5 songs" while a filter hides some, else the plain count.
    final meta = visibleSongs.length == songs.length
        ? l10n.playlistDetailMeta(metaOwner, songs.length)
        : l10n.playlistDetailMetaFiltered(
            metaOwner,
            visibleSongs.length,
            songs.length,
          );
    const desktopTrackPadding = EdgeInsets.fromLTRB(24, 0, 24, 0);
    // The desktop header follows the window height band; tall is the original.
    final heightClass = desktopMode
        ? desktopHeightClassOf(context)
        : DesktopHeightClass.tall;
    final shortHeader = heightClass == DesktopHeightClass.short;
    final filterPills = _filterPills(l10n);

    // Reorder row keys name the song and which copy of it the row is, not
    // its index, so a drop moves rows instead of rebuilding all that follow.
    final seen = <String, int>{};
    final rowOccurrences = <int>[
      for (final song in songs)
        seen.update(song.id, (n) => n + 1, ifAbsent: () => 1) - 1,
    ];

    return NavisRefreshIndicator(
      onRefresh: () async {
        ref.invalidate(playlistDetailSyncProvider(widget.playlistId));
        try {
          await ref.read(playlistDetailSyncProvider(widget.playlistId).future);
        } on Object {
          // The page shows the failure from the provider's state; the
          // refresh gesture only needs to finish.
        }
      },
      child: DockInsetBuilder(
        builder: (context, dockInset) => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              // Layout (this pane's width): the cover-left header row. Platform
              // (desktopMode): window height bands, filter field, row actions.
              child: LayoutBuilder(
                builder: (context, paneConstraints) {
                  final paneWidth = paneConstraints.maxWidth / textScale;
                  return desktopMode ||
                          (!adaptiveContext.isPhoneFormFactor &&
                              !adaptiveContext.useCompactWideLandscape &&
                              ContentLayout.wideDetail(paneWidth))
                      ? ColoredBox(
                          key: const ValueKey<String>(
                            'playlist-detail-desktop-header',
                          ),
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHigh,
                          child: Padding(
                            padding: shortHeader
                                ? const EdgeInsets.fromLTRB(24, 12, 24, 12)
                                : const EdgeInsets.fromLTRB(24, 24, 24, 20),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                _headerCover(
                                  playlist,
                                  songs,
                                  desktopMode
                                      ? heightClass.pick<double>(
                                          short: 140,
                                          regular: 200,
                                          tall: 220,
                                        )
                                      : (paneWidth < 960 ? 200 : 220),
                                ),
                                SizedBox(width: shortHeader ? 16 : 24),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        playlist.name,
                                        style: shortHeader
                                            ? Theme.of(context)
                                                  .textTheme
                                                  .headlineSmall
                                            : Theme.of(context)
                                                  .textTheme
                                                  .headlineMedium,
                                      ),
                                      const SizedBox(height: 6),
                                      Text(meta),
                                      if (filterPills != null) ...<Widget>[
                                        const SizedBox(height: 8),
                                        filterPills,
                                      ],
                                      SizedBox(height: shortHeader ? 8 : 16),
                                      _playlistActions(
                                        playlist,
                                        visibleSongs,
                                        compact: false,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : CompactCollectionHeader(
                          cover: _headerCover(playlist, songs, 132),
                          title: playlist.name,
                          meta: meta,
                          below: filterPills,
                          actions: _playlistActions(
                            playlist,
                            visibleSongs,
                            compact: false,
                            quiet: true,
                          ),
                        );
                },
              ),
            ),
            // Desktop filters by typing; touch gets the field (kept while a
            // query is set so it can always be cleared).
            if (!desktopMode && (songs.isNotEmpty || search.text.isNotEmpty))
              SliverToBoxAdapter(
                child: ListFilterField(
                  controller: search,
                  hint: l10n.playlistDetailFilterHint,
                  onChanged: onSearchChanged,
                  onClear: _clearFilter,
                ),
              ),
            if (visibleSongs.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: desktopMode ? desktopTrackPadding : EdgeInsets.zero,
                  child: AdaptiveTrackHeader(
                    // Editable desktop rows end in a 48 px reorder handle.
                    handleExtent: desktopMode && _canEdit && !plainList
                        ? 48
                        : 0,
                    actionExtent: desktopMode
                        ? null
                        : (plainList ||
                                  !_canEdit ||
                                  adaptiveContext.isPhoneFormFactor
                              ? 96
                              : 144),
                  ),
                ),
              ),
            if (visibleSongs.isEmpty)
              SliverPadding(
                padding: desktopMode ? desktopTrackPadding : EdgeInsets.zero,
                sliver: SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: dockInset),
                    child: isLoading
                        // The album page's outline; a shrink-wrapped shimmer list
                        // cannot sit in this sliver (intrinsic-height assert).
                        ? Semantics(
                            label: AppLocalizations.of(context)!.commonLoading,
                            liveRegion: true,
                            child: const ExcludeSemantics(
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: NavisSpace.md,
                                ),
                                child: DetailTrackListOutline(),
                              ),
                            ),
                          )
                        : filtering && songs.isNotEmpty
                        ? FilterNoResults(
                            query: _filterQuery,
                            onClear: _clearFilter,
                          )
                        : songs.isNotEmpty && (_likedOnly || _downloadedOnly)
                        ? LikedDownloadedEmptyState(
                            inPlaylist: true,
                            likedOnly: _likedOnly,
                            downloadedOnly: _downloadedOnly,
                            onShowAll: () => setState(() {
                              _likedOnly = false;
                              _downloadedOnly = false;
                            }),
                          )
                        : EmptyState(
                            title: l10n.playlistDetailEmptyTitle,
                            subtitle: l10n.playlistDetailEmptySubtitle,
                            icon: Icons.music_note_outlined,
                          ),
                  ),
                ),
              )
            else if (plainList)
              SliverPadding(
                padding: desktopMode ? desktopTrackPadding : EdgeInsets.zero,
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final entry = visibleEntries[index];
                    final song = entry.song;
                    return Material(
                      type: MaterialType.transparency,
                      child: Builder(
                        builder: (rowContext) => TrackListTile(
                          song: song,
                          actionExtent: desktopMode ? null : 96,
                          onTap: () => playTableSongInCollection(
                            ref,
                            visibleSongs,
                            index,
                            expandMatchFlows: true,
                          ),
                          onLongPress: () => _showSongActions(
                            song,
                            entry.playlistIndex,
                            anchorContext: rowContext,
                          ),
                          onSecondaryTapDown: (details) => _showSongActions(
                            song,
                            entry.playlistIndex,
                            anchor: details.globalPosition,
                          ),
                          downloadStatus: desktopMode
                              ? null
                              : SongDownloadStatusGlyph(songId: song.id),
                          trailing: desktopMode
                              ? DesktopSongActions(
                                  song: song,
                                  keyPrefix: 'playlist-song',
                                  onMore: (anchor, anchorContext) =>
                                      _showSongActions(
                                        song,
                                        entry.playlistIndex,
                                        anchor: anchor,
                                        anchorContext: anchorContext,
                                      ),
                                )
                              : _songActionsButton(song, entry.playlistIndex),
                        ),
                      ),
                    );
                  }, childCount: visibleEntries.length),
                ),
              )
            else
              SliverPadding(
                padding: desktopMode ? desktopTrackPadding : EdgeInsets.zero,
                sliver: SliverReorderableList(
                  onReorderStart: (_) =>
                      NavisHaptics.dragStart(HapticCategory.listsAndMenus),
                  onReorderEnd: (_) =>
                      NavisHaptics.dragEnd(HapticCategory.listsAndMenus),
                  onReorderItem: (oldIndex, newIndex) => unawaited(
                    _reorderTrack(playlist, songs, oldIndex, newIndex),
                  ),
                  itemCount: songs.length,
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    return Material(
                      key: ValueKey(
                        '${widget.playlistId}-${song.id}-${rowOccurrences[index]}',
                      ),
                      type: MaterialType.transparency,
                      child: Builder(
                        builder: (rowContext) {
                          final leadingHandle =
                              _canEdit && adaptiveContext.isPhoneFormFactor;
                          final tile = TrackListTile(
                            song: song,
                            actionExtent: desktopMode
                                ? null
                                : (_canEdit && !leadingHandle ? 144 : 96),
                            onTap: () => playTableSongInCollection(
                              ref,
                              songs,
                              index,
                              expandMatchFlows: true,
                            ),
                            onLongPress: () => _showSongActions(
                              song,
                              index,
                              anchorContext: rowContext,
                            ),
                            onSecondaryTapDown: (details) => _showSongActions(
                              song,
                              index,
                              anchor: details.globalPosition,
                            ),
                            downloadStatus: desktopMode
                                ? null
                                : SongDownloadStatusGlyph(songId: song.id),
                            trailing: desktopMode
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      DesktopSongActions(
                                        song: song,
                                        keyPrefix: 'playlist-song',
                                        onMore: (anchor, anchorContext) =>
                                            _showSongActions(
                                              song,
                                              index,
                                              anchor: anchor,
                                              anchorContext: anchorContext,
                                            ),
                                      ),
                                      if (_canEdit) _reorderHandle(index),
                                    ],
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      _songActionsButton(song, index),
                                      if (_canEdit && !leadingHandle)
                                        _reorderHandle(index),
                                    ],
                                  ),
                          );
                          return leadingHandle
                              ? Row(
                                  children: <Widget>[
                                    _reorderHandle(index),
                                    Expanded(child: tile),
                                  ],
                                )
                              : tile;
                        },
                      ),
                    );
                  },
                ),
              ),
            const SliverPadding(padding: EdgeInsets.only(bottom: 80)),
            if (visibleSongs.isNotEmpty)
              SliverToBoxAdapter(child: SizedBox(height: dockInset)),
          ],
        ),
      ),
    );
  }

  Widget _playlistActions(
    PlaylistsTableData playlist,
    List<SongsTableData> visibleSongs, {
    required bool compact,
    bool quiet = false,
  }) {
    final hasSongs = visibleSongs.isNotEmpty;
    return EntityActionBar(
      compact: compact,
      quiet: quiet,
      onPlay: hasSongs
          ? () => _queuePlaylist(visibleSongs, shuffle: false)
          : null,
      onShuffle: hasSongs
          ? () => _queuePlaylist(visibleSongs, shuffle: true)
          : null,
      secondary: <Widget>[
        EntitySecondaryAction(
          compact: compact,
          quiet: quiet,
          icon: const Icon(Icons.download_outlined),
          label: AppLocalizations.of(context)!.downloadAction,
          onPressed: hasSongs
              ? () => unawaited(_downloadPlaylist(playlist, visibleSongs))
              : null,
        ),
      ],
    );
  }

  void _queuePlaylist(List<SongsTableData> songs, {required bool shuffle}) {
    if (songs.isEmpty) return;

    final songsToQueue = List<SongsTableData>.of(songs);
    if (shuffle) songsToQueue.shuffle(Random());
    ref
        .read(queueProvider.notifier)
        .fireAndForget(
          () => ref
              .read(queueProvider.notifier)
              .replaceWithTableData(
                songsToQueue,
                originalOrder: shuffle
                    ? songs.map((song) => song.id).toList()
                    : null,
              ),
          label: 'replace',
        );
  }

  void _playNow(List<SongsTableData> songs, int index) {
    ref
        .read(queueProvider.notifier)
        .fireAndForget(
          () => ref
              .read(queueProvider.notifier)
              .replaceWithTableData(songs, startIndex: index, autoPlay: true),
          label: 'playNow',
        );
  }

  /// How many rows with [song]'s id precede [songIndex] in the shown list
  /// the row was built from, and how many it holds in all. Read when a menu
  /// opens and captured, so removal names the chosen occurrence even if the
  /// list changes before the tap (and refuses if it did).
  ({int occurrence, int copies}) _occurrenceAt(
    SongsTableData song,
    int songIndex,
  ) {
    final songs = _shownSongs();
    return (
      occurrence: songs.take(songIndex).where((s) => s.id == song.id).length,
      copies: songs.where((s) => s.id == song.id).length,
    );
  }

  Future<void> _removeTrack(
    String songId,
    ({int occurrence, int copies}) at,
    // The move pending when the menu opened; [_lastMove] may be gone by now.
    Future<bool>? after, {
    bool dropUnavailable = false,
  }) async {
    final playlist = _editable;
    if (playlist == null) return;
    final l10n = AppLocalizations.of(context)!;
    final notices = AppNoticeScope.maybeOf(context);
    final actions = ref.read(playlistActionsProvider);
    try {
      // [at] counts copies in the order that move makes.
      if (!(await after ?? true)) throw const PlaylistChangedException();
      await actions.removeAt(
        playlist,
        songId: songId,
        occurrence: at.occurrence,
        copies: at.copies,
        dropUnavailable: dropUnavailable,
      );
    } on PlaylistUnavailableSongsException catch (error) {
      if (!mounted) {
        notices?.show(
          message: l10n.playlistDetailTrackRemoveFailed,
          level: AppNoticeLevel.error,
        );
        return;
      }
      if (!await confirmRemoveUnavailableSongs(context, error.count) ||
          !mounted) {
        return;
      }
      await _removeTrack(songId, at, after, dropUnavailable: true);
    } on Object {
      // The page may be gone: a long list takes many requests.
      notices?.show(
        message: l10n.playlistDetailTrackRemoveFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  /// Moves a track of [songs], the list shown before the drop. The page keeps
  /// the new order while [PlaylistActions] sends it: the stored rows change
  /// only once the server has answered. A refused or cancelled move puts the
  /// rows back.
  Future<void> _reorderTrack(
    PlaylistsTableData playlist,
    List<SongsTableData> songs,
    int oldIndex,
    int newIndex,
  ) async {
    final shown = songs.map((song) => song.id).toList(growable: false);
    final moved = shown.toList()
      ..removeAt(oldIndex)
      ..insert(newIndex, shown[oldIndex]);
    // Before any await: the reorderable list needs the new order at the drop.
    setState(() {
      _pendingOrder = moved;
      _movesRunning++;
    });
    final sent = await (_lastMove = _sendMove(
      playlist,
      shown,
      oldIndex,
      newIndex,
      after: _lastMove,
    ));
    if (!mounted) return;
    setState(() {
      if (--_movesRunning > 0) return;
      _lastMove = null;
      final stored =
          ref.read(playlistSongsProvider(widget.playlistId)).asData?.value ??
          const <SongsTableData>[];
      final ids = [for (final song in stored) song.id];
      // Else the stored rows still hold the old order: wait for the next ones.
      if (!sent ||
          listEquals(ids, _pendingOrder) ||
          identical(_inPendingOrder(stored), stored)) {
        _pendingOrder = null;
      }
    });
  }

  /// Sends one move once [after] has arrived; false when it failed, the user
  /// cancelled it, or [after] did not arrive (which has told the user).
  Future<bool> _sendMove(
    PlaylistsTableData playlist,
    List<String> currentIds,
    int oldIndex,
    int newIndex, {
    Future<bool>? after,
    bool dropUnavailable = false,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final notices = AppNoticeScope.maybeOf(context);
    // Read now: the page may be gone when it is this move's turn.
    final actions = ref.read(playlistActionsProvider);
    if (after != null && !await after) return false;
    try {
      await actions.reorder(
        playlist,
        currentIds,
        oldIndex,
        newIndex,
        dropUnavailable: dropUnavailable,
      );
      return true;
    } on PlaylistUnavailableSongsException catch (error) {
      if (!mounted) {
        notices?.show(
          message: l10n.playlistDetailReorderFailed,
          level: AppNoticeLevel.error,
        );
        return false;
      }
      if (!await confirmRemoveUnavailableSongs(context, error.count) ||
          !mounted) {
        return false;
      }
      return await _sendMove(
        playlist,
        currentIds,
        oldIndex,
        newIndex,
        dropUnavailable: true,
      );
    } on Object {
      notices?.show(
        message: l10n.playlistDetailReorderFailed,
        level: AppNoticeLevel.error,
      );
      return false;
    }
  }

  Widget _reorderHandle(int index) => ReorderableDragStartListener(
    index: index,
    child: MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Tooltip(
        message: AppLocalizations.of(context)!.commonReorder,
        child: const SizedBox(
          width: 48,
          height: 48,
          child: Icon(Icons.drag_handle),
        ),
      ),
    ),
  );

  Widget _songActionsButton(SongsTableData song, int songIndex) {
    final l10n = AppLocalizations.of(context)!;
    final buttonKey = GlobalKey();
    return Builder(
      builder: (buttonContext) => IconButton(
        key: buttonKey,
        icon: const Icon(Icons.more_vert),
        tooltip: l10n.nowPlayingMore,
        onPressed: () => _showSongActions(
          song,
          songIndex,
          anchor: _menuAnchorFor(buttonKey.currentContext),
          anchorContext: buttonContext,
        ),
      ),
    );
  }

  Offset? _menuAnchorFor(BuildContext? anchorContext) {
    if (!isDesktopRuntime) return null;
    if (anchorContext == null) return null;
    final renderObject = anchorContext.findRenderObject();
    if (renderObject is! RenderBox) return null;
    return renderObject.localToGlobal(renderObject.size.center(Offset.zero));
  }

  void _showSongActions(
    SongsTableData song,
    int songIndex, {
    Offset? anchor,
    BuildContext? anchorContext,
  }) {
    if (anchor != null && secondaryClickMenusEnabled(context)) {
      unawaited(_showDesktopSongActions(song, songIndex, anchor: anchor));
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final at = _occurrenceAt(song, songIndex);
    final after = _lastMove;
    showNavisModalSheet<void>(
      context: context,
      anchorContext: anchorContext,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SongSheetHeader(
                  title: song.title,
                  artist: song.artistName,
                  album: song.albumName,
                  coverArtId: song.coverArt,
                  coverArtRevision: song.coverArtRevision ?? 0,
                  isExternal: song.isExternal,
                ),
                ListTile(
                  leading: const Icon(Icons.play_arrow_outlined),
                  title: Text(l10n.librarySongMenuPlayNow),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _playSongFromMenu(song, at);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.queue_music_outlined),
                  title: Text(l10n.librarySongMenuAddToQueue),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    ref
                        .read(queueProvider.notifier)
                        .fireAndForget(
                          () => ref.read(queueProvider.notifier).add(song.id),
                          label: 'addToQueue',
                        );
                    // Optimistic success feedback.
                    showAppNotice(
                      context,
                      category: AppNoticeCategory.addedToQueue,
                      message: l10n.librarySongAddedToQueue(song.title),
                      level: AppNoticeLevel.success,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.playlist_add_outlined),
                  title: Text(l10n.librarySongMenuPlayNext),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    ref
                        .read(queueProvider.notifier)
                        .fireAndForget(
                          () => ref
                              .read(queueProvider.notifier)
                              .playNext(song.id),
                          label: 'playNext',
                        );
                    // Optimistic success feedback.
                    showAppNotice(
                      context,
                      category: AppNoticeCategory.addedToQueue,
                      message: l10n.librarySongPlayNextQueued(song.title),
                      level: AppNoticeLevel.success,
                    );
                  },
                ),
                const Divider(height: 1),
                if (song.artistId != null && song.artistId!.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: Text(l10n.librarySongMenuOpenArtist),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      NavService.openArtistDetail(
                        context,
                        ref,
                        song.artistId!,
                        name: song.artistName,
                      );
                    },
                  ),
                if (song.albumId != null && song.albumId!.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.album_outlined),
                    title: Text(l10n.nowPlayingGoToAlbum),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      NavService.openAlbumDetail(
                        context,
                        ref,
                        song.albumId!,
                        name: song.albumName,
                        artistName: song.artistName,
                      );
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.playlist_add),
                  title: Text(l10n.librarySongMenuAddToPlaylist),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(showAddToPlaylistSheet(context, ref, [song.id]));
                  },
                ),
                Consumer(
                  builder: (_, menuRef, _) {
                    final downloadState = menuRef.watch(
                      songDownloadStateProvider(song.id),
                    );
                    final isDownloaded =
                        downloadState.status == SongDownloadStatus.downloaded;
                    if (isDownloaded) {
                      return ListTile(
                        leading: Icon(
                          Icons.delete_outline,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        title: Text(
                          l10n.deleteDownloadAction,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(_deleteDownload(song));
                        },
                      );
                    }
                    return ListTile(
                      leading: const Icon(Icons.download_outlined),
                      title: Text(l10n.downloadAction),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(_downloadSong(song));
                      },
                    );
                  },
                ),
                if (_canEdit) ...<Widget>[
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      Icons.remove_circle_outline,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    title: Text(
                      l10n.playlistDetailRemoveTrack,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      unawaited(_removeTrack(song.id, at, after));
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showDesktopSongActions(
    SongsTableData song,
    int songIndex, {
    required Offset anchor,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final at = _occurrenceAt(song, songIndex);
    final after = _lastMove;
    final downloadState = ref.read(songDownloadStateProvider(song.id));
    final isDownloaded = downloadState.status == SongDownloadStatus.downloaded;
    final colors = Theme.of(context).colorScheme;
    final action = await showDesktopContextMenu<_PlaylistSongContextAction>(
      context: context,
      anchor: anchor,
      items: <PopupMenuEntry<_PlaylistSongContextAction>>[
        PopupMenuItem<_PlaylistSongContextAction>(
          value: _PlaylistSongContextAction.playNow,
          child: Text(l10n.librarySongMenuPlayNow),
        ),
        PopupMenuItem<_PlaylistSongContextAction>(
          value: _PlaylistSongContextAction.addToQueue,
          child: Text(l10n.librarySongMenuAddToQueue),
        ),
        PopupMenuItem<_PlaylistSongContextAction>(
          value: _PlaylistSongContextAction.playNext,
          child: Text(l10n.librarySongMenuPlayNext),
        ),
        const PopupMenuDivider(),
        if (song.artistId != null && song.artistId!.isNotEmpty)
          PopupMenuItem<_PlaylistSongContextAction>(
            value: _PlaylistSongContextAction.openArtist,
            child: Text(l10n.librarySongMenuOpenArtist),
          ),
        if (song.albumId != null && song.albumId!.isNotEmpty)
          PopupMenuItem<_PlaylistSongContextAction>(
            value: _PlaylistSongContextAction.openAlbum,
            child: Text(l10n.nowPlayingGoToAlbum),
          ),
        PopupMenuItem<_PlaylistSongContextAction>(
          value: _PlaylistSongContextAction.addToPlaylist,
          child: Text(l10n.librarySongMenuAddToPlaylist),
        ),
        PopupMenuItem<_PlaylistSongContextAction>(
          value: isDownloaded
              ? _PlaylistSongContextAction.deleteDownload
              : _PlaylistSongContextAction.download,
          textStyle: isDownloaded ? TextStyle(color: colors.error) : null,
          child: Text(
            isDownloaded ? l10n.deleteDownloadAction : l10n.downloadAction,
          ),
        ),
        if (_canEdit) ...<PopupMenuEntry<_PlaylistSongContextAction>>[
          const PopupMenuDivider(),
          PopupMenuItem<_PlaylistSongContextAction>(
            value: _PlaylistSongContextAction.removeFromPlaylist,
            textStyle: TextStyle(color: colors.error),
            child: Text(l10n.playlistDetailRemoveTrack),
          ),
        ],
      ],
    );
    if (!mounted || action == null) return;

    switch (action) {
      case _PlaylistSongContextAction.playNow:
        _playSongFromMenu(song, at);
        return;
      case _PlaylistSongContextAction.addToQueue:
        ref
            .read(queueProvider.notifier)
            .fireAndForget(
              () => ref.read(queueProvider.notifier).add(song.id),
              label: 'addToQueue',
            );
        showAppNotice(
          context,
          category: AppNoticeCategory.addedToQueue,
          message: l10n.librarySongAddedToQueue(song.title),
          level: AppNoticeLevel.success,
        );
        return;
      case _PlaylistSongContextAction.playNext:
        ref
            .read(queueProvider.notifier)
            .fireAndForget(
              () => ref.read(queueProvider.notifier).playNext(song.id),
              label: 'playNext',
            );
        showAppNotice(
          context,
          category: AppNoticeCategory.addedToQueue,
          message: l10n.librarySongPlayNextQueued(song.title),
          level: AppNoticeLevel.success,
        );
        return;
      case _PlaylistSongContextAction.openArtist:
        if (song.artistId != null && song.artistId!.isNotEmpty) {
          NavService.openArtistDetail(
            context,
            ref,
            song.artistId!,
            name: song.artistName,
          );
        }
        return;
      case _PlaylistSongContextAction.openAlbum:
        if (song.albumId != null && song.albumId!.isNotEmpty) {
          NavService.openAlbumDetail(
            context,
            ref,
            song.albumId!,
            name: song.albumName,
            artistName: song.artistName,
          );
        }
        return;
      case _PlaylistSongContextAction.addToPlaylist:
        unawaited(showAddToPlaylistSheet(context, ref, [song.id]));
        return;
      case _PlaylistSongContextAction.download:
        unawaited(_downloadSong(song));
        return;
      case _PlaylistSongContextAction.deleteDownload:
        unawaited(_deleteDownload(song));
        return;
      case _PlaylistSongContextAction.removeFromPlaylist:
        unawaited(_removeTrack(song.id, at, after));
        return;
    }
  }

  /// Plays the list from the chosen row, found again by song and occurrence
  /// [at]: the rows may have changed while the menu was open. A song that is
  /// no longer shown plays alone.
  void _playSongFromMenu(
    SongsTableData song,
    ({int occurrence, int copies}) at,
  ) {
    final downloadedSongIds = _downloadedOnly
        ? ref.read(downloadedSongIdsProvider).asData?.value ?? const <String>{}
        : const <String>{};
    final songs = _shownSongs();
    final copies = [
      for (final (index, row) in songs.indexed)
        if (row.id == song.id) index,
    ];
    final playable = _visibleEntries(songs, downloadedSongIds);
    final index = copies.isEmpty
        ? -1
        : playable.indexWhere(
            (entry) =>
                entry.playlistIndex ==
                copies[min(at.occurrence, copies.length - 1)],
          );
    if (index < 0) {
      _playNow([song], 0);
    } else {
      _playNow([for (final entry in playable) entry.song], index);
    }
  }

  Future<void> _downloadPlaylist(
    PlaylistsTableData playlist,
    List<SongsTableData> songs,
  ) async {
    final choice = await requestDownloadQuality(context, ref);
    if (choice == null || !mounted) return;

    final service = ref.read(downloadServiceProvider);
    final songIds = songs.map((s) => s.id).toList(growable: false);
    final count = await service.enqueuePlaylist(
      playlist.id,
      songIds,
      quality: choice.quality,
      format: choice.format,
    );
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    showAppNotice(
      context,
      category: AppNoticeCategory.downloadQueued,
      message: downloadQueuedNotice(
        l10n,
        l10n.downloadPlaylistQueued(count),
        choice,
      ),
      level: AppNoticeLevel.success,
    );
  }

  Future<void> _deleteDownload(SongsTableData song) =>
      confirmAndDeleteDownload(context, ref, song.id);

  Future<void> _downloadSong(SongsTableData song) =>
      downloadSongWithQualityPrompt(context, ref, song.id, confirm: false);
}
