import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/song_context_menu.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/features/library/presentation/library_list_rows.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/features/player/presentation/play_song_in_collection.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/utils/search_text.dart';

/// What the Downloaded page's "Downloading" section shows for a queue.
class DownloadingSummary {
  const new({
    required this.rows,
    required this.waiting,
    required this.collapsed,
    required this.active,
    required this.percent,
  });

  /// At most two rows, downloading ones first.
  final List<DownloadQueueTableData> rows;

  /// In-progress items beyond [rows].
  final int waiting;

  /// More than [collapseAbove] transfers run: one summary line replaces rows.
  final bool collapsed;

  /// Transfers running right now.
  final int active;

  /// Mean progress of the running transfers, 0 to 100.
  final int percent;

  static const int collapseAbove = 3;
  static const int maxRows = 2;

  bool get isEmpty => rows.isEmpty;
}

/// Failed and finished items belong to the Queue tab, not here.
DownloadingSummary summarizeDownloading(List<DownloadQueueTableData> queue) {
  final running = queue
      .where((i) => i.status == DownloadStatus.downloading)
      .toList(growable: false);
  final inProgress = <DownloadQueueTableData>[
    ...running,
    ...queue.where(
      (i) =>
          i.status == DownloadStatus.queued ||
          i.status == DownloadStatus.paused,
    ),
  ];
  final mean = running.isEmpty
      ? 0.0
      : running.fold<double>(0, (sum, i) => sum + i.progress) / running.length;
  return DownloadingSummary(
    rows: inProgress.take(DownloadingSummary.maxRows).toList(growable: false),
    waiting: (inProgress.length - DownloadingSummary.maxRows).clamp(
      0,
      inProgress.length,
    ),
    collapsed: running.length > DownloadingSummary.collapseAbove,
    active: running.length,
    percent: (mean * 100).round().clamp(0, 100),
  );
}

/// The Library Downloaded page: permanent downloads, the downloads in
/// progress and a collapsible storage breakdown.
class DownloadedTabContent extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.scrollController,
    this.typeFilterQuery = '',
    this.onClearTypeFilter,
  });

  final ScrollController? scrollController;

  /// The Library type-to-filter query (desktop). Touch layouts filter with
  /// their own search field instead.
  final String typeFilterQuery;

  final VoidCallback? onClearTypeFilter;

  @override
  ConsumerState<DownloadedTabContent> createState() =>
      _DownloadedTabContentState();
}

class _DownloadedTabContentState extends ConsumerState<DownloadedTabContent> {
  final TextEditingController _filterController = TextEditingController();

  // Not remembered: the breakdown is closed on every visit.
  bool _storageOpen = false;

  String get _query =>
      (widget.typeFilterQuery.isNotEmpty
              ? widget.typeFilterQuery
              : _filterController.text)
          .trim();

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  void _clearFilter() {
    _filterController.clear();
    widget.onClearTypeFilter?.call();
    setState(() {});
  }

  Future<void> _play(List<SongsTableData> songs, {bool shuffle = false}) async {
    if (songs.isEmpty) return;
    final toQueue = List<SongsTableData>.of(songs);
    if (shuffle) toQueue.shuffle();
    try {
      await ref
          .read(queueProvider.notifier)
          .replaceWithTableData(
            toQueue,
            autoPlay: true,
            originalOrder: shuffle ? songs.map((s) => s.id).toList() : null,
          );
    } on Object {
      if (!mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.playbackActionFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final tracksAsync = ref.watch(permanentCachedTracksProvider);
    final songsAsync = ref.watch(downloadRelatedSongsProvider);
    final songsById = songsAsync.asData?.value;
    // The user's first visible page, never this one.
    final browseTarget = ref
        .watch(visibleLibrarySectionsProvider)
        .where((s) => s != LibrarySection.downloaded)
        .firstOrNull;

    return AsyncBody(
      value: tracksAsync,
      loading: const ShimmerListPage(count: 8, songRows: true, songBadge: true),
      errorTitle: l10n.downloadsErrorLoadingQueue,
      onRetry: () => ref.invalidate(permanentCachedTracksProvider),
      data: (tracks) {
        // Songs not loaded yet must not read as "nothing downloaded".
        if (tracks.isNotEmpty && songsById == null && songsAsync.isLoading) {
          return const ShimmerListPage(
            count: 8,
            songRows: true,
            songBadge: true,
          );
        }
        // A download whose song row is gone keeps its row, titled by its id
        // like the Downloads screen does.
        final rows = <(CachedTracksTableData, SongsTableData)>[
          for (final t in tracks)
            (t, songsById?[t.songId] ?? _songlessDownload(t)),
        ];
        final query = _query;
        final normalized = normalizeSearchText(query);
        final filtered = query.isEmpty
            ? rows
            : rows
                  .where(
                    (r) => searchTextMatches(normalized, [
                      r.$2.title,
                      ...songArtistSearchFields(r.$2.artists, r.$2.artistName),
                      r.$2.albumName,
                    ]),
                  )
                  .toList(growable: false);
        final songs = filtered.map((r) => r.$2).toList(growable: false);
        // The queue drops ids without a song row (and stops playback when the
        // first one is missing), so only real songs play.
        final playable = songs
            .where((s) => songsById?.containsKey(s.id) ?? false)
            .toList(growable: false);
        final playableIds = playable.map((s) => s.id).toList(growable: false);
        final tableColumns = _downloadedTableColumns(l10n);
        // An empty page has nothing to search, play or size: no toolbar. A
        // hidden toolbar must not keep filtering rows that appear later.
        final showToolbar = tracks.isNotEmpty;
        if (!showToolbar && _filterController.text.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _filterController.clear();
            setState(() {});
          });
        }

        final body = LayoutBuilder(
          builder: (context, constraints) {
            final padding = ContentLayout.padding(constraints.maxWidth);
            final width = (constraints.maxWidth - padding * 2).clamp(
              0.0,
              double.infinity,
            );
            final compact = width < kAdaptiveMediumWidth;
            final tablePadding = EdgeInsets.symmetric(horizontal: padding);
            return CustomScrollView(
              key: const PageStorageKey<String>('library-downloaded'),
              controller: widget.scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: <Widget>[
                if (_storageOpen && showToolbar)
                  SliverToBoxAdapter(child: _StoragePanel(tracks: tracks)),
                SliverToBoxAdapter(
                  child: _DownloadingSection(
                    compact: compact,
                    showSongsHeader: filtered.isNotEmpty,
                  ),
                ),
                if (tracks.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      title: l10n.libraryDownloadedEmptyTitle,
                      subtitle: l10n.libraryDownloadedEmptySubtitle,
                      icon: Icons.download_done_outlined,
                      action: browseTarget == null
                          ? null
                          : FilledButton.tonalIcon(
                              style: NavisColorStyleData.tonalStyleOf(context),
                              key: const ValueKey<String>(
                                'downloadedBrowseAlbums',
                              ),
                              onPressed: () => NavService.openLibrarySection(
                                context,
                                ref,
                                browseTarget,
                              ),
                              icon: const Icon(Icons.library_music_outlined),
                              label: Text(
                                l10n.libraryDownloadedBrowse(
                                  _sectionLabel(l10n, browseTarget),
                                ),
                              ),
                            ),
                    ),
                  )
                else if (filtered.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: FilterNoResults(query: query, onClear: _clearFilter),
                  )
                else ...<Widget>[
                  if (desktopMode)
                    SliverToBoxAdapter(
                      child: LibraryTableHeader(
                        columns: tableColumns,
                        actionsWidth: kLibraryTableArtistActions,
                        padding: tablePadding,
                      ),
                    ),
                  SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final (track, song) = filtered[index];
                      final playIndex = playableIds.indexOf(song.id);
                      return _DownloadedSongRow(
                        key: ValueKey<String>('downloaded-${song.id}'),
                        song: song,
                        track: track,
                        // Not on the server: listed, but the queue would drop
                        // it.
                        songless: playIndex < 0,
                        table: desktopMode,
                        columns: tableColumns,
                        padding: tablePadding,
                        // The State's context and ref: the row and the list
                        // can be gone by the time an entry is chosen.
                        onMenu: (anchor) => showSongContextMenu(
                          this.context,
                          ref,
                          song,
                          anchor: anchor,
                        ),
                        onTap: () => playSongIdInCollection(
                          ref,
                          playableIds,
                          playIndex,
                          expandMatchFlows: true,
                        ),
                      );
                    }, childCount: filtered.length),
                  ),
                ],
              ],
            );
          },
        );
        if (!showToolbar) return body;

        // "214 songs · 6.2 GB" is the storage toggle.
        final stats = ref.watch(permanentCacheStatsProvider).asData?.value;
        final count = stats == null
            ? null
            : l10n.libraryDownloadedStorageToggle(
                stats.trackCount,
                formatBytes(stats.totalBytes),
              );
        void toggleStorage() => setState(() => _storageOpen = !_storageOpen);
        final actions = EntityActionBar(
          compact: !desktopMode,
          onPlay: () => _play(playable),
          onShuffle: () => _play(playable, shuffle: true),
        );
        const countKey = ValueKey<String>('downloadedStorageToggle');
        if (desktopMode) {
          return LibraryDesktopPage(
            title: librarySectionLabel(l10n, LibrarySection.downloaded),
            count: count,
            countKey: countKey,
            onCountTap: toggleStorage,
            countExpanded: _storageOpen,
            controller: _filterController,
            hint: l10n.libraryDownloadedFilterHint,
            typedQuery: widget.typeFilterQuery,
            onChanged: (_) => setState(() {}),
            onClear: _clearFilter,
            onClearTyped: () => widget.onClearTypeFilter?.call(),
            actions: <Widget>[actions],
            capWidth: true,
            child: body,
          );
        }
        return Column(
          children: <Widget>[
            LibraryToolbar(
              // Rows sit on the fixed 16 inset, like the Albums list.
              inset: 16,
              count: count,
              countKey: countKey,
              onCountTap: toggleStorage,
              countExpanded: _storageOpen,
              controller: _filterController,
              hint: l10n.libraryDownloadedFilterHint,
              onChanged: (_) => setState(() {}),
              onClear: _clearFilter,
              actions: <Widget>[actions],
            ),
            Expanded(child: body),
          ],
        );
      },
    );
  }
}

/// A display row for a download whose song row is gone: the id as the title,
/// like the Downloads screen.
SongsTableData _songlessDownload(CachedTracksTableData track) => SongsTableData(
  id: track.songId,
  title: track.songId,
  artistName: '',
  isProvisional: false,
  isExternal: false,
);

String _sectionLabel(AppLocalizations l10n, LibrarySection section) =>
    switch (section) {
      LibrarySection.albums => l10n.libraryTabAlbums,
      LibrarySection.liked => l10n.libraryTabLiked,
      LibrarySection.artists => l10n.libraryTabArtists,
      LibrarySection.genres => l10n.libraryTabGenres,
      LibrarySection.playlists => l10n.navPlaylists,
      LibrarySection.radio => l10n.navRadio,
      LibrarySection.downloaded => l10n.downloadsTabDownloaded,
    };

/// "Downloading" above the songs: queue rows, or one line past three
/// running transfers. Both open the Queue tab of Downloads.
class _DownloadingSection extends ConsumerWidget {
  const new({required this.compact, required this.showSongsHeader});

  final bool compact;

  /// Songs follow: a "Songs" header tells the two lists apart.
  final bool showSongsHeader;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watched here so queue progress rebuilds only this section.
    final summary = summarizeDownloading(
      ref.watch(downloadQueueProvider).asData?.value ??
          const <DownloadQueueTableData>[],
    );
    if (summary.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    void openQueue() =>
        NavService.openSettingsPage(context, ref, SettingsPage.downloads);
    final songsHeader = showSongsHeader
        ? NavisSectionHeader(
            title: l10n.libraryDownloadedSongsTitle,
            compact: compact,
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 4),
          )
        : null;
    if (summary.collapsed) {
      return Column(
        key: const ValueKey<String>('downloadedDownloadingSummary'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ListTile(
            minTileHeight: kLibraryListRowHeight,
            leading: const Icon(Icons.download_outlined),
            title: Text(
              l10n.libraryDownloadedDownloadingSummary(
                summary.active,
                summary.percent,
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: openQueue,
          ),
          ?songsHeader,
        ],
      );
    }
    return Column(
      key: const ValueKey<String>('downloadedDownloadingSection'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        NavisSectionHeader(
          title: l10n.libraryDownloadedDownloadingTitle,
          compact: compact,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 4),
          onSeeAll: openQueue,
        ),
        for (final item in summary.rows) DownloadQueueItemTile(item: item),
        if (summary.waiting > 0)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
            child: Text(
              l10n.libraryDownloadedMoreWaiting(summary.waiting),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ?songsHeader,
      ],
    );
  }
}

/// The wide table's columns: Title, Artist, Album, Format, Size, Time.
List<LibraryTableColumn> _downloadedTableColumns(AppLocalizations l10n) =>
    <LibraryTableColumn>[
      LibraryTableColumn(
        id: 'title',
        label: l10n.trackColumnTitle,
        flex: 4,
        sorted: true,
      ),
      LibraryTableColumn(id: 'artist', label: l10n.trackColumnArtist, flex: 3),
      LibraryTableColumn(id: 'album', label: l10n.trackColumnAlbum, flex: 3),
      LibraryTableColumn(
        id: 'format',
        label: l10n.downloadsColumnFormat,
        width: 72,
      ),
      LibraryTableColumn(
        id: 'size',
        label: l10n.mediaInfoSize,
        width: 88,
        numeric: true,
      ),
      LibraryTableColumn(
        id: 'time',
        label: l10n.trackColumnDuration,
        width: 72,
        numeric: true,
      ),
    ];

/// One download: a 64 px touch row (cover, title, "Artist · FORMAT · size",
/// ⋯) or, [table], a wide table row with the columns of the header. A
/// [songless] download (no song row) is listed but neither plays nor opens a
/// menu.
class _DownloadedSongRow extends ConsumerWidget {
  const new({
    super.key,
    required this.song,
    required this.track,
    required this.songless,
    required this.table,
    required this.columns,
    required this.padding,
    required this.onTap,
    required this.onMenu,
  });

  final SongsTableData song;
  final CachedTracksTableData track;
  final bool songless;
  final bool table;
  final List<LibraryTableColumn> columns;
  final EdgeInsetsGeometry padding;
  final VoidCallback onTap;

  /// Opens the song menu; [anchor] is null for the touch sheet.
  final void Function(Offset? anchor) onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(songPlaybackIndicatorStateProvider(song.id));
    final density = NavisDensityScope.of(context);
    final format = track.format.toUpperCase();
    final size = formatBytes(track.fileSize);
    final cover = ArtworkPlaybackMarker(
      state: playback,
      child: CoverArtImage(
        coverArtId: song.coverArt,
        revision: song.coverArtRevision ?? 0,
        size: 96,
        width: !table && density.compact ? 36 : 40,
        height: !table && density.compact ? 36 : 40,
        shape: ArtworkShapeRole.cover,
        isExternalSource: song.isExternal,
        remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
      ),
    );
    final row = table
        ? LibraryTableRow(
            padding: padding,
            cover: cover,
            columns: columns,
            cells: <Widget>[
              LibraryTableText(song.title),
              LibraryTableText(
                songArtistLine(song.artists, song.artistName) ?? '',
                muted: true,
              ),
              LibraryTableText(song.albumName ?? '', muted: true),
              LibraryTableText(format, muted: true),
              LibraryTableText(size, muted: true),
              LibraryTableText(
                formatSeconds(song.duration, fallback: ''),
                muted: true,
              ),
            ],
            actionsWidth: kLibraryTableArtistActions,
            actions: <Widget>[
              if (!songless)
                LibraryMoreButton(
                  key: ValueKey<String>('downloaded-song-more-${song.id}'),
                  onPressed: onMenu,
                ),
            ],
            onTap: songless ? null : onTap,
            onSecondaryTapDown: songless
                ? null
                : (details) => onMenu(details.globalPosition),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: NavisSpace.sm),
            child: ListTile(
              dense: density.compact,
              minTileHeight: density.compact ? null : kLibraryListRowHeight,
              // Two text lines plus this padding fill the 64 row.
              minVerticalPadding: density.compact ? null : 10,
              visualDensity: density.compact ? VisualDensity.compact : null,
              selected: playback.isSelected,
              leading: cover,
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                <String>[
                  if (song.artistName case final artist? when artist.isNotEmpty)
                    artist,
                  format,
                  size,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: songless ? null : LibraryMoreButton(onPressed: onMenu),
              shape: NavisShapeData.of(context).mdShape,
              onTap: songless ? null : onTap,
              enableFeedback: false,
              onLongPress: songless
                  ? null
                  : withLongPressHaptic(() => onMenu(null)),
            ),
          );
    return SongPlaybackSemantics(state: playback, child: row);
  }
}

/// Format bar and legend of the permanent downloads, plus a link to the
/// download settings. Grouped from the same tracks the page lists.
class _StoragePanel extends ConsumerWidget {
  const new({required this.tracks});

  final List<CachedTracksTableData> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final free = ref.watch(downloadFreeBytesProvider).asData?.value;
    final bytes = <String, int>{};
    final counts = <String, int>{};
    for (final t in tracks) {
      final format = t.format.toUpperCase();
      bytes[format] = (bytes[format] ?? 0) + t.fileSize;
      counts[format] = (counts[format] ?? 0) + 1;
    }
    final formats = bytes.keys.toList()
      ..sort((a, b) => bytes[b]!.compareTo(bytes[a]!));
    final total = bytes.values.fold<int>(0, (a, b) => a + b);
    final palette = <Color>[
      scheme.primary,
      scheme.tertiary,
      scheme.secondary,
      scheme.outline,
    ];
    Color colorOf(int i) => palette[i % palette.length];
    return Padding(
      key: const ValueKey<String>('downloadedStoragePanel'),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            free == null
                ? l10n.libraryDownloadedStorageUsed(formatBytes(total))
                : '${l10n.libraryDownloadedStorageUsed(formatBytes(total))}'
                      ' · ${l10n.libraryDownloadedStorageFree(formatBytes(free))}',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          if (total > 0)
            ClipRRect(
              borderRadius: NavisRadius.xsAll,
              child: SizedBox(
                height: 8,
                child: Row(
                  children: <Widget>[
                    for (var i = 0; i < formats.length; i++)
                      Expanded(
                        flex: bytes[formats[i]]!.clamp(1, total),
                        child: ColoredBox(color: colorOf(i)),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: <Widget>[
              for (var i = 0; i < formats.length; i++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.circle, size: 10, color: colorOf(i)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        l10n.libraryDownloadedStorageFormat(
                          formats[i],
                          formatBytes(bytes[formats[i]]!),
                          counts[formats[i]]!,
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey<String>('downloadedStorageSettings'),
              onPressed: () => NavService.openDownloadSettings(context, ref),
              child: Text(l10n.libraryDownloadedStorageSettings),
            ),
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}
