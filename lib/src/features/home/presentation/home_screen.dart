import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/content_shelf.dart';
import 'package:navis/src/common_widgets/mouse_drag_scroll.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_refresh_indicator.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport, RenderBox;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_card.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/library/presentation/genre_providers.dart';
import 'package:drift/drift.dart' show Value;
import 'package:navis/src/features/home/presentation/home_shelves.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/common_widgets/home_notice_card.dart';
import 'package:navis/src/common_widgets/album_context_menu.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/common_widgets/song_context_menu.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/common_widgets/track_list_tile.dart';
import 'package:navis/src/common_widgets/track_match_status_label.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/common_widgets/error_state.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/changelog/presentation/changelog_discovery_card.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/home/domain/home_section_ids.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
import 'package:navis/src/features/home/domain/new_releases.dart';
import 'package:navis/src/features/home/presentation/home_deezer_providers.dart';
import 'package:navis/src/features/home/presentation/home_new_releases.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/integrations/presentation/integrations_notice_card.dart';
import 'package:navis/src/features/home/presentation/home_scroll_provider.dart';
import 'package:navis/src/features/home/presentation/recommendation_auto_advance.dart';
import 'package:navis/src/features/home/presentation/trending_detail_screen.dart';
import 'package:navis/src/routing/home_activity_scope.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart'
    show quickSearchOverlayVisibleProvider;
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/library/domain/artist_top_track.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/liked_playback_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/play_song_in_collection.dart';
import 'package:navis/src/features/player/data/recommendation_service.dart';
import 'package:navis/src/features/player/presentation/personal_radio_notifier.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/settings/domain/update_delivery.dart';
import 'package:navis/src/features/settings/domain/update_info.dart';
import 'package:navis/src/features/settings/presentation/update_dialog.dart';
import 'package:navis/src/features/settings/presentation/update_pull_check.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/theme/eased_fade.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/external_url.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/common_widgets/artwork_scrim.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';

export 'package:navis/src/features/home/domain/home_section_ids.dart';

part 'home_support_widgets.dart';
part 'you_might_like_widgets.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class ListenBrainzWeeklyDetailScreen extends ConsumerStatefulWidget {
  const new({required this.sourcePatch, super.key});

  final String sourcePatch;

  @override
  ConsumerState<ListenBrainzWeeklyDetailScreen> createState() =>
      _ListenBrainzWeeklyDetailScreenState();
}

class _ListenBrainzWeeklyDetailScreenState
    extends ConsumerState<ListenBrainzWeeklyDetailScreen> {
  ListenBrainzDiscoverPlaylist? _cachedPlaylist;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final playlistsAsync = ref.watch(listenBrainzDiscoverStreamProvider);
    final playlists = playlistsAsync.asData?.value;
    final latest = playlists
        ?.where(
          (playlist) => playlist.playlist.sourcePatch == widget.sourcePatch,
        )
        .firstOrNull;
    if (latest != null) {
      _cachedPlaylist = latest;
    }
    final playlist = latest ?? _cachedPlaylist;
    final title = switch (widget.sourcePatch) {
      'weekly-jams' => l10n.weeklyPlaylistJamsTitle,
      'weekly-exploration' => l10n.weeklyPlaylistExplorationTitle,
      _ => l10n.weeklyPlaylistTitle,
    };
    final adaptiveContext = resolveAdaptiveContextFor(context);

    final Widget body;
    if (playlist != null) {
      body = _ListenBrainzWeeklyDetailContent(
        key: ValueKey<String>('listenbrainz-weekly-${widget.sourcePatch}'),
        playlist: playlist,
      );
    } else if (playlistsAsync.hasError) {
      body = ErrorState(
        title: l10n.weeklyPlaylistLoadError,
        onRetry: () {
          ref
              .read(listenBrainzDiscoverRefreshEpochProvider.notifier)
              .refreshFull();
        },
      );
    } else if (playlistsAsync.hasValue) {
      body = EmptyState(
        icon: Icons.auto_awesome_outlined,
        title: l10n.weeklyPlaylistUnavailableTitle,
        subtitle: l10n.weeklyPlaylistUnavailableSubtitle,
        action: FilledButton.tonal(
          style: NavisColorStyleData.tonalStyleOf(context),
          onPressed: () {
            ref
                .read(listenBrainzDiscoverRefreshEpochProvider.notifier)
                .refreshFull();
          },
          child: Text(l10n.commonRetry),
        ),
      );
    } else {
      body = const ShimmerListPage(count: 8, leadingSize: 56);
    }

    return Scaffold(
      appBar: (adaptiveContext.useDesktopShell || playlist == null)
          ? AppBar(
              title: adaptiveContext.useDesktopShell && playlist != null
                  ? null
                  : Text(title),
            )
          : null,
      body: body,
    );
  }
}

class _ListenBrainzWeeklyDetailContent extends ConsumerStatefulWidget {
  const new({required this.playlist, super.key});

  final ListenBrainzDiscoverPlaylist playlist;

  @override
  ConsumerState<_ListenBrainzWeeklyDetailContent> createState() =>
      _ListenBrainzWeeklyDetailContentState();
}

class _ListenBrainzWeeklyDetailContentState
    extends ConsumerState<_ListenBrainzWeeklyDetailContent> {
  DownloadQualityChoice? _pendingDownloadChoice;
  final Set<String> _downloadIntentQueuedSongIds = <String>{};
  final ScrollController _scrollController = ScrollController();
  double _headerProgress = 0;
  double _screenWidth = 0;

  ListenBrainzDiscoverPlaylist get playlist => widget.playlist;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_ListenBrainzWeeklyDetailContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playlist.playlist.identifier !=
        widget.playlist.playlist.identifier) {
      _pendingDownloadChoice = null;
      _downloadIntentQueuedSongIds.clear();
    }
  }

  void _onScroll() {
    final maxScroll = math.max(1, _screenWidth - kToolbarHeight).toDouble();
    final newProgress = (_scrollController.offset / maxScroll)
        .clamp(0, 1)
        .toDouble();
    if ((newProgress - _headerProgress).abs() > 0.001) {
      setState(() => _headerProgress = newProgress);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final serverSongs = _serverSongs;
    _enqueuePendingDownloads(serverSongs);

    if (adaptiveContext.useDesktopShell) {
      // Cover and padding follow the window height band; tall is the original.
      final heightClass = desktopHeightClassOf(context);
      final shortHeader = heightClass == DesktopHeightClass.short;
      final artSize = heightClass.pick<double>(
        short: 140,
        regular: 200,
        tall: 260,
      );
      return SafeArea(
        bottom: false,
        child: DesktopFrame(
          layoutClass: resolveDesktopLayoutClass(
            MediaQuery.sizeOf(context).width,
          ),
          padding: EdgeInsets.zero,
          // The header is the first sliver: it scrolls away with the tracks.
          child: CustomScrollView(
            slivers: <Widget>[
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    ColoredBox(
                      key: const ValueKey<String>(
                        'listenBrainzWeeklyDesktopHeader',
                      ),
                      color: colors.surfaceContainerHigh,
                      child: Padding(
                        padding: shortHeader
                            ? const EdgeInsets.fromLTRB(24, 12, 24, 12)
                            : const EdgeInsets.fromLTRB(24, 24, 24, 20),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            SizedBox.square(
                              dimension: artSize,
                              child: _ListenBrainzArtwork(
                                playlist: playlist,
                                size: artSize,
                              ),
                            ),
                            SizedBox(width: shortHeader ? 16 : 28),
                            Expanded(
                              child: _VirtualAlbumHeaderText(
                                playlist: playlist,
                                textAlign: TextAlign.start,
                                titleStyle:
                                    (shortHeader
                                            ? textTheme.headlineLarge
                                            : textTheme.displaySmall)
                                        ?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          height: 1.1,
                                        ),
                                metadataStyle: textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                                actions: _buildActions(serverSongs),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      height: 28,
                      // Flat: a hard step to the solid end colour.
                      decoration: NavisColorStyleData.of(context).flatSurfaces
                          ? BoxDecoration(color: colors.surface)
                          : BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: <Color>[
                                  colors.surfaceContainerHigh,
                                  colors.surface,
                                ],
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              _buildTrackSliver(compact: false),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        ),
      );
    }

    if (adaptiveContext.useCompactWideLandscape) {
      return SafeArea(
        left: false,
        right: false,
        child: Row(
          key: const ValueKey<String>('albumDetailCompactWideSplitPane'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: 236,
              child: Material(
                color: colors.surfaceContainerHigh,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      IconButton(
                        tooltip: MaterialLocalizations.of(context)
                            .backButtonTooltip,
                        onPressed: () => NavService.back(context),
                        icon: const Icon(Icons.arrow_back),
                      ),
                      const SizedBox(height: 4),
                      Center(
                        child: SizedBox.square(
                          dimension: 168,
                          child: _ListenBrainzArtwork(
                            playlist: playlist,
                            size: 168,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _VirtualAlbumHeaderText(
                        playlist: playlist,
                        textAlign: TextAlign.start,
                        titleStyle: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                        metadataStyle: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        compact: true,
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
              child: CustomScrollView(
                slivers: <Widget>[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 6, 8, 2),
                      child: _buildActions(serverSongs, iconOnly: true),
                    ),
                  ),
                  _buildTrackSliver(compact: true),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    _screenWidth = screenWidth;
    final flatArtworkText = NavisColorStyleData.of(context).flatArtworkText;
    final gradientScrollFade = ((0.9 - _headerProgress) / 0.3).clamp(0.0, 1.0);
    final toolbarTitleOpacity = ((_headerProgress - 0.8) / 0.2).clamp(0.0, 1.0);

    return DockInsetBuilder(
      builder: (context, dockInset) => CustomScrollView(
        controller: _scrollController,
        slivers: <Widget>[
          SliverAppBar(
            key: const ValueKey<String>('albumDetailMobileExpandedArtAppBar'),
            automaticallyImplyLeading: false,
            pinned: true,
            toolbarHeight: kToolbarHeight,
            expandedHeight: screenWidth,
            backgroundColor: Color.lerp(
              Colors.transparent,
              colors.surfaceContainerHighest,
              _headerProgress,
            ),
            systemOverlayStyle: kNavisOverlayStyle,
            leading: _buildAnimatedNavButton(
              icon: Icons.arrow_back,
              onPressed: () => NavService.back(context),
            ),
            title: Opacity(
              opacity: toolbarTitleOpacity,
              child: Text(
                playlist.localizedTitle(AppLocalizations.of(context)!),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.pin,
              background: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  _ListenBrainzArtwork(playlist: playlist, size: screenWidth),
                  // Flat text over artwork keeps the art unobstructed: no fade
                  // and no overlaid title; the title sits under the art.
                  if (!flatArtworkText) ...<Widget>[
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: <Color>[
                              Colors.transparent,
                              Colors.transparent,
                              Theme.of(context).scaffoldBackgroundColor,
                            ],
                            stops: const <double>[0, 0.60, 0.85],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: Opacity(
                        opacity: gradientScrollFade,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Text(
                            playlist.localizedTitle(
                              AppLocalizations.of(context)!,
                            ),
                            style: textTheme.displayMedium?.copyWith(
                              color: Colors.white,
                              shadows: <Shadow>[
                                Shadow(
                                  color: NavisColorStyleData.of(context)
                                      .artworkScrim
                                      .withValues(alpha: 0.55),
                                  blurRadius: 12,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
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
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: _VirtualAlbumHeaderText(
                playlist: playlist,
                showTitle: flatArtworkText,
                titleStyle: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
                metadataStyle: textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                actions: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: _buildActions(serverSongs),
                ),
              ),
            ),
          ),
          _buildTrackSliver(compact: false),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
          SliverToBoxAdapter(child: SizedBox(height: dockInset)),
        ],
      ),
    );
  }

  Widget _buildAnimatedNavButton({
    required IconData icon,
    required VoidCallback? onPressed,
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
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: Icon(icon, color: iconColor),
          onPressed: onPressed,
        ),
      ),
    );
  }

  List<SongsTableData> get _serverSongs => playlist.recommendations
      .where((recommendation) => recommendation.hasServerSong)
      .map((recommendation) => recommendation.tableSong!)
      .toList(growable: false);

  String get _playlistSourcePatch =>
      playlist.playlist.sourcePatch?.trim() ?? '';

  /// "Matching", with how far the server searches have got once known.
  String _matchingLabel(AppLocalizations l10n) {
    final progress = ref.watch(
      listenBrainzPlaylistRematchProgressProvider.select(
        (all) => all[_playlistSourcePatch],
      ),
    );
    return progress == null
        ? l10n.weeklyPlaylistMatching
        : l10n.weeklyPlaylistMatchingProgress(progress.done, progress.total);
  }

  bool get _playlistIsMatching {
    final sourcePatch = _playlistSourcePatch;
    return sourcePatch.isNotEmpty &&
        ref
            .watch(listenBrainzPlaylistRematchControllerProvider)
            .contains(sourcePatch);
  }

  Widget _buildActions(
    List<SongsTableData> serverSongs, {
    bool iconOnly = false,
  }) {
    final l10n = AppLocalizations.of(context)!;
    // Play and Shuffle include remote matches; only songs on the server can
    // be downloaded.
    final playableSongs = playlist.playableSongs;
    final sourcePatch = _playlistSourcePatch;
    final canMatch = sourcePatch.isNotEmpty && !_playlistIsMatching;
    if (iconOnly) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          IconButton(
            key: const ValueKey<String>('weeklyPlayButton'),
            tooltip: l10n.albumDetailPlayAction,
            icon: const Icon(Icons.play_arrow),
            onPressed: playableSongs.isEmpty
                ? null
                : () => _queueSongs(playableSongs, shuffle: false),
          ),
          IconButton(
            tooltip: l10n.albumDetailShuffleAction,
            icon: const Icon(Icons.shuffle),
            onPressed: playableSongs.isEmpty
                ? null
                : () => _queueSongs(playableSongs, shuffle: true),
          ),
          IconButton(
            tooltip: l10n.albumDetailDownloadAction,
            icon: const Icon(Icons.download_outlined),
            onPressed: serverSongs.isEmpty ? null : _downloadVirtualAlbum,
          ),
          IconButton(
            tooltip: _playlistIsMatching
                ? _matchingLabel(l10n)
                : l10n.weeklyPlaylistMatchAction,
            icon: _playlistIsMatching
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
            onPressed: canMatch ? _rematchPlaylist : null,
          ),
        ],
      );
    }

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 10,
      runSpacing: 10,
      children: <Widget>[
        FilledButton.icon(
          key: const ValueKey<String>('weeklyPlayButton'),
          onPressed: playableSongs.isEmpty
              ? null
              : () => _queueSongs(playableSongs, shuffle: false),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(l10n.albumDetailPlayAction),
        ),
        FilledButton.tonalIcon(
          style: NavisColorStyleData.tonalStyleOf(context),
          onPressed: playableSongs.isEmpty
              ? null
              : () => _queueSongs(playableSongs, shuffle: true),
          icon: const Icon(Icons.shuffle_rounded),
          label: Text(l10n.albumDetailShuffleAction),
        ),
        OutlinedButton.icon(
          onPressed: serverSongs.isEmpty ? null : _downloadVirtualAlbum,
          icon: const Icon(Icons.download_outlined),
          label: Text(l10n.albumDetailDownloadAction),
        ),
        OutlinedButton.icon(
          onPressed: canMatch ? _rematchPlaylist : null,
          icon: _playlistIsMatching
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_rounded),
          label: Text(
            _playlistIsMatching
                ? _matchingLabel(l10n)
                : l10n.weeklyPlaylistMatchAction,
          ),
        ),
      ],
    );
  }

  SliverList _buildTrackSliver({required bool compact}) {
    return SliverList.builder(
      itemCount: playlist.recommendations.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return AdaptiveTrackHeader(
            leadingGap: 6,
            actionExtent: 96,
            padding: compact
                ? const EdgeInsetsDirectional.only(start: 8, end: 4)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          );
        }
        final recommendation = playlist.recommendations[index - 1];
        final tableSong = recommendation.tableSong;
        final desktopRuntime = resolveAdaptiveContextFor(context)
            .desktopRuntime;
        // Keyed by recommendation for the clone-only weeklyLastRow action.
        final rowKey = ValueKey<String>('weekly-row-${index - 1}');
        if (recommendation.hasServerSong && tableSong != null) {
          return Builder(
            builder: (rowContext) => TrackListTile(
              key: rowKey,
              song: tableSong,
              contentPadding: compact
                  ? const EdgeInsetsDirectional.only(start: 8, end: 4)
                  : null,
              horizontalTitleGap: 6,
              actionExtent: 96,
              onTap: () => _playRecommendation(index - 1),
              onLongPress: () => showSongContextMenu(
                context,
                ref,
                tableSong,
                anchorContext: rowContext,
              ),
              onSecondaryTapDown: (details) => showSongContextMenu(
                context,
                ref,
                tableSong,
                anchor: details.globalPosition,
              ),
              // Desktop keeps the download button: this row has no desktop branch.
              downloadStatus: desktopRuntime
                  ? null
                  : SongDownloadStatusGlyph(songId: tableSong.id),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (desktopRuntime)
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: SongDownloadStatusIcon(
                        songId: tableSong.id,
                        onDownload: () => _downloadSong(tableSong),
                      ),
                    ),
                  Builder(
                    builder: (buttonContext) => IconButton(
                      tooltip: MaterialLocalizations.of(buttonContext)
                          .showMenuTooltip,
                      icon: const Icon(Icons.more_vert),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: () => showSongContextMenu(
                        context,
                        ref,
                        tableSong,
                        anchor: _menuAnchorFor(buttonContext),
                        anchorContext: buttonContext,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return _ListenBrainzRecommendationTile(
          key: rowKey,
          recommendation: recommendation,
          index: index,
          contentPadding: compact
              ? const EdgeInsetsDirectional.only(start: 8, end: 4)
              : null,
          horizontalTitleGap: 6,
          onPlay: (_) => _playRecommendation(index - 1),
          onSearch: (track) {
            NavService.openSearch(
              context,
              ref,
              '${track.title} ${track.creator ?? ''}'.trim(),
            );
          },
        );
      },
    );
  }

  Offset? _menuAnchorFor(BuildContext anchorContext) {
    if (!isDesktopRuntime) return null;
    final renderObject = anchorContext.findRenderObject();
    if (renderObject is! RenderBox) return null;
    return renderObject.localToGlobal(renderObject.size.center(Offset.zero));
  }

  void _queueSongs(List<Song> songs, {required bool shuffle}) {
    final queueSongs = List<Song>.of(songs);
    if (shuffle) {
      queueSongs.shuffle(math.Random());
    }
    // Saves remote matches as provisional rows before queueing them.
    ref
        .read(queueProvider.notifier)
        .replaceWithSongs(
          queueSongs,
          expandMatchFlows: false,
          originalOrder: shuffle ? songs.map((song) => song.id).toList() : null,
        )
        .ignore();
  }

  void _playRecommendation(int index) {
    _playWeeklyRecommendation(ref, playlist.recommendations, index);
  }

  Future<void> _rematchPlaylist() async {
    try {
      final matched = await ref
          .read(listenBrainzPlaylistRematchControllerProvider.notifier)
          .rematch(playlist);
      if (!mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(
          context,
        )!.weeklyPlaylistMatchSuccess(matched.matchedCount, matched.totalCount),
        level: AppNoticeLevel.success,
      );
    } on Object {
      if (!mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.weeklyPlaylistMatchError,
        level: AppNoticeLevel.error,
      );
    }
  }

  Future<void> _downloadVirtualAlbum() async {
    final choice = await requestDownloadQuality(context, ref);
    if (choice == null || !mounted) return;
    setState(() {
      _pendingDownloadChoice = choice;
      _downloadIntentQueuedSongIds.clear();
    });
    final count = await _enqueueDownloads(_serverSongs, choice);
    if (!mounted) return;
    showAppNotice(
      context,
      message: downloadQueuedNotice(
        AppLocalizations.of(context)!,
        AppLocalizations.of(context)!.downloadAlbumQueued(count),
        choice,
      ),
      level: AppNoticeLevel.success,
    );
  }

  Future<void> _downloadSong(SongsTableData song) =>
      downloadSongWithQualityPrompt(
        context,
        ref,
        song.id,
        albumId: song.albumId,
      );

  void _enqueuePendingDownloads(List<SongsTableData> serverSongs) {
    final choice = _pendingDownloadChoice;
    if (choice == null) return;
    final newSongs = serverSongs
        .where((song) => !_downloadIntentQueuedSongIds.contains(song.id))
        .toList(growable: false);
    if (newSongs.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingDownloadChoice != choice) return;
      _enqueueDownloads(newSongs, choice).ignore();
    });
  }

  Future<int> _enqueueDownloads(
    List<SongsTableData> songs,
    DownloadQualityChoice choice,
  ) async {
    var count = 0;
    final service = ref.read(downloadServiceProvider);
    for (final song in songs) {
      if (!_downloadIntentQueuedSongIds.add(song.id)) {
        continue;
      }
      await service.enqueueSong(
        song.id,
        albumId: song.albumId,
        quality: choice.quality,
        format: choice.format,
      );
      count++;
    }
    return count;
  }
}

class _VirtualAlbumHeaderText extends StatelessWidget {
  const new({
    required this.playlist,
    required this.titleStyle,
    required this.metadataStyle,
    this.actions,
    this.textAlign = TextAlign.center,
    this.compact = false,
    this.showTitle = true,
  });

  final ListenBrainzDiscoverPlaylist playlist;
  final TextStyle? titleStyle;
  final TextStyle? metadataStyle;
  final Widget? actions;
  final TextAlign textAlign;
  final bool compact;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final date = _listenBrainzGenerationDate(playlist);
    final metadata = <String>[
      l10n.weeklyPlaylistServiceName,
      DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
          .format(date),
      l10n.weeklyPlaylistTrackCount(playlist.totalCount),
      _listenBrainzAvailabilityText(playlist, l10n),
    ].join(' • ');
    return Column(
      crossAxisAlignment: textAlign == TextAlign.center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showTitle) ...<Widget>[
          Text(
            playlist.localizedTitle(l10n),
            textAlign: textAlign,
            maxLines: compact ? 3 : 2,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          const SizedBox(height: 8),
        ],
        Text(
          metadata,
          textAlign: textAlign,
          maxLines: compact ? 3 : 2,
          overflow: TextOverflow.ellipsis,
          style: metadataStyle,
        ),
        if (actions != null) ...<Widget>[const SizedBox(height: 20), actions!],
      ],
    );
  }
}

DateTime _listenBrainzGenerationDate(ListenBrainzDiscoverPlaylist playlist) {
  final direct = playlist.playlist.date;
  if (direct != null) {
    return direct;
  }
  final match = RegExp(
    r'week of (\d{4}-\d{2}-\d{2})',
    caseSensitive: false,
  ).firstMatch(playlist.playlist.title);
  if (match != null) {
    final parsed = DateTime.tryParse(match.group(1)!);
    if (parsed != null) {
      return parsed;
    }
  }
  return DateTime.now();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin {
  static const double _homePullDistanceForFullProgress = 120;

  late final ScrollController _scrollController;
  late final AnimationController _homePullSpringController;
  Animation<double>? _homePullSpringAnimation;
  double _homePullDragOffset = 0;
  double _homePullProgress = 0;
  bool _homeImmediateTriggerRingVisible = false;

  /// The By Decade chip the person picked; null follows the default.
  int? _decadeChoice;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _homePullSpringController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 190),
        )..addListener(() {
          final animation = _homePullSpringAnimation;
          if (animation == null || !mounted) {
            return;
          }
          setState(() {
            _homePullProgress = animation.value;
          });
        });
  }

  @override
  void dispose() {
    _homePullSpringController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _runHomeRefresh() async {
    // The update check runs alongside the sync instead of after it, so a
    // long sync never delays the update banner.
    checkForUpdatesFromPull(ref);
    ref.read(homeRandomShowcaseShuffleSeedProvider.notifier).reshuffle();
    await ref.read(librarySyncControllerProvider.notifier).syncNow();
    ref.invalidate(homeRecentlyAddedProvider);
    ref.invalidate(homeRandomAlbumsProvider);
    ref.invalidate(homeRandomAlbumListProvider);
    ref.invalidate(homeDownloadedRandomAlbumsProvider);
    ref.invalidate(homeRandomAlbumShowcaseProvider);
    ref.invalidate(homeRandomShowcaseProvider);
    ref.invalidate(homeNewReleasesProvider);
    ref.read(homeTrendingRefreshProvider.notifier).refresh(manual: true);
    ref.read(listenBrainzDiscoverRefreshEpochProvider.notifier).refreshFull();
  }

  void _setHomePullProgress(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if ((_homePullProgress - clamped).abs() < 0.001) {
      return;
    }
    setState(() {
      _homePullProgress = clamped;
    });
  }

  void _animateHomePullProgressToZero() {
    if (_homePullProgress <= 0.001) {
      if (_homePullProgress != 0) {
        setState(() {
          _homePullProgress = 0;
        });
      }
      return;
    }
    _homePullSpringController.stop();
    _homePullSpringAnimation = Tween<double>(begin: _homePullProgress, end: 0)
        .animate(
          CurvedAnimation(
            parent: _homePullSpringController,
            curve: Curves.easeOutCubic,
          ),
        );
    _homePullSpringController.forward(from: 0);
  }

  bool _handleHomeRefreshScrollNotification(
    ScrollNotification notification,
    bool enabled,
  ) {
    if (!enabled || notification.depth != 0) {
      return false;
    }
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }

    final atTop = notification.metrics.extentBefore <= 0;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _homePullSpringController.stop();
      _homePullDragOffset = 0;
      return false;
    }

    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      if (!atTop) {
        _homePullDragOffset = 0;
        _setHomePullProgress(0);
        return false;
      }
      final delta = notification.scrollDelta ?? 0;
      switch (notification.metrics.axisDirection) {
        case AxisDirection.down:
          _homePullDragOffset -= delta;
        case AxisDirection.up:
          _homePullDragOffset += delta;
        case AxisDirection.left:
        case AxisDirection.right:
          return false;
      }
      _setHomePullProgress(
        _homePullDragOffset / _homePullDistanceForFullProgress,
      );
      return false;
    }

    if (notification is OverscrollNotification && atTop) {
      switch (notification.metrics.axisDirection) {
        case AxisDirection.down:
          _homePullDragOffset -= notification.overscroll;
        case AxisDirection.up:
          _homePullDragOffset += notification.overscroll;
        case AxisDirection.left:
        case AxisDirection.right:
          return false;
      }
      _setHomePullProgress(
        _homePullDragOffset / _homePullDistanceForFullProgress,
      );
      return false;
    }

    if (notification is ScrollEndNotification) {
      _homePullDragOffset = 0;
      _animateHomePullProgressToZero();
    }
    return false;
  }

  void _handleHomeRefreshStatusChanged(RefreshIndicatorStatus? status) {
    if (!mounted) {
      return;
    }
    setState(() {
      switch (status) {
        case RefreshIndicatorStatus.drag:
        case RefreshIndicatorStatus.armed:
          _homeImmediateTriggerRingVisible = false;
        case RefreshIndicatorStatus.snap:
        case RefreshIndicatorStatus.refresh:
          _homeImmediateTriggerRingVisible = true;
        case RefreshIndicatorStatus.done:
        case RefreshIndicatorStatus.canceled:
        case null:
          _homeImmediateTriggerRingVisible = false;
      }
    });
    if (status == RefreshIndicatorStatus.snap ||
        status == RefreshIndicatorStatus.refresh ||
        status == RefreshIndicatorStatus.done ||
        status == RefreshIndicatorStatus.canceled ||
        status == null) {
      _homePullDragOffset = 0;
      _animateHomePullProgressToZero();
    }
  }

  @override
  Widget build(BuildContext context) {
    final compactWideLandscapeMode = resolveAdaptiveContextFor(context)
        .useCompactWideLandscape;
    // The pane's width, not the window's: the rail takes part of it. The
    // Consumer keeps `ref.watch` inside a build of its own, and the Scaffold
    // stays the page's root so a rebuild never re-lays out the page.
    return Scaffold(
      body: SafeArea(
        // The floating dock's slot is bottom padding the list keeps (S2d).
        bottom: false,
        left: !compactWideLandscapeMode,
        right: !compactWideLandscapeMode,
        child: LayoutBuilder(
          builder: (context, constraints) => Consumer(
            builder: (context, ref, _) =>
                _buildHome(context, ref, constraints.maxWidth),
          ),
        ),
      ),
    );
  }

  Widget _buildHome(BuildContext context, WidgetRef ref, double paneWidth) {
    final l10n = AppLocalizations.of(context)!;
    // Home sections only need to know whether sync is running; the logo
    // watches detailed progress itself.
    final syncRunning = ref.watch(
      librarySyncControllerProvider.select((state) => state.isRunning),
    );
    ref.listen(homeScrollToTopRequestProvider, (previous, next) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });

    final downloadedOnly = ref.watch(downloadedOnlyFilterProvider);
    final likedOnly = ref.watch(homeLikedOnlyFilterProvider);
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final adaptiveLayoutClass = adaptiveContext.adaptiveLayoutClass;
    final compactWideLandscapeMode = adaptiveContext.useCompactWideLandscape;
    final desktopRuntime = adaptiveContext.desktopRuntime;
    final desktopMode = adaptiveContext.useDesktopShell;
    // Touch panes from 720 up (rail panes, bottom-nav tablets, foldables) use
    // the compact-wide header, flat sections and two-column song lists.
    // Scaled by text size like album and playlist detail, so the screens
    // switch together.
    final textScale = math.max(
      1,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    final wideHome =
        !desktopMode &&
        !compactWideLandscapeMode &&
        !adaptiveContext.isPhoneFormFactor &&
        ContentLayout.wideDetail(paneWidth / textScale);
    // Home's sections add NavisSpace.md themselves; desktop tops it up to the
    // page gutter.
    final compactHorizontalInset = _homePageInset(
      desktopMode: desktopMode,
      compactWideLandscapeMode: compactWideLandscapeMode,
      wideHome: wideHome,
    );
    final wideHeader = compactWideLandscapeMode || wideHome;
    final useCustomHomePullRefresh = !desktopMode;
    final homeDensity = ref.watch(densityProvider).storageKey;
    // Hidden sections and those whose Library page is off are already out.
    final visibleSections = ref.watch(visibleHomeSectionIdsProvider);

    // 32 between sections of a group, 48 where the group changes, none extra
    // before the first one shown.
    final tabletMode =
        !desktopMode && adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;
    final firstGap = homeDensity == 'compact'
        ? (tabletMode ? 14.0 : 12.0)
        : (tabletMode ? 18.0 : 16.0);
    final sections = <Widget>[];
    HomeSectionGroup? previousGroup;
    // Wide Home draws Recently Played beside Jump Back In as one row, when
    // both show and Recently Played still has albums after the de-dup. It
    // takes Jump Back In's slot; Recently Played's own slot is skipped.
    final pairAlbums =
        (wideHome || desktopMode) &&
            visibleSections.contains(HomeSectionIds.jumpBackIn) &&
            visibleSections.contains(HomeSectionIds.recentlyPlayed)
        ? _homePlayedAlbums(
            ref,
            downloadedOnly: downloadedOnly,
            likedOnly: likedOnly,
          ).value
        : null;
    final pairApplies = pairAlbums != null && pairAlbums.length >= 2;
    for (final sectionId in visibleSections) {
      if (pairApplies && sectionId == HomeSectionIds.recentlyPlayed) continue;
      final group = HomeSectionIds.groupOf(sectionId);
      final built = pairApplies && sectionId == HomeSectionIds.jumpBackIn
          ? <Widget>[
              _buildRecentlyPlayedJumpBackInPair(
                context,
                pairAlbums,
                homeDensity: homeDensity,
                desktopRuntime: desktopRuntime,
                desktopMode: desktopMode,
                adaptiveLayoutClass: adaptiveLayoutClass,
                compactWideLandscapeMode: compactWideLandscapeMode,
                wideHome: wideHome,
              ),
            ]
          : _buildSection(
              context,
              ref,
              sectionId,
              downloadedOnly,
              likedOnly,
              syncRunning,
              homeDensity,
              desktopRuntime,
              desktopMode,
              adaptiveLayoutClass,
              compactWideLandscapeMode,
              wideHome,
              jumpBackInShown: visibleSections.contains(
                HomeSectionIds.jumpBackIn,
              ),
            );
      // A section that hides itself, here or as empty data, leaves no gap.
      if (built.isEmpty) continue;
      final section = built.single;
      if (section is _HomeSection && section.hidesEmpty) continue;
      sections.add(
        Padding(
          key: ValueKey<String>('home-gap-$sectionId'),
          padding: EdgeInsets.only(
            top: previousGroup == null
                ? firstGap
                : (group == previousGroup ? 32 : 48),
          ),
          child: section,
        ),
      );
      previousGroup = group;
    }

    final content = DockInsetBuilder(
      builder: (context, dockInset) => ListView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          compactHorizontalInset,
          0,
          compactHorizontalInset,
          24,
        ).add(EdgeInsets.only(bottom: dockInset)),
        children: <Widget>[
          if (desktopMode)
            Padding(
              key: const ValueKey<String>('homeDesktopBrandRow'),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: <Widget>[
                  _HomeSyncLogo(
                    size: 48,
                    pullProgress: 0,
                    showImmediateRefreshRing: false,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.appName,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const _HomeActionRow(variant: _HomeActionRowVariant.desktop),
                ],
              ),
            )
          else
            // Every touch mode shares one header row, so the list's child
            // count is the same across the 720 switch. Phones show the small
            // logo and the quiet action row; wide panes add the title.
            Padding(
              key: ValueKey<String>(
                wideHeader ? 'homeCompactWideHeaderRow' : 'homePhoneHeaderRow',
              ),
              padding: wideHeader
                  ? const EdgeInsets.fromLTRB(2, 8, 2, 10)
                  : const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: <Widget>[
                  _HomeSyncLogo(
                    size: wideHeader ? 60 : 44,
                    pullProgress: useCustomHomePullRefresh
                        ? _homePullProgress
                        : 0,
                    showImmediateRefreshRing:
                        useCustomHomePullRefresh &&
                        _homeImmediateTriggerRingVisible &&
                        !syncRunning,
                  ),
                  if (wideHeader) ...<Widget>[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l10n.appName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ] else
                    const SizedBox(width: 12),
                  if (wideHeader)
                    const _HomeActionRow(
                      variant: _HomeActionRowVariant.compactWide,
                    )
                  else
                    const Expanded(
                      child: _HomeActionRow(
                        variant: _HomeActionRowVariant.mobile,
                      ),
                    ),
                ],
              ),
            ),
          // One notice at a time: the Integrations (privacy) notice first, then
          // the setup invitation, then the What's New row.
          if (ref.watch(integrationsNoticeVisibleProvider))
            const IntegrationsNoticeCard()
          else if (ref.watch(setupHighlightsCardVisibleProvider))
            const SetupHighlightsCard()
          else
            const ChangelogDiscoveryCard(),
          const _UpdateTile(),
          ...sections,
          Padding(
            key: const ValueKey<String>('homeMoreShelvesFooter'),
            padding: const EdgeInsets.fromLTRB(16, 48, 16, 0),
            child: Text(
              l10n.homeMoreShelvesFooter,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );

    final resolvedContent = content;

    final scrollObservedContent = useCustomHomePullRefresh
        ? NotificationListener<ScrollNotification>(
            onNotification: (notification) =>
                _handleHomeRefreshScrollNotification(
                  notification,
                  useCustomHomePullRefresh,
                ),
            child: resolvedContent,
          )
        : resolvedContent;

    final refreshContainer = useCustomHomePullRefresh
        ? NavisRefreshIndicator(
            noSpinner: true,
            onRefresh: _runHomeRefresh,
            onStatusChange: _handleHomeRefreshStatusChanged,
            child: scrollObservedContent,
          )
        : NavisRefreshIndicator(
            onRefresh: _runHomeRefresh,
            child: scrollObservedContent,
          );

    return refreshContainer;
  }

  /// Recently Played (a compact list of the next three albums) beside the
  /// Jump Back In card, two equal columns. [played] is the de-duplicated
  /// recently played list: its first album is Jump Back In's.
  Widget _buildRecentlyPlayedJumpBackInPair(
    BuildContext context,
    List<AlbumsTableData> played, {
    required String homeDensity,
    required bool desktopRuntime,
    required bool desktopMode,
    required AdaptiveLayoutClass adaptiveLayoutClass,
    required bool compactWideLandscapeMode,
    required bool wideHome,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final density = homeDensity == 'compact'
        ? _HomeSectionDensity.compact
        : _HomeSectionDensity.comfortable;
    _HomeSection<List<AlbumsTableData>> column(
      String title,
      _HomeSectionTemplate template,
      List<AlbumsTableData> albums,
      Widget Function(BuildContext, List<AlbumsTableData>) builder, {
      required bool left,
    }) => _HomeSection<List<AlbumsTableData>>(
      title: title,
      // 12 + 12 facing sides make the 24 gap on desktop.
      desktopInset: EdgeInsetsDirectional.only(
        start: left ? 16 : 12,
        end: left ? 12 : 16,
      ),
      desktopMode: desktopMode,
      adaptiveLayoutClass: adaptiveLayoutClass,
      compactWideLandscapeMode: compactWideLandscapeMode,
      wideHome: wideHome,
      template: template,
      density: density,
      data: AsyncData(albums),
      isEmpty: (items) => items.isEmpty,
      builder: builder,
    );
    // Each column carries its own section inset (12 facing sides on desktop,
    // 2 on wide touch), so the gap is topped up to 24 on wide touch only.
    return Row(
      key: const ValueKey<String>('homeRecentlyPlayedJumpBackInPair'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: column(
            l10n.homeSectionRecentlyPlayed,
            _HomeSectionTemplate.compactList,
            played.sublist(1).take(3).toList(growable: false),
            (context, albums) => HomeRecentlyPlayedList(albums: albums),
            left: true,
          ),
        ),
        SizedBox(width: desktopMode ? 0 : 20),
        Expanded(
          child: column(
            l10n.homeSectionJumpBackIn,
            _HomeSectionTemplate.carousel,
            played.take(1).toList(growable: false),
            (context, albums) =>
                HomeJumpBackInCard(album: albums.single, horizontalPadding: 0),
            left: false,
          ),
        ),
      ],
    );
  }

  List<Widget> _buildSection(
    BuildContext context,
    WidgetRef ref,
    String sectionId,
    bool downloadedOnly,
    bool likedOnly,
    bool syncRunning,
    String homeDensity,
    bool desktopRuntime,
    bool desktopMode,
    AdaptiveLayoutClass adaptiveLayoutClass,
    bool compactWideLandscapeMode,
    bool wideHome, {
    required bool jumpBackInShown,
  }) {
    // Quick actions are shown inline in the desktop brand row instead.
    if (desktopMode && sectionId == HomeSectionIds.quickActions) {
      return const <Widget>[];
    }
    final l10n = AppLocalizations.of(context)!;
    final sectionDensity = homeDensity == 'compact'
        ? _HomeSectionDensity.compact
        : _HomeSectionDensity.comfortable;
    switch (sectionId) {
      case HomeSectionIds.recentlyLikedAlbums:
        final downloadedAlbumIds = downloadedOnly
            ? (ref.watch(downloadedContentIdsProvider).asData?.value.albumIds ??
                  const <String>{})
            : const <String>{};
        return <Widget>[
          _HomeSection<List<AlbumsTableData>>(
            title: l10n.homeRecentlyLikedAlbumsTitle,
            onSeeAll: () => NavService.openLikedAlbums(context, ref),
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: ref
                .watch(likedAlbumsRecentProvider)
                .whenData(
                  (albums) => downloadedOnly
                      ? albums
                            .where(
                              (album) => downloadedAlbumIds.contains(album.id),
                            )
                            .toList(growable: false)
                      : albums,
                ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, albums) => _LocalAlbumCarousel(
              albums: albums,
              limitToShelf: true,
              density: sectionDensity,
              desktopMode: desktopMode,
              tabletMode:
                  !desktopMode &&
                  adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              onTap: (album) =>
                  NavService.openAlbumDetail(context, ref, album.id),
            ),
          ),
        ];

      case HomeSectionIds.likedTracks:
        return <Widget>[
          _HomeSection<List<SongsTableData>>(
            title: l10n.homeStarredTitle,
            desktopMode: desktopRuntime && !compactWideLandscapeMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.compactList,
            density: sectionDensity,
            data: ref.watch(
              downloadedOnly
                  ? homeDownloadedLikedSongsProvider
                  : homeLikedSongsProvider,
            ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, songs) => _SongListSection(
              songs: songs,
              density: sectionDensity,
              desktopMode: desktopRuntime && !compactWideLandscapeMode,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              wideHome: wideHome,
              onTap: (song) {
                final allLikedSongs = ref.read(likedPlaybackSongsProvider);
                final eligibleSongs = downloadedOnly
                    ? filterLikedPlaybackToDownloads(
                        allLikedSongs,
                        ref.read(downloadedSongIdsProvider).asData?.value ??
                            const <String>{},
                      )
                    : allLikedSongs;
                if (shouldQueueLikedPlayback(
                  albumQueueEnabled: ref.read(albumQueueEnabledProvider),
                  likedQueueEnabled: ref.read(likedQueueEnabledProvider),
                  eligibleSongCount: eligibleSongs.length,
                )) {
                  final startIndex = eligibleSongs.indexWhere(
                    (candidate) => candidate.id == song.id,
                  );
                  ref
                      .read(queueProvider.notifier)
                      .replaceWithTableData(
                        eligibleSongs,
                        startIndex: startIndex < 0 ? 0 : startIndex,
                        autoPlay: true,
                      )
                      .ignore();
                  return;
                }
                ref.read(queueProvider.notifier).replaceWithTableData(
                  <SongsTableData>[song],
                  autoPlay: true,
                ).ignore();
              },
            ),
            onRetry: () => ref.invalidate(homeLikedSongsProvider),
          ),
        ];

      case HomeSectionIds.recentlyAdded:
        if (downloadedOnly) {
          return <Widget>[
            _HomeSection<List<AlbumsTableData>>(
              title: l10n.homeRecentlyAddedTitle,
              desktopMode: desktopMode,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              wideHome: wideHome,
              template: _HomeSectionTemplate.carousel,
              density: sectionDensity,
              data: ref
                  .watch(homeDownloadedRecentlyAddedAlbumsProvider)
                  .whenData(
                    (albums) => likedOnly
                        ? albums
                              .where((album) => album.starred != null)
                              .toList(growable: false)
                        : albums,
                  ),
              isEmpty: (items) => items.isEmpty,
              builder: (context, albums) => _LocalAlbumCarousel(
                albums: albums,
                density: sectionDensity,
                desktopMode: desktopMode,
                tabletMode:
                    !desktopMode &&
                    adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
                adaptiveLayoutClass: adaptiveLayoutClass,
                compactWideLandscapeMode: compactWideLandscapeMode,
                onTap: (album) =>
                    NavService.openAlbumDetail(context, ref, album.id),
              ),
            ),
          ];
        }
        return <Widget>[
          _HomeSection<List<Album>>(
            title: l10n.homeRecentlyAddedTitle,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: ref
                .watch(homeRecentlyAddedProvider)
                .whenData(
                  (albums) => likedOnly
                      ? albums
                            .where((album) => album.starred != null)
                            .toList(growable: false)
                      : albums,
                ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, albums) => _ServerAlbumCarousel(
              albums: albums,
              density: sectionDensity,
              desktopMode: desktopMode,
              tabletMode:
                  !desktopMode &&
                  adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              onTap: (album) =>
                  NavService.openAlbumDetail(context, ref, album.id),
            ),
            onRetry: () => ref.invalidate(homeRecentlyAddedProvider),
          ),
        ];

      case HomeSectionIds.randomAlbumList:
        if (downloadedOnly) {
          return <Widget>[
            _HomeSection<List<AlbumsTableData>>(
              title: l10n.homeRandomAlbumListTitle,
              desktopMode: desktopMode,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              wideHome: wideHome,
              template: _HomeSectionTemplate.carousel,
              density: sectionDensity,
              data: ref
                  .watch(homeDownloadedRandomAlbumsProvider)
                  .whenData(
                    (albums) => likedOnly
                        ? albums
                              .where((album) => album.starred != null)
                              .toList(growable: false)
                        : albums,
                  ),
              isEmpty: (items) => items.isEmpty,
              builder: (context, albums) => _LocalAlbumCarousel(
                albums: albums,
                density: sectionDensity,
                desktopMode: desktopMode,
                tabletMode:
                    !desktopMode &&
                    adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
                adaptiveLayoutClass: adaptiveLayoutClass,
                compactWideLandscapeMode: compactWideLandscapeMode,
                onTap: (album) =>
                    NavService.openAlbumDetail(context, ref, album.id),
              ),
            ),
          ];
        }
        return <Widget>[
          _HomeSection<List<Album>>(
            title: l10n.homeRandomAlbumListTitle,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: ref
                .watch(homeRandomAlbumListProvider)
                .whenData(
                  (albums) => likedOnly
                      ? albums
                            .where((album) => album.starred != null)
                            .toList(growable: false)
                      : albums,
                ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, albums) => _ServerAlbumCarousel(
              albums: albums,
              density: sectionDensity,
              desktopMode: desktopMode,
              tabletMode:
                  !desktopMode &&
                  adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              onTap: (album) =>
                  NavService.openAlbumDetail(context, ref, album.id),
            ),
            onRetry: () => ref.invalidate(homeRandomAlbumListProvider),
          ),
        ];

      case HomeSectionIds.newReleases:
        // Deezer releases are neither downloaded nor liked, so the filters
        // hide the section. It also hides itself while it first loads,
        // fails or has nothing; a refresh keeps the shown releases.
        if (downloadedOnly || likedOnly) {
          return const <Widget>[];
        }
        final releases = ref.watch(homeNewReleasesProvider).value;
        if (releases == null || releases.isEmpty) {
          return const <Widget>[];
        }
        return <Widget>[
          _HomeSection<List<HomeNewRelease>>(
            key: const ValueKey<String>('home-new-releases'),
            title: l10n.homeNewReleasesTitle,
            caption: l10n.sourceFromDeezer,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: AsyncData(releases),
            isEmpty: (items) => items.isEmpty,
            builder: (context, releases) => HomeNewReleasesShelf(
              releases: releases,
              compact: sectionDensity == _HomeSectionDensity.compact,
              horizontalPadding:
                  desktopMode ||
                      adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact
                  ? 0
                  : 16,
            ),
          ),
        ];

      case HomeSectionIds.jumpBackIn:
        return <Widget>[
          _HomeSection<List<AlbumsTableData>>(
            title: l10n.homeSectionJumpBackIn,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: _homePlayedAlbums(
              ref,
              downloadedOnly: downloadedOnly,
              likedOnly: likedOnly,
            ).whenData((albums) => albums.take(1).toList(growable: false)),
            isEmpty: (items) => items.isEmpty,
            builder: (context, albums) => HomeJumpBackInCard(
              album: albums.single,
              horizontalPadding:
                  desktopMode ||
                      adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact
                  ? 0
                  : 16,
            ),
            onRetry: () => _invalidatePlayedAlbums(ref),
          ),
        ];

      case HomeSectionIds.quickPicks:
        return <Widget>[
          _HomeSection<List<HomeQuickPick>>(
            title: l10n.homeSectionQuickPicks,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            // Quick Picks is a Home-wide mix, so any filter hides it.
            data: downloadedOnly || likedOnly
                ? const AsyncData(<HomeQuickPick>[])
                : ref.watch(homeQuickPicksProvider(jumpBackInShown)),
            isEmpty: (picks) => picks.length < kHomeQuickPicksMin,
            builder: (context, picks) => HomeQuickPicksGrid(
              picks: picks,
              horizontalPadding:
                  desktopMode ||
                      adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact
                  ? 0
                  : 16,
            ),
            onRetry: () {
              _invalidatePlayedAlbums(ref);
              ref.invalidate(homeLikedSongsProvider);
              ref.invalidate(playlistListProvider);
            },
          ),
        ];

      case HomeSectionIds.yourArtists:
        return <Widget>[
          _HomeSection<List<ArtistsTableData>>(
            title: l10n.homeSectionYourArtists,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            // Liked artists have no downloaded form, so that filter hides it.
            data: downloadedOnly
                ? const AsyncData(<ArtistsTableData>[])
                : ref
                      .watch(likedArtistsProvider)
                      .whenData(
                        (artists) => artists.take(20).toList(growable: false),
                      ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, artists) => HomeArtistsRow(
              artists: artists,
              horizontalPadding:
                  desktopMode ||
                      adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact
                  ? 0
                  : 16,
            ),
            onSeeAll: () => NavService.openLikedArtists(context, ref),
            onRetry: () => ref.invalidate(likedArtistsProvider),
          ),
        ];

      case HomeSectionIds.browseByGenre:
        return <Widget>[
          _HomeSection<List<GenreSummary>>(
            title: l10n.homeSectionBrowseByGenre,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            // Genres are a whole-library view, so any filter hides them.
            data: downloadedOnly || likedOnly
                ? const AsyncData(<GenreSummary>[])
                : ref
                      .watch(
                        genreListProvider((
                          query: '',
                          sort: GenreSortOrder.songs,
                          downloadedOnly: false,
                        )),
                      )
                      .whenData(
                        (genres) => genres.take(12).toList(growable: false),
                      ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, genres) => HomeGenreGrid(
              genres: genres,
              horizontalPadding:
                  desktopMode ||
                      adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact
                  ? 0
                  : 16,
            ),
            onSeeAll: () => NavService.openLibrarySection(
              context,
              ref,
              LibrarySection.genres,
            ),
            onRetry: () => ref.invalidate(genreListProvider),
          ),
        ];

      case HomeSectionIds.madeForYou:
        return <Widget>[
          _HomeSection<List<PlaylistLibraryItem>>(
            title: l10n.playlistsSectionMadeForYou,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            // Weekly mixes and Trending are neither liked nor downloaded. The
            // shelf has no loading or error state: it appears once there is
            // something to show, so a library without mixes never flashes one.
            data: downloadedOnly || likedOnly
                ? const AsyncData(<PlaylistLibraryItem>[])
                : AsyncData(<PlaylistLibraryItem>[
                    for (final item
                        in ref.watch(playlistLibraryItemsProvider).value ??
                            const <PlaylistLibraryItem>[])
                      // Trending waits for its chart: a card with no songs
                      // says nothing.
                      if (item.section == PlaylistLibrarySection.madeForYou &&
                          (!item.isTrending ||
                              (item.trendingTracks?.isNotEmpty ?? false)))
                        item,
                  ]),
            isEmpty: (items) => items.isEmpty,
            builder: (context, items) => _PlaylistCarousel(
              items: items,
              density: sectionDensity,
              desktopMode: desktopMode,
              tabletMode:
                  !desktopMode &&
                  adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
            ),
          ),
        ];

      case HomeSectionIds.byDecade:
        final decadeFilters = (
          likedOnly: likedOnly,
          downloadedOnly: downloadedOnly,
        );
        final decadesAsync = ref.watch(homeAlbumDecadesProvider(decadeFilters));
        final decadePick = _pickDecade(decadesAsync.value, _decadeChoice);
        // A chip whose decade left the list is forgotten, so it does not come
        // back when the decade does.
        final decadeList = decadesAsync.value;
        if (_decadeChoice != null &&
            decadeList != null &&
            !decadeList.any((entry) => entry.decade == _decadeChoice)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _decadeChoice = null);
          });
        }
        final decadePadding =
            desktopMode ||
                adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact
            ? 0.0
            : 16.0;
        return <Widget>[
          _HomeSection<List<HomeDecade>>(
            title: decadePick == null
                ? l10n.homeSectionByDecade
                : l10n.homeByDecadeTitle(l10n.homeDecadeLabel('$decadePick')),
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: decadesAsync,
            isEmpty: (decades) => decades.isEmpty,
            builder: (context, decades) {
              final decade = _pickDecade(decades, _decadeChoice)!;
              final key = (
                decade: decade,
                likedOnly: likedOnly,
                downloadedOnly: downloadedOnly,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  HomeDecadeChips(
                    decades: <int>[for (final entry in decades) entry.decade],
                    selected: decade,
                    onSelected: (picked) =>
                        setState(() => _decadeChoice = picked),
                    horizontalPadding: decadePadding,
                  ),
                  const SizedBox(height: 12),
                  Consumer(
                    builder: (context, ref, _) => ref
                        .watch(homeAlbumsInDecadeProvider(key))
                        .when(
                          data: (albums) => _LocalAlbumCarousel(
                            albums: albums,
                            density: sectionDensity,
                            desktopMode: desktopMode,
                            tabletMode:
                                !desktopMode &&
                                adaptiveLayoutClass !=
                                    AdaptiveLayoutClass.phoneCompact,
                            adaptiveLayoutClass: adaptiveLayoutClass,
                            compactWideLandscapeMode: compactWideLandscapeMode,
                            subtitleOf: (album) => <String>[
                              ?album.artistName,
                              if ((album.year ?? 0) > 0) '${album.year}',
                            ].join(' • '),
                            onTap: (album) => NavService.openAlbumDetail(
                              context,
                              ref,
                              album.id,
                            ),
                          ),
                          loading: () => _CarouselShimmer(
                            density: sectionDensity,
                            compactWideLandscapeMode: compactWideLandscapeMode,
                          ),
                          error: (error, _) => Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: decadePadding,
                            ),
                            child: ErrorState(
                              title: l10n.homeLoadErrorTitle,
                              onRetry: () =>
                                  ref.invalidate(homeAlbumsInDecadeProvider),
                            ),
                          ),
                        ),
                  ),
                ],
              );
            },
            onRetry: () => ref.invalidate(homeAlbumDecadesProvider),
          ),
        ];

      case HomeSectionIds.radio:
        // Stations are neither liked nor downloaded.
        if (downloadedOnly || likedOnly) return const <Widget>[];
        final serverStations = ref.watch(radioStationsProvider);
        final deviceStations =
            ref.watch(localRadioStationsProvider).value ??
            const <InternetRadioStation>[];
        // A failed or reloading server read keeps its last stations; device
        // stations stand on their own.
        final AsyncValue<List<InternetRadioStation>> stations =
            serverStations.hasValue || deviceStations.isNotEmpty
            ? AsyncData(
                <InternetRadioStation>[
                  ...?serverStations.value,
                  for (final station in deviceStations)
                    if (!(serverStations.value?.any(
                          (server) => server.id == station.id,
                        ) ??
                        false))
                      station,
                ].take(20).toList(growable: false),
              )
            // A failed read shows Retry at once, not the shimmer of the
            // automatic retry that follows it.
            : serverStations.hasError
            ? AsyncError(serverStations.error!, serverStations.stackTrace!)
            : serverStations;
        return <Widget>[
          _HomeSection<List<InternetRadioStation>>(
            title: l10n.homeSectionRadio,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: stations,
            isEmpty: (items) => items.isEmpty,
            builder: (context, items) => HomeRadioRow(
              stations: items,
              compact: sectionDensity == _HomeSectionDensity.compact,
              horizontalPadding:
                  desktopMode ||
                      adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact
                  ? 0
                  : 16,
            ),
            onSeeAll: () => NavService.openLibrarySection(
              context,
              ref,
              LibrarySection.radio,
            ),
            onRetry: () => ref.invalidate(radioStationsProvider),
          ),
        ];

      case HomeSectionIds.onThisDay:
        final downloadedIds = downloadedOnly
            ? ref.watch(downloadedSongIdsProvider)
            : const AsyncData<Set<String>>(<String>{});
        final locale = Localizations.localeOf(context).toLanguageTag();
        return <Widget>[
          _HomeSection<List<({SongsTableData song, DateTime playedAt})>>(
            title: l10n.homeSectionOnThisDay,
            desktopMode: desktopRuntime && !compactWideLandscapeMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.compactList,
            density: sectionDensity,
            // The downloaded ids shimmer (or fail) instead of reading empty.
            data: !downloadedIds.hasValue
                ? (downloadedIds.hasError
                      ? AsyncError(
                          downloadedIds.error!,
                          downloadedIds.stackTrace!,
                        )
                      : const AsyncLoading())
                : ref
                      .watch(homeOnThisDayProvider)
                      .whenData(
                        (plays) => homeOnThisDayPicks(
                          plays,
                          likedOnly: likedOnly,
                          downloadedIds: downloadedOnly
                              ? downloadedIds.requireValue
                              : null,
                        ),
                      ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, plays) {
              final songs = <SongsTableData>[
                for (final play in plays) play.song,
              ];
              final playedAt = <String, DateTime>{
                for (final play in plays) play.song.id: play.playedAt,
              };
              return _SongListSection(
                songs: songs,
                density: sectionDensity,
                desktopMode: desktopRuntime && !compactWideLandscapeMode,
                adaptiveLayoutClass: adaptiveLayoutClass,
                compactWideLandscapeMode: compactWideLandscapeMode,
                wideHome: wideHome,
                // The date leads, as "Dec 5, 2025 • Artist".
                subtitlePrefix: (song) =>
                    DateFormat.yMMMd(locale).format(playedAt[song.id]!),
                onTap: (song) => playTableSongInCollection(
                  ref,
                  songs,
                  songs.indexWhere((item) => item.id == song.id),
                  expandMatchFlows: true,
                ),
              );
            },
            onRetry: () => ref.invalidate(homeOnThisDayProvider),
          ),
        ];

      case HomeSectionIds.recentlyPlayed:
        return <Widget>[
          _HomeSection<List<AlbumsTableData>>(
            title: l10n.homeRecentlyPlayedAlbumsTitle,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            // Jump Back In shows the first album; this row does not repeat it.
            data:
                _homePlayedAlbums(
                  ref,
                  downloadedOnly: downloadedOnly,
                  likedOnly: likedOnly,
                ).whenData(
                  (albums) => jumpBackInShown && albums.isNotEmpty
                      ? albums.sublist(1)
                      : albums,
                ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, albums) => _LocalAlbumCarousel(
              albums: albums,
              density: sectionDensity,
              desktopMode: desktopMode,
              tabletMode:
                  !desktopMode &&
                  adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              onTap: (album) =>
                  NavService.openAlbumDetail(context, ref, album.id),
            ),
            onRetry: () => _invalidatePlayedAlbums(ref),
          ),
        ];

      case HomeSectionIds.randomAlbums:
        return <Widget>[
          _HomeSection<List<HomeRandomShowcaseItem>>(
            title: l10n.homeRandomTitle,
            // The phone shelf has no colour wash; tablet keeps it.
            showcaseBackdrop:
                desktopMode ||
                adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            loadingBuilder: () => _RandomHeroShimmer(
              density: sectionDensity,
              desktopMode: desktopMode,
              adaptiveLayoutClass: adaptiveLayoutClass,
            ),
            keepPreviousDataWhileLoading: true,
            data: ref.watch(
              homeRandomShowcaseProvider((
                downloadedOnly: downloadedOnly,
                likedOnly: likedOnly,
              )),
            ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, albums) {
              final hasListenBrainzItems = albums.any(
                (item) => item is HomeRandomShowcaseListenBrainz,
              );
              final freezeListUpdates = syncRunning && !hasListenBrainzItems;
              return desktopMode
                  ? _DesktopRandomAlbumsPager(
                      albums: albums,
                      density: sectionDensity,
                      freezeListUpdates: freezeListUpdates,
                    )
                  : _RandomAlbumsHeroCarousel(
                      albums: albums,
                      density: sectionDensity,
                      freezeListUpdates: freezeListUpdates,
                      desktopMode: desktopMode,
                      adaptiveLayoutClass: adaptiveLayoutClass,
                    );
            },
            onRetry: () {
              ref.invalidate(homeRandomAlbumsProvider);
              ref.invalidate(homeRandomAlbumShowcaseProvider);
              ref
                  .read(listenBrainzDiscoverRefreshEpochProvider.notifier)
                  .refreshFull();
              ref.invalidate(homeRandomShowcaseProvider);
            },
          ),
        ];

      case HomeSectionIds.mostPlayed:
        return <Widget>[
          _HomeSection<List<SongsTableData>>(
            title: l10n.homeMostPlayedTracksTitle,
            desktopMode: desktopRuntime && !compactWideLandscapeMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.compactList,
            density: sectionDensity,
            data: ref
                .watch(
                  downloadedOnly
                      ? homeDownloadedMostPlayedSongsProvider
                      : homeMostPlayedSongsProvider,
                )
                .whenData(
                  (songs) => likedOnly
                      ? songs
                            .where((song) => song.starred != null)
                            .toList(growable: false)
                      : songs,
                ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, songs) => _SongListSection(
              songs: songs,
              density: sectionDensity,
              desktopMode: desktopRuntime && !compactWideLandscapeMode,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              wideHome: wideHome,
              onTap: (song) => playTableSongInCollection(
                ref,
                songs,
                songs.indexWhere((item) => item.id == song.id),
                expandMatchFlows: true,
              ),
            ),
            onRetry: () => ref.invalidate(homeMostPlayedSongsProvider),
          ),
        ];

      case HomeSectionIds.recentlyPlayedTracks:
        final downloadedSongIds = downloadedOnly
            ? (ref.watch(downloadedSongIdsProvider).asData?.value ??
                  const <String>{})
            : const <String>{};
        return <Widget>[
          _HomeSection<List<SongsTableData>>(
            title: l10n.homeRecentlyPlayedTracksTitle,
            desktopMode: desktopRuntime && !compactWideLandscapeMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.compactList,
            density: sectionDensity,
            data: ref
                .watch(homeRecentlyPlayedProvider)
                .whenData(
                  (songs) =>
                      (downloadedOnly
                              ? songs.where(
                                  (song) => downloadedSongIds.contains(song.id),
                                )
                              : songs)
                          .where((song) => !likedOnly || song.starred != null)
                          .take(5)
                          .toList(growable: false),
                ),
            isEmpty: (items) => items.isEmpty,
            builder: (context, songs) => _SongListSection(
              songs: songs,
              density: sectionDensity,
              desktopMode: desktopRuntime && !compactWideLandscapeMode,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              wideHome: wideHome,
              onTap: (song) => playTableSongInCollection(
                ref,
                songs,
                songs.indexWhere((item) => item.id == song.id),
                expandMatchFlows: true,
              ),
            ),
            onRetry: () => ref.invalidate(homeRecentlyPlayedProvider),
          ),
        ];

      case HomeSectionIds.frequentAlbums:
        if (downloadedOnly) {
          return const <Widget>[];
        }
        final frequentAsync = ref
            .watch(homeFrequentAlbumsProvider)
            .whenData(
              (albums) => likedOnly
                  ? albums
                        .where((album) => album.starred != null)
                        .toList(growable: false)
                  : albums,
            );
        if (frequentAsync.hasError) {
          return const <Widget>[];
        }
        final frequentData = frequentAsync.asData?.value;
        if (frequentData != null && frequentData.isEmpty) {
          return const <Widget>[];
        }
        return <Widget>[
          _HomeSection<List<Album>>(
            title: l10n.homeFrequentTitle,
            desktopMode: desktopMode,
            adaptiveLayoutClass: adaptiveLayoutClass,
            compactWideLandscapeMode: compactWideLandscapeMode,
            wideHome: wideHome,
            template: _HomeSectionTemplate.carousel,
            density: sectionDensity,
            data: frequentAsync,
            isEmpty: (items) => items.isEmpty,
            builder: (context, albums) => _ServerAlbumCarousel(
              albums: albums,
              density: sectionDensity,
              desktopMode: desktopMode,
              tabletMode:
                  !desktopMode &&
                  adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact,
              adaptiveLayoutClass: adaptiveLayoutClass,
              compactWideLandscapeMode: compactWideLandscapeMode,
              onTap: (album) =>
                  NavService.openAlbumDetail(context, ref, album.id),
            ),
            onRetry: () => ref.invalidate(homeFrequentAlbumsProvider),
          ),
        ];

      default:
        return const <Widget>[];
    }
  }
}

class _HomeSyncLogo extends ConsumerWidget {
  const new({
    required this.size,
    this.pullProgress = 0,
    this.showImmediateRefreshRing = false,
  });

  static const Key ringKey = ValueKey<String>('home-sync-ring');

  final double size;
  final double pullProgress;
  final bool showImmediateRefreshRing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final syncState = ref.watch(librarySyncControllerProvider);
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final accentColors = NavisAccentColors.of(context);
    final clampedPullProgress = pullProgress.clamp(0.0, 1.0);
    final isRunning = syncState.isRunning;
    final hasDeterminate =
        isRunning && !syncState.fastPathActive && (syncState.total ?? 0) > 0;
    final showFailure =
        !isRunning &&
        syncState.status == LibrarySyncStatus.failed &&
        !syncState.isSilentFailure;
    final showBridgeRing =
        showImmediateRefreshRing && !isRunning && !showFailure;
    final showRing = isRunning || showFailure || showBridgeRing;
    final total = syncState.total ?? 0;
    final processed = syncState.processed ?? 0;
    final progressValue = hasDeterminate
        ? (processed / total).clamp(0.0, 1.0)
        : null;
    final determinateProgress = progressValue ?? 0.0;
    final semanticsLabel = switch ((isRunning, hasDeterminate, showFailure)) {
      (true, true, _) => l10n.librarySyncRunningWithProgress(processed, total),
      (true, false, _) => l10n.librarySyncRunning,
      (false, _, true) => l10n.syncSettingsStatusFailed,
      _ => showBridgeRing ? l10n.librarySyncRunning : null,
    };
    final strokeWidth = (size * 0.055).clamp(2.2, 5.2);
    final ringColor = showFailure
        ? colorScheme.error.withValues(alpha: 0.65)
        : accentColors.brand;
    final ringTrackColor = showFailure
        ? colorScheme.error.withValues(alpha: 0.18)
        : accentColors.brandTrack;
    final logo = Transform.translate(
      offset: Offset(0, size * 0.10 * clampedPullProgress),
      child: Transform.rotate(
        angle: (math.pi * 7 / 180) * clampedPullProgress,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            SizedBox.square(
              dimension: size,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 190),
                curve: Curves.easeOutCubic,
                opacity: showRing ? 1 : 0,
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 190),
                  curve: Curves.easeOutCubic,
                  scale: showRing ? 1 : 0.94,
                  child: Padding(
                    padding: EdgeInsets.all(strokeWidth / 2),
                    child: hasDeterminate
                        ? TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              begin: 0,
                              end: determinateProgress,
                            ),
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOutCubic,
                            builder: (context, animatedValue, _) {
                              return CircularProgressIndicator(
                                key: ringKey,
                                value: animatedValue,
                                strokeWidth: strokeWidth,
                                color: ringColor,
                                backgroundColor: ringTrackColor,
                              );
                            },
                          )
                        : CircularProgressIndicator(
                            key: ringKey,
                            value: isRunning || showBridgeRing ? null : 1,
                            strokeWidth: strokeWidth,
                            color: ringColor,
                            backgroundColor: ringTrackColor,
                          ),
                  ),
                ),
              ),
            ),
            NavisIcon(
              key: const ValueKey<String>('home-sync-logo'),
              size: size,
              tintWithAccent: true,
            ),
          ],
        ),
      ),
    );

    if (semanticsLabel == null) {
      return logo;
    }
    return Semantics(
      container: true,
      label: semanticsLabel,
      liveRegion: isRunning,
      child: logo,
    );
  }
}

/// The By Decade chip to show: [choice] while it is still a decade with
/// albums, else the one with the most albums (a tie goes to the newest).
int? _pickDecade(List<HomeDecade>? decades, int? choice) {
  if (decades == null || decades.isEmpty) return null;
  if (decades.any((entry) => entry.decade == choice)) return choice;
  return decades
      .reduce(
        (best, entry) =>
            entry.count > best.count ||
                (entry.count == best.count && entry.decade > best.decade)
            ? entry
            : best,
      )
      .decade;
}

enum _HomeSectionDensity { comfortable, compact }

/// The recently played albums as the Home filters show them. Jump Back In and
/// Recently Played both read this, so they agree on which album is first.
AsyncValue<List<AlbumsTableData>> _homePlayedAlbums(
  WidgetRef ref, {
  required bool downloadedOnly,
  required bool likedOnly,
}) {
  // The downloaded variant emits [] until the ids load; show the shimmer
  // instead of hiding the section, or the error if they failed to load.
  if (downloadedOnly) {
    final ids = ref.watch(downloadedContentIdsProvider);
    if (ids.hasError && !ids.hasValue) {
      return AsyncError(ids.error!, ids.stackTrace!);
    }
    if (!ids.hasValue) return const AsyncLoading();
  }
  return ref
      .watch(
        downloadedOnly
            ? homeDownloadedRecentlyPlayedAlbumsProvider
            : homeRecentlyPlayedAlbumsProvider,
      )
      .whenData(
        (albums) => likedOnly
            ? albums.where((album) => album.starred != null).toList()
            : albums,
      );
}

void _invalidatePlayedAlbums(WidgetRef ref) {
  ref.invalidate(homeRecentlyPlayedAlbumsProvider);
  ref.invalidate(homeDownloadedRecentlyPlayedAlbumsProvider);
  ref.invalidate(downloadedContentIdsProvider);
}

enum _HomeSectionTemplate { carousel, compactList }

bool _homeRandomShowcaseItemsVisuallyChanged(
  List<HomeRandomShowcaseItem> previous,
  List<HomeRandomShowcaseItem> next,
) {
  if (identical(previous, next)) {
    return false;
  }
  if (previous.length != next.length) {
    return true;
  }
  for (var index = 0; index < previous.length; index++) {
    final prior = previous[index];
    final incoming = next[index];
    if (prior.stableId != incoming.stableId) {
      return true;
    }
    final changed = switch ((prior, incoming)) {
      (
        final HomeRandomShowcaseListenBrainz prior,
        final HomeRandomShowcaseListenBrainz incoming,
      ) =>
        prior.isLoading != incoming.isLoading ||
            (prior.playlist?.recommendations.length ?? 0) !=
                (incoming.playlist?.recommendations.length ?? 0),
      (
        final HomeRandomShowcaseTrending prior,
        final HomeRandomShowcaseTrending incoming,
      ) =>
        prior.isMatching != incoming.isMatching ||
            prior.tracks.length != incoming.tracks.length ||
            !listEquals(
              prior.songs.map((song) => song.id).toList(growable: false),
              incoming.songs.map((song) => song.id).toList(growable: false),
            ),
      (
        final HomeRandomShowcaseAlbum prior,
        final HomeRandomShowcaseAlbum incoming,
      ) =>
        prior.coverArtId != incoming.coverArtId ||
            prior.coverArtRevision != incoming.coverArtRevision,
      _ => false,
    };
    if (changed) {
      return true;
    }
  }
  return false;
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared section wrapper
// ─────────────────────────────────────────────────────────────────────────────

/// The list's own horizontal inset: a full-bleed backdrop reaches the page
/// edge by extending this far past a section.
double _homePageInset({
  required bool desktopMode,
  required bool compactWideLandscapeMode,
  bool wideHome = false,
}) => compactWideLandscapeMode || wideHome
    ? 10.0
    : (desktopMode ? NavisSpace.xl - NavisSpace.md : 0.0);

class _HomeSection<T> extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    required this.data,
    required this.builder,
    required this.isEmpty,
    this.desktopMode = false,
    this.adaptiveLayoutClass = AdaptiveLayoutClass.phoneCompact,
    this.compactWideLandscapeMode = false,
    this.wideHome = false,
    this.template = _HomeSectionTemplate.carousel,
    this.density = _HomeSectionDensity.comfortable,
    this.loadingBuilder,
    this.keepPreviousDataWhileLoading = false,
    this.onRetry,
    this.onSeeAll,
    this.caption,
    this.showcaseBackdrop = false,
    this.desktopInset = const EdgeInsetsDirectional.symmetric(horizontal: 16),
  });

  final String title;

  /// The desktop side inset; the wide pair narrows the sides facing each other.
  final EdgeInsetsDirectional desktopInset;

  /// Paints the You Might Like colour wash behind the title and the body, to
  /// the page edges (see [_ShowcaseBackdrop]). The body reports its cover.
  final bool showcaseBackdrop;

  /// Credit for the online service the section comes from, if any.
  final String? caption;
  final AsyncValue<T> data;
  final Widget Function(BuildContext context, T value) builder;
  final bool Function(T value) isEmpty;

  /// An empty section shows nothing at all: no header, no gap, no message.
  // hasValue, not asData: a reload that keeps an empty previous value must
  // stay hidden too.
  bool get hidesEmpty =>
      data.hasValue && !data.hasError && isEmpty(data.requireValue);

  final bool desktopMode;
  final AdaptiveLayoutClass adaptiveLayoutClass;
  final bool compactWideLandscapeMode;

  /// A wide touch pane: no card, shelves run to the page inset.
  final bool wideHome;
  final _HomeSectionTemplate template;
  final _HomeSectionDensity density;
  final Widget Function()? loadingBuilder;
  final bool keepPreviousDataWhileLoading;
  final VoidCallback? onRetry;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (hidesEmpty) return const SizedBox.shrink();
    final compactDensity = density == _HomeSectionDensity.compact;
    final showSeeAll = onSeeAll != null && data.asData != null;
    final titleWidget = NavisSectionHeader(
      title: title,
      caption: caption,
      onSeeAll: showSeeAll ? onSeeAll : null,
    );
    final sectionBody = data.when(
      skipLoadingOnRefresh: keepPreviousDataWhileLoading,
      skipLoadingOnReload: keepPreviousDataWhileLoading,
      data: (value) => builder(context, value),
      loading: () =>
          loadingBuilder?.call() ??
          (template == _HomeSectionTemplate.carousel
              ? _CarouselShimmer(
                  density: density,
                  compactWideLandscapeMode: compactWideLandscapeMode,
                )
              : _ListShimmer(density: density)),
      error: (error, _) => Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compactWideLandscapeMode ? 0 : 16,
        ),
        child: ErrorState(title: l10n.homeLoadErrorTitle, onRetry: onRetry),
      ),
    );

    final tabletMode =
        !desktopMode && adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;
    // The wash runs behind the title as well as the body, so it wraps the
    // whole section. It is flat-free and card-aware: inside the tablet card
    // it fills the card and fades into the card colour.
    final loaded = data.value;
    final washVisible =
        showcaseBackdrop &&
        !NavisColorStyleData.of(context).flatSurfaces &&
        !data.hasError &&
        loaded != null &&
        !isEmpty(loaded);
    // Page edges beside a bare system inset (notch, status strip) fade out;
    // the sidebar, the rail and the tablet card stay hard edges.
    final bare = desktopMode || !showcaseBackdrop
        ? (left: false, right: false)
        : bareSideInsetsOf(context);
    Widget backdrop(
      Widget child, {
      Color? surface,
      double bleed = 0,
      bool fadeSides = false,
    }) => showcaseBackdrop
        ? _ShowcaseBackdrop(
            washVisible: washVisible,
            bleed: bleed,
            surface: surface,
            subtle: desktopMode,
            fadeLeft: fadeSides && bare.left,
            fadeRight: fadeSides && bare.right,
            child: child,
          )
        : child;
    final pageInset = _homePageInset(
      desktopMode: desktopMode,
      compactWideLandscapeMode: compactWideLandscapeMode,
      wideHome: wideHome,
    );

    if (tabletMode && !compactWideLandscapeMode && !wideHome && !desktopMode) {
      final cardColor =
          Theme.of(context).cardTheme.color ??
          Theme.of(context).colorScheme.surfaceContainerLow;
      return Card(
        margin: const EdgeInsets.symmetric(horizontal: 12),
        clipBehavior: Clip.antiAlias,
        color: cardColor,
        child: backdrop(
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                titleWidget,
                SizedBox(height: compactDensity ? 8 : 10),
                sectionBody,
              ],
            ),
          ),
          surface: cardColor,
        ),
      );
    }

    return backdrop(
      desktopMode
          ? Padding(
              padding: desktopInset,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  titleWidget,
                  SizedBox(height: compactDensity ? 8 : 10),
                  sectionBody,
                ],
              ),
            )
          : tabletMode
          ? Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: titleWidget,
                  ),
                  SizedBox(height: compactDensity ? 8 : 10),
                  sectionBody,
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: titleWidget,
                ),
                SizedBox(height: compactDensity ? 8 : 10),
                sectionBody,
              ],
            ),
      bleed: pageInset,
      fadeSides: true,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Album carousels (horizontal scroll of square AlbumCards)
// ─────────────────────────────────────────────────────────────────────────────

/// Horizontal shelf shell shared by the server and local album carousels.
/// [itemCount] may trim the list by the usable width and card size.
class _AlbumShelf extends StatelessWidget {
  const new({
    required this.itemBuilder,
    required this.itemCount,
    required this.padded,
    required this.density,
  });

  final Widget Function(BuildContext context, int index, double cardSize)
  itemBuilder;
  final int Function(double usableWidth, double cardSize) itemCount;
  final bool padded;
  final _HomeSectionDensity density;

  @override
  Widget build(BuildContext context) {
    final compactDensity = density == _HomeSectionDensity.compact;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final cardSize = ContentLayout.shelfCardExtent(
          width,
          compact: compactDensity,
        );
        final horizontalPadding = padded ? 16.0 : 0.0;
        final usableWidth = (width - horizontalPadding * 2).clamp(
          0.0,
          double.infinity,
        );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: ContentShelf(
            height: cardSize + albumCardExtraHeight(context),
            extent: cardSize,
            gap: ContentLayout.gap(usableWidth),
            itemCount: itemCount(usableWidth, cardSize),
            itemBuilder: (context, index) =>
                itemBuilder(context, index, cardSize),
          ),
        );
      },
    );
  }
}

/// Carousel for [Album] objects coming from the server API.
class _ServerAlbumCarousel extends ConsumerWidget {
  const new({
    required this.albums,
    required this.onTap,
    required this.desktopMode,
    required this.tabletMode,
    required this.adaptiveLayoutClass,
    required this.compactWideLandscapeMode,
    this.density = _HomeSectionDensity.comfortable,
  });

  final List<Album> albums;
  final void Function(Album album) onTap;
  final bool desktopMode;
  final bool tabletMode;
  final AdaptiveLayoutClass adaptiveLayoutClass;
  final bool compactWideLandscapeMode;
  final _HomeSectionDensity density;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _AlbumShelf(
      padded: !(desktopMode || tabletMode),
      density: density,
      itemCount: (_, _) => albums.length,
      itemBuilder: (context, index, cardSize) {
        final album = albums[index];
        return AlbumCardContent(
          name: album.name,
          artist: album.artist,
          coverArtId: album.coverArt,
          albumId: album.id,
          size: AlbumCardSize.compact,
          extent: cardSize,
          isExternalSource: isExternalCatalogSource(
            id: album.id,
            apiIsExternal: album.isExternal,
          ),
          onTap: () => onTap(album),
          onLongPress: () => showAlbumContextMenu(context, ref, album.id),
          onSecondaryTapDown: (details) => showAlbumContextMenu(
            context,
            ref,
            album.id,
            anchor: details.globalPosition,
          ),
        );
      },
    );
  }
}

class _LocalAlbumCarousel extends ConsumerWidget {
  const new({
    required this.albums,
    required this.onTap,
    required this.desktopMode,
    required this.tabletMode,
    required this.adaptiveLayoutClass,
    required this.compactWideLandscapeMode,
    this.limitToShelf = false,
    this.subtitleOf,
    this.density = _HomeSectionDensity.comfortable,
  });

  final List<AlbumsTableData> albums;
  final void Function(AlbumsTableData album) onTap;

  /// Replaces each card's artist line.
  final String Function(AlbumsTableData album)? subtitleOf;

  /// Caps the shelf at what fits one row (Recently Liked).
  final bool limitToShelf;
  final bool desktopMode;
  final bool tabletMode;
  final AdaptiveLayoutClass adaptiveLayoutClass;
  final bool compactWideLandscapeMode;
  final _HomeSectionDensity density;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _AlbumShelf(
      padded: !(desktopMode || tabletMode),
      density: density,
      itemCount: (usableWidth, cardSize) => limitToShelf
          ? math.min(
              albums.length,
              ContentLayout.shelfLimit(usableWidth, cardSize),
            )
          : albums.length,
      itemBuilder: (context, index, cardSize) {
        final album = albums[index];
        return AlbumCard(
          album: album,
          size: AlbumCardSize.compact,
          extent: cardSize,
          subtitle: subtitleOf?.call(album),
          onTap: () => onTap(album),
          onLongPress: () => showAlbumContextMenu(context, ref, album.id),
          onSecondaryTapDown: (details) => showAlbumContextMenu(
            context,
            ref,
            album.id,
            anchor: details.globalPosition,
          ),
        );
      },
    );
  }
}

/// Made for You: one card per weekly mix or Trending, at the album size.
class _PlaylistCarousel extends ConsumerWidget {
  const new({
    required this.items,
    required this.desktopMode,
    required this.tabletMode,
    this.density = _HomeSectionDensity.comfortable,
  });

  final List<PlaylistLibraryItem> items;
  final bool desktopMode;
  final bool tabletMode;
  final _HomeSectionDensity density;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return _AlbumShelf(
      padded: !(desktopMode || tabletMode),
      density: density,
      itemCount: (_, _) => items.length,
      itemBuilder: (context, index, cardSize) {
        final item = items[index];
        final virtual = item.virtualPlaylist;
        final tracks = item.trendingTracks;
        return AlbumCardContent(
          key: ValueKey<String>('homeMadeForYou-${item.id}'),
          name: virtual?.localizedTitle(l10n) ?? l10n.homeTrendingTitle,
          artist: virtual != null
              ? <String>[
                  l10n.weeklyPlaylistServiceName,
                  l10n.playlistsSongCount(virtual.totalCount),
                ].join(' • ')
              : l10n.trendingPlaylistMeta(tracks!.length),
          size: AlbumCardSize.compact,
          extent: cardSize,
          artwork: LayoutBuilder(
            builder: (context, box) => virtual != null
                ? ListenBrainzPlaylistArtwork(
                    playlist: virtual,
                    size: box.maxWidth,
                  )
                : PlaylistCoverMosaic(
                    coverArtIds: <String>[
                      ...?tracks
                          ?.map((track) => track.resolvedSong?.coverArt)
                          .nonNulls,
                    ],
                    size: box.maxWidth,
                    fallbackIcon: Icons.trending_up_rounded,
                  ),
          ),
          onTap: () => virtual != null
              ? NavService.openListenBrainzWeeklyDetail(
                  context,
                  ref,
                  virtual.playlist.sourcePatch ?? '',
                )
              : NavService.openPlaylistDetail(context, ref, item.id),
        );
      },
    );
  }
}

class _CarouselEdgeArrow extends StatelessWidget {
  const new({
    super.key,
    required this.icon,
    required this.onPressed,
    this.extent = 48,
    this.elevation = 3,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final double extent;
  final double elevation;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final arrow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: colors.surfaceContainerHigh.withValues(alpha: 0.92),
        elevation: elevation,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: extent,
            height: extent,
            child: Icon(icon, size: extent < 48 ? 20 : null),
          ),
        ),
      ),
    );
    final label = tooltip;
    return label == null ? arrow : Tooltip(message: label, child: arrow);
  }
}

class _DesktopRandomAlbumsPager extends ConsumerStatefulWidget {
  const new({
    required this.albums,
    this.density = _HomeSectionDensity.comfortable,
    this.freezeListUpdates = false,
  });

  final List<HomeRandomShowcaseItem> albums;
  final _HomeSectionDensity density;
  final bool freezeListUpdates;

  @override
  ConsumerState<_DesktopRandomAlbumsPager> createState() =>
      _DesktopRandomAlbumsPagerState();
}

class _DesktopRandomAlbumsPagerState
    extends ConsumerState<_DesktopRandomAlbumsPager> {
  late final PageController _pageController;
  late List<HomeRandomShowcaseItem> _displayedAlbums;
  int _currentPage = 0;
  String? _currentStableId;

  @override
  void initState() {
    super.initState();
    _displayedAlbums = List<HomeRandomShowcaseItem>.unmodifiable(widget.albums);
    if (_displayedAlbums.isNotEmpty) {
      _currentStableId = _displayedAlbums.first.stableId;
    }
    _pageController = PageController();
  }

  @override
  void didUpdateWidget(covariant _DesktopRandomAlbumsPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.freezeListUpdates && _displayedAlbums.isNotEmpty) return;
    final incoming = List<HomeRandomShowcaseItem>.unmodifiable(widget.albums);
    final oldIds = _displayedAlbums.map((item) => item.stableId).toList();
    final newIds = incoming.map((item) => item.stableId).toList();
    if (listEquals(oldIds, newIds)) {
      if (_homeRandomShowcaseItemsVisuallyChanged(_displayedAlbums, incoming)) {
        _displayedAlbums = incoming;
      }
      return;
    }
    final retained = incoming.indexWhere(
      (item) => item.stableId == _currentStableId,
    );
    _displayedAlbums = incoming;
    _currentPage = incoming.isEmpty
        ? 0
        : retained >= 0
        ? retained
        : _currentPage.clamp(0, incoming.length - 1);
    _currentStableId = incoming.isEmpty
        ? null
        : incoming[_currentPage].stableId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _pageController.hasClients &&
          _displayedAlbums.isNotEmpty) {
        _pageController.jumpToPage(_currentPage);
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _animateToPage(int target) {
    if (!_pageController.hasClients || _displayedAlbums.isEmpty) {
      return;
    }
    final clampedTarget = target.clamp(0, _displayedAlbums.length - 1);
    if (clampedTarget == _currentPage) {
      return;
    }
    if (MotionPolicy.of(context).reduceMotion) {
      _pageController.jumpToPage(clampedTarget);
    } else {
      _pageController.animateToPage(
        clampedTarget,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  double _heroHeightFor(double availableWidth) {
    final compact = widget.density == _HomeSectionDensity.compact;
    return (availableWidth * (compact ? 0.26 : 0.29)).clamp(
      compact ? 300.0 : 330.0,
      compact ? 330.0 : 360.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_displayedAlbums.isEmpty) {
      return const SizedBox.shrink();
    }

    final currentItem =
        _displayedAlbums[_currentPage.clamp(0, _displayedAlbums.length - 1)];
    final flat = NavisColorStyleData.of(context).flatSurfaces;
    final pager = Column(
      key: const ValueKey<String>('home-random-desktop-pager'),
      children: <Widget>[
        LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final cardMode = availableWidth < 640;
            final height = cardMode
                ? (widget.density == _HomeSectionDensity.compact
                      ? 240.0
                      : 260.0)
                : _heroHeightFor(availableWidth);
            return SizedBox(
              height: height,
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: PageView.builder(
                      key: const ValueKey<String>(
                        'home-random-desktop-pageview',
                      ),
                      controller: _pageController,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _displayedAlbums.length,
                      onPageChanged: (page) {
                        if (!mounted) {
                          return;
                        }
                        setState(() {
                          _currentPage = page;
                          _currentStableId = _displayedAlbums[page].stableId;
                        });
                      },
                      itemBuilder: (context, index) {
                        return Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: flat ? 0 : 2,
                          ),
                          child: KeyedSubtree(
                            key: ValueKey<String>(
                              _displayedAlbums[index].stableId,
                            ),
                            child: cardMode
                                ? _RandomAlbumsHeroCard(
                                    album: _displayedAlbums[index],
                                  )
                                : _DesktopRandomAlbumPage(
                                    album: _displayedAlbums[index],
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
                  // The wide hero keeps its arrows beside the cover strip so
                  // they never cover the track list's row actions.
                  if (cardMode &&
                      _displayedAlbums.length > 1 &&
                      _currentPage > 0)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _CarouselEdgeArrow(
                        icon: Icons.chevron_left_rounded,
                        onPressed: () => _animateToPage(_currentPage - 1),
                      ),
                    ),
                  if (cardMode &&
                      _displayedAlbums.length > 1 &&
                      _currentPage < _displayedAlbums.length - 1)
                    Align(
                      alignment: Alignment.centerRight,
                      child: _CarouselEdgeArrow(
                        icon: Icons.chevron_right_rounded,
                        onPressed: () => _animateToPage(_currentPage + 1),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        if (_displayedAlbums.length > 1) ...<Widget>[
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final cardMode = constraints.maxWidth < 640;
              final l10n = AppLocalizations.of(context)!;
              return _DesktopRandomMiniCoverStrip(
                albums: _displayedAlbums,
                currentPage: _currentPage,
                onPageSelected: _animateToPage,
                previousTooltip: l10n.nowPlayingPrevious,
                nextTooltip: l10n.nowPlayingNext,
                showArrows: !cardMode,
              );
            },
          ),
        ],
      ],
    );
    // The section backdrop paints the wash; the pager only reports its cover.
    _ShowcaseBackdrop.report(
      context,
      coverArtId: _showcaseWashCoverId(currentItem),
      coverArtRevision: _showcaseWashCoverRevision(currentItem),
    );
    return pager;
  }
}

class _DesktopRandomAlbumPage extends ConsumerWidget {
  const new({required this.album});

  final HomeRandomShowcaseItem album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (album) {
      final HomeRandomShowcasePlaylist item => _DesktopPlaylistPage(item: item),
      final HomeRandomShowcaseAlbum album => _albumPage(context, album),
    };
  }

  Widget _albumPage(BuildContext context, HomeRandomShowcaseAlbum album) {
    final colors = Theme.of(context).colorScheme;
    final flat = NavisColorStyleData.of(context).flatSurfaces;
    return LayoutBuilder(
      builder: (context, constraints) {
        final pageHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 330.0;
        final coverWidth = math.min(pageHeight, constraints.maxWidth * 0.4);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: coverWidth,
              height: pageHeight,
              child: _DesktopRandomAlbumVisual(album: album),
            ),
            SizedBox(width: flat ? NavisSpace.md : 8),
            Expanded(
              child: SizedBox(
                height: pageHeight,
                child: _desktopPageSurface(
                  radius: NavisShapeData.of(context).xlAll,
                  flat: flat,
                  colors: colors,
                  child: _DesktopRandomAlbumSongList(album: album),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The track-list surface beside a desktop hero cover: the translucent bordered
/// card normally; under Flat nothing, so the list sits directly on the page
/// background.
Widget _desktopPageSurface({
  required BorderRadius radius,
  required bool flat,
  required ColorScheme colors,
  required Widget child,
}) {
  if (flat) return child;
  return DecoratedBox(
    decoration: BoxDecoration(
      color: colors.surfaceContainerLowest.withValues(alpha: 0.28),
      borderRadius: radius,
      border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.34)),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: child,
    ),
  );
}

class _DesktopRandomAlbumVisual extends ConsumerWidget {
  const new({required this.album});

  final HomeRandomShowcaseAlbum album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverShape = ref.watch(coverArtShapeProvider);
    final coverRadius = artworkBorderRadius(
      coverShape,
      extent: double.infinity,
    );

    return Material(
      color: Colors.transparent,
      borderRadius: NavisShapeData.of(context).lgAll,
      child: InkWell(
        borderRadius: NavisShapeData.of(context).lgAll,
        onTap: () => NavService.openAlbumDetail(context, ref, album.id),
        enableFeedback: false,
        onLongPress: withLongPressHaptic(
          () => showAlbumContextMenu(context, ref, album.id),
        ),
        onSecondaryTapDown: (details) => showAlbumContextMenu(
          context,
          ref,
          album.id,
          anchor: details.globalPosition,
        ),
        child: Padding(
          padding: NavisColorStyleData.of(context).flatSurfaces
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(2, 4, 2, 4),
          child: SizedBox.expand(
            child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(borderRadius: coverRadius),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  CoverArtImage(
                    coverArtId: album.coverArtId,
                    revision: album.coverArtRevision,
                    size: kCoverArtStandardSize,
                    fit: BoxFit.cover,
                    placeholderIcon: Icons.album_outlined,
                    borderRadius: coverRadius,
                    isExternalSource: album.isExternal,
                  ),
                  Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      const Positioned.fill(
                        child: ArtworkScrim(
                          alphas: <int>[0, 0, 0x66, 0xD0],
                          stops: <double>[0, 0.52, 0.74, 1],
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              MarqueeText(
                                album.name,
                                style: Theme.of(context).textTheme.titleMedium!
                                    .copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      shadows: const <Shadow>[
                                        Shadow(
                                          offset: Offset(0, 1),
                                          blurRadius: 2,
                                          color: Color(0x99000000),
                                        ),
                                      ],
                                    ),
                              ),
                              if (album.artist != null &&
                                  album.artist!.trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    album.artist!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: const Color(0xE6FFFFFF),
                                          shadows: const <Shadow>[
                                            Shadow(
                                              offset: Offset(0, 1),
                                              blurRadius: 2,
                                              color: Color(0x99000000),
                                            ),
                                          ],
                                        ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A hero playlist on desktop: its cover beside its song list.
class _DesktopPlaylistPage extends ConsumerWidget {
  const new({required this.item});

  final HomeRandomShowcasePlaylist item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flat = NavisColorStyleData.of(context).flatSurfaces;
    return LayoutBuilder(
      builder: (context, constraints) {
        final pageHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 330.0;
        final coverWidth = math.min(pageHeight, constraints.maxWidth * 0.4);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: coverWidth,
              height: pageHeight,
              child: _ShowcasePlaylistVisual(item: item),
            ),
            SizedBox(width: flat ? NavisSpace.md : 8),
            Expanded(
              child: SizedBox(
                height: pageHeight,
                child: _desktopPageSurface(
                  radius: NavisShapeData.of(context).xlAll,
                  flat: flat,
                  colors: Theme.of(context).colorScheme,
                  child: switch (item) {
                    final HomeRandomShowcaseListenBrainz item =>
                      _DesktopListenBrainzSongList(
                        key: ValueKey<String>(item.stableId),
                        item: item,
                      ),
                    final HomeRandomShowcaseTrending item =>
                      _DesktopTrendingSongList(
                        key: ValueKey<String>(item.stableId),
                        item: item,
                      ),
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A hero playlist's cover on desktop, with its title and availability.
class _ShowcasePlaylistVisual extends ConsumerWidget {
  const new({required this.item});

  final HomeRandomShowcasePlaylist item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: artworkBorderRadius(
          ref.watch(coverArtShapeProvider),
          extent: double.infinity,
        ),
      ),
      child: InkWell(
        onTap: _showcasePlaylistOpener(context, ref, item),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            _ShowcasePlaylistArtwork(item: item, size: 480),
            ArtworkScrim(alphas: const <int>[0, 199]),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      item.localizedTitle(AppLocalizations.of(context)!),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _showcasePlaylistAvailability(l10n, item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (item.isLoading)
              const Positioned(
                top: 14,
                right: 14,
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DesktopListenBrainzSongList extends ConsumerStatefulWidget {
  const new({required this.item, super.key});

  final HomeRandomShowcaseListenBrainz item;

  @override
  ConsumerState<_DesktopListenBrainzSongList> createState() =>
      _DesktopListenBrainzSongListState();
}

class _DesktopListenBrainzSongListState
    extends ConsumerState<_DesktopListenBrainzSongList> {
  final ScrollController _scrollController = ScrollController();
  var _hadRecommendations = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final item = widget.item;
    final recommendations = item.playlist?.recommendations ?? const [];
    if (recommendations.isNotEmpty) {
      _hadRecommendations = true;
    }
    if ((item.isLoading || item.playlist == null) && !_hadRecommendations) {
      return Center(
        child: Text(
          l10n.weeklyPlaylistLoading,
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    if (recommendations.isEmpty) {
      return Center(
        child: Text(
          l10n.weeklyPlaylistNoTracksYet,
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    return ListView.builder(
      key: PageStorageKey<String>('lb-desktop-songs-${item.stableId}'),
      controller: _scrollController,
      padding: EdgeInsets.zero,
      itemCount: recommendations.length,
      itemBuilder: (context, index) {
        final recommendation = recommendations[index];
        return _ListenBrainzRecommendationTile(
          recommendation: recommendation,
          index: index + 1,
          // Numbered hero list without artwork: denser rows.
          minHeight: 48,
          twoLineTitle: false,
          leadingExtent: 32,
          onPlay: (_) => _playWeeklyRecommendation(ref, recommendations, index),
          onSearch: (track) {
            NavService.openSearch(
              context,
              ref,
              '${track.title} ${track.creator ?? ''}'.trim(),
            );
          },
        );
      },
    );
  }
}

/// Plays the weekly-playlist recommendation at [index]. With Album Queue on
/// the whole playlist's matched songs (on the server or remote) are queued
/// from that song, like an album; otherwise only that song plays. Match
/// flows stay collapsed: the playlist already chose these songs.
void _playWeeklyRecommendation(
  WidgetRef ref,
  List<ListenBrainzResolvedRecommendation> recommendations,
  int index,
) {
  final playback = listenBrainzPlaybackFrom(recommendations, index);
  if (playback == null) return;
  playSongInCollection(ref, playback.songs, playback.startIndex);
}

/// Trending Now's chart in the desktop hero: every song numbered by chart
/// position, playable ones played like a weekly playlist (see
/// [playSongInCollection]), the others marked like weekly-playlist rows
/// with a Search action.
class _DesktopTrendingSongList extends ConsumerWidget {
  const new({required this.item, super.key});

  final HomeRandomShowcaseTrending item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = item.songs;
    // The play index of each chart row with a song.
    final playIndexes = <int, int>{};
    var playable = 0;
    for (var i = 0; i < item.tracks.length; i++) {
      if (item.tracks[i].resolvedSong != null) playIndexes[i] = playable++;
    }
    return ListView.builder(
      key: const PageStorageKey<String>('trending-desktop-songs'),
      padding: EdgeInsets.zero,
      itemCount: item.tracks.length,
      itemBuilder: (context, index) {
        final playIndex = playIndexes[index];
        return _TrendingSongRow(
          track: item.tracks[index],
          onTap: playIndex == null
              ? null
              : () => playSongInCollection(ref, songs, playIndex),
        );
      },
    );
  }
}

class _TrendingSongRow extends ConsumerWidget {
  const new({required this.track, required this.onTap});

  final ResolvedArtistTopTrack track;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final song = track.resolvedSong;
    final unavailable = song == null && !track.isMatching;
    final playbackState = song == null
        ? SongPlaybackIndicatorState.inactive
        : ref.watch(songPlaybackIndicatorStateProvider(song.id));
    final row = AdaptiveTrackRow(
      key: ValueKey<String>(
        song == null
            ? 'trending-desktop-row-rank-${track.rank}'
            : 'trending-desktop-row-${song.id}',
      ),
      title: song?.title ?? track.title,
      artist: song?.artist ?? track.artist,
      album: song?.album,
      duration: song?.duration,
      selected: playbackState.isSelected,
      isRemote:
          song != null &&
          isExternalCatalogSource(id: song.id, apiIsExternal: song.isExternal),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      leadingExtent: 32,
      leadingGap: 6,
      // Constant so matched rows (no action) line up with unmatched rows
      // (Search action).
      actionExtent: 96,
      // Numbered hero list without artwork: denser rows.
      minHeight: 48,
      twoLineTitle: false,
      titleBadge: song != null
          ? null
          : TrackMatchStatusLabel(
              kind: track.isMatching
                  ? TrackMatchLabelKind.matching
                  : TrackMatchLabelKind.unavailable,
            ),
      leading: SizedBox(
        width: 32,
        child: Center(
          child: playbackState.isSelected
              ? SongPlaybackMarker(state: playbackState)
              : Text('${track.rank}', maxLines: 1),
        ),
      ),
      actions: song != null
          ? null
          : IconButton(
              tooltip: track.isMatching
                  ? l10n.weeklyPlaylistMatching
                  : l10n.weeklyPlaylistSearchAction,
              icon: Icon(
                track.isMatching
                    ? Icons.hourglass_empty_rounded
                    : Icons.search_rounded,
              ),
              onPressed: track.isMatching
                  ? null
                  : () => NavService.openSearch(
                      context,
                      ref,
                      '${track.title} ${track.artist}'.trim(),
                    ),
            ),
      onTap: onTap,
    );
    return SongPlaybackSemantics(
      state: playbackState,
      child: Opacity(
        opacity: unavailable ? TrackMatchStatusLabel.unavailableOpacity : 1,
        child: row,
      ),
    );
  }
}

class _ListenBrainzLoadingArtwork extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(color: colors.surfaceContainerHighest),
      child: Center(
        child: Icon(
          Icons.graphic_eq_rounded,
          size: 72,
          color: colors.onSurfaceVariant.withValues(alpha: 0.72),
        ),
      ),
    );
  }
}

/// Height of one Home hero track row (48 px minimum plus 4 px padding above
/// and below) and the gap between rows.
const double _kDesktopSongRowHeight = 56;
const double _kDesktopSongRowGap = 4;

/// The tallest height at most [available] that shows only whole rows of
/// [count] tracks (the full list height when it all fits).
@visibleForTesting
double snapDesktopSongListHeight(double available, int count) {
  const step = _kDesktopSongRowHeight + _kDesktopSongRowGap;
  if (count <= 0) return 0;
  final full = count * step - _kDesktopSongRowGap;
  if (full <= available) return full;
  final rows = ((available + _kDesktopSongRowGap) / step).floor();
  if (rows < 1) return available;
  return rows * step - _kDesktopSongRowGap;
}

class _DesktopRandomAlbumSongList extends ConsumerWidget {
  const new({required this.album});

  final HomeRandomShowcaseAlbum album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final albumAsync = ref.watch(albumProvider(album.id));
    final fallbackAsync = ref.watch(songByIdProvider(album.id));
    final albumData = albumAsync.asData?.value;
    final fallbackSong = fallbackAsync.asData?.value;
    final allSongs = _resolveDesktopRandomSongs(
      albumSongs: albumData?.songs,
      fallbackSong: fallbackSong,
    );
    final waitingForData =
        (albumAsync.isLoading || fallbackAsync.isLoading) &&
        albumData == null &&
        fallbackSong == null;

    if (waitingForData) {
      return Center(
        child: Text(
          l10n.commonLoading,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }

    if (allSongs.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              l10n.homeRandomEmptySubtitle,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              style: NavisColorStyleData.tonalStyleOf(context),
              onPressed: () =>
                  NavService.openAlbumDetail(context, ref, album.id),
              icon: const Icon(Icons.album_outlined),
              label: Text(l10n.librarySongMenuOpenAlbum),
            ),
          ],
        ),
      );
    }

    final colors = Theme.of(context).colorScheme;
    Future<void> queueAll({required bool shuffle}) {
      final songs = <SongsTableData>[...allSongs];
      if (shuffle) songs.shuffle();
      ref
          .read(librarySyncControllerProvider.notifier)
          .registerAlbumInteraction(album.id);
      return ref
          .read(queueProvider.notifier)
          .replaceWithTableData(
            songs,
            originalOrder: shuffle
                ? allSongs.map((song) => song.id).toList()
                : null,
          );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 0, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _showcaseMetaLine(l10n, album),
                  key: const ValueKey<String>('home-random-desktop-reason'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
              EntityActionBar(
                compact: true,
                playKey: const ValueKey<String>('home-random-desktop-play'),
                shuffleKey: const ValueKey<String>(
                  'home-random-desktop-shuffle',
                ),
                onPlay: () => unawaited(queueAll(shuffle: false)),
                onShuffle: () => unawaited(queueAll(shuffle: true)),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final list = ListView.separated(
                key: ValueKey<String>(
                  'home-random-desktop-song-list-${album.id}',
                ),
                padding: EdgeInsets.zero,
                itemCount: allSongs.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: _kDesktopSongRowGap),
                itemBuilder: (context, index) {
                  final song = allSongs[index];
                  return _DesktopRandomAlbumSongRow(
                    song: song,
                    albumTracks: allSongs,
                    queueStartIndex: index,
                    displayIndex: index + 1,
                  );
                },
              );
              // Flat has no card edge to clip against, so a half-cut last row
              // reads as a glitch: show only whole rows.
              final height = constraints.maxHeight;
              if (!NavisColorStyleData.of(context).flatSurfaces ||
                  !height.isFinite) {
                return list;
              }
              final snapped = snapDesktopSongListHeight(
                height,
                allSongs.length,
              );
              return Align(
                alignment: Alignment.topCenter,
                child: SizedBox(height: snapped, child: list),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DesktopRandomAlbumSongRow extends ConsumerWidget {
  const new({
    required this.song,
    required this.albumTracks,
    required this.queueStartIndex,
    required this.displayIndex,
  });

  final SongsTableData song;
  final List<SongsTableData> albumTracks;
  final int queueStartIndex;
  final int displayIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackState = ref.watch(
      songPlaybackIndicatorStateProvider(song.id),
    );
    final row = AdaptiveTrackRow(
      key: ValueKey<String>('home-random-desktop-song-row-${song.id}'),
      title: song.title,
      artist: song.artistName,
      album: song.albumName,
      duration: song.duration,
      selected: playbackState.isSelected,
      isRemote: song.isExternal,
      leadingExtent: 24,
      leadingGap: 6,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      // Numbered hero list without artwork: denser rows.
      minHeight: 48,
      twoLineTitle: false,
      leading: Center(
        child: playbackState.isSelected
            ? SongPlaybackMarker(state: playbackState, size: 17)
            : Text('$displayIndex', textAlign: TextAlign.center),
      ),
      actions: DesktopSongActions(song: song, keyPrefix: 'home-random-desktop'),
      onTap: () => playTableSongInCollection(
        ref,
        albumTracks,
        queueStartIndex,
        expandMatchFlows: true,
      ),
      onSecondaryTapDown: (details) => unawaited(
        showSongContextMenu(context, ref, song, anchor: details.globalPosition),
      ),
    );
    return SongPlaybackSemantics(state: playbackState, child: row);
  }
}

class _DesktopRandomMiniCoverStrip extends ConsumerWidget {
  const new({
    required this.albums,
    required this.currentPage,
    required this.onPageSelected,
    required this.previousTooltip,
    required this.nextTooltip,
    this.showArrows = false,
  });

  final List<HomeRandomShowcaseItem> albums;
  final int currentPage;
  final ValueChanged<int> onPageSelected;
  final String previousTooltip;
  final String nextTooltip;
  final bool showArrows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverShape = ref.watch(coverArtShapeProvider);
    final coverRadius = artworkBorderRadius(
      coverShape,
      extent: double.infinity,
    );
    final colors = Theme.of(context).colorScheme;

    final scroller = MouseDragScroll(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List<Widget>.generate(albums.length, (index) {
            final item = albums[index];
            final active = currentPage == index;
            return Padding(
              padding: EdgeInsets.only(
                right: index == albums.length - 1 ? 0 : 6,
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: coverRadius,
                child: InkWell(
                  key: ValueKey<String>(
                    'home-random-desktop-mini-cover-$index',
                  ),
                  borderRadius: coverRadius,
                  onTap: () => onPageSelected(index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    width: active ? 34 : 32,
                    height: active ? 34 : 32,
                    padding: const EdgeInsets.all(1.2),
                    decoration: BoxDecoration(
                      borderRadius: coverRadius,
                      border: Border.all(
                        color: active
                            ? colors.primary
                            : colors.outlineVariant.withValues(alpha: 0.42),
                        width: active ? 1.6 : 1.0,
                      ),
                    ),
                    child: _RandomMiniCover(
                      item: item,
                      borderRadius: coverRadius,
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
    if (!showArrows) {
      return SizedBox(
        height: 42,
        child: Align(alignment: Alignment.center, child: scroller),
      );
    }
    const arrowExtent = 36.0;
    const arrowSlot = SizedBox.square(dimension: arrowExtent + 4);
    return SizedBox(
      height: 42,
      child: Center(
        child: Row(
          key: const ValueKey<String>('home-random-desktop-strip-controls'),
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (currentPage > 0)
              _CarouselEdgeArrow(
                key: const ValueKey<String>('home-random-desktop-previous'),
                icon: Icons.chevron_left_rounded,
                extent: arrowExtent,
                elevation: 0,
                tooltip: previousTooltip,
                onPressed: () => onPageSelected(currentPage - 1),
              )
            else
              arrowSlot,
            const SizedBox(width: 8),
            Flexible(child: scroller),
            const SizedBox(width: 8),
            if (currentPage < albums.length - 1)
              _CarouselEdgeArrow(
                key: const ValueKey<String>('home-random-desktop-next'),
                icon: Icons.chevron_right_rounded,
                extent: arrowExtent,
                elevation: 0,
                tooltip: nextTooltip,
                onPressed: () => onPageSelected(currentPage + 1),
              )
            else
              arrowSlot,
          ],
        ),
      ),
    );
  }
}

class _RandomMiniCover extends StatelessWidget {
  const new({required this.item, required this.borderRadius});

  final HomeRandomShowcaseItem item;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: switch (item) {
        final HomeRandomShowcasePlaylist playlist => _ShowcasePlaylistArtwork(
          item: playlist,
          size: 96,
        ),
        final HomeRandomShowcaseAlbum album => CoverArtImage(
          coverArtId: album.coverArtId,
          revision: album.coverArtRevision,
          size: 96,
          fit: BoxFit.cover,
          placeholderIcon: Icons.album_outlined,
          isExternalSource: album.isExternal,
        ),
      },
    );
  }
}

List<SongsTableData> _resolveDesktopRandomSongs({
  required List<SongsTableData>? albumSongs,
  required SongsTableData? fallbackSong,
}) {
  final candidates = <SongsTableData>[
    ...(albumSongs ?? const <SongsTableData>[]),
    if ((albumSongs == null || albumSongs.isEmpty) && fallbackSong != null)
      fallbackSong,
  ];
  candidates.sort(_compareDesktopRandomSongs);
  return List<SongsTableData>.unmodifiable(candidates);
}

int _compareDesktopRandomSongs(SongsTableData a, SongsTableData b) {
  final discComparison = (a.discNumber ?? 1).compareTo(b.discNumber ?? 1);
  if (discComparison != 0) {
    return discComparison;
  }

  final trackComparison = (a.track ?? 1 << 20).compareTo(b.track ?? 1 << 20);
  if (trackComparison != 0) {
    return trackComparison;
  }

  final titleComparison = a.title.toLowerCase().compareTo(
    b.title.toLowerCase(),
  );
  if (titleComparison != 0) {
    return titleComparison;
  }

  return a.id.compareTo(b.id);
}

class _RandomAlbumsHeroCarousel extends ConsumerStatefulWidget {
  const new({
    required this.albums,
    required this.desktopMode,
    required this.adaptiveLayoutClass,
    this.density = _HomeSectionDensity.comfortable,
    this.freezeListUpdates = false,
  });

  final List<HomeRandomShowcaseItem> albums;
  final bool desktopMode;
  final AdaptiveLayoutClass adaptiveLayoutClass;
  final _HomeSectionDensity density;
  final bool freezeListUpdates;

  @override
  ConsumerState<_RandomAlbumsHeroCarousel> createState() =>
      _RandomAlbumsHeroCarouselState();
}

class _RandomAlbumsHeroCarouselState
    extends ConsumerState<_RandomAlbumsHeroCarousel>
    with WidgetsBindingObserver {
  static const int _kVirtualLoopCycles = 10000;
  late PageController _pageController;
  double _viewportFraction = 0.66;
  double? _pendingViewportFraction;
  Timer? _viewportFractionTimer;
  late List<HomeRandomShowcaseItem> _displayedAlbums;
  late final RecommendationAutoAdvance _autoAdvance;

  /// Phone: a left-aligned shelf of ~220 cards with captions below, no dots.
  bool get _phoneShelf =>
      !widget.desktopMode &&
      widget.adaptiveLayoutClass == AdaptiveLayoutClass.phoneCompact;
  static const double _phoneCardSide = 220;
  static const double _phonePageInset = 16;
  final GlobalKey _viewportKey = GlobalKey();
  ScrollPosition? _homeScrollPosition;
  bool _visibilityCheckPending = false;
  bool _heroVisible = false;
  bool _gestureActive = false;
  bool _pageScrolling = false;
  bool _manualPageScroll = false;
  bool _enabled = false;
  bool _homeActive = false;
  bool _desktopRuntime = true;
  bool _routeCurrent = false;
  bool _resumed = true;
  bool _overlayFree = true;
  bool _reduceMotion = false;
  int _currentVirtualPage = 0;
  int _currentLogicalPage = 0;

  @override
  void initState() {
    super.initState();
    _displayedAlbums = List<HomeRandomShowcaseItem>.unmodifiable(widget.albums);
    final initialPage = _initialVirtualPage(_displayedAlbums.length);
    _currentVirtualPage = initialPage;
    _currentLogicalPage = _logicalIndexForPage(
      initialPage,
      _displayedAlbums.length,
    );
    // The width is unknown here: start from a 390 phone's fraction so the
    // swap to the measured one is invisible on common phones.
    if (_phoneShelf) {
      _viewportFraction = (_phoneCardSide + 12) / (390 - _phonePageInset);
    }
    _pageController = PageController(
      viewportFraction: _viewportFraction,
      initialPage: initialPage,
    );
    _autoAdvance = RecommendationAutoAdvance(
      onAdvance: () {
        if (mounted &&
            _pageController.hasClients &&
            _displayedAlbums.length > 1) {
          if (_reduceMotion) {
            _pageController.jumpToPage(_currentVirtualPage + 1);
          } else {
            _pageController.animateToPage(
              _currentVirtualPage + 1,
              duration: const Duration(milliseconds: 460),
              curve: Curves.easeOutCubic,
            );
          }
        }
      },
    );
    ref.listenManual(
      homeRecommendationsIntervalProvider,
      (_, seconds) => _autoAdvance.interval = Duration(seconds: seconds),
      fireImmediately: true,
    );
    WidgetsBinding.instance.addObserver(this);
    _resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    ref.listenManual(homeRecommendationsAutoAdvanceProvider, (_, enabled) {
      _enabled = enabled;
      _updateAutoAdvance();
    }, fireImmediately: true);
    void checkOverlays() {
      _overlayFree =
          ref.read(playerOverlayStackProvider).isEmpty &&
          !ref.read(quickSearchOverlayVisibleProvider);
      _updateAutoAdvance();
    }

    ref.listenManual(
      playerOverlayStackProvider,
      (_, next) => checkOverlays(),
      fireImmediately: true,
    );
    ref.listenManual(
      quickSearchOverlayVisibleProvider,
      (_, next) => checkOverlays(),
      fireImmediately: true,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MotionPolicy.of(context).reduceMotion;
    _desktopRuntime = resolveAdaptiveContextFor(context).desktopRuntime;
    _homeActive = HomeActivityScope.of(context) && TickerMode.of(context);
    _routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final position = Scrollable.maybeOf(context)?.position;
    if (_homeScrollPosition != position) {
      _homeScrollPosition?.removeListener(_onHomeScroll);
      _homeScrollPosition = position;
      position?.addListener(_onHomeScroll);
    }
    _updateAutoAdvance();
    _scheduleVisibilityCheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _updateAutoAdvance();
  }

  void _onHomeScroll() {
    _heroVisible = false;
    _updateAutoAdvance();
    _scheduleVisibilityCheck();
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityCheckPending) return;
    _visibilityCheckPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckPending = false;
      if (!mounted) return;
      final box = _viewportKey.currentContext?.findRenderObject();
      var visible = false;
      if (box is RenderBox && box.hasSize && box.size.height > 0) {
        final bounds = box.localToGlobal(Offset.zero) & box.size;
        final Object? viewport = RenderAbstractViewport.maybeOf(box);
        final clip = viewport is RenderBox && viewport.hasSize
            ? viewport.localToGlobal(Offset.zero) & viewport.size
            : Offset.zero & MediaQuery.sizeOf(context);
        final intersection = bounds.intersect(clip);
        visible =
            !intersection.isEmpty &&
            intersection.height >= bounds.height * .5 &&
            intersection.width > 0;
      }
      _heroVisible = visible;
      _updateAutoAdvance();
    });
  }

  void _updateAutoAdvance() {
    _autoAdvance.setEligible(
      eligible:
          _enabled &&
          !widget.desktopMode &&
          !_desktopRuntime &&
          _displayedAlbums.length > 1 &&
          _resumed &&
          _homeActive &&
          _routeCurrent &&
          _heroVisible &&
          _overlayFree &&
          !_gestureActive &&
          !_pageScrolling,
    );
  }

  @override
  void didUpdateWidget(covariant _RandomAlbumsHeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incomingAlbums = List<HomeRandomShowcaseItem>.unmodifiable(
      widget.albums,
    );

    if (oldWidget.desktopMode != widget.desktopMode) {
      _replacePageController(_viewportFraction);
    }

    if (widget.freezeListUpdates && _displayedAlbums.isNotEmpty) {
      return;
    }

    final oldIds = _displayedAlbums.map((album) => album.stableId).toList();
    final newIds = incomingAlbums.map((album) => album.stableId).toList();
    final contentChanged = !listEquals(oldIds, newIds);
    if (!contentChanged) {
      if (_homeRandomShowcaseItemsVisuallyChanged(
        _displayedAlbums,
        incomingAlbums,
      )) {
        setState(() {
          _displayedAlbums = incomingAlbums;
        });
      }
      return;
    }

    final previousDisplayedAlbums = _displayedAlbums;
    _displayedAlbums = incomingAlbums;

    if (_displayedAlbums.isEmpty) {
      _currentVirtualPage = 0;
      _currentLogicalPage = 0;
      _updateAutoAdvance();
      return;
    }

    String? currentAlbumId;
    if (previousDisplayedAlbums.isNotEmpty) {
      currentAlbumId =
          previousDisplayedAlbums[_currentLogicalPage.clamp(
                0,
                previousDisplayedAlbums.length - 1,
              )]
              .stableId;
    }
    var nextLogicalPage = _currentLogicalPage.clamp(
      0,
      _displayedAlbums.length - 1,
    );
    if (currentAlbumId != null) {
      final matchedIndex = newIds.indexOf(currentAlbumId);
      if (matchedIndex != -1) {
        nextLogicalPage = matchedIndex;
      }
    }
    nextLogicalPage = nextLogicalPage.clamp(0, _displayedAlbums.length - 1);
    _currentLogicalPage = nextLogicalPage;
    _currentVirtualPage = _rebaseVirtualPage(nextLogicalPage);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pageController.hasClients) {
        _pageController.jumpToPage(_currentVirtualPage);
      }
      if (mounted) _scheduleVisibilityCheck();
    });
    _updateAutoAdvance();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _homeScrollPosition?.removeListener(_onHomeScroll);
    _autoAdvance.dispose();
    _viewportFractionTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _pauseAutoAdvanceTemporarily() => _autoAdvance.recordInteraction();

  int _initialVirtualPage(int albumCount) {
    if (albumCount <= 1) {
      return 0;
    }
    return albumCount * _kVirtualLoopCycles;
  }

  int _logicalIndexForPage(int page, int albumCount) {
    if (albumCount <= 0) {
      return 0;
    }
    final modulo = page % albumCount;
    return modulo < 0 ? modulo + albumCount : modulo;
  }

  int _rebaseVirtualPage(int logicalPage) {
    final albumCount = _displayedAlbums.length;
    if (albumCount <= 1) {
      return 0;
    }
    // Albums that arrive after a 0/1-album start would otherwise stay near
    // virtual page 0, with no left neighbour to scroll back to.
    final cycle = _currentVirtualPage < albumCount
        ? _kVirtualLoopCycles
        : _currentVirtualPage ~/ albumCount;
    return cycle * albumCount + logicalPage;
  }

  /// Side of the focused square cover: a generous share of the width, but
  /// capped so tablets and landscape phones keep the whole section in view.
  double _coverSideFor(double availableWidth, Size screen) {
    if (_phoneShelf) {
      return math.min(_phoneCardSide, math.max(140.0, screen.height * 0.42));
    }
    final compact = widget.density == _HomeSectionDensity.compact;
    final cap = switch (widget.adaptiveLayoutClass) {
      AdaptiveLayoutClass.phoneCompact => compact ? 236.0 : 260.0,
      AdaptiveLayoutClass.tabletMedium => compact ? 280.0 : 300.0,
      AdaptiveLayoutClass.tabletExpanded => compact ? 300.0 : 320.0,
    };
    return math.min(
      math.min(availableWidth * 0.62, cap),
      math.max(140.0, screen.height * 0.42),
    );
  }

  /// Page controllers fix their viewport fraction, so a new width that needs
  /// a different peek swaps in a controller at the same page. The swap waits
  /// until the width has settled and no drag or page animation is running,
  /// so resizing a window or rotating a phone replaces it once, not per frame.
  void _syncViewportFraction(double fraction) {
    if ((fraction - _viewportFraction).abs() < 0.005) {
      _pendingViewportFraction = null;
      _viewportFractionTimer?.cancel();
      return;
    }
    if (_pendingViewportFraction == fraction) return;
    _pendingViewportFraction = fraction;
    _viewportFractionTimer?.cancel();
    _viewportFractionTimer = Timer(
      const Duration(milliseconds: 200),
      _applyPendingViewportFraction,
    );
  }

  void _applyPendingViewportFraction() {
    final fraction = _pendingViewportFraction;
    if (!mounted || fraction == null) return;
    if (_gestureActive || _pageScrolling) {
      _viewportFractionTimer = Timer(
        const Duration(milliseconds: 200),
        _applyPendingViewportFraction,
      );
      return;
    }
    _pendingViewportFraction = null;
    setState(() => _replacePageController(fraction));
  }

  void _replacePageController(double fraction) {
    final previous = _pageController;
    _viewportFraction = fraction;
    _pageController = PageController(
      viewportFraction: fraction,
      initialPage: _currentVirtualPage,
    );
    // The old controller is still attached until the next frame rebuilds the
    // PageView with the new one.
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  @override
  Widget build(BuildContext context) {
    if (_displayedAlbums.isEmpty) {
      return const SizedBox.shrink();
    }

    _scheduleVisibilityCheck();
    final motion = MotionPolicy.of(context);
    final currentIndex = _currentLogicalPage.clamp(
      0,
      _displayedAlbums.length - 1,
    );
    final currentItem = _displayedAlbums[currentIndex];
    final currentPageLabel = 'home-random-hero-carousel-page-$currentIndex';
    final phone = _phoneShelf;
    const shadowTop = 8.0;
    final shadowBottom = phone ? 0.0 : 24.0;
    final peekGap = phone ? 12.0 : 16.0;
    final captionHeight = phone ? _ShowcaseCaption.heightOf(context) : 0.0;

    Widget buildSection() => Column(
      children: <Widget>[
        LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final side = _coverSideFor(
              availableWidth,
              MediaQuery.sizeOf(context),
            );
            final pageWidth = phone
                ? availableWidth - _phonePageInset
                : availableWidth;
            _syncViewportFraction(
              ((side + peekGap) / pageWidth).clamp(0.2, 1.0),
            );

            final carouselViewport = PageView.builder(
              key: const ValueKey<String>('home-random-hero-carousel'),
              controller: _pageController,
              // Full-width carousel: let cover shadows fall off softly
              // instead of being cut at the viewport edges.
              clipBehavior: Clip.none,
              padEnds: !phone,
              itemCount: _displayedAlbums.length <= 1 ? 1 : null,
              onPageChanged: (index) {
                if (!mounted) {
                  return;
                }
                setState(() {
                  _currentVirtualPage = index;
                  _currentLogicalPage = _logicalIndexForPage(
                    index,
                    _displayedAlbums.length,
                  );
                });
              },
              itemBuilder: (context, index) {
                final logicalIndex = _logicalIndexForPage(
                  index,
                  _displayedAlbums.length,
                );
                final focused = _currentVirtualPage == index;
                if (phone) {
                  final item = _displayedAlbums[logicalIndex];
                  return Align(
                    alignment: AlignmentDirectional.topStart,
                    child: SizedBox(
                      width: side,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          SizedBox.square(
                            dimension: side,
                            child: _ShowcaseCoverCard(
                              item: item,
                              focused: focused,
                              playAlways: true,
                            ),
                          ),
                          const SizedBox(height: NavisSpace.sm),
                          _ShowcaseCaption(item: item, focused: focused),
                        ],
                      ),
                    ),
                  );
                }
                final card = SizedBox.square(
                  dimension: side,
                  child: _ShowcaseCoverCard(
                    item: _displayedAlbums[logicalIndex],
                    focused: focused,
                  ),
                );
                // Neighbours shrink and dim with the swipe itself rather
                // than snapping once the page settles.
                return Center(
                  child: AnimatedBuilder(
                    animation: _pageController,
                    child: card,
                    builder: (context, child) {
                      final position =
                          _pageController.hasClients &&
                              _pageController.position.hasContentDimensions
                          ? _pageController.page ??
                                _currentVirtualPage.toDouble()
                          : _currentVirtualPage.toDouble();
                      final distance = (position - index).abs().clamp(0.0, 1.0);
                      return Opacity(
                        opacity: 1 - 0.45 * distance,
                        child: Transform.scale(
                          scale: 1 - 0.14 * distance,
                          child: child,
                        ),
                      );
                    },
                  ),
                );
              },
            );

            final viewportChild = Listener(
              onPointerDown: (_) {
                _gestureActive = true;
                _pauseAutoAdvanceTemporarily();
                _updateAutoAdvance();
              },
              onPointerUp: (_) {
                _gestureActive = false;
                _pauseAutoAdvanceTemporarily();
                _updateAutoAdvance();
              },
              onPointerCancel: (_) {
                _gestureActive = false;
                _pauseAutoAdvanceTemporarily();
                _updateAutoAdvance();
              },
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollStartNotification) {
                    _pageScrolling = true;
                    _manualPageScroll = notification.dragDetails != null;
                    _updateAutoAdvance();
                  } else if (notification is ScrollEndNotification) {
                    _pageScrolling = false;
                    if (_manualPageScroll) _pauseAutoAdvanceTemporarily();
                    _manualPageScroll = false;
                    _updateAutoAdvance();
                  }
                  return false;
                },
                child: carouselViewport,
              ),
            );

            return SizedBox(
              key: _viewportKey,
              height:
                  side +
                  shadowTop +
                  shadowBottom +
                  (phone ? NavisSpace.sm + captionHeight : 0),
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                  start: phone ? _phonePageInset : 0,
                  top: shadowTop,
                  bottom: shadowBottom,
                ),
                child: viewportChild,
              ),
            );
          },
        ),
        // The phone shelf has no dots; this empty marker keeps the current
        // page observable under the same key. Kept for tests that locate the
        // current page.
        if (phone)
          SizedBox.shrink(key: ValueKey<String>(currentPageLabel))
        else
          _ShowcaseInfoPanel(item: currentItem),
        if (!phone && _displayedAlbums.length > 1) ...[
          const SizedBox(height: NavisSpace.sm),
          Wrap(
            key: ValueKey<String>(currentPageLabel),
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: List<Widget>.generate(
              _displayedAlbums.length,
              (index) => AnimatedContainer(
                duration: motion.feedback,
                curve: Curves.easeOutCubic,
                width: currentIndex == index ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: currentIndex == index
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.onSurfaceVariant
                            .withValues(alpha: 0.35),
                  borderRadius: NavisRadius.pillAll,
                ),
              ),
            ),
          ),
        ],
      ],
    );

    // The section's backdrop (none under Flat) paints the wash behind the
    // title and the body; this carousel only reports the focused cover.
    _ShowcaseBackdrop.report(
      context,
      coverArtId: _showcaseWashCoverId(currentItem),
      coverArtRevision: _showcaseWashCoverRevision(currentItem),
    );
    return buildSection();
  }
}

class _RandomAlbumsHeroCard extends ConsumerWidget {
  const new({required this.album});

  final HomeRandomShowcaseItem album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (album) {
      final HomeRandomShowcasePlaylist item => _RandomPlaylistHeroCard(
        item: item,
      ),
      final HomeRandomShowcaseAlbum album => _albumCard(context, ref, album),
    };
  }

  Widget _albumCard(
    BuildContext context,
    WidgetRef ref,
    HomeRandomShowcaseAlbum album,
  ) {
    final metadataParts = <String>[
      if (album.year != null && album.year! > 0) album.year.toString(),
      if (album.songCount != null && album.songCount! > 0)
        AppLocalizations.of(context)!.playlistsSongCount(album.songCount!),
    ];
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: artworkBorderRadius(
          ref.watch(coverArtShapeProvider),
          extent: double.infinity,
        ),
      ),
      child: InkWell(
        onTap: () => NavService.openAlbumDetail(context, ref, album.id),
        enableFeedback: false,
        onLongPress: withLongPressHaptic(
          () => showAlbumContextMenu(context, ref, album.id),
        ),
        onSecondaryTapDown: (details) => showAlbumContextMenu(
          context,
          ref,
          album.id,
          anchor: details.globalPosition,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            CoverArtImage(
              coverArtId: album.coverArtId,
              revision: album.coverArtRevision,
              size: kCoverArtStandardSize,
              fit: BoxFit.cover,
              placeholderIcon: Icons.album_outlined,
              borderRadius: artworkBorderRadius(
                ref.watch(coverArtShapeProvider),
                extent: double.infinity,
              ),
              isExternalSource: album.isExternal,
            ),
            Stack(
              fit: StackFit.expand,
              children: <Widget>[
                ArtworkScrim(alphas: const <int>[0, 194]),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 44, 14, 14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            album.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          if (album.artist != null &&
                              album.artist!.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                album.artist!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: Colors.white.withValues(
                                        alpha: 0.86,
                                      ),
                                    ),
                              ),
                            ),
                          if (metadataParts.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                metadataParts.join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Colors.white.withValues(
                                        alpha: 0.72,
                                      ),
                                    ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A hero playlist as one card, in the narrow desktop pager.
class _RandomPlaylistHeroCard extends ConsumerWidget {
  const new({required this.item});

  final HomeRandomShowcasePlaylist item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: artworkBorderRadius(
          ref.watch(coverArtShapeProvider),
          extent: double.infinity,
        ),
      ),
      child: InkWell(
        onTap: _showcasePlaylistOpener(context, ref, item),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            _ShowcasePlaylistArtwork(item: item, size: 420),
            ArtworkScrim(alphas: const <int>[0, 199]),
            Align(
              alignment: Alignment.bottomLeft,
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 44, 14, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        item.localizedTitle(AppLocalizations.of(context)!),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _showcasePlaylistAvailability(l10n, item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.white.withValues(alpha: 0.86),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        switch (item) {
                          HomeRandomShowcaseListenBrainz(
                            :final playlist?,
                            isLoading: false,
                          ) =>
                            playlist.matchingComplete
                                ? l10n.weeklyPlaylistReady
                                : l10n.weeklyPlaylistMatching,
                          HomeRandomShowcaseListenBrainz() =>
                            l10n.weeklyPlaylistLoading,
                          HomeRandomShowcaseTrending() =>
                            l10n.homeShowcaseReasonTrending,
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (item.isLoading)
              const Positioned(
                top: 14,
                right: 14,
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _listenBrainzAvailabilityText(
  ListenBrainzDiscoverPlaylist playlist,
  AppLocalizations l10n,
) {
  if (!playlist.matchingComplete) {
    return l10n.weeklyPlaylistAvailableMatching(playlist.matchedCount);
  }
  return l10n.weeklyPlaylistAvailableCount(
    playlist.matchedCount,
    playlist.totalCount,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Song list section (vertical list of song tiles)
// ─────────────────────────────────────────────────────────────────────────────

class _SongListSection extends ConsumerWidget {
  const new({
    required this.songs,
    required this.onTap,
    this.density = _HomeSectionDensity.comfortable,
    this.desktopMode = false,
    this.adaptiveLayoutClass = AdaptiveLayoutClass.phoneCompact,
    this.compactWideLandscapeMode = false,
    this.wideHome = false,
    this.subtitlePrefix,
  });

  static const double _compactWideTwoColumnMinWidth = 900;
  static const double _compactWideColumnGap = 8;

  final List<SongsTableData> songs;
  final void Function(SongsTableData song) onTap;
  final _HomeSectionDensity density;
  final bool desktopMode;
  final AdaptiveLayoutClass adaptiveLayoutClass;
  final bool compactWideLandscapeMode;

  /// A wide touch pane: two columns at any width the pane allows.
  final bool wideHome;

  /// Text shown before the artist on each row, such as a date, so a long artist
  /// name never ellipsizes it away.
  final String Function(SongsTableData song)? subtitlePrefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compactDensity = density == _HomeSectionDensity.compact;
    final tabletMode = adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;

    Widget songTile(SongsTableData song) => Builder(
      builder: (rowContext) => TrackListTile(
        key: ValueKey(song.id),
        // Display only: taps and menus below use the stored song.
        song: subtitlePrefix == null
            ? song
            : song.copyWith(
                artistName: Value<String?>(
                  <String>[subtitlePrefix!(song), ?song.artistName].join(' • '),
                ),
              ),
        // Shelves are sized from one-line rows.
        twoLineTitle: false,
        actionExtent: desktopMode ? null : 48,
        contentPadding: EdgeInsets.symmetric(
          horizontal: tabletMode ? 12 : 8,
          vertical: compactDensity ? 4 : 8,
        ),
        trailing: desktopMode
            ? DesktopSongActions(song: song, keyPrefix: 'home-song')
            : Builder(
                builder: (buttonContext) => IconButton(
                  tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                  icon: const Icon(Icons.more_vert),
                  onPressed: () => showSongContextMenu(
                    context,
                    ref,
                    song,
                    anchorContext: buttonContext,
                  ),
                ),
              ),
        onTap: () => onTap(song),
        onLongPress: () =>
            showSongContextMenu(context, ref, song, anchorContext: rowContext),
        onSecondaryTapDown: (details) => showSongContextMenu(
          context,
          ref,
          song,
          anchor: details.globalPosition,
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: tabletMode ? 4 : 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final useTwoColumns =
              wideHome ||
              (compactWideLandscapeMode &&
                  constraints.maxWidth >= _compactWideTwoColumnMinWidth);
          if (useTwoColumns) {
            return Column(
              key: const ValueKey<String>('homeSongListTwoColumnGrid'),
              children: [
                for (var index = 0; index < songs.length; index += 2)
                  Padding(
                    padding: EdgeInsets.only(bottom: compactDensity ? 2 : 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: songTile(songs[index])),
                        const SizedBox(width: _compactWideColumnGap),
                        Expanded(
                          child: index + 1 < songs.length
                              ? songTile(songs[index + 1])
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          }
          return Column(
            key: const ValueKey<String>('homeSongListSingleColumn'),
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[for (final song in songs) songTile(song)],
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Home action row
// ─────────────────────────────────────────────────────────────────────────────

enum _HomeActionRowVariant { mobile, desktop, compactWide }

/// Whether Instant Radio has anything to play under the Home filters. One
/// `EXISTS` query instead of loading the whole catalog on every song write.
final _homeRadioAvailableProvider = StreamProvider.autoDispose
    .family<bool, ({bool likedOnly, bool downloadedOnly})>((ref, filters) {
      return ref
          .watch(navisDatabaseProvider)
          .libraryDao
          .watchHasRadioCandidate(
            likedOnly: filters.likedOnly,
            downloadedOnly: filters.downloadedOnly,
          );
    });

class _HomeActionRow extends ConsumerWidget {
  const new({required this.variant});

  final _HomeActionRowVariant variant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final likedOnly = ref.watch(homeLikedOnlyFilterProvider);
    final downloadedOnly = ref.watch(downloadedOnlyFilterProvider);
    final radioState = ref.watch(personalRadioProvider);
    final radioAvailable =
        ref
            .watch(
              _homeRadioAvailableProvider((
                likedOnly: likedOnly,
                downloadedOnly: downloadedOnly,
              )),
            )
            .asData
            ?.value ??
        false;

    void toggleLikedOnly() {
      ref.read(homeLikedOnlyFilterProvider.notifier).enabled = !likedOnly;
    }

    void toggleDownloadedOnly() {
      ref.read(downloadedOnlyFilterProvider.notifier).enabled = !downloadedOnly;
    }

    // Desktop View has no expanded player here; its Now Playing surface is
    // the stage, which the player bar opens.
    void expandPlayer() {
      if (resolveAdaptiveContextFor(context).desktopRuntime) {
        return;
      }
      ref.read(playerOverlayStackProvider.notifier).expand();
    }

    Future<void> startInstantRadio() async {
      if (radioState.busy) return;
      if (radioState.retryCount >= 5) {
        final result = await ref.read(personalRadioProvider.notifier).retry();
        if (context.mounted && result.succeeded) {
          expandPlayer();
        }
        return;
      }
      if (radioState.active) {
        ref.read(personalRadioProvider.notifier).stop();
        return;
      }
      final result = await ref
          .read(personalRadioProvider.notifier)
          .start(
            filters: RadioFilters(
              likedOnly: likedOnly,
              downloadedOnly: downloadedOnly,
            ),
          );
      if (!context.mounted) return;
      if (result.succeeded) {
        expandPlayer();
        // Radio plays on without Last.fm; only a rejected key needs the user.
        // Rate limits, and the retry, queue-end auto-radio and diagnostics
        // starts, deliberately stay silent about Last.fm (self-healing).
        if (result.lastFmIssue == RecommendationIssue.invalidKey) {
          // Same level and duration as the Same Vibes notice (app_shell).
          showAppNotice(
            context,
            message: l10n.sameVibesInvalidKey,
            level: AppNoticeLevel.error,
          );
        }
      } else {
        showAppNotice(
          context,
          message: result.issue == RecommendationIssue.empty
              ? l10n.instantRadioEmpty
              : l10n.instantRadioError,
          level: AppNoticeLevel.error,
        );
      }
    }

    // Icon button constraints: pin to 40×40 so the extra 48×48 tap-target
    // padding doesn't consume layout space inside the Row.
    const iconConstraints = BoxConstraints.tightFor(width: 40, height: 40);
    Widget likedButton(BoxConstraints? constraints) => IconButton(
      tooltip: l10n.libraryLikedOnlyFilter,
      constraints: constraints,
      icon: Icon(
        likedOnly ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      ),
      color: likedOnly ? colorScheme.primary : colorScheme.onSurfaceVariant,
      onPressed: toggleLikedOnly,
    );
    Widget downloadedButton(BoxConstraints? constraints) => IconButton(
      tooltip: l10n.libraryDownloadedOnlyFilter,
      constraints: constraints,
      icon: Icon(
        downloadedOnly ? Icons.download_done_rounded : Icons.download_rounded,
      ),
      color: downloadedOnly
          ? colorScheme.primary
          : colorScheme.onSurfaceVariant,
      onPressed: toggleDownloadedOnly,
    );

    if (variant == _HomeActionRowVariant.desktop ||
        variant == _HomeActionRowVariant.compactWide) {
      return Row(
        key: variant == _HomeActionRowVariant.compactWide
            ? const ValueKey<String>('homeCompactWideActionRow')
            : null,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          likedButton(
            variant == _HomeActionRowVariant.compactWide
                ? iconConstraints
                : null,
          ),
          downloadedButton(
            variant == _HomeActionRowVariant.compactWide
                ? iconConstraints
                : null,
          ),
          IconButton(
            tooltip: radioState.retryCount >= 5
                ? l10n.instantRadioRetry
                : radioState.active
                ? l10n.instantRadioStop
                : l10n.instantRadioAction,
            constraints: variant == _HomeActionRowVariant.compactWide
                ? iconConstraints
                : null,
            icon: radioState.busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    radioState.retryCount >= 5
                        ? Icons.refresh_rounded
                        : radioState.active
                        ? Icons.stop_rounded
                        : Icons.radio_rounded,
                  ),
            onPressed: (radioAvailable || radioState.active) && !radioState.busy
                ? startInstantRadio
                : null,
          ),
        ],
      );
    }

    // Phone: Instant Radio is a quiet soft pill, the filters sit after it.
    return Row(
      key: const ValueKey<String>('homeMobileActionRow'),
      mainAxisAlignment: MainAxisAlignment.end,
      children: <Widget>[
        Flexible(
          child: FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              backgroundColor: colorScheme.surfaceContainerHigh,
              foregroundColor: colorScheme.onSurface,
            ),
            onPressed: (radioAvailable || radioState.active) && !radioState.busy
                ? startInstantRadio
                : null,
            icon: radioState.busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    radioState.retryCount >= 5
                        ? Icons.refresh_rounded
                        : radioState.active
                        ? Icons.stop_rounded
                        : Icons.radio_rounded,
                  ),
            label: Text(
              radioState.busy
                  ? l10n.instantRadioLoading
                  : radioState.retryCount >= 5
                  ? l10n.instantRadioRetry
                  : radioState.active
                  ? l10n.instantRadioStop
                  : l10n.instantRadioAction,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(width: 4),
        likedButton(iconConstraints),
        downloadedButton(iconConstraints),
      ],
    );
  }
}
