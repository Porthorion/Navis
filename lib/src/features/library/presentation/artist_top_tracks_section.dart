import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/desktop_song_actions.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/song_context_menu.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/features/library/data/local_track_matcher.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_provider.dart';
import 'package:navis/src/features/player/presentation/play_song_in_collection.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/search_text.dart';
import 'package:navis/src/utils/external_links.dart';
import 'package:navis/src/theme/artwork_shape.dart';

/// Top Tracks section for the artist detail page, from Deezer or Last.fm.
///
/// Shows 5 tracks by default with a "Show more" button that expands the list
/// to 10. The artist page renders it only while a top-songs source is
/// allowed.
class ArtistTopTracksSection extends ConsumerStatefulWidget {
  const new({
    required this.artistId,
    required this.artistName,
    this.filterQuery = '',
    super.key,
  });

  final String artistId;
  final String artistName;

  /// The page's in-page filter: only songs whose title matches show, all at
  /// once, and tapping one queues the matches.
  final String filterQuery;

  @override
  ConsumerState<ArtistTopTracksSection> createState() =>
      _ArtistTopTracksSectionState();
}

class _ArtistTopTracksSectionState extends ConsumerState<ArtistTopTracksSection>
    with AutomaticKeepAliveClientMixin {
  bool _expanded = false;
  bool _playing = false;

  @override
  bool get wantKeepAlive => true;

  // ---------------------------------------------------------------------------
  // Playback
  // ---------------------------------------------------------------------------

  Future<void> _onTrackTap(
    BuildContext context,
    ResolvedArtistTopTrack track,
    List<ResolvedArtistTopTrack> availableTracks,
  ) async {
    if (_playing) return;
    setState(() => _playing = true);
    try {
      // Fast path: pre-resolved local song.
      if (track.resolvedSong != null) {
        _playResolvedTrack(track, availableTracks);
        return;
      }

      // Slow path: live search3 on tap.
      final api = ref.read(subsonicApiProvider);
      if (api == null) {
        _showNotAvailable(context);
        return;
      }

      final query = '${track.title} ${track.artist}'.trim();
      final result = await api.search3(
        query: query,
        artistCount: 0,
        albumCount: 0,
        songCount: 5,
      );

      // Reuse the same matching logic as the provider.
      final playable = pickBestArtistTopTrackMatch(
        track: TrackMatchQuery(title: track.title, artist: track.artist),
        candidates: result.songs,
      );

      if (playable == null) {
        AppLogger.debug(
          'ArtistTopTracksSection: no playable match for '
          '"${track.title}" by "${track.artist}"',
        );
        if (context.mounted) _showNotAvailable(context);
        return;
      }

      _replaceTopTrackQueue(
        tappedSong: playable,
        availableTracks: availableTracks,
        fallbackTrack: track,
      );
    } on SubsonicConnectionException {
      if (context.mounted) _showNotAvailable(context);
    } on Object catch (e) {
      AppLogger.debug('ArtistTopTracksSection: play error: $e');
      if (context.mounted) _showPlayError(context);
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  void _playResolvedTrack(
    ResolvedArtistTopTrack track,
    List<ResolvedArtistTopTrack> availableTracks,
  ) {
    final tappedSong = track.resolvedSong;
    if (tappedSong == null) return;

    _replaceTopTrackQueue(
      tappedSong: tappedSong,
      availableTracks: availableTracks,
      fallbackTrack: track,
    );
  }

  void _replaceTopTrackQueue({
    required Song tappedSong,
    required List<ResolvedArtistTopTrack> availableTracks,
    required ResolvedArtistTopTrack fallbackTrack,
  }) {
    final queueSongs = availableTracks
        .map((candidate) {
          if (candidate.rank == fallbackTrack.rank &&
              candidate.title == fallbackTrack.title &&
              candidate.artist == fallbackTrack.artist) {
            return candidate.resolvedSong ?? tappedSong;
          }
          return candidate.resolvedSong;
        })
        .nonNulls
        .toList(growable: false);
    final startIndex = queueSongs.indexWhere(
      (song) => song.id == tappedSong.id,
    );
    // A tapped song that is not in the list plays alone.
    playSongInCollection(
      ref,
      startIndex < 0 ? <Song>[tappedSong] : queueSongs,
      startIndex < 0 ? 0 : startIndex,
      expandMatchFlows: true,
    );
  }

  void _showNotAvailable(BuildContext context) {
    if (!context.mounted) return;
    showAppNotice(
      context,
      message: AppLocalizations.of(context)!.artistTopTracksNotAvailable,
      level: AppNoticeLevel.info,
    );
  }

  void _showPlayError(BuildContext context) {
    if (!context.mounted) return;
    showAppNotice(
      context,
      message: AppLocalizations.of(context)!.artistTopTracksPlayError,
      level: AppNoticeLevel.error,
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final asyncTracks = ref.watch(
      artistTopTracksProvider((
        artistId: widget.artistId,
        name: widget.artistName,
      )),
    );

    return asyncTracks.when(
      skipLoadingOnReload: true,
      data: (tracks) {
        final resolved = filterArtistTopTracks(tracks, widget.filterQuery);
        if (resolved.isEmpty) return const SizedBox.shrink();
        return _TrackList(
          artistName: widget.artistName,
          tracks: resolved,
          filtering: widget.filterQuery.trim().isNotEmpty,
          expanded: _expanded,
          playing: _playing,
          l10n: l10n,
          onToggleExpanded: () => setState(() => _expanded = !_expanded),
          onTrackTap: (track) => _onTrackTap(context, track, resolved),
        );
      },
      loading: () => const _TopTracksShimmer(),
      error: (_, _) => const SizedBox.shrink(),
    );
  }
}

/// The locally playable [tracks] whose title matches [query] (all of them
/// when [query] is blank).
List<ResolvedArtistTopTrack> filterArtistTopTracks(
  List<ResolvedArtistTopTrack> tracks,
  String query,
) {
  final normalized = normalizeSearchText(query);
  return tracks
      .where(
        (t) =>
            t.isLocallyResolved &&
            (normalized.isEmpty || searchTextMatches(normalized, [t.title])),
      )
      .toList(growable: false);
}

// ---------------------------------------------------------------------------
// Private: track list panel
// ---------------------------------------------------------------------------

class _TrackList extends StatelessWidget {
  const new({
    required this.artistName,
    required this.tracks,
    required this.filtering,
    required this.expanded,
    required this.playing,
    required this.l10n,
    required this.onToggleExpanded,
    required this.onTrackTap,
  });

  final String artistName;
  final List<ResolvedArtistTopTrack> tracks;
  final bool filtering;
  final bool expanded;
  final bool playing;
  final AppLocalizations l10n;
  final VoidCallback onToggleExpanded;
  final void Function(ResolvedArtistTopTrack) onTrackTap;

  /// Credits the chart's services; any Last.fm songs link to the artist there.
  Widget? _sourceCaption(BuildContext context) {
    final sources = {for (final track in tracks) ?track.source};
    final lastFm = sources.contains(ArtistTopTrackSource.lastFm);
    final deezer = sources.contains(ArtistTopTrackSource.deezer);
    final text = switch ((deezer, lastFm)) {
      (true, true) => l10n.sourceFromDeezerAndLastFm,
      (false, true) => l10n.sourceFromLastFm,
      (true, false) => l10n.sourceFromDeezer,
      (false, false) => null,
    };
    if (text == null) return null;
    return NavisSourceCaption(
      text,
      key: const ValueKey<String>('artist-top-tracks-source'),
      onTap: lastFm
          ? () => openExternalLink(
              context,
              lastFmArtistUri(artistName),
              label: 'Last.fm',
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleCount = filtering
        ? tracks.length
        : (expanded ? kArtistTopTracksSectionMax : kArtistTopTracksCollapsed)
              .clamp(0, tracks.length);
    final visible = tracks.take(visibleCount).toList(growable: false);
    final canExpand = !filtering && tracks.length > kArtistTopTracksCollapsed;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Credit on the title's row, ellipsised before it wraps the page.
          NavisSectionHeader(
            title: l10n.artistTopTracksSection,
            maxLines: null,
            trailing: <Widget>[
              if (_sourceCaption(context) case final caption?)
                Flexible(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: caption,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: visible
                  .map(
                    (track) => _TopTrackTile(
                      track: track,
                      enabled: !playing,
                      onTap: () => onTrackTap(track),
                    ),
                  )
                  .toList(growable: false),
            ),
          ),
          if (canExpand)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onToggleExpanded,
                icon: Icon(
                  expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                ),
                label: Text(
                  expanded
                      ? l10n.artistTopTracksShowLess
                      : l10n.artistTopTracksShowMore,
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Private: individual track tile
// ---------------------------------------------------------------------------

class _TopTrackTile extends ConsumerWidget {
  const new({required this.track, required this.enabled, required this.onTap});

  final ResolvedArtistTopTrack track;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final desktopRuntime = resolveAdaptiveContextFor(context).desktopRuntime;
    final rankText = '${track.rank}';
    final subtitle = track.listeners != null
        ? _formatListeners(track.listeners!, context)
        : null;

    // Watch DB row for the resolved song (needed for context menu).
    final resolvedId = track.resolvedSong?.id;
    final playbackState = resolvedId == null
        ? SongPlaybackIndicatorState.inactive
        : ref.watch(songPlaybackIndicatorStateProvider(resolvedId));
    final isSelected = playbackState.isSelected;
    final dbSong = resolvedId != null
        ? ref.watch(songByIdProvider(resolvedId)).asData?.value
        : null;
    final resolvedSong = track.resolvedSong;
    final isRemote =
        resolvedSong != null &&
        isExternalCatalogSource(
          id: resolvedSong.id,
          apiIsExternal: resolvedSong.isExternal,
        );

    // ── Leading: rank number + album art thumbnail ──────────────────────
    final leading = SizedBox(
      height: 40,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          SizedBox(
            width: 28,
            child: Center(
              child: isSelected
                  ? SongPlaybackMarker(state: playbackState)
                  : Text(
                      rankText,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.6,
                        ),

                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 40,
            height: 40,
            child: CoverArtImage(
              coverArtId: track.resolvedSong?.coverArt,
              size: 80,
              width: 40,
              height: 40,
              shape: ArtworkShapeRole.cover,
              placeholderIcon: Icons.music_note_outlined,
              showLoadingPlaceholder: false,
              isExternalSource: isRemote,
              remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
            ),
          ),
        ],
      ),
    );

    // ── Trailing: download status + 3-dot menu (resolved tracks only) ───
    Widget? trailing;
    Widget? downloadStatus;
    if (desktopRuntime && dbSong != null) {
      trailing = DesktopSongActions(
        song: dbSong,
        keyPrefix: 'artist-top-track',
      );
    } else if (desktopRuntime && isRemote) {
      // A remote row shows the dimmed heart a library row shows, and reserves
      // the same action column so Artist and Time stay aligned.
      trailing = DesktopSongActions.forSongId(
        songId: resolvedSong.id,
        isExternal: true,
        onMore: null,
        keyPrefix: 'artist-top-track',
      );
    } else if (desktopRuntime) {
      // Unresolved and still-loading rows have no library row to act on. An
      // empty action still makes the row reserve the same action column as
      // rows with actions, so Artist and Time stay aligned; the phone-style
      // download/More pair is wider than that column and would push this
      // row's columns left.
      trailing = const SizedBox.shrink();
    } else if (resolvedId != null) {
      downloadStatus = SongDownloadStatusGlyph(songId: resolvedId);
      trailing = Builder(
        builder: (buttonContext) => IconButton(
          tooltip: MaterialLocalizations.of(buttonContext).showMenuTooltip,
          icon: const Icon(Icons.more_vert),
          iconSize: 20,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          padding: const EdgeInsets.all(8),
          onPressed: dbSong == null
              ? null
              : () {
                  final renderObject = buttonContext.findRenderObject();
                  final anchor = !desktopRuntime || renderObject is! RenderBox
                      ? null
                      : renderObject.localToGlobal(
                          renderObject.size.center(Offset.zero),
                        );
                  unawaited(
                    showSongContextMenu(
                      context,
                      ref,
                      dbSong,
                      anchor: anchor,
                      anchorContext: buttonContext,
                    ),
                  );
                },
        ),
      );
    }

    // ── Tile ────────────────────────────────────────────────────────────
    final tile = Builder(
      builder: (rowContext) => AdaptiveTrackRow(
        title: track.title,
        artist:
            songArtistLine(resolvedSong?.artists, resolvedSong?.artist) ??
            track.artist,
        album: resolvedSong?.album,
        duration: resolvedSong?.duration,
        selected: isSelected,
        isRemote: isRemote,
        leadingExtent: 76,
        actionExtent: desktopRuntime
            ? null
            : trailing == null
            ? 0
            : 96,
        padding: _topTracksRowPadding,
        // Some tracks have no listener count; their rows keep its line.
        reserveBadge: true,
        badge: subtitle == null
            ? null
            : Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
        onTap: enabled ? onTap : null,
        onLongPress: enabled && dbSong != null
            ? () {
                unawaited(
                  showSongContextMenu(
                    context,
                    ref,
                    dbSong,
                    anchorContext: rowContext,
                  ),
                );
              }
            : null,
        leading: leading,
        downloadStatus: downloadStatus,
        actions: trailing,
      ),
    );

    // Wrap with GestureDetector to support desktop right-click context menu.
    final interactiveTile = dbSong == null
        ? tile
        : GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTapDown: (details) => unawaited(
              showSongContextMenu(
                context,
                ref,
                dbSong,
                anchor: details.globalPosition,
              ),
            ),
            child: tile,
          );
    return SongPlaybackSemantics(state: playbackState, child: interactiveTile);
  }

  String _formatListeners(int count, BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final formatted = switch (count) {
      >= 1000000 => '${(count / 1000000).toStringAsFixed(1)}M',
      >= 1000 => '${(count / 1000).toStringAsFixed(0)}K',
      _ => '$count',
    };
    return l10n.artistTopTracksListeners(formatted);
  }
}

// ---------------------------------------------------------------------------
// Private: shimmer loading skeleton
// ---------------------------------------------------------------------------

/// Padding of a top-tracks row, shared with its loading skeleton.
const _topTracksRowPadding = EdgeInsets.symmetric(horizontal: 4, vertical: 2);

class _TopTracksShimmer extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ShimmerPlaceholder(height: 22, width: 120),
          const SizedBox(height: 12),
          for (var i = 0; i < kArtistTopTracksCollapsed; i++) ...[
            // As tall as a loaded compact touch row, so the list does not
            // jump when the songs arrive.
            LayoutBuilder(
              builder: (context, constraints) {
                final height = trackRowSkeletonHeight(
                  context,
                  constraints.maxWidth,
                  padding: _topTracksRowPadding,
                  badge: true,
                );
                return height == null
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: _TopTracksShimmerRow(),
                      )
                    : SizedBox(
                        height: height,
                        child: const Center(child: _TopTracksShimmerRow()),
                      );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _TopTracksShimmerRow extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: <Widget>[
        ShimmerPlaceholder(height: 16, width: 24),
        SizedBox(width: 8),
        ShimmerPlaceholder(height: 40, width: 40),
        SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ShimmerPlaceholder(height: 14, width: double.infinity),
              SizedBox(height: 6),
              ShimmerPlaceholder(height: 11, width: 80),
            ],
          ),
        ),
      ],
    );
  }
}
