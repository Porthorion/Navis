import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_device_picker.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/audio_quality_format.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_panel.dart';
import 'package:navis/src/features/player/presentation/playback_quick_actions.dart';
import 'package:navis/src/features/player/presentation/replay_gain_untagged_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/navigation_service.dart';

/// The Now Playing info lines and the song's rating, as the chip and the info
/// grid show them.
class NowPlayingInfoPagesData {
  const new({required this.pages, this.rating});

  /// The lines in display order; never empty.
  final List<NowPlayingInfoPage> pages;

  /// The song's rating; null without a song or before it loads.
  final int? rating;
}

/// Whether the untagged ReplayGain level follows the library (Automatic).
final _untaggedAutomaticProvider = Provider<bool>(
  (ref) => ref.watch(
    appSettingsProvider.select((s) => s.value?.replayGainUntaggedDb == null),
  ),
);

/// Reads the settings, ReplayGain and casting state the info lines depend on
/// and builds them: the one connector behind the chip and the info grid.
/// [castDevice] adds the "Playing on" line; null leaves it out.
NowPlayingInfoPagesData nowPlayingInfoPagesFor(
  WidgetRef ref, {
  required AppLocalizations l10n,
  required SongsTableData? song,
  required AlbumsTableData? album,
  required PlaybackSnapshot playback,
  required MediaItem? mediaItem,
  required double speed,
  String? castDevice,
}) {
  final songId = song?.id;
  return NowPlayingInfoPagesData(
    pages: buildNowPlayingInfoPages(
      l10n: l10n,
      song: song,
      album: album,
      playback: playback,
      currentMediaItem: mediaItem,
      playbackSpeed: speed,
      adjustments: ref.watch(playbackAdjustmentsProvider).asData?.value.values,
      replayGain: ref.watch(nowPlayingReplayGainProvider),
      untaggedAutomatic: ref.watch(_untaggedAutomaticProvider),
      castDevice: castDevice,
      castSpeedOk: !ref.watch(
        castFeatureUnavailableProvider(CastFeature.speed),
      ),
      includePitch: !ref.watch(castActiveProvider),
      castReplayGainOk: !ref.watch(
        castFeatureUnavailableProvider(CastFeature.replayGain),
      ),
    ),
    rating: songId == null
        ? null
        : ref.watch(songRatingProvider(songId)).asData?.value,
  );
}

/// What the Quality line (track info), the ReplayGain line (its settings
/// section), the Queue line (the queue) and the Speed & Pitch line (its panel)
/// open; null for the other pages, and for a line with nothing to open (a
/// radio station, an empty queue). [selfIsTrackInfo] is set inside Track Info
/// itself, where Quality has nowhere further to go.
Future<void> Function()? infoPageOpen(
  BuildContext context,
  WidgetRef ref,
  NowPlayingInfoPage page, {
  required bool canOpenTrackInfo,
  required bool hasQueue,
  VoidCallback? onOpenQueue,
  bool selfIsTrackInfo = false,
}) {
  if (page.isCastPage) {
    return () => showCastDevicePicker(context, ref);
  }
  if (page.isQualityPage) {
    return canOpenTrackInfo && !selfIsTrackInfo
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

/// The info lines for one song; the ReplayGain and Speed & Pitch lines drop
/// out when [castReplayGainOk] or [castSpeedOk] is false.
List<NowPlayingInfoPage> buildNowPlayingInfoPages({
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

String _formatPreferenceSummary(AppLocalizations l10n, SongsTableData? song) {
  if (song == null) return '-';
  final likedText = song.starred == null
      ? l10n.ratingNotLiked
      : l10n.actionLiked;
  final rating = song.userRating;
  if (rating == null || rating <= 0) {
    return '$likedText • ${l10n.ratingNoValue}';
  }
  return '$likedText • ${l10n.ratingValueShort(rating)}';
}
