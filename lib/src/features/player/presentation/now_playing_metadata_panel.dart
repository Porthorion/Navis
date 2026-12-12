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
    final pages = _buildNowPlayingInfoPages(
      l10n: l10n,
      song: song,
      album: album,
      playback: playback,
      currentMediaItem: currentMediaItem,
      playbackSpeed: playbackSpeed,
      adjustments: ref.watch(playbackAdjustmentsProvider).asData?.value.values,
      replayGain: ref.watch(nowPlayingReplayGainProvider),
      untaggedAutomatic: ref.watch(_untaggedAutomaticProvider),
      castSpeedOk: !ref.watch(
        castFeatureUnavailableProvider(CastFeature.speed),
      ),
      includePitch: !ref.watch(castActiveProvider),
      castReplayGainOk: !ref.watch(
        castFeatureUnavailableProvider(CastFeature.replayGain),
      ),
    );
    final currentSongId = song?.id;
    return NowPlayingInfoChip(
      pages: pages,
      rating: currentSongId == null
          ? null
          : ref.watch(songRatingProvider(currentSongId)).asData?.value,
      openFor: (page) => _infoPageOpen(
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

/// What the Quality line (track info), the ReplayGain line (its settings
/// section), the Queue line (the queue) and the Speed & Pitch line (its panel)
/// open; null for the other pages, and for a line with nothing to open (a
/// radio station, an empty queue).
Future<void> Function()? _infoPageOpen(
  BuildContext context,
  WidgetRef ref,
  NowPlayingInfoPage page, {
  required bool canOpenTrackInfo,
  required bool hasQueue,
  VoidCallback? onOpenQueue,
}) {
  if (page.isCastPage) {
    return () => showCastDevicePicker(context, ref);
  }
  if (page.isQualityPage) {
    return canOpenTrackInfo
        ? () => showMediaInfo(
            context,
            anchorContext: context,
            onOpenQueue:
                onOpenQueue ?? () => NavService.showQueue(context, ref),
          )
        : null;
  }
  if (page.isReplayGainPage) {
    return () async => NavService.openPlaybackReplayGainSettings(context, ref);
  }
  if (page.isQueuePage) {
    if (!hasQueue) return null;
    return onOpenQueue != null
        ? () async => onOpenQueue()
        : () async => NavService.showQueue(context, ref);
  }
  if (page.isSpeedPitchPage) {
    return hasQueue ? () => showPlaybackAdjustmentQuickPanel(context) : null;
  }
  return null;
}

/// Whether the untagged ReplayGain level follows the library (Automatic).
final _untaggedAutomaticProvider = Provider<bool>(
  (ref) => ref.watch(
    appSettingsProvider.select((s) => s.value?.replayGainUntaggedDb == null),
  ),
);

List<NowPlayingInfoPage> _buildNowPlayingInfoPages({
  required AppLocalizations l10n,
  required SongsTableData? song,
  required AlbumsTableData? album,
  required PlaybackSnapshot playback,
  required MediaItem? currentMediaItem,
  required double playbackSpeed,
  PlaybackAdjustments? adjustments,
  ReplayGainDecision? replayGain,
  bool untaggedAutomatic = true,
  String? castDevice,
  bool castSpeedOk = true,
  bool includePitch = true,
  bool castReplayGainOk = true,
}) {
  final transcodingApplied =
      currentMediaItem?.extras?['bridgeFormat'] != null ||
      currentMediaItem?.extras?['transcodingApplied'] == true;
  return <NowPlayingInfoPage>[
    if (castDevice != null)
      NowPlayingInfoPage(
        icon: Icons.cast_connected,
        semanticLabel: l10n.castPlayingOn(castDevice),
        value: l10n.castPlayingOn(castDevice),
        isCastPage: true,
      ),
    NowPlayingInfoPage(
      icon: Icons.graphic_eq,
      semanticLabel: l10n.nowPlayingAudioQuality,
      value: _formatAudioQuality(song: song, mediaItem: currentMediaItem),
      valueLeadingIcon: transcodingApplied ? Icons.transform : null,
      valueLeadingIconSemanticLabel: transcodingApplied
          ? l10n.nowPlayingTranscodedPlayback
          : null,
      isQualityPage: true,
    ),
    if (castReplayGainOk)
      if (replayGain?.db case final db?)
        NowPlayingInfoPage(
          icon: replayGain!.boostDb > 0
              ? Icons.volume_up_outlined
              : Icons.volume_down_outlined,
          semanticLabel: l10n.mediaInfoReplayGain,
          value: _formatReplayGain(l10n, replayGain, db, untaggedAutomatic),
          isReplayGainPage: true,
        ),
    NowPlayingInfoPage(
      icon: Icons.queue_music_outlined,
      semanticLabel: l10n.queueTitle,
      value: _formatQueuePosition(l10n, playback),
      isQueuePage: true,
    ),
    NowPlayingInfoPage(
      icon: Icons.calendar_today_outlined,
      semanticLabel: l10n.nowPlayingReleaseDate,
      value: _formatReleaseDate(song, album),
    ),
    if (castSpeedOk)
      NowPlayingInfoPage(
        icon: Icons.speed_outlined,
        semanticLabel: l10n.playbackSpeedPitchTitle,
        value: formatPlaybackAdjustments(
          l10n,
          adjustments ?? PlaybackAdjustments(speed: playbackSpeed),
          includePitch: includePitch,
        ),
        isSpeedPitchPage: true,
      ),
    NowPlayingInfoPage(
      icon: Icons.star_border,
      semanticLabel: l10n.ratingTitle,
      value: _formatPreferenceSummary(l10n, song),
      isRatingPage: true,
    ),
  ];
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
    final pages = _buildNowPlayingInfoPages(
      l10n: l10n,
      song: song,
      album: album,
      playback: playback,
      currentMediaItem: currentMediaItem,
      playbackSpeed: playbackSpeed,
      adjustments: ref.watch(playbackAdjustmentsProvider).asData?.value.values,
      replayGain: ref.watch(nowPlayingReplayGainProvider),
      untaggedAutomatic: ref.watch(_untaggedAutomaticProvider),
      castDevice: ref.watch(castActiveDeviceNameProvider),
      castSpeedOk: !ref.watch(
        castFeatureUnavailableProvider(CastFeature.speed),
      ),
      includePitch: !ref.watch(castActiveProvider),
      castReplayGainOk: !ref.watch(
        castFeatureUnavailableProvider(CastFeature.replayGain),
      ),
    );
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
    final currentRating = currentSongId == null
        ? null
        : ref.watch(songRatingProvider(currentSongId)).asData?.value;
    // A cell has nothing to cycle, so clicking or holding it opens what the
    // phone chip opens on hold.
    Widget cell(NowPlayingInfoPage page) => _NowPlayingInfoGridCell(
      page: page,
      labelStyle: labelStyle,
      valueStyle: valueStyle,
      open: _infoPageOpen(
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

String _formatAudioQuality({
  required SongsTableData? song,
  required MediaItem? mediaItem,
}) {
  final extras = mediaItem?.extras;
  final bridging = extras?['bridgeFormat'] != null;
  final resolvedFormat =
      ((extras?['bridgeFormat'] ?? extras?['resolvedFormat']) as String?)
          ?.trim();
  final formatLabel =
      audioFormatLabel(resolvedFormat) ??
      song?.suffix?.trim().toUpperCase() ??
      inferAudioFormat(song?.contentType);
  final bitRate =
      (extras?['bridgeBitRate'] as int?) ??
      (extras?['resolvedBitRate'] as int?) ??
      song?.bitRate;
  final sampleRate = bridging
      ? null
      : readSampleRateFromExtras(extras) ?? song?.sampleRate;

  final parts = <String>[
    if (formatLabel != null && formatLabel.isNotEmpty) formatLabel,
    if (bitRate != null && bitRate > 0) formatBitRate(bitRate),
    if (sampleRate != null && sampleRate > 0) formatSampleRate(sampleRate),
  ];

  if (parts.isEmpty) {
    return '-';
  }
  return parts.join(' • ');
}

/// "−6.2 dB · album (Smart)" or "+6.2 dB · track": the dB ReplayGain applies
/// and why. One decimal, a real minus sign, a plus sign for a boost, and never
/// "−0.0".
String _formatReplayGain(
  AppLocalizations l10n,
  ReplayGainDecision decision,
  double db,
  bool untaggedAutomatic,
) {
  final fixed = db.toStringAsFixed(1);
  final shown = switch (fixed) {
    '-0.0' || '0.0' => '0.0',
    _ when db > 0 => '+$fixed',
    _ => fixed.replaceFirst('-', '−'),
  };
  final smart = decision.mode == 'smart';
  final isAlbum = decision.source == ReplayGainSource.album;
  return l10n.nowPlayingReplayGainValue(shown, switch (decision.source) {
    ReplayGainSource.untagged =>
      untaggedAutomatic ? 'untaggedAutomatic' : 'untaggedFixed',
    _ when smart => isAlbum ? 'smartAlbum' : 'smartTrack',
    _ => isAlbum ? 'album' : 'track',
  });
}

String _formatReleaseDate(SongsTableData? song, AlbumsTableData? album) {
  final createdAt = song?.createdAt;
  if (createdAt != null) {
    return _formatDate(createdAt);
  }
  final year = album?.year;
  if (year != null) {
    return year.toString();
  }
  return '-';
}

String _formatQueuePosition(AppLocalizations l10n, PlaybackSnapshot playback) {
  final total = playback.queueSongIds.length;
  if (total <= 0) {
    return '-';
  }

  final current = ((playback.currentIndex ?? 0) + 1).clamp(1, total);
  return l10n.nowPlayingQueuePosition(current, total);
}

String _formatDate(DateTime date) {
  final day = date.day.toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  return '$day/$month/${date.year}';
}
