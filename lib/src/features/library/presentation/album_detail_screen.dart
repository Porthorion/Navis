import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/song_sheet_header.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:flutter/services.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/common_widgets/album_download_badge.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/common_widgets/artist_context_menu.dart';
import 'package:navis/src/common_widgets/cover_art_viewer.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
import 'package:navis/src/common_widgets/genre_chips.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/common_widgets/type_to_filter.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/common_widgets/hero_cover_art.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/star_button.dart';
import 'package:navis/src/common_widgets/track_list_tile.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/library/domain/set_rating.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/toggle_song_star.dart';
import 'package:navis/src/features/library/presentation/detail_load_states.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/features/player/presentation/play_song_in_collection.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/presentation/add_to_playlist_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/api/models/album_info.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/common_widgets/entity_meta_line.dart';
import 'package:navis/src/utils/external_url.dart';
import 'package:navis/src/utils/html_entities.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// An album's page. An album the library does not hold yet, or a remote
/// (`ext-…`) album without tracks, is fetched from the server first: the page
/// shows "Loading Remote Album…" until it has the album's title and tracks.
/// When the server cannot provide it, the page offers Retry and a search for
/// [nameHint] (with [artistNameHint]).
class AlbumDetailScreen extends ConsumerStatefulWidget {
  const new({
    required this.albumId,
    this.likedOnly = false,
    this.nameHint,
    this.artistNameHint,
    super.key,
  });

  final String albumId;
  final bool likedOnly;

  /// The caller's title and artist for the album, shown and searched for
  /// until the library holds the album.
  final String? nameHint;
  final String? artistNameHint;

  @override
  ConsumerState<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends ConsumerState<AlbumDetailScreen>
    with TypeToFilter<AlbumDetailScreen>, DebouncedSearch<AlbumDetailScreen> {
  /// The active text filter: the typed query on desktop, else the touch field.
  String get _filterQuery => activeFilterQuery(query);

  void _clearFilter() {
    clearSearch();
    clearTypeFilter();
  }

  /// Phone and compact-wide: the field is hidden until the search icon opens
  /// it, so it costs no height unless used.
  bool _searching = false;

  void _openSearch() {
    setState(() => _searching = true);
    // Phone: collapse the hero so the matches show under the field.
    final collapsed = _heroExtent - kToolbarHeight;
    if (_scrollController.hasClients && _scrollController.offset < collapsed) {
      unawaited(
        _scrollController.animateTo(
          collapsed,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  void _closeSearch() {
    _clearFilter();
    setState(() => _searching = false);
  }

  Widget _searchField(AppLocalizations l10n) => ListFilterField(
    controller: search,
    hint: l10n.albumDetailFilterHint,
    onChanged: onSearchChanged,
    onClear: _clearFilter,
    dense: true,
    autofocus: true,
  );

  /// The like just tapped, shown until the album row reports it (or the write
  /// fails); afterwards the row alone decides, so a later unlike from sync
  /// clears the heart.
  bool? _pendingStarred;
  bool _isStarring = false;
  bool _isUpdatingRating = false;
  bool _isRefreshingAlbum = false;

  /// The page's request for the album, which only matters while the page has
  /// nothing to show (see [_showsAlbum]).
  DetailHydrationPhase _hydration = DetailHydrationPhase.running;

  /// The current request; an older one's answer or timeout is ignored.
  int _hydrationGeneration = 0;
  Timer? _hydrationTimeout;
  late bool _showLikedOnly = widget.likedOnly;
  bool _showDownloadedOnly = false;

  /// The About card's disclosure; lives here so it survives a layout change.
  bool _aboutExpanded = false;

  // Tracks the current visible (filtered) song list so _playNow can queue
  // the full album when the "queue full album on track tap" setting is on.
  List<SongsTableData> _currentFilteredSongs = const [];

  // Scroll-driven animation for the mobile header.
  final ScrollController _scrollController = ScrollController();
  double _headerProgress = 0; // 0 = art fully visible, 1 = fully collapsed
  double _heroExtent = 0;

  @override
  void initState() {
    super.initState();
    unawaited(
      _hydrate(
        ref
            .read(librarySyncControllerProvider.notifier)
            .hydrateOpenedAlbum(widget.albumId),
      ),
    );
    _scrollController.addListener(_onScroll);
  }

  /// Waits for [request] and records what it left in the library: settled
  /// once the album is stored (a remote album with at least one track),
  /// failed otherwise, including when the request or the library read
  /// throws, or when it has not answered within [kDetailHydrationTimeout]
  /// (a late answer still fills the page). Returns whether the server did
  /// not answer.
  Future<bool> _hydrate(Future<LibrarySyncState?> request) async {
    final generation = ++_hydrationGeneration;
    _hydrationTimeout?.cancel();
    _hydrationTimeout = Timer(kDetailHydrationTimeout, () {
      if (mounted &&
          generation == _hydrationGeneration &&
          _hydration == DetailHydrationPhase.running) {
        setState(() {
          _hydration = DetailHydrationPhase.failed;
          // Retry must work again even while the request keeps running.
          _isRefreshingAlbum = false;
        });
      }
    });
    var requestFailed = false;
    var phase = DetailHydrationPhase.failed;
    try {
      final result = await request;
      requestFailed = detailHydrationFailed(result);
      if (!mounted) return requestFailed;
      final dao = ref.read(navisDatabaseProvider).libraryDao;
      final stored = await dao.getAlbumById(widget.albumId);
      final storedSongs = stored == null
          ? 0
          : await dao.countSongsByAlbum(widget.albumId);
      if (stored != null && (!_isRemote(stored) || storedSongs > 0)) {
        phase = DetailHydrationPhase.settled;
      }
      // The page's album stream must not miss rows the request stored.
      final albumStream = albumProvider(widget.albumId);
      final shown = mounted ? ref.read(albumStream).value : null;
      if (mounted &&
          stored != null &&
          (shown == null || shown.songs.length < storedSongs)) {
        ref.invalidate(albumStream);
      }
    } on Object {
      requestFailed = true;
    }
    if (generation == _hydrationGeneration) _hydrationTimeout?.cancel();
    if (mounted && generation == _hydrationGeneration) {
      setState(() => _hydration = phase);
    }
    return requestFailed;
  }

  /// An `ext-…` id is remote whatever its row says.
  bool _isRemote(AlbumsTableData? album) =>
      (album?.isExternal ?? false) ||
      isExternalCatalogSource(id: widget.albumId);

  /// Whether the page has enough to show the album: a stored library album,
  /// or a remote album with at least one track. A remote album without one
  /// cannot play, so it never shows as an empty album: it loads, then offers
  /// Retry and a search.
  bool _showsAlbum(AlbumWithSongs? data) {
    if (data == null) return false;
    return !_isRemote(data.album) || data.songs.isNotEmpty;
  }

  /// "Loading Remote Album…" while the album is fetched, or Retry and a
  /// search when the server could not provide it or the library could not
  /// be read ([libraryFailed]).
  Widget _buildPendingBody(
    BuildContext context,
    AlbumsTableData? album, {
    bool libraryFailed = false,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final isRemote = _isRemote(album);
    final name = album?.name ?? _nonBlank(widget.nameHint);
    final artistName = album?.artistName ?? _nonBlank(widget.artistNameHint);
    final artwork = CoverArtImage(
      coverArtId: album?.coverArt,
      revision: album?.coverArtRevision ?? 0,
      width: kDetailStateArtworkExtent,
      height: kDetailStateArtworkExtent,
      shape: ArtworkShapeRole.cover,
      placeholderIcon: Icons.album_outlined,
      isExternalSource: isRemote,
      remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
    );
    final Widget body;
    if (libraryFailed || _hydration == DetailHydrationPhase.failed) {
      body = DetailLoadFailedView(
        title: l10n.albumDetailLoadFailedTitle,
        artwork: artwork,
        name: name,
        isRemote: isRemote,
        onRetry: () => unawaited(_refreshAlbum()),
        onSearch: name == null
            ? null
            : () => NavService.openSearch(
                context,
                ref,
                <String>[name, ?artistName].join(' '),
                filter: SearchResultType.albums,
              ),
      );
    } else {
      body = DetailLoadingView(
        status: isRemote
            ? l10n.albumDetailLoadingRemote
            : l10n.albumDetailLoadingServer,
        artwork: artwork,
        name: name,
        isRemote: isRemote,
        content: const DetailTrackListOutline(),
      );
    }
    if (!resolveAdaptiveContextFor(context).useDesktopShell) return body;
    return DesktopFrame(
      layoutClass: resolveDesktopLayoutClass(MediaQuery.sizeOf(context).width),
      child: body,
    );
  }

  @override
  void dispose() {
    _hydrationTimeout?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final maxScroll = max(1, _heroExtent - kToolbarHeight);
    final newProgress = (_scrollController.offset / maxScroll).clamp(0.0, 1.0);
    if ((newProgress - _headerProgress).abs() > 0.001) {
      setState(() => _headerProgress = newProgress);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Layout follows this page's own pane width, scaled like
    // ContentLayout.trackMode so the header row and track rows switch together.
    final textScale = max(1, MediaQuery.textScalerOf(context).scale(14) / 14);
    // The page is one stable widget; only a threshold crossing (720, 960)
    // rebuilds it, so height-only changes (keyboard) leave it alone.
    final page = Builder(
      builder: (context) => _buildPage(context, _PaneWidthScope.of(context)),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth / textScale;
        return _PaneWidthScope(
          floor: width >= 960
              ? 960
              : width >= 800
              ? 800
              : ContentLayout.wideDetail(width)
              ? 720
              : 0,
          child: page,
        );
      },
    );
  }

  /// [paneWidth] is the scaled pane width floored to its layout threshold.
  Widget _buildPage(BuildContext context, double paneWidth) {
    final l10n = AppLocalizations.of(context)!;
    final album = ref.watch(albumProvider(widget.albumId));
    final downloadedSongIds = _showDownloadedOnly
        ? ref.watch(downloadedSongIdsProvider).asData?.value ?? const <String>{}
        : const <String>{};
    final coverShape = ref.watch(coverArtShapeProvider);
    final coverRadius = artworkBorderRadius(
      coverShape,
      extent: double.infinity,
    );
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final desktopMode = adaptiveContext.useDesktopShell;
    final compactWideMode = adaptiveContext.useCompactWideLandscape;
    final showsAlbum = _showsAlbum(album.value);
    // Same rule as the playlist page's field. Hoisted so the header-row app bar
    // and the hero share one search affordance.
    final showSearch =
        !desktopMode &&
        ((album.value?.songs.isNotEmpty ?? false) || _filterQuery.isNotEmpty);
    final searchTooltip = MaterialLocalizations.of(context).searchFieldLabel;
    final windowSize = MediaQuery.sizeOf(context);
    final narrowPhone =
        adaptiveContext.isPhoneFormFactor &&
        (MediaQuery.orientationOf(context) == Orientation.portrait ||
            // Split screen: wider than tall, yet the expanded stars need 474 px.
            windowSize.width < 480);
    // Layout (pane width): the cover-left header row. Platform (desktopMode):
    // DesktopFrame, height bands, row actions.
    final headerRow =
        desktopMode ||
        (!compactWideMode &&
            !adaptiveContext.isPhoneFormFactor &&
            ContentLayout.wideDetail(paneWidth));
    // Landscape wide panes: a fixed info column beside scrolling songs. The
    // header row keeps the cover-left header in portrait and narrow panes.
    final split =
        headerRow &&
        windowSize.height < windowSize.width * 0.95 &&
        paneWidth >= 800;
    // With the header row the Songs toolbar owns search, filters and refresh.
    final toolbarOwnsActions = showsAlbum && headerRow;
    final searchingBar = showsAlbum && !desktopMode && _searching && !headerRow;

    return Scaffold(
      // AppBar is only shown with the header row or until the album can show.
      // The mobile data state uses a custom SliverAppBar with overlay nav buttons.
      appBar: (toolbarOwnsActions && desktopMode)
          ? null
          : (headerRow || !showsAlbum)
          ? AppBar(
              // The page always offers a way back, even when it was opened
              // without history while the album loads.
              leading: searchingBar
                  ? IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      onPressed: _closeSearch,
                      icon: const Icon(Icons.close),
                    )
                  : showsAlbum && desktopMode
                  ? null
                  : BackButton(
                      onPressed: () =>
                          NavService.back(context, fallback: AppRoutes.library),
                    ),
              // Once loaded, the header's large album title names the page.
              title: searchingBar
                  ? _searchField(l10n)
                  : showsAlbum
                  ? null
                  : Text(
                      album.value?.album.name ??
                          _nonBlank(widget.nameHint) ??
                          l10n.albumDetailTitle,
                    ),
              actions: toolbarOwnsActions
                  ? const <Widget>[]
                  : <Widget>[
                      const OfflineGlyph(),
                      if (showsAlbum && showSearch && !_searching)
                        IconButton(
                          tooltip: searchTooltip,
                          onPressed: _openSearch,
                          icon: const Icon(Icons.search),
                        ),
                      if (!searchingBar) _refreshAction(l10n),
                    ],
            )
          : null,
      body: typeFilterFrame(
        Stack(
          children: <Widget>[
            album.when(
              data: (data) {
                if (data == null || !showsAlbum) {
                  return _buildPendingBody(context, data?.album);
                }
                final details = data.album;
                final songs = data.songs;
                final textFilter = normalizeSearchText(_filterQuery);
                final filteredSongs = songs
                    .where((song) {
                      if (textFilter.isNotEmpty &&
                          !searchTextMatches(textFilter, [
                            song.title,
                            ...songArtistSearchFields(
                              song.artists,
                              song.artistName,
                            ),
                          ])) {
                        return false;
                      }
                      if (_showLikedOnly && song.starred == null) {
                        return false;
                      }
                      if (_showDownloadedOnly &&
                          !downloadedSongIds.contains(song.id)) {
                        return false;
                      }
                      return true;
                    })
                    .toList(growable: false);
                _currentFilteredSongs = filteredSongs;
                final storedStarred = details.starred != null;
                if (_pendingStarred == storedStarred) _pendingStarred = null;
                final isStarred = _pendingStarred ?? storedStarred;
                final albumInfoAsync = ref.watch(
                  albumInfoProvider(widget.albumId),
                );
                final albumRating =
                    ref
                        .watch(albumRatingProvider(widget.albumId))
                        .asData
                        ?.value ??
                    details.userRating;
                // Only the viewer zoom flies from this cover; no tile shares
                // the tag.
                final coverArtHeroTag = buildCoverArtHeroTag(
                  coverArtId: details.coverArt,
                  context: 'album_detail',
                  entityId: widget.albumId,
                );
                // ── Build render items with disc headers for multi-disc ──
                final renderItems = _buildRenderItems(filteredSongs, songs);
                final tracksSliver = renderItems.isEmpty
                    ? SliverFillRemaining(
                        hasScrollBody: false,
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: MediaQuery.paddingOf(context).bottom,
                          ),
                          child: textFilter.isNotEmpty
                              ? FilterNoResults(
                                  query: _filterQuery,
                                  onClear: _clearFilter,
                                )
                              : _showDownloadedOnly || _showLikedOnly
                              ? LikedDownloadedEmptyState(
                                  likedOnly: _showLikedOnly,
                                  downloadedOnly: _showDownloadedOnly,
                                  onShowAll: () => setState(() {
                                    _showLikedOnly = false;
                                    _showDownloadedOnly = false;
                                  }),
                                )
                              : EmptyState(
                                  title: l10n.albumDetailTracksEmptyTitle,
                                  subtitle: l10n.albumDetailTracksEmptySubtitle,
                                  icon: Icons.music_note_outlined,
                                ),
                        ),
                      )
                    : SliverList(
                        delegate: SliverChildBuilderDelegate((context, index) {
                          if (index == 0) {
                            return AdaptiveTrackHeader(
                              showAlbumColumn: false,
                              numberColumnExtent: 32,
                              leadingExtent: 32,
                              leadingGap: 6,
                              actionExtent: desktopMode ? null : 96,
                              padding: compactWideMode
                                  ? const EdgeInsetsDirectional.only(
                                      start: 8,
                                      end: 4,
                                    )
                                  : const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                            );
                          }
                          final item = renderItems[index - 1];
                          return switch (item) {
                            _DiscHeader(:final discNumber, :final isFirst) =>
                              _buildDiscHeader(
                                context,
                                l10n,
                                discNumber,
                                isFirst,
                              ),
                            _SongItem(:final song) => Builder(
                              builder: (rowContext) => TrackListTile(
                                song: song,
                                showAlbumArt: false,
                                showAlbumColumn: false,
                                actionExtent: desktopMode ? null : 96,
                                contentPadding: compactWideMode
                                    ? const EdgeInsetsDirectional.only(
                                        start: 8,
                                        end: 4,
                                      )
                                    : null,
                                horizontalTitleGap: 6,
                                onTap: () => _playNow(song),
                                onLongPress: () => unawaited(
                                  _showSongActions(
                                    song,
                                    anchorContext: rowContext,
                                  ),
                                ),
                                onSecondaryTapDown: (details) => unawaited(
                                  _showSongActions(
                                    song,
                                    anchor: details.globalPosition,
                                  ),
                                ),
                                downloadStatus: desktopMode
                                    ? null
                                    : song.isExternal
                                    ? const SizedBox.shrink()
                                    : SongDownloadStatusGlyph(songId: song.id),
                                trailing: desktopMode
                                    ? DesktopSongActions(
                                        song: song,
                                        keyPrefix: 'album-song',
                                      )
                                    : _AlbumSongMoreButton(
                                        onPressed: (anchor, anchorContext) =>
                                            unawaited(
                                              _showSongActions(
                                                song,
                                                anchor: anchor,
                                                anchorContext: anchorContext,
                                              ),
                                            ),
                                      ),
                              ),
                            ),
                          };
                        }, childCount: renderItems.length + 1),
                      );

                // ── Wide layouts: info column + songs (split), or cover-left
                // header over the songs (portrait tablets, narrow panes) ──
                if (headerRow) {
                  final desktopLayoutClass = resolveDesktopLayoutClass(
                    windowSize.width,
                  );
                  // Touch has no window height bands: the compact header
                  // below 960.
                  final compactDesktop = desktopMode
                      ? desktopLayoutClass == DesktopLayoutClass.compactDesktop
                      : paneWidth < 960;
                  // Cover and spacing follow the window height band; tall keeps
                  // the original sizes.
                  final heightClass = desktopMode
                      ? desktopHeightClassOf(context)
                      : DesktopHeightClass.tall;
                  final shortHeader = heightClass == DesktopHeightClass.short;
                  final artSize = desktopMode
                      ? heightClass.pick<double>(
                          short: 140,
                          regular: 200,
                          tall: compactDesktop ? 208 : 260,
                        )
                      : (paneWidth < 800 ? 200.0 : 240.0);
                  final colors = Theme.of(context).colorScheme;
                  final textTheme = Theme.of(context).textTheme;
                  final titleStyle = split
                      ? textTheme.headlineMedium
                      : shortHeader
                      ? (compactDesktop
                            ? textTheme.headlineMedium
                            : textTheme.headlineLarge)
                      : (compactDesktop
                            ? textTheme.headlineLarge
                            : textTheme.displaySmall);
                  // Width class (window): info column, gap and side margin.
                  final (colW, gap, margin) = windowSize.width < 1200
                      ? (340.0, 40.0, 32.0)
                      : windowSize.width < 1600
                      ? (360.0, 48.0, 40.0)
                      : (400.0, 64.0, 48.0);
                  final aboutCard = albumInfoAsync.when<Widget?>(
                    data: (info) => info == null ? null : _aboutCard(info),
                    loading: () => null,
                    error: (_, _) => null,
                  );
                  final genres = _albumGenres(songs);
                  Widget cover(double extent) => InkWell(
                    borderRadius: coverRadius,
                    onTap: () => unawaited(
                      showCoverArtViewer(
                        context,
                        coverArtId: details.coverArt,
                        revision: details.coverArtRevision ?? 0,
                        heroTag: coverArtHeroTag,
                        previewSize: 300,
                        isExternalSource: details.isExternal,
                      ),
                    ),
                    child: HeroCoverArt(
                      coverArtId: details.coverArt,
                      revision: details.coverArtRevision ?? 0,
                      heroTag: coverArtHeroTag,
                      // Keep the same cache key as album cards after the Hero
                      // lands. The logical layout is still [extent];
                      // requesting a smaller image here can otherwise swap in
                      // a cold 300 px placeholder at the end of flight.
                      size: kCoverArtStandardSize,
                      width: extent,
                      height: extent,
                      isExternalSource: details.isExternal,
                      remoteSourceIndicatorPolicy:
                          RemoteSourceIndicatorPolicy.hidden,
                      borderRadius: coverRadius,
                      placeholderIcon: Icons.album_outlined,
                      loadPriority: CoverArtLoadPriority.critical,
                    ),
                  );
                  // Album title, artists, then Year · Count · Duration.
                  final titleBlock = _HeaderRise(
                    order: 0,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          details.name,
                          style: titleStyle?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                            height: 1.1,
                          ),
                          maxLines: split || shortHeader || !desktopMode
                              ? 2
                              : 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        SizedBox(
                          height: shortHeader ? 4 : (compactDesktop ? 8 : 10),
                        ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 4,
                          children: <Widget>[
                            ..._buildArtistChips(
                              context: context,
                              artists: _resolveArtists(details, songs),
                              textStyle: textTheme.titleMedium?.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                              dimStyle: textTheme.titleMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (details.isExternal) ...<Widget>[
                              const SizedBox(width: 8),
                              const RemoteSourceIndicator(
                                variant: RemoteSourceIndicatorVariant.chip,
                              ),
                            ],
                          ],
                        ),
                        // The summary gets its own line so a wrapped artist
                        // list never leaves a line starting with a separator.
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              entityCollectionSummary(
                                l10n,
                                year: details.year,
                                songCount: songs.length,
                                totalSeconds: _totalDurationSeconds(songs),
                              ),
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            // Shows the queued, progress and downloaded state
                            // the download action used to toast.
                            if (!details.isExternal)
                              AlbumDownloadBadge(albumId: widget.albumId),
                          ],
                        ),
                      ],
                    ),
                  );
                  // Play left, the icon group on the column edge, then the
                  // genres with Rate.
                  final actions = _HeaderRise(
                    order: 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: <Widget>[
                            EntityActionBar(
                              showShuffle: false,
                              onPlay: filteredSongs.isEmpty
                                  ? null
                                  : () => _queueAlbum(
                                      filteredSongs,
                                      shuffle: false,
                                    ),
                            ),
                            EntityActionBar(
                              showPlay: false,
                              compact: true,
                              onShuffle: filteredSongs.isEmpty
                                  ? null
                                  : () => _queueAlbum(
                                      filteredSongs,
                                      shuffle: true,
                                    ),
                              secondary: <Widget>[
                                if (!details.isExternal)
                                  StarButton(
                                    isStarred: isStarred,
                                    onPressed: _isStarring
                                        ? null
                                        : () =>
                                              _toggleStar(isStarred: isStarred),
                                    compact: true,
                                    tooltip: isStarred
                                        ? l10n.actionLiked
                                        : l10n.actionLike,
                                    label: l10n.actionLike,
                                    starredLabel: l10n.actionLiked,
                                  ),
                                if (!details.isExternal)
                                  EntitySecondaryAction(
                                    compact: true,
                                    icon: const Icon(Icons.download_outlined),
                                    label: l10n.albumDetailDownloadAction,
                                    onPressed: () =>
                                        unawaited(_downloadAlbumSongs(context)),
                                  ),
                                // Touch has no row context menu: keep the
                                // mobile one.
                                if (!desktopMode)
                                  IconButton(
                                    tooltip: MaterialLocalizations.of(context)
                                        .showMenuTooltip,
                                    icon: const Icon(Icons.more_vert),
                                    onPressed: () => unawaited(
                                      _showMobileAlbumContextMenu(
                                        details,
                                        songs,
                                        albumRating,
                                        coverArtHeroTag,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                        SizedBox(height: shortHeader ? 8 : 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            if (genres.isNotEmpty) GenreChips(genres: genres),
                            _RatingButton(
                              rating: albumRating,
                              loading: _isUpdatingRating,
                              onChanged: (next) =>
                                  unawaited(_updateAlbumRating(next)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                  // "Songs" with the text filter, Filters and Refresh above
                  // the table.
                  final searchingField = _searching && !desktopMode;
                  final songsToolbar = Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 12,
                      end: 4,
                    ),
                    child: LayoutBuilder(
                      builder: (context, toolbarConstraints) {
                        final toolbarWidth = toolbarConstraints.maxWidth;
                        return Row(
                          children: <Widget>[
                            if (searchingField) ...<Widget>[
                              IconButton(
                                tooltip: MaterialLocalizations.of(context)
                                    .closeButtonTooltip,
                                onPressed: _closeSearch,
                                icon: const Icon(Icons.close),
                              ),
                              Expanded(child: _searchField(l10n)),
                            ] else ...<Widget>[
                              Expanded(
                                child: Text(
                                  l10n.searchSongsSection,
                                  style: textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              // Up to 200 px; shrinks on narrow splits so the
                              // title keeps room (title + 2 buttons + padding).
                              if (desktopMode)
                                SizedBox(
                                  width: min<double>(
                                    200,
                                    max(0, toolbarWidth - 236),
                                  ),
                                  child: ListFilterField(
                                    controller: search,
                                    hint: l10n.albumDetailFilterHint,
                                    onChanged: onSearchChanged,
                                    onClear: _clearFilter,
                                    dense: true,
                                  ),
                                ),
                              if (showSearch)
                                IconButton(
                                  tooltip: searchTooltip,
                                  onPressed: _openSearch,
                                  icon: const Icon(Icons.search),
                                ),
                            ],
                            _albumFilterButton(outlined: false),
                            _refreshAction(l10n),
                          ],
                        );
                      },
                    ),
                  );
                  final tracksTail = <Widget>[
                    tracksSliver,
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                  ];
                  Widget frame(Widget child) => desktopMode
                      ? DesktopFrame(
                          layoutClass: desktopLayoutClass,
                          padding: EdgeInsets.zero,
                          child: child,
                        )
                      : child;

                  if (split) {
                    return SafeArea(
                      bottom: false,
                      child: frame(
                        DockInsetBuilder(
                          builder: (context, dockInset) => LayoutBuilder(
                            builder: (context, constraints) {
                              final tracksW = min<double>(
                                1200,
                                constraints.maxWidth - 2 * margin - colW - gap,
                              );
                              // Leaves the title and actions on screen on a
                              // 720 px window.
                              final coverSize = min<double>(
                                colW,
                                max<double>(180, constraints.maxHeight - 340),
                              );
                              return Align(
                                alignment: Alignment.topCenter,
                                child: SizedBox(
                                  width: colW + gap + tracksW,
                                  height: constraints.maxHeight,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      SizedBox(
                                        width: colW,
                                        child: SingleChildScrollView(
                                          key: const ValueKey<String>(
                                            'albumDetailDesktopHeader',
                                          ),
                                          padding: EdgeInsets.fromLTRB(
                                            0,
                                            16,
                                            0,
                                            16 + dockInset,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: <Widget>[
                                              cover(coverSize),
                                              const SizedBox(height: 16),
                                              titleBlock,
                                              const SizedBox(height: 16),
                                              actions,
                                              if (aboutCard != null) ...[
                                                const SizedBox(height: 16),
                                                aboutCard,
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                      SizedBox(width: gap),
                                      Expanded(
                                        child: Column(
                                          children: <Widget>[
                                            const SizedBox(height: 8),
                                            songsToolbar,
                                            Expanded(
                                              child: CustomScrollView(
                                                slivers: <Widget>[
                                                  ...tracksTail,
                                                  SliverToBoxAdapter(
                                                    child: SizedBox(
                                                      height: dockInset,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    );
                  }

                  final sidePad = compactDesktop || shortHeader ? 20.0 : 24.0;
                  return SafeArea(
                    bottom: false,
                    child: frame(
                      DockInsetBuilder(
                        builder: (context, dockInset) => Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1200),
                            child: CustomScrollView(
                              slivers: <Widget>[
                                SliverToBoxAdapter(
                                  child: Padding(
                                    key: const ValueKey<String>(
                                      'albumDetailDesktopHeader',
                                    ),
                                    padding: EdgeInsets.fromLTRB(
                                      sidePad,
                                      shortHeader ? 12 : 16,
                                      sidePad,
                                      12,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: <Widget>[
                                        cover(artSize),
                                        SizedBox(
                                          width: shortHeader
                                              ? 16
                                              : (compactDesktop ? 20 : 28),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              titleBlock,
                                              SizedBox(
                                                height: shortHeader
                                                    ? 8
                                                    : (compactDesktop
                                                          ? 16
                                                          : 20),
                                              ),
                                              actions,
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (aboutCard != null)
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        sidePad,
                                        0,
                                        sidePad,
                                        8,
                                      ),
                                      child: aboutCard,
                                    ),
                                  ),
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      sidePad - 12,
                                      8,
                                      sidePad - 12,
                                      0,
                                    ),
                                    child: songsToolbar,
                                  ),
                                ),
                                ...tracksTail,
                                SliverToBoxAdapter(
                                  child: SizedBox(height: dockInset),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }

                if (compactWideMode) {
                  final colors = Theme.of(context).colorScheme;
                  final textTheme = Theme.of(context).textTheme;
                  final albumInfoSliver = albumInfoAsync.when<Widget>(
                    data: (info) {
                      if (info == null) return const SliverToBoxAdapter();
                      final about = _aboutCard(info);
                      if (about == null) return const SliverToBoxAdapter();
                      return SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: about,
                        ),
                      );
                    },
                    loading: () => const SliverToBoxAdapter(),
                    error: (_, _) => const SliverToBoxAdapter(),
                  );
                  final toolbarSliver = SliverToBoxAdapter(
                    child: Material(
                      key: const ValueKey<String>(
                        'albumDetailCompactWideToolbar',
                      ),
                      color: colors.surface,
                      child: _HeaderRise(
                        order: 1,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(4, 6, 8, 2),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              EntityActionBar(
                                compact: true,
                                quiet: true,
                                onPlay: filteredSongs.isEmpty
                                    ? null
                                    : () => _queueAlbum(
                                        filteredSongs,
                                        shuffle: false,
                                      ),
                                onShuffle: filteredSongs.isEmpty
                                    ? null
                                    : () => _queueAlbum(
                                        filteredSongs,
                                        shuffle: true,
                                      ),
                              ),
                              _RatingButton(
                                rating: albumRating,
                                loading: _isUpdatingRating,
                                onChanged: (next) =>
                                    unawaited(_updateAlbumRating(next)),
                              ),
                              IconButton(
                                tooltip: isStarred
                                    ? l10n.actionLiked
                                    : l10n.actionLike,
                                icon: Icon(
                                  isStarred
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                ),
                                color: isStarred ? colors.primary : null,
                                onPressed: _isStarring
                                    ? null
                                    : () => _toggleStar(isStarred: isStarred),
                              ),
                              _albumFilterButton(outlined: false),
                              IconButton(
                                tooltip: MaterialLocalizations.of(context)
                                    .showMenuTooltip,
                                icon: const Icon(Icons.more_vert),
                                onPressed: () => unawaited(
                                  _showMobileAlbumContextMenu(
                                    details,
                                    songs,
                                    albumRating,
                                    coverArtHeroTag,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                  return SafeArea(
                    left: false,
                    right: false,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final panelWidthValue = (constraints.maxWidth * 0.28)
                            .clamp(208, 256);
                        final panelWidth = panelWidthValue.toDouble();
                        final artSize = min<double>(
                          168,
                          max<double>(148, panelWidth - 56),
                        );

                        return Row(
                          key: const ValueKey<String>(
                            'albumDetailCompactWideSplitPane',
                          ),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            SizedBox(
                              width: panelWidth,
                              child: Material(
                                color: colors.surfaceContainerHigh,
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    8,
                                    10,
                                    12,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Row(
                                        children: <Widget>[
                                          IconButton(
                                            tooltip: MaterialLocalizations.of(
                                              context,
                                            ).backButtonTooltip,
                                            onPressed: () => NavService.back(
                                              context,
                                              fallback: AppRoutes.library,
                                            ),
                                            icon: const Icon(Icons.arrow_back),
                                          ),
                                          const Spacer(),
                                          if (showSearch && !_searching)
                                            IconButton(
                                              tooltip: searchTooltip,
                                              onPressed: _openSearch,
                                              icon: const Icon(Icons.search),
                                            ),
                                          IconButton(
                                            tooltip: l10n.detailRefreshAction,
                                            onPressed: _isRefreshingAlbum
                                                ? null
                                                : _refreshAlbum,
                                            icon: AnimatedSwitcher(
                                              duration: const Duration(
                                                milliseconds: 180,
                                              ),
                                              child: _isRefreshingAlbum
                                                  ? const SizedBox(
                                                      key: ValueKey<String>(
                                                        'album-refresh-loading',
                                                      ),
                                                      width: 20,
                                                      height: 20,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2.2,
                                                          ),
                                                    )
                                                  : const Icon(
                                                      Icons.refresh,
                                                      key: ValueKey<String>(
                                                        'album-refresh-idle',
                                                      ),
                                                    ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Center(
                                        child: InkWell(
                                          borderRadius: coverRadius,
                                          onTap: () => unawaited(
                                            showCoverArtViewer(
                                              context,
                                              coverArtId: details.coverArt,
                                              revision:
                                                  details.coverArtRevision ?? 0,
                                              heroTag: coverArtHeroTag,
                                              previewSize: 160,
                                              isExternalSource:
                                                  details.isExternal,
                                            ),
                                          ),
                                          child: HeroCoverArt(
                                            coverArtId: details.coverArt,
                                            revision:
                                                details.coverArtRevision ?? 0,
                                            heroTag: coverArtHeroTag,
                                            size: kCoverArtStandardSize,
                                            width: artSize,
                                            height: artSize,
                                            isExternalSource:
                                                details.isExternal,
                                            remoteSourceIndicatorPolicy:
                                                RemoteSourceIndicatorPolicy
                                                    .hidden,
                                            borderRadius: coverRadius,
                                            placeholderIcon:
                                                Icons.album_outlined,
                                            loadPriority:
                                                CoverArtLoadPriority.critical,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      _HeaderRise(
                                        order: 0,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            Text(
                                              details.name,
                                              style: textTheme.titleMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w800,
                                                    height: 1.15,
                                                  ),
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 6),
                                            Wrap(
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              runSpacing: 2,
                                              children: <Widget>[
                                                ..._buildArtistChips(
                                                  context: context,
                                                  artists: _resolveArtists(
                                                    details,
                                                    songs,
                                                  ),
                                                  textStyle: textTheme
                                                      .bodyMedium
                                                      ?.copyWith(
                                                        color: colors.primary,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                  dimStyle: textTheme.bodyMedium
                                                      ?.copyWith(
                                                        color: colors
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                                if (details
                                                    .isExternal) ...<Widget>[
                                                  const SizedBox(width: 8),
                                                  const RemoteSourceIndicator(
                                                    variant:
                                                        RemoteSourceIndicatorVariant
                                                            .chip,
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Wrap(
                                              spacing: 8,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: <Widget>[
                                                Text(
                                                  entityCollectionSummary(
                                                    l10n,
                                                    year: details.year,
                                                    songCount: songs.length,
                                                    totalSeconds:
                                                        _totalDurationSeconds(
                                                          songs,
                                                        ),
                                                  ),
                                                  style: textTheme.bodySmall
                                                      ?.copyWith(
                                                        color: colors
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                                if (!details.isExternal)
                                                  AlbumDownloadBadge(
                                                    albumId: widget.albumId,
                                                  ),
                                              ],
                                            ),
                                            _genreChips(songs, top: 6),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            VerticalDivider(
                              width: 1,
                              thickness: 1,
                              color: colors.outlineVariant,
                            ),
                            Expanded(
                              child: Column(
                                children: <Widget>[
                                  if (_searching)
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        4,
                                        6,
                                        12,
                                        2,
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          IconButton(
                                            tooltip: MaterialLocalizations.of(
                                              context,
                                            ).closeButtonTooltip,
                                            onPressed: _closeSearch,
                                            icon: const Icon(Icons.close),
                                          ),
                                          Expanded(child: _searchField(l10n)),
                                        ],
                                      ),
                                    ),
                                  Expanded(
                                    child: CustomScrollView(
                                      slivers: <Widget>[
                                        toolbarSliver,
                                        tracksSliver,
                                        albumInfoSliver,
                                        const SliverToBoxAdapter(
                                          child: SizedBox(height: 16),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  );
                }

                final screenHeight = MediaQuery.sizeOf(context).height;
                final theme = Theme.of(context);
                final mobileColors = theme.colorScheme;
                final mobileTextTheme = theme.textTheme;
                final isLightTheme = theme.brightness == Brightness.light;
                final flatArtworkText = NavisColorStyleData.of(context)
                    .flatArtworkText;

                // Album name opacity fades out as the header collapses (gone by 90% scroll).
                final gradientScrollFade = ((0.9 - _headerProgress) / 0.3)
                    .clamp(0.0, 1.0);
                // Toolbar title fades in during the last 20% of the collapse.
                final toolbarTitleOpacity = ((_headerProgress - 0.8) / 0.2)
                    .clamp(0.0, 1.0);

                return LayoutBuilder(
                  builder: (context, constraints) {
                    // The page can be narrower than the screen: the shell keeps it
                    // clear of a system strip, so size the hero from its own width.
                    final heroExtent = adaptiveContext.isPhoneFormFactor
                        ? constraints.maxWidth
                        : min(constraints.maxWidth, screenHeight * 0.45);
                    // Keep _heroExtent in sync so the scroll listener can compute progress.
                    _heroExtent = heroExtent;
                    return DockInsetBuilder(
                      builder: (context, dockInset) => CustomScrollView(
                        controller: _scrollController,
                        slivers: <Widget>[
                          // Full-bleed album art with scroll-driven collapsed toolbar.
                          SliverAppBar(
                            key: const ValueKey<String>(
                              'albumDetailMobileExpandedArtAppBar',
                            ),
                            automaticallyImplyLeading: false,
                            pinned: true,
                            toolbarHeight: kToolbarHeight,
                            expandedHeight: heroExtent,
                            backgroundColor: _searching
                                ? mobileColors.surfaceContainerHighest
                                : Color.lerp(
                                    Colors.transparent,
                                    mobileColors.surfaceContainerHighest,
                                    _headerProgress,
                                  ),
                            systemOverlayStyle: kNavisOverlayStyle,
                            leading: _searching
                                ? _buildAnimatedNavButton(
                                    icon: Icons.close,
                                    tooltip: MaterialLocalizations.of(context)
                                        .closeButtonTooltip,
                                    onPressed: _closeSearch,
                                  )
                                : _buildAnimatedNavButton(
                                    icon: Icons.arrow_back,
                                    tooltip: MaterialLocalizations.of(context)
                                        .backButtonTooltip,
                                    onPressed: () => NavService.back(
                                      context,
                                      fallback: AppRoutes.library,
                                    ),
                                  ),
                            actions: <Widget>[
                              _heroDisc(
                                OfflineGlyph(
                                  iconColor: Color.lerp(
                                    Colors.white,
                                    Theme.of(context).colorScheme.onSurface,
                                    _headerProgress,
                                  ),
                                ),
                              ),
                              if (showSearch && !_searching)
                                _buildAnimatedNavButton(
                                  icon: Icons.search,
                                  tooltip: searchTooltip,
                                  onPressed: _openSearch,
                                ),
                              if (!_searching)
                                _buildAnimatedNavButton(
                                  icon: Icons.refresh,
                                  tooltip: l10n.detailRefreshAction,
                                  isLoading: _isRefreshingAlbum,
                                  onPressed: _isRefreshingAlbum
                                      ? null
                                      : _refreshAlbum,
                                ),
                            ],
                            title: _searching
                                ? _searchField(l10n)
                                : Opacity(
                                    opacity: toolbarTitleOpacity,
                                    child: Text(
                                      details.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                            flexibleSpace: FlexibleSpaceBar(
                              collapseMode: CollapseMode.pin,
                              background: Stack(
                                fit: StackFit.expand,
                                children: <Widget>[
                                  // Phone album pages deliberately render the artwork
                                  // as ordinary, already-composed content. Keeping a
                                  // matching Hero here would still launch an artwork
                                  // flight independently of the fade-only route.
                                  CoverArtImage(
                                    coverArtId: details.coverArt,
                                    revision: details.coverArtRevision ?? 0,
                                    size: kCoverArtStandardSize,
                                    width: double.infinity,
                                    height: double.infinity,
                                    isExternalSource: details.isExternal,
                                    remoteSourceIndicatorPolicy:
                                        RemoteSourceIndicatorPolicy.hidden,
                                    fit: BoxFit.cover,
                                    fadeInDuration: Duration.zero,
                                  ),
                                  // Centred tap target for the full-size art. It leaves
                                  // the back/refresh corners alone and, being tap-only,
                                  // does not claim vertical drags.
                                  Center(
                                    child: FractionallySizedBox(
                                      widthFactor: 0.6,
                                      heightFactor: 0.6,
                                      child: Semantics(
                                        button: true,
                                        label: l10n.albumDetailMenuShowAlbumArt,
                                        child: GestureDetector(
                                          key: const ValueKey<String>(
                                            'albumDetailMobileArtTapTarget',
                                          ),
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () => unawaited(
                                            showCoverArtViewer(
                                              context,
                                              coverArtId: details.coverArt,
                                              revision:
                                                  details.coverArtRevision ?? 0,
                                              heroTag: coverArtHeroTag,
                                              previewSize: 200,
                                              isExternalSource:
                                                  details.isExternal,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  // Flat text over artwork keeps the art unobstructed:
                                  // no fade and no overlaid title; the title sits
                                  // under the art in the content below.
                                  if (!flatArtworkText) ...<Widget>[
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: <Color>[
                                                Colors.transparent,
                                                Colors.transparent,
                                                Theme.of(context)
                                                    .scaffoldBackgroundColor,
                                              ],
                                              stops: const <double>[
                                                0,
                                                0.60,
                                                0.85,
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    // The title scrolls out with the lower gradient.
                                    Positioned(
                                      bottom: 0,
                                      left: 0,
                                      right: 0,
                                      child: Opacity(
                                        opacity: gradientScrollFade,
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            0,
                                            16,
                                            16,
                                          ),
                                          child: _buildMobileAlbumTitle(
                                            title: details.name,
                                            copyText: _copyText(details),
                                            style: mobileTextTheme.displayMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                  color: isLightTheme
                                                      ? mobileColors.onSurface
                                                      : Colors.white,
                                                  shadows: isLightTheme
                                                      ? null
                                                      : <Shadow>[
                                                          Shadow(
                                                            color:
                                                                NavisColorStyleData.of(
                                                                      context,
                                                                    )
                                                                    .artworkScrim
                                                                    .withValues(
                                                                      alpha:
                                                                          0.55,
                                                                    ),
                                                            blurRadius: 12,
                                                            offset:
                                                                const Offset(
                                                                  0,
                                                                  2,
                                                                ),
                                                          ),
                                                        ],
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                if (flatArtworkText)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      16,
                                      16,
                                      0,
                                    ),
                                    child: _buildMobileAlbumTitle(
                                      title: details.name,
                                      copyText: _copyText(details),
                                      style: mobileTextTheme.displayMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: mobileColors.onSurface,
                                          ),
                                    ),
                                  ),
                                // Artist names (each individually clickable)
                                _HeaderRise(
                                  order: 0,
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      16,
                                      flatArtworkText ? 8 : 16,
                                      16,
                                      2,
                                    ),
                                    child: Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      runSpacing: 2,
                                      children: <Widget>[
                                        ..._buildArtistChips(
                                          context: context,
                                          artists: _resolveArtists(
                                            details,
                                            songs,
                                          ),
                                          textStyle: mobileTextTheme.bodyLarge
                                              ?.copyWith(
                                                color: mobileColors.onSurface,
                                                fontWeight: FontWeight.w600,
                                                decoration:
                                                    TextDecoration.underline,
                                              ),
                                          dimStyle: mobileTextTheme.bodyLarge
                                              ?.copyWith(
                                                color: mobileColors
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                        if (details.isExternal) ...<Widget>[
                                          const SizedBox(width: 8),
                                          const RemoteSourceIndicator(
                                            variant:
                                                RemoteSourceIndicatorVariant
                                                    .chip,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    0,
                                    16,
                                    8,
                                  ),
                                  child: Wrap(
                                    spacing: 8,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: <Widget>[
                                      Text(
                                        entityCollectionSummary(
                                          l10n,
                                          year: details.year,
                                          songCount: songs.length,
                                          totalSeconds: _totalDurationSeconds(
                                            songs,
                                          ),
                                        ),
                                        style: mobileTextTheme.bodyMedium
                                            ?.copyWith(
                                              color:
                                                  mobileColors.onSurfaceVariant,
                                            ),
                                      ),
                                      if (!details.isExternal)
                                        AlbumDownloadBadge(
                                          albumId: widget.albumId,
                                        ),
                                    ],
                                  ),
                                ),
                                // Action buttons:
                                //   Left  — play (icon), shuffle (icon), Rate (text)
                                //   Right — like (icon), 3-dot context menu
                                _HeaderRise(
                                  order: 1,
                                  child: Padding(
                                    // 16 lines Play up with the text; narrower phones
                                    // keep 4 so the row fits.
                                    padding: EdgeInsetsDirectional.fromSTEB(
                                      constraints.maxWidth >= 375 ? 16 : 4,
                                      0,
                                      4,
                                      8,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: <Widget>[
                                        EntityActionBar(
                                          compact: true,
                                          quiet: true,
                                          onPlay: filteredSongs.isEmpty
                                              ? null
                                              : () => _queueAlbum(
                                                  filteredSongs,
                                                  shuffle: false,
                                                ),
                                          onShuffle: filteredSongs.isEmpty
                                              ? null
                                              : () => _queueAlbum(
                                                  filteredSongs,
                                                  shuffle: true,
                                                ),
                                        ),
                                        const SizedBox(width: 4),
                                        // On a portrait phone the expanding
                                        // stars run past the edge, so Rate
                                        // opens a dialog there.
                                        _RatingButton(
                                          rating: albumRating,
                                          loading: _isUpdatingRating,
                                          onChanged: (next) => unawaited(
                                            _updateAlbumRating(next),
                                          ),
                                          iconOnly:
                                              narrowPhone &&
                                              constraints.maxWidth < 360,
                                          onOpen: narrowPhone
                                              ? () => unawaited(
                                                  _showAlbumRatingDialog(
                                                    albumRating,
                                                  ),
                                                )
                                              : null,
                                        ),
                                        const Spacer(),
                                        IconButton(
                                          tooltip: isStarred
                                              ? l10n.actionLiked
                                              : l10n.albumDetailStarAction,
                                          icon: Icon(
                                            isStarred
                                                ? Icons.favorite
                                                : Icons.favorite_border,
                                          ),
                                          color: isStarred
                                              ? mobileColors.primary
                                              : null,
                                          onPressed: _isStarring
                                              ? null
                                              : () => _toggleStar(
                                                  isStarred: isStarred,
                                                ),
                                        ),
                                        _albumFilterButton(outlined: false),
                                        IconButton(
                                          tooltip: MaterialLocalizations.of(
                                            context,
                                          ).showMenuTooltip,
                                          icon: const Icon(Icons.more_vert),
                                          onPressed: () => unawaited(
                                            _showMobileAlbumContextMenu(
                                              details,
                                              songs,
                                              albumRating,
                                              coverArtHeroTag,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                _genreChips(
                                  songs,
                                  left: 16,
                                  right: 16,
                                  bottom: 8,
                                ),
                                albumInfoAsync.when(
                                  data: (info) {
                                    if (info == null) {
                                      return const SizedBox.shrink();
                                    }
                                    final about = _aboutCard(info);
                                    if (about == null) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        0,
                                        16,
                                        12,
                                      ),
                                      child: about,
                                    );
                                  },
                                  loading: () => const SizedBox.shrink(),
                                  error: (_, _) => const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                          tracksSliver,
                          const SliverToBoxAdapter(child: SizedBox(height: 16)),
                          if (renderItems.isNotEmpty)
                            SliverToBoxAdapter(
                              child: SizedBox(height: dockInset),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
              // A remote album is fetched before it is stored, so its page says
              // so from the start.
              loading: () => _isRemote(null)
                  ? _buildPendingBody(context, null)
                  : const ShimmerListPage(
                      count: 8,
                      leadingSize: 56,
                      songRows: true,
                    ),
              error: (error, _) =>
                  _buildPendingBody(context, null, libraryFailed: true),
            ),
            // Marks the page as showing the album, for diagnostics.
            if (showsAlbum) const SizedBox.shrink(key: detailPageShownKey),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 160),
                opacity: _isRefreshingAlbum ? 1 : 0,
                child: const LinearProgressIndicator(minHeight: 2),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _refreshAlbum() async {
    if (_isRefreshingAlbum) {
      return;
    }
    // An album stream that failed is read again.
    final albumStream = albumProvider(widget.albumId);
    if (ref.read(albumStream).hasError) ref.invalidate(albumStream);
    setState(() {
      _isRefreshingAlbum = true;
      _hydration = DetailHydrationPhase.running;
    });
    final request = _hydrate(
      ref
          .read(librarySyncControllerProvider.notifier)
          .requestTarget(LibrarySyncTarget.album(widget.albumId)),
    );
    // A later refresh (Retry after a timeout) owns the guard and the notice.
    final generation = _hydrationGeneration;
    try {
      final requestFailed = await request;
      if (!mounted || generation != _hydrationGeneration) {
        return;
      }
      if (!requestFailed) NavisHaptics.confirm(HapticCategory.likesAndAlerts);
      ref.invalidate(albumInfoProvider(widget.albumId));
      // A page without the album shows the failure itself.
      if (!requestFailed ||
          !_showsAlbum(ref.read(albumProvider(widget.albumId)).value)) {
        return;
      }
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.albumDetailRefreshError,
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted && generation == _hydrationGeneration) {
        setState(() => _isRefreshingAlbum = false);
      }
    }
  }

  static int _totalDurationSeconds(List<SongsTableData> songs) =>
      songs.fold<int>(0, (total, song) => total + (song.duration ?? 0));

  Widget _refreshAction(AppLocalizations l10n) {
    return IconButton(
      tooltip: l10n.detailRefreshAction,
      onPressed: _isRefreshingAlbum ? null : _refreshAlbum,
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: _isRefreshingAlbum
            ? const SizedBox(
                key: ValueKey<String>('album-refresh-loading'),
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              )
            : const Icon(
                Icons.refresh,
                key: ValueKey<String>('album-refresh-idle'),
              ),
      ),
    );
  }

  Widget _albumFilterButton({bool outlined = true}) {
    return LikedDownloadedFilterButton(
      buttonKey: const ValueKey<String>('album-filter-button'),
      likedKey: const ValueKey<String>('album-filter-liked'),
      downloadedKey: const ValueKey<String>('album-filter-downloaded'),
      outlined: outlined,
      likedOnly: _showLikedOnly,
      downloadedOnly: _showDownloadedOnly,
      onLikedOnlyChanged: (value) => setState(() => _showLikedOnly = value),
      onDownloadedOnlyChanged: (value) =>
          setState(() => _showDownloadedOnly = value),
    );
  }

  /// The album's genres, taken from its songs, as chips; nothing when the
  /// songs carry no genres.
  static List<String> _albumGenres(List<SongsTableData> songs) => albumGenres(
    songs.where((song) => !song.isExternal).map((song) => song.genres),
  );

  Widget _genreChips(
    List<SongsTableData> songs, {
    double top = 0,
    double left = 0,
    double right = 0,
    double bottom = 0,
  }) {
    final genres = _albumGenres(songs);
    if (genres.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(left, top, right, bottom),
      child: GenreChips(genres: genres),
    );
  }

  void _queueAlbum(List<SongsTableData> songs, {required bool shuffle}) {
    if (songs.isEmpty) {
      return;
    }

    final songsToQueue = List<SongsTableData>.of(songs);
    if (shuffle) {
      songsToQueue.shuffle(Random());
    }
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

  void _playNow(SongsTableData song) {
    final index = _currentFilteredSongs.indexWhere((s) => s.id == song.id);
    // A song the filter hides plays alone.
    playTableSongInCollection(
      ref,
      index < 0 ? <SongsTableData>[song] : _currentFilteredSongs,
      index < 0 ? 0 : index,
      expandMatchFlows: true,
    );
  }

  void _playNext(SongsTableData song) {
    final l10n = AppLocalizations.of(context)!;
    ref
        .read(queueProvider.notifier)
        .fireAndForget(
          () => ref.read(queueProvider.notifier).playNext(song.id),
          label: 'playNext',
        );
    // Optimistic success feedback — the action is non-blocking now.
    showAppNotice(
      context,
      category: AppNoticeCategory.addedToQueue,
      message: l10n.librarySongPlayNextQueued(song.title),
      level: AppNoticeLevel.success,
    );
  }

  Future<void> _showSongActions(
    SongsTableData song, {
    Offset? anchor,
    BuildContext? anchorContext,
  }) async {
    if (anchor != null && secondaryClickMenusEnabled(context)) {
      await _showDesktopSongActions(song, anchor: anchor);
      return;
    }
    await showNavisModalSheet<void>(
      context: context,
      anchorContext: anchorContext,
      isScrollControlled: true,
      builder: (context) {
        final l10n = AppLocalizations.of(this.context)!;
        final maxHeight = MediaQuery.of(context).size.height * 0.85;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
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
                      Navigator.of(context).pop();
                      _playNow(song);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.queue_music_outlined),
                    title: Text(l10n.librarySongMenuAddToQueue),
                    onTap: () {
                      Navigator.of(context).pop();
                      ref
                          .read(queueProvider.notifier)
                          .fireAndForget(
                            () => ref.read(queueProvider.notifier).add(song.id),
                            label: 'addToQueue',
                          );
                      // Optimistic success feedback.
                      showAppNotice(
                        this.context,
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
                      Navigator.of(context).pop();
                      _playNext(song);
                    },
                  ),
                  Consumer(
                    builder: (_, likeRef, _) {
                      final isLiked =
                          likeRef
                              .watch(songStarredProvider(song.id))
                              .asData
                              ?.value ??
                          song.starred != null;
                      // A remote copy cannot be liked: shown disabled, the
                      // tap explains why.
                      final isRemote = isRemoteSong(
                        id: song.id,
                        isExternal: song.isExternal,
                      );
                      final disabledColor = Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.38);
                      return ListTile(
                        iconColor: isRemote ? disabledColor : null,
                        textColor: isRemote ? disabledColor : null,
                        leading: Icon(
                          isLiked ? Icons.favorite : Icons.favorite_border,
                        ),
                        title: Text(
                          isLiked ? l10n.actionLiked : l10n.actionLike,
                        ),
                        onTap: () {
                          if (isRemote) {
                            showRemoteSourceActionUnavailable(context);
                            return;
                          }
                          unawaited(
                            toggleSongStar(song.id, ref).catchError((_) {
                              if (mounted) {
                                showAppNotice(
                                  this.context,
                                  message: l10n.albumDetailStarFailure,
                                  level: AppNoticeLevel.error,
                                );
                              }
                              return false;
                            }),
                          );
                        },
                      );
                    },
                  ),
                  Consumer(
                    builder: (_, ratingRef, _) {
                      final rating = ratingRef
                          .watch(songRatingProvider(song.id))
                          .asData
                          ?.value;
                      return ListTile(
                        leading: const Icon(Icons.star_outline),
                        title: Text(l10n.ratingTitle),
                        subtitle: Text(l10n.ratingHint),
                        trailing: RatingWidget(
                          rating: rating,
                          compact: true,
                          onChanged: (next) {
                            unawaited(
                              setSongRating(song.id, next, ref).catchError((_) {
                                if (mounted) {
                                  showAppNotice(
                                    this.context,
                                    message: l10n.ratingUpdateFailed,
                                    level: AppNoticeLevel.error,
                                  );
                                }
                              }),
                            );
                          },
                        ),
                      );
                    },
                  ),
                  if (song.artistId != null && song.artistId!.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(l10n.librarySongMenuOpenArtist),
                      onTap: () {
                        Navigator.of(context).pop();
                        NavService.openArtistDetail(
                          this.context,
                          ref,
                          song.artistId!,
                          name: song.artistName,
                        );
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.playlist_add),
                    title: Text(l10n.librarySongMenuAddToPlaylist),
                    onTap: () {
                      Navigator.of(context).pop();
                      unawaited(
                        showAddToPlaylistSheet(this.context, ref, [song.id]),
                      );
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
                            color: Theme.of(this.context).colorScheme.error,
                          ),
                          title: Text(
                            l10n.deleteDownloadAction,
                            style: TextStyle(
                              color: Theme.of(this.context).colorScheme.error,
                            ),
                          ),
                          onTap: () {
                            Navigator.of(context).pop();
                            unawaited(_deleteDownload(song));
                          },
                        );
                      }
                      return ListTile(
                        leading: const Icon(Icons.download_outlined),
                        title: Text(l10n.downloadAction),
                        onTap: () {
                          Navigator.of(context).pop();
                          unawaited(_downloadSong(song));
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _showDesktopSongActions(
    SongsTableData song, {
    required Offset anchor,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final isLiked =
        ref.read(songStarredProvider(song.id)).asData?.value ??
        song.starred != null;
    final isDownloaded =
        ref.read(songDownloadStateProvider(song.id)).status ==
        SongDownloadStatus.downloaded;
    final action = await showDesktopContextMenu<_AlbumSongContextAction>(
      context: context,
      anchor: anchor,
      items: <PopupMenuEntry<_AlbumSongContextAction>>[
        PopupMenuItem<_AlbumSongContextAction>(
          value: _AlbumSongContextAction.playNow,
          child: Text(l10n.librarySongMenuPlayNow),
        ),
        PopupMenuItem<_AlbumSongContextAction>(
          value: _AlbumSongContextAction.addQueue,
          child: Text(l10n.librarySongMenuAddToQueue),
        ),
        PopupMenuItem<_AlbumSongContextAction>(
          value: _AlbumSongContextAction.playNext,
          child: Text(l10n.librarySongMenuPlayNext),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<_AlbumSongContextAction>(
          value: _AlbumSongContextAction.toggleLike,
          // Dimmed but clickable: a click explains why (a disabled popup
          // item swallows it).
          textStyle: !isRemoteSong(id: song.id, isExternal: song.isExternal)
              ? null
              : TextStyle(
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.38),
                ),
          child: Text(isLiked ? l10n.actionLiked : l10n.actionLike),
        ),
        PopupMenuItem<_AlbumSongContextAction>(
          value: _AlbumSongContextAction.rate,
          child: Text(l10n.ratingTitle),
        ),
        if (song.artistId != null && song.artistId!.isNotEmpty)
          PopupMenuItem<_AlbumSongContextAction>(
            value: _AlbumSongContextAction.openArtist,
            child: Text(l10n.librarySongMenuOpenArtist),
          ),
        PopupMenuItem<_AlbumSongContextAction>(
          value: _AlbumSongContextAction.addToPlaylist,
          child: Text(l10n.librarySongMenuAddToPlaylist),
        ),
        if (isDownloaded) const PopupMenuDivider(),
        PopupMenuItem<_AlbumSongContextAction>(
          value: isDownloaded
              ? _AlbumSongContextAction.deleteDownload
              : _AlbumSongContextAction.download,
          textStyle: isDownloaded
              ? TextStyle(color: Theme.of(context).colorScheme.error)
              : null,
          child: Text(
            isDownloaded ? l10n.deleteDownloadAction : l10n.downloadAction,
          ),
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _AlbumSongContextAction.playNow:
        _playNow(song);
        return;
      case _AlbumSongContextAction.addQueue:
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
      case _AlbumSongContextAction.playNext:
        _playNext(song);
        return;
      case _AlbumSongContextAction.toggleLike:
        if (isRemoteSong(id: song.id, isExternal: song.isExternal)) {
          showRemoteSourceActionUnavailable(context);
          return;
        }
        try {
          await toggleSongStar(song.id, ref);
        } on Object {
          if (mounted) {
            showAppNotice(
              context,
              message: l10n.albumDetailStarFailure,
              level: AppNoticeLevel.error,
            );
          }
        }
        return;
      case _AlbumSongContextAction.rate:
        await _showSongRatingDialog(song);
        return;
      case _AlbumSongContextAction.openArtist:
        NavService.openArtistDetail(
          context,
          ref,
          song.artistId!,
          name: song.artistName,
        );
        return;
      case _AlbumSongContextAction.addToPlaylist:
        await showAddToPlaylistSheet(context, ref, <String>[song.id]);
        return;
      case _AlbumSongContextAction.download:
        await _downloadSong(song);
        return;
      case _AlbumSongContextAction.deleteDownload:
        await _deleteDownload(song);
        return;
    }
  }

  Future<void> _showSongRatingDialog(SongsTableData song) => _showRatingDialog(
    rating: (ref) => ref.watch(songRatingProvider(song.id)).asData?.value,
    save: (next, ref) => setSongRating(song.id, next, ref),
  );

  Future<void> _showAlbumRatingDialog(int? fallback) {
    final albumId = widget.albumId;
    return _showRatingDialog(
      // [fallback] only until the row is read: after that null means cleared.
      rating: (ref) {
        final stored = ref.watch(albumRatingProvider(albumId));
        return stored.hasValue ? stored.value : fallback;
      },
      save: (next, ref) => setAlbumRating(albumId, next, ref),
    );
  }

  /// [save] gets the dialog's own ref, so a choice still counts when the page
  /// has closed underneath.
  Future<void> _showRatingDialog({
    required int? Function(WidgetRef ref) rating,
    required Future<void> Function(int rating, WidgetRef ref) save,
  }) {
    final l10n = AppLocalizations.of(context)!;
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.ratingTitle),
        content: Consumer(
          builder: (_, ratingRef, _) => RatingWidget(
            rating: rating(ratingRef),
            onChanged: (next) {
              unawaited(
                save(next, ratingRef).catchError((_) {
                  if (mounted) {
                    showAppNotice(
                      context,
                      message: l10n.ratingUpdateFailed,
                      level: AppNoticeLevel.error,
                    );
                  }
                }),
              );
              // At once, not after the save: the Navigator then swallows a
              // second tap, which would otherwise pop the page underneath.
              Navigator.of(dialogContext).pop();
            },
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancelAction),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteDownload(SongsTableData song) =>
      confirmAndDeleteDownload(context, ref, song.id);

  Future<void> _downloadSong(SongsTableData song) =>
      downloadSongWithQualityPrompt(
        context,
        ref,
        song.id,
        albumId: widget.albumId,
        confirm: false,
      );

  Future<void> _toggleStar({required bool isStarred}) async {
    setState(() {
      _pendingStarred = !isStarred;
      _isStarring = true;
    });
    try {
      await ref
          .read(navisDatabaseProvider)
          .starSyncDao
          .setStarred(
            itemId: widget.albumId,
            itemType: 'album',
            liked: !isStarred,
          );
    } on Object {
      // A local persistence failure means the intent was not saved.
      if (!mounted) return;
      setState(() => _pendingStarred = null);
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.albumDetailStarFailure,
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted) setState(() => _isStarring = false);
    }
  }

  Future<void> _updateAlbumRating(int rating) async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isUpdatingRating = true);
    try {
      await setAlbumRating(widget.albumId, rating, ref);
    } on Object {
      if (!mounted) {
        return;
      }
      showAppNotice(
        context,
        message: l10n.ratingUpdateFailed,
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isUpdatingRating = false);
      }
    }
  }

  /// The collapsible About card, or null when [info] has neither notes nor a
  /// valid link. Every layout shows the same card.
  Widget? _aboutCard(AlbumInfo info) {
    final notes = _stripHtml(info.notes ?? '');
    final lastFm = (info.lastFmUrl ?? '').trim();
    final musicBrainz = isMusicBrainzUuid(info.musicBrainzId)
        ? 'https://musicbrainz.org/release-group/${info.musicBrainzId}'
        : '';
    if (notes.isEmpty && lastFm.isEmpty && musicBrainz.isEmpty) return null;
    return _AlbumAboutCard(
      notes: notes,
      lastFmUrl: lastFm,
      musicBrainzUrl: musicBrainz,
      expanded: _aboutExpanded,
      onToggle: () => setState(() => _aboutExpanded = !_aboutExpanded),
      onOpen: (url) => unawaited(_openExternalLink(url)),
    );
  }

  Future<void> _openExternalLink(String url) async {
    await launchExternalHttpUrl(url);
  }

  String _stripHtml(String input) {
    return decodeHtmlEntities(input.replaceAll(RegExp('<[^>]+>'), ' '))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Returns the authoritative artist list for [details].
  ///
  /// Prefers the OpenSubsonic `artists` list (populated after a full sync on
  /// servers that support the extension). Falls back to splitting the legacy
  /// `artistName` string (e.g. "Artist A & Artist B, Artist C") into individual
  /// entries, all linked to `artistId`. As a last resort returns a single entry.
  List<ArtistRef> _resolveArtists(
    AlbumsTableData details,
    List<SongsTableData> songs,
  ) {
    if (details.artists.isNotEmpty) return details.artists;
    final agreed = agreedSongArtists(songs.map((song) => song.artists));
    // One name alone does not outrank the album's own artist.
    if (agreed.length > 1) return agreed;
    final id = details.artistId;
    final name = details.artistName;
    if (id == null || id.isEmpty || name == null || name.isEmpty) {
      return const [];
    }
    // Try to split compound names ("Artist A & Artist B", "Artist A feat. B").
    final segments = _parseArtistSegments(name);
    final nameSegments = segments
        .where((s) => !s.$2)
        .map((s) => ArtistRef(id: id, name: s.$1))
        .toList(growable: false);
    return nameSegments.isNotEmpty
        ? nameSegments
        : [ArtistRef(id: id, name: name)];
  }

  /// Splits [name] into alternating (text, isDelimiter) pairs so each artist
  /// name segment can be rendered as its own tappable widget.
  ///
  /// Recognised separators: `,`, ` & `, ` feat.`, ` ft.`, ` with `.
  static List<(String text, bool isDelimiter)> _parseArtistSegments(
    String name,
  ) {
    final result = <(String, bool)>[];
    final sep = RegExp(
      r'\s*(?:,\s*|&|feat\.?|ft\.?|with)\s*',
      caseSensitive: false,
    );
    var last = 0;
    for (final match in sep.allMatches(name)) {
      if (match.start > last) {
        final seg = name.substring(last, match.start).trim();
        if (seg.isNotEmpty) result.add((seg, false));
      }
      result.add((match.group(0)!, true));
      last = match.end;
    }
    if (last < name.length) {
      final seg = name.substring(last).trim();
      if (seg.isNotEmpty) result.add((seg, false));
    }
    return result;
  }

  /// Builds [Widget]s for a [Wrap] where each artist is individually tappable.
  ///
  /// Separators (`' & '`) are rendered in [dimStyle] between artists.
  /// When [artists] is empty a plain "Unknown artist" label is returned.
  List<Widget> _buildArtistChips({
    required BuildContext context,
    required List<ArtistRef> artists,
    required TextStyle? textStyle,
    required TextStyle? dimStyle,
  }) {
    if (artists.isEmpty) {
      final fallbackLabel = AppLocalizations.of(context)!
          .albumDetailUnknownArtist;
      return [Text(fallbackLabel, style: dimStyle)];
    }
    final widgets = <Widget>[];
    for (var i = 0; i < artists.length; i++) {
      if (i > 0) {
        widgets.add(Text(' & ', style: dimStyle));
      }
      final artist = artists[i];
      widgets.add(
        InkWell(
          onTap: artist.id.isEmpty
              ? null
              : () => NavService.openArtistDetail(
                  context,
                  ref,
                  artist.id,
                  name: artist.name,
                ),
          enableFeedback: false,
          onLongPress: artist.id.isEmpty
              ? null
              : withLongPressHaptic(
                  () =>
                      unawaited(showArtistContextMenu(context, ref, artist.id)),
                ),
          onSecondaryTapDown: artist.id.isEmpty
              ? null
              : (details) => unawaited(
                  showArtistContextMenu(
                    context,
                    ref,
                    artist.id,
                    anchor: details.globalPosition,
                  ),
                ),
          child: Text(artist.name, style: textStyle),
        ),
      );
    }
    return widgets;
  }

  /// Keeps the original prominent title treatment, but steps it down only
  /// when that lets a long album name fit cleanly within two lines. Titles
  /// that still cannot fit at the smallest intentional display size retain
  /// the established ellipsis rather than making the header visually noisy.
  Widget _buildMobileAlbumTitle({
    required String title,
    required String copyText,
    required TextStyle? style,
  }) {
    final baseStyle = style ?? const TextStyle(fontSize: 32);
    return _HeaderRise(
      order: 0,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final baseFontSize = baseStyle.fontSize ?? 32;
          final minimumFontSize = max<double>(22, baseFontSize * 0.48);
          final textScaler = MediaQuery.textScalerOf(context);
          final direction = Directionality.of(context);
          final maxWidth =
              constraints.hasBoundedWidth && constraints.maxWidth > 0
              ? constraints.maxWidth
              : max<double>(0, MediaQuery.sizeOf(context).width - 32);

          bool fitsAt(double fontSize) {
            final painter = TextPainter(
              text: TextSpan(
                text: title,
                style: baseStyle.copyWith(fontSize: fontSize),
              ),
              textDirection: direction,
              textScaler: textScaler,
            )..layout(maxWidth: maxWidth);
            final fits = painter.computeLineMetrics().length <= 2;
            painter.dispose();
            return fits;
          }

          var resolvedFontSize = baseFontSize;
          final fitsBase = fitsAt(baseFontSize);
          final fitsMinimum = fitsAt(minimumFontSize);
          if (!fitsBase && fitsMinimum) {
            for (
              var candidate = baseFontSize - 1;
              candidate >= minimumFontSize;
              candidate -= 1
            ) {
              if (fitsAt(candidate)) {
                resolvedFontSize = candidate;
                break;
              }
            }
          }

          return GestureDetector(
            onLongPress: () => unawaited(_copyTitle(context, copyText)),
            child: Text(
              title,
              key: const ValueKey<String>('albumDetailMobileHeaderTitle'),
              style: baseStyle.copyWith(fontSize: resolvedFontSize),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          );
        },
      ),
    );
  }

  /// "Artist - Album", or just the album when the artist is unknown.
  String _copyText(AlbumsTableData details) {
    final artist = details.artistName?.trim() ?? '';
    return artist.isEmpty ? details.name : '$artist - ${details.name}';
  }

  Future<void> _copyTitle(BuildContext context, String text) async {
    final l10n = AppLocalizations.of(context)!;
    NavisHaptics.confirm(HapticCategory.likesAndAlerts);
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showAppNotice(
      context,
      message: l10n.albumDetailTitleCopied,
      level: AppNoticeLevel.success,
    );
  }

  /// Pre-processes [songs] into a flat list of render items.
  /// Inserts [_DiscHeader]s when the whole album ([allSongs], not just the
  /// filtered [songs]) has multiple distinct disc numbers.
  List<_AlbumRenderItem> _buildRenderItems(
    List<SongsTableData> songs,
    List<SongsTableData> allSongs,
  ) {
    if (songs.isEmpty) return const <_AlbumRenderItem>[];

    final discNumbers = <int>{};
    for (final song in allSongs) {
      discNumbers.add(song.discNumber ?? 1);
    }
    final isMultiDisc = discNumbers.length > 1;

    if (!isMultiDisc) {
      return songs.map((s) => _SongItem(song: s)).toList(growable: false);
    }

    final items = <_AlbumRenderItem>[];
    int? currentDisc;
    var isFirst = true;
    for (final song in songs) {
      final disc = song.discNumber ?? 1;
      if (disc != currentDisc) {
        items.add(_DiscHeader(discNumber: disc, isFirst: isFirst));
        currentDisc = disc;
        isFirst = false;
      }
      items.add(_SongItem(song: song));
    }
    return items;
  }

  /// The nav buttons' scrim disc (same alpha), fitted inside [child]'s own
  /// box so the layout does not change. Only drawn while the glyph shows.
  Widget _heroDisc(Widget child) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(
        alpha: (OfflineGlyphScope.maybeOf(context)?.offline ?? false)
            ? 0.35 * (1.0 - _headerProgress)
            : 0,
      ),
      shape: BoxShape.circle,
    ),
    child: child,
  );

  /// A circular nav button used in the mobile SliverAppBar leading/actions slots.
  /// Colors animate with scroll: white over art (expanded) → onSurface over
  /// surface (collapsed), controlled by [_headerProgress].
  Widget _buildAnimatedNavButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool isLoading = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final iconColor = Color.lerp(
      Colors.white,
      colorScheme.onSurface,
      _headerProgress,
    );
    final circleAlpha = 0.35 * (1.0 - _headerProgress);
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: circleAlpha),
          shape: BoxShape.circle,
        ),
        child: IconButton(
          tooltip: tooltip,
          icon: isLoading
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: iconColor,
                  ),
                )
              : Icon(icon, color: iconColor),
          onPressed: onPressed,
        ),
      ),
    );
  }

  /// Bottom-sheet context menu for the mobile album detail screen (3-dot button).
  Future<void> _showMobileAlbumContextMenu(
    AlbumsTableData details,
    List<SongsTableData> songs,
    int? albumRating,
    String coverArtHeroTag,
  ) async {
    await showNavisModalSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final l10n = AppLocalizations.of(context)!;
        final maxHeight = MediaQuery.of(sheetContext).size.height * 0.85;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  // Show album art
                  ListTile(
                    leading: const Icon(Icons.image_outlined),
                    title: Text(l10n.albumDetailMenuShowAlbumArt),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      unawaited(
                        showCoverArtViewer(
                          context,
                          coverArtId: details.coverArt,
                          revision: details.coverArtRevision ?? 0,
                          heroTag: coverArtHeroTag,
                          previewSize: 200,
                          isExternalSource: details.isExternal,
                        ),
                      );
                    },
                  ),
                  // Go to artist (only when artist is known)
                  if (details.artistId != null && details.artistId!.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(l10n.librarySongMenuOpenArtist),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        NavService.openArtistDetail(
                          context,
                          ref,
                          details.artistId!,
                          name: details.artistName,
                        );
                      },
                    ),
                  // Remote catalog records cannot be modified or downloaded.
                  if (!details.isExternal) ...<Widget>[
                    // Add to favorites (toggle star)
                    Consumer(
                      builder: (_, favRef, _) {
                        final currentlyStarred =
                            favRef
                                .watch(albumProvider(widget.albumId))
                                .asData
                                ?.value
                                ?.album
                                .starred !=
                            null;
                        return ListTile(
                          leading: Icon(
                            currentlyStarred
                                ? Icons.favorite
                                : Icons.favorite_border,
                          ),
                          title: Text(
                            currentlyStarred
                                ? l10n.actionLiked
                                : l10n.actionLike,
                          ),
                          onTap: () {
                            unawaited(_toggleStar(isStarred: currentlyStarred));
                          },
                        );
                      },
                    ),
                    // Rating
                    Consumer(
                      builder: (_, ratingRef, _) {
                        final currentRating =
                            ratingRef
                                .watch(albumRatingProvider(widget.albumId))
                                .asData
                                ?.value ??
                            albumRating;
                        return ListTile(
                          leading: const Icon(Icons.star_outline),
                          title: Text(l10n.ratingTitle),
                          subtitle: Text(l10n.ratingHint),
                          trailing: RatingWidget(
                            rating: currentRating,
                            compact: true,
                            onChanged: (next) {
                              unawaited(_updateAlbumRating(next));
                            },
                          ),
                        );
                      },
                    ),
                    // Add to playlist
                    ListTile(
                      leading: const Icon(Icons.playlist_add),
                      title: Text(l10n.librarySongMenuAddToPlaylist),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(
                          showAddToPlaylistSheet(
                            context,
                            ref,
                            songs.map((s) => s.id).toList(growable: false),
                          ),
                        );
                      },
                    ),
                    // Download album
                    Consumer(
                      builder: (_, dlRef, _) {
                        final isFullyDownloaded =
                            songs.isNotEmpty &&
                            songs.every(
                              (s) =>
                                  dlRef
                                      .watch(songDownloadStateProvider(s.id))
                                      .status ==
                                  SongDownloadStatus.downloaded,
                            );
                        if (isFullyDownloaded) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const Divider(height: 1),
                              ListTile(
                                leading: Icon(
                                  Icons.delete_outlined,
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
                                  unawaited(
                                    _deleteAllAlbumDownloads(context, songs),
                                  );
                                },
                              ),
                            ],
                          );
                        }
                        return ListTile(
                          leading: const Icon(Icons.download_outlined),
                          title: Text(l10n.albumDetailDownloadAction),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            unawaited(_downloadAlbumSongs(context));
                          },
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Downloads all tracks in the current album. No notice: the header's
  /// [AlbumDownloadBadge] shows the queued state and progress.
  Future<void> _downloadAlbumSongs(BuildContext ctx) async {
    final choice = await requestDownloadQuality(ctx, ref);
    if (choice == null || !ctx.mounted) return;
    await ref
        .read(downloadServiceProvider)
        .enqueueAlbum(
          widget.albumId,
          quality: choice.quality,
          format: choice.format,
        );
  }

  /// Shows a confirmation dialog and removes all downloaded tracks in [songs].
  Future<void> _deleteAllAlbumDownloads(
    BuildContext ctx,
    List<SongsTableData> songs,
  ) async {
    if (!ctx.mounted) return;
    await confirmAndRemoveDownloads(ctx, ref, [
      for (final song in songs) song.id,
    ]);
  }

  Widget _buildDiscHeader(
    BuildContext context,
    AppLocalizations l10n,
    int discNumber,
    bool isFirst,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!isFirst) const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.album_outlined,
                size: 16,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                l10n.albumDetailDiscHeader(discNumber),
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, indent: 16, endIndent: 16),
      ],
    );
  }
}

// ── About card ──────────────────────────────────────────────────────────────

/// The album's notes and source links behind one disclosure: collapsed it is
/// the heading with a one-line preview, expanded the full notes, the credit
/// line and the links. The whole header is the tap target.
class _AlbumAboutCard extends StatelessWidget {
  const new({
    required this.notes,
    required this.lastFmUrl,
    required this.musicBrainzUrl,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
  });

  /// Empty when the server sent no notes; likewise for the two links.
  final String notes;
  final String lastFmUrl;
  final String musicBrainzUrl;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasNotes = notes.isNotEmpty;
    final minHeight = resolveAdaptiveContextFor(context).useDesktopShell
        ? 40.0
        : 48.0;
    Widget link(String label, String url) => TextButton(
      onPressed: () => onOpen(url),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Flexible(child: Text(label)),
          const SizedBox(width: 4),
          const Icon(Icons.open_in_new, size: 16),
        ],
      ),
    );
    return Material(
      key: const ValueKey<String>('album-about-card'),
      color: colors.surfaceContainerHigh,
      shape: NavisShapeData.of(context).lgShape,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Semantics(
            key: const ValueKey<String>('album-about-header'),
            container: true,
            button: true,
            expanded: expanded,
            onTap: onToggle,
            child: InkWell(
              onTap: onToggle,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              l10n.albumDetailAboutSection,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 40,
                            height: 40,
                            child: Icon(
                              expanded ? Icons.expand_less : Icons.expand_more,
                            ),
                          ),
                        ],
                      ),
                      if (hasNotes && !expanded)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(
                            notes,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: MotionPolicy.of(context).surface,
            alignment: Alignment.topCenter,
            child: !expanded
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (hasNotes) ...<Widget>[
                          ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: ContentLayout.readingWidth,
                            ),
                            child: Text(
                              notes,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            l10n.albumDetailAboutCredit,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (lastFmUrl.isNotEmpty || musicBrainzUrl.isNotEmpty)
                          Wrap(
                            spacing: 8,
                            children: <Widget>[
                              if (lastFmUrl.isNotEmpty)
                                link(l10n.albumDetailLastFm, lastFmUrl),
                              if (musicBrainzUrl.isNotEmpty)
                                link(
                                  l10n.albumDetailMusicBrainz,
                                  musicBrainzUrl,
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

// ── Rating button ───────────────────────────────────────────────────────────

/// Matches the Material button height used by the surrounding actions.
const double _kRatingHeight = 40;

/// Collapsed: an outlined button showing a star icon with "Rate" or "n/5".
/// Expanded: an inline row of 5 tappable stars with hover-fill on desktop.
/// With [onOpen] it never expands: a tap hands over to the caller.
class _RatingButton extends StatefulWidget {
  const new({
    required this.rating,
    this.onChanged,
    this.onOpen,
    this.iconOnly = false,
    this.loading = false,
  });

  final int? rating;
  final ValueChanged<int>? onChanged;
  final VoidCallback? onOpen;
  final bool iconOnly;
  final bool loading;

  @override
  State<_RatingButton> createState() => _RatingButtonState();
}

class _RatingButtonState extends State<_RatingButton>
    with SingleTickerProviderStateMixin {
  int _hovered = 0;
  late AnimationController _ctrl;
  late Animation<double> _anim;

  // Approximate pill widths (px). Collapsed fits star icon + "Rate"/"3/5".
  static const double _kCollapsedWidth = 92;
  static const double _kIconOnlyWidth = 48;
  // 5 stars × 30px + close (28px) + horizontal padding (2×12) = 202px.
  static const double _kExpandedWidth = 202;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
  }

  @override
  void didUpdateWidget(_RatingButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The window became too narrow for the open stars.
    if (widget.onOpen != null && oldWidget.onOpen == null) _ctrl.value = 0;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _expand() {
    _ctrl.forward();
  }

  void _collapse() {
    unawaited(
      _ctrl.reverse().then((_) {
        if (mounted) {
          setState(() {
            _hovered = 0;
          });
        }
      }),
    );
  }

  void _confirm(int value) {
    // Tapping the current rating deselects it (sets to 0).
    final next = value == (widget.rating ?? 0) ? 0 : value;
    widget.onChanged!(next);
    _collapse();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    // The pill follows Corner Style: a stadium in Rounded, a rounded
    // rectangle in Soft and Square.
    final pillRadius = min(
      NavisShapeData.of(context).control,
      _kRatingHeight / 2,
    );
    final hasRating = (widget.rating ?? 0) > 0;
    final effective = widget.rating ?? 0;
    // The collapsed label is helpful at ordinary text sizes, but forcing it
    // into the fixed touch target makes the action overflow at large text
    // scales. The star retains the action, while its tooltip and semantics
    // preserve its name for discovery.
    final showCollapsedLabel =
        !widget.iconOnly && MediaQuery.textScalerOf(context).scale(13) <= 16.9;
    // The star alone says nothing about the rating to a screen reader.
    final hiddenRating = hasRating
        ? l10n.ratingValueShort(widget.rating!)
        : null;
    if (widget.onOpen != null && !showCollapsedLabel) {
      return IconButton(
        tooltip: l10n.ratingTitle,
        onPressed: widget.onOpen,
        // The pill as drawn elsewhere, inside a 48 px tap target.
        style: IconButton.styleFrom(
          backgroundColor: cs.surfaceContainerHigh,
          fixedSize: const Size(_kIconOnlyWidth, _kRatingHeight),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(pillRadius),
          ),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
        icon: Semantics(
          label: l10n.ratingTitle,
          value: hiddenRating,
          child: Icon(
            hasRating ? Icons.star_rounded : Icons.star_border_rounded,
            size: 16,
            color: hasRating ? cs.secondary : cs.onSurfaceVariant,
          ),
        ),
      );
    }
    final collapsedWidth = showCollapsedLabel
        ? _kCollapsedWidth
        : _kIconOnlyWidth;

    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final t = _anim.value;
        final w = collapsedWidth + (_kExpandedWidth - collapsedWidth) * t;

        // Collapsed label fades out in the first 40% of the expansion.
        final labelOpacity = (1.0 - t / 0.4).clamp(0.0, 1.0);
        // Stars fade in starting at 30% of the expansion.
        final starsOpacity = ((t - 0.3) / 0.7).clamp(0.0, 1.0);

        return SizedBox(
          width: w,
          height: _kRatingHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(pillRadius),
              color: cs.surfaceContainerHigh,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(pillRadius),
              child: Material(
                color: Colors.transparent,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // ── Expanded: stars + close ───────────────────────────
                    if (t > 0)
                      Opacity(
                        opacity: starsOpacity,
                        child: OverflowBox(
                          maxWidth: _kExpandedWidth,
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 1; i <= 5; i++)
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  onEnter: (_) => setState(() => _hovered = i),
                                  onExit: (_) => setState(() => _hovered = 0),
                                  child: GestureDetector(
                                    onTap: widget.loading
                                        ? null
                                        : () => _confirm(i),
                                    child: SizedBox(
                                      width: 30,
                                      height: _kRatingHeight,
                                      child: Center(
                                        child: AnimatedSwitcher(
                                          duration: const Duration(
                                            milliseconds: 120,
                                          ),
                                          transitionBuilder: (child, anim) =>
                                              ScaleTransition(
                                                scale: anim,
                                                child: child,
                                              ),
                                          child: Icon(
                                            (_hovered > 0
                                                    ? i <= _hovered
                                                    : i <= effective)
                                                ? Icons.star_rounded
                                                : Icons.star_border_rounded,
                                            key: ValueKey(
                                              _hovered > 0
                                                  ? i <= _hovered
                                                  : i <= effective,
                                            ),
                                            size: 20,
                                            color:
                                                (_hovered > 0
                                                    ? i <= _hovered
                                                    : i <= effective)
                                                ? cs.secondary
                                                : cs.onSurfaceVariant
                                                      .withValues(alpha: 0.4),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              const SizedBox(width: 2),
                              if (widget.loading)
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: cs.secondary,
                                  ),
                                )
                              else
                                InkResponse(
                                  onTap: _collapse,
                                  radius: 14,
                                  child: Icon(
                                    Icons.close,
                                    size: 14,
                                    color: cs.onSurfaceVariant.withValues(
                                      alpha: 0.6,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ), // OverflowBox
                      ),
                    // ── Collapsed: label ─────────────────────────────────
                    if (t < 1.0)
                      Opacity(
                        opacity: labelOpacity,
                        child: Semantics(
                          button: true,
                          label: l10n.ratingTitle,
                          child: Tooltip(
                            message: l10n.ratingTitle,
                            child: InkWell(
                              onTap: widget.loading
                                  ? null
                                  : widget.onOpen ?? _expand,
                              borderRadius: BorderRadius.circular(pillRadius),
                              child: SizedBox(
                                width: collapsedWidth,
                                height: _kRatingHeight,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      hasRating
                                          ? Icons.star_rounded
                                          : Icons.star_border_rounded,
                                      size: 16,
                                      color: hasRating
                                          ? cs.secondary
                                          : cs.onSurfaceVariant,
                                    ),
                                    if (showCollapsedLabel) ...<Widget>[
                                      const SizedBox(width: 6),
                                      Text(
                                        hasRating
                                            ? l10n.ratingValueShort(
                                                widget.rating!,
                                              )
                                            : l10n.ratingActionLabel,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: hasRating
                                              ? cs.secondary
                                              : cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── Render-item types for disc-grouped track lists ─────────────────────────

enum _AlbumSongContextAction {
  playNow,
  addQueue,
  playNext,
  toggleLike,
  rate,
  openArtist,
  addToPlaylist,
  download,
  deleteDownload,
}

class _AlbumSongMoreButton extends StatefulWidget {
  const new({required this.onPressed});

  final void Function(Offset? anchor, BuildContext anchorContext) onPressed;

  @override
  State<_AlbumSongMoreButton> createState() => _AlbumSongMoreButtonState();
}

class _AlbumSongMoreButtonState extends State<_AlbumSongMoreButton> {
  Offset? _anchor() {
    if (!isDesktopRuntime) return null;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox) return null;
    return renderObject.localToGlobal(renderObject.size.center(Offset.zero));
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: MaterialLocalizations.of(context).showMenuTooltip,
      icon: const Icon(Icons.more_vert),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      onPressed: () => widget.onPressed(_anchor(), context),
    );
  }
}

sealed class _AlbumRenderItem {
  const new();
}

final class _DiscHeader extends _AlbumRenderItem {
  const new({required this.discNumber, required this.isFirst});
  final int discNumber;
  final bool isFirst;
}

final class _SongItem extends _AlbumRenderItem {
  const new({required this.song});
  final SongsTableData song;
}

String? _nonBlank(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// The page's pane width, floored to the layout thresholds so dependents
/// rebuild only when a threshold is crossed.
class _PaneWidthScope extends InheritedWidget {
  const _PaneWidthScope({required this.floor, required super.child});

  final double floor;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PaneWidthScope>()!.floor;

  @override
  bool updateShouldNotify(_PaneWidthScope old) => floor != old.floor;
}

/// Fades and lifts an album header block into place while the page's route
/// arrives (order 0 = title and artist, 1 = actions, 0.17 route-progress apart),
/// replacing the cover Hero. Forward only, and latched once the route has
/// completed, so pop and the iOS back swipe never move it. The widget structure
/// never changes, so the child keeps its state when the rise ends.
class _HeaderRise extends StatefulWidget {
  const _HeaderRise({required this.order, required this.child});

  final int order;
  final Widget child;

  @override
  State<_HeaderRise> createState() => _HeaderRiseState();
}

class _HeaderRiseState extends State<_HeaderRise> {
  bool _sawForward = false;
  bool _arrived = false;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final animation = route?.animation ?? kAlwaysCompleteAnimation;
    final interval = Interval(
      widget.order * 0.17,
      1,
      curve: Curves.easeOutCubic,
    );
    return AnimatedBuilder(
      animation: animation,
      child: widget.child,
      builder: (context, child) {
        final status = animation.status;
        if (status == AnimationStatus.forward) {
          _sawForward = true;
        } else if (status == AnimationStatus.completed &&
            (_sawForward || !(route?.offstage ?? false))) {
          // Done rising, or built after the route finished (late data): a
          // back-swipe drag reads as forward and must not move it. Only the
          // route's first offstage build reports completed before its push.
          _arrived = true;
        }
        final t = _arrived || status != AnimationStatus.forward
            ? 1.0
            : interval.transform(animation.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 12 * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}
