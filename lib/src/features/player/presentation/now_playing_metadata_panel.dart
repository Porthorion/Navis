part of 'now_playing_screen.dart';

/// Name shim: the phone-layout test finds the title block by this type name.
// ponytail: delete once the phone test finds NowPlayingTitleBlock (N2a may).
class _TrackInfo extends NowPlayingTitleBlock {
  const new({
    super.key,
    required super.title,
    required super.artist,
    required super.album,
    super.compact,
    super.onTitleTap,
    super.onTitleLongPress,
    super.onArtistTap,
    super.onAlbumTap,
    super.artistLinks,
    super.isExternalSource,
    super.phone,
    super.startAligned,
    super.scriptAligned,
    super.plainTitle,
  });
}

/// Connects [NowPlayingInfoChip] to the song, the settings and the casting
/// state: builds the pages, what a hold opens and the rating callback.
class _NowPlayingInfoPanel extends ConsumerWidget {
  const new({
    super.key,
    required this.song,
    required this.album,
    required this.playback,
    required this.currentMediaItem,
    required this.playbackSpeed,
    this.onOpenQueue,
  });

  final SongsTableData? song;
  final AlbumsTableData? album;
  final PlaybackSnapshot playback;
  final MediaItem? currentMediaItem;
  final double playbackSpeed;

  /// What the Queue line opens: the screen's embedded queue panel, as the
  /// Queue button does there; null opens the shell queue.
  final VoidCallback? onOpenQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // While processing reaches the receiver through Navis, the next-track
    // hint takes the chip's place (the board's info row).
    if (ref.watch(castRenderedProvider) && !playback.isRadioMode) {
      return const CastNextTrackHint(card: true);
    }
    final l10n = AppLocalizations.of(context)!;
    final info = nowPlayingInfoPagesFor(
      ref,
      l10n: l10n,
      song: song,
      album: album,
      playback: playback,
      mediaItem: currentMediaItem,
      speed: playbackSpeed,
    );
    final currentSongId = song?.id;
    return NowPlayingInfoChip(
      pages: info.pages,
      rating: info.rating,
      openFor: (page) => infoPageOpen(
        context,
        ref,
        page,
        canOpenTrackInfo: currentSongId != null && !playback.isRadioMode,
        hasQueue: playback.hasQueue && !playback.isRadioMode,
        onOpenQueue: onOpenQueue,
      ),
      onRate: currentSongId == null
          ? null
          : (next) => unawaited(
              setSongRating(currentSongId, next, ref).catchError((_) {
                if (context.mounted) {
                  showAppNotice(
                    context,
                    message: l10n.ratingUpdateFailed,
                    level: AppNoticeLevel.error,
                  );
                }
              }),
            ),
    );
  }
}

class _NowPlayingInfoGrid extends ConsumerWidget {
  const new({
    super.key,
    required this.song,
    required this.album,
    required this.playback,
    required this.currentMediaItem,
    required this.playbackSpeed,
    this.onOpenQueue,
  });

  final SongsTableData? song;
  final AlbumsTableData? album;
  final PlaybackSnapshot playback;
  final MediaItem? currentMediaItem;
  final double playbackSpeed;

  /// What the Queue line opens: the screen's embedded queue panel, as the
  /// Queue button does there; null opens the shell queue.
  final VoidCallback? onOpenQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final info = nowPlayingInfoPagesFor(
      ref,
      l10n: l10n,
      song: song,
      album: album,
      playback: playback,
      mediaItem: currentMediaItem,
      speed: playbackSpeed,
      castDevice: ref.watch(castActiveDeviceNameProvider),
    );
    final pages = info.pages;
    final infoPages = pages.where((page) => !page.isRatingPage).toList();
    NowPlayingInfoPage? ratingPage;
    for (final page in pages) {
      if (page.isRatingPage) {
        ratingPage = page;
        break;
      }
    }
    final colors = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant.withValues(alpha: 0.86),
      fontWeight: FontWeight.w600,
    );
    final valueStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colors.onSurface, fontWeight: FontWeight.w500);
    final currentSongId = song?.id;
    final currentRating = info.rating;
    // A cell has nothing to cycle, so clicking or holding it opens what the
    // phone chip opens on hold.
    Widget cell(NowPlayingInfoPage page) => _NowPlayingInfoGridCell(
      page: page,
      labelStyle: labelStyle,
      valueStyle: valueStyle,
      open: infoPageOpen(
        context,
        ref,
        page,
        canOpenTrackInfo: currentSongId != null && !playback.isRadioMode,
        hasQueue: playback.hasQueue && !playback.isRadioMode,
        onOpenQueue: onOpenQueue,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (var i = 0; i < infoPages.length; i += 2) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: cell(infoPages[i])),
              const SizedBox(width: 12),
              Expanded(
                child: i + 1 < infoPages.length
                    ? cell(infoPages[i + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          if (i + 2 < infoPages.length) const SizedBox(height: 8),
        ],
        if (ratingPage != null) ...<Widget>[
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Icon(
                ratingPage.icon,
                size: 14,
                color: colors.onSurfaceVariant.withValues(alpha: 0.72),
              ),
              const SizedBox(width: 8),
              Text(ratingPage.semanticLabel, style: labelStyle),
            ],
          ),
          const SizedBox(height: 6),
          if (currentSongId != null)
            Align(
              alignment: Alignment.centerLeft,
              child: RatingWidget(
                rating: currentRating,
                onChanged: (next) {
                  unawaited(
                    setSongRating(currentSongId, next, ref).catchError((_) {
                      if (context.mounted) {
                        showAppNotice(
                          context,
                          message: l10n.ratingUpdateFailed,
                          level: AppNoticeLevel.error,
                        );
                      }
                    }),
                  );
                },
              ),
            )
          else
            Text(
              ratingPage.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: valueStyle,
            ),
        ],
      ],
    );
  }
}

/// The Info tab of the Queue · Info side panel: the same info grid the Now
/// Playing split layout shows, fed from the providers Now Playing watches.
class NowPlayingInfoSidePanel extends ConsumerWidget {
  const new({super.key, this.onOpenQueue});

  /// What the Queue cell opens (the panel's Queue tab); null opens the shell
  /// queue.
  final VoidCallback? onOpenQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(playerStateProvider);
    final songId = playback.currentSongId;
    final song = songId == null
        ? null
        : ref.watch(songByIdProvider(songId)).asData?.value;
    final albumId = song?.albumId;
    final album = !playback.isRadioMode && albumId != null && albumId.isNotEmpty
        ? ref.watch(albumProvider(albumId)).asData?.value?.album
        : null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _NowPlayingInfoGrid(
          song: song,
          album: album,
          playback: playback,
          currentMediaItem: ref.watch(currentMediaItemProvider).asData?.value,
          playbackSpeed: ref.watch(
            appSettingsProvider.select(
              (settings) => settings.asData?.value.playbackSpeed ?? 1,
            ),
          ),
          onOpenQueue: onOpenQueue,
        ),
      ],
    );
  }
}

class _NowPlayingInfoGridCell extends StatelessWidget {
  const new({
    required this.page,
    required this.labelStyle,
    required this.valueStyle,
    required this.open,
  });

  final NowPlayingInfoPage page;
  final TextStyle? labelStyle;
  final TextStyle? valueStyle;

  /// Clicking or holding the cell; null for the cells that open nothing.
  final Future<void> Function()? open;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final cell = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(
          page.icon,
          size: 14,
          color: colors.onSurfaceVariant.withValues(alpha: 0.72),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                page.semanticLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: labelStyle,
              ),
              const SizedBox(height: 2),
              NowPlayingInfoValue(page: page, maxLines: 2, style: valueStyle),
            ],
          ),
        ),
      ],
    );
    final open = this.open;
    if (open == null) return cell;
    return withNowPlayingHoldHint(
      nowPlayingInfoPageHold(l10n, page),
      open,
      InkWell(
        borderRadius: NavisShapeData.of(context).smAll,
        enableFeedback: false,
        onTap: () => unawaited(open()),
        onLongPress: withLongPressHaptic(() => unawaited(open())),
        child: cell,
      ),
    );
  }
}
