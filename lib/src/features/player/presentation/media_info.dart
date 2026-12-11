import 'dart:async';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_device_picker.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/presentation/audio_quality_format.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_panel.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/utils/song_id_utils.dart';

/// Raised while the details wait for the network; the state stays an error so
/// opening the dialog asks again, and nothing is shown or logged.
class _MediaInfoDeferred implements Exception {
  const new();
}

/// The getSong fields the library DB does not keep (the sheet shows the bit
/// depth). [mediaInfoPrefetchProvider] loads them when a song starts and keeps
/// them for the sheet. Null when the song is not on
/// the server or nobody is signed in.
///
/// Rebuilds only when the account changes (not on every Wi-Fi/cellular
/// flip), cancels its request when the song changes, and never retries by
/// itself: a failure is asked again once per dialog open.
final songServerDetailsProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>?, String>((ref, songId) async {
      final account = ref.watch(
        serverConfigStateProvider.select((state) {
          final config = state.asData?.value;
          return config == null
              ? null
              : (url: config.url, username: config.username);
        }),
      );
      if (account == null) return null;
      if (!networkSettled(ref)) {
        kickAfterReconciliation(ref, ref.invalidateSelf);
        ref.listen(networkTypeProvider, (previous, next) {
          if (previous == NetworkType.offline && next != NetworkType.offline) {
            ref.invalidateSelf();
          }
        });
        throw const _MediaInfoDeferred();
      }
      final token = CancelToken();
      ref.onDispose(token.cancel);
      try {
        return await ref
            .read(subsonicApiProvider)
            ?.getSongPayload(songId, cancelToken: token);
      } on SubsonicNotFoundException {
        return null;
      } on Object catch (error) {
        if (ref.mounted && !token.isCancelled) {
          AppLogger.debug('Media info unavailable for $songId: $error');
        }
        rethrow;
      }
    }, retry: (_, _) => null);

/// Keeps the current song's media info ready: its row, server details and
/// album, so the sheet opens complete. One request per song; the previous
/// song's request is cancelled when the next one starts.
final mediaInfoPrefetchProvider = Provider<void>((ref) {
  final (:isRadio, :songId) = ref.watch(
    playerStateProvider.select(
      (s) => (isRadio: s.isRadioMode, songId: s.currentSongId),
    ),
  );
  if (isRadio || songId == null || songId.isEmpty) return;
  final albumId = ref.watch(songByIdProvider(songId)).asData?.value?.albumId;
  if (albumId != null) ref.watch(albumProvider(albumId));
  ref.watch(songServerDetailsProvider(songId));
});

/// Opens the track info for the playing song as one merged sheet: a bottom
/// sheet on phones, a popover next to [anchorContext] on a wide window (desktop
/// or tablet), and a dialog on a desktop runtime that has no anchor (the
/// Settings row, whose sheet closes first). Every entry point calls this: it
/// asks again for details that failed or were deferred.
///
/// [onOpenQueue] is a ready closure built by the caller from its own live ref:
/// the queue chip pops the sheet and then calls it, so it must never depend on
/// the sheet's own (by then disposed) ref. Null leaves the queue chip inert.
Future<void> showMediaInfo(
  BuildContext context, {
  BuildContext? anchorContext,
  VoidCallback? onOpenQueue,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final songId = container.read(playerStateProvider).currentSongId;
  if (songId != null) {
    final details = songServerDetailsProvider(songId);
    if (container.read(details.exists) &&
        container.read(details).hasError &&
        !container.read(details).isLoading) {
      container.invalidate(details);
    }
  }
  final anchor = anchorContext == null
      ? null
      : resolveAdaptiveContextFor(anchorContext);
  // The same test showNavisModalSheet applies to its anchor.
  final popover =
      anchor != null && (anchor.desktopRuntime || !anchor.isPhoneFormFactor);
  if (!popover && resolveAdaptiveContextFor(context).desktopRuntime) {
    return showDialog<void>(
      context: context,
      builder: (_) =>
          MediaInfoView(host: MediaInfoHost.dialog, onOpenQueue: onOpenQueue),
    );
  }
  final screenHeight = MediaQuery.sizeOf(context).height;
  return showNavisModalSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: screenHeight * 0.88),
    anchorContext: anchorContext,
    popoverSemanticsLabel: AppLocalizations.of(context)!.mediaInfoTrackInfoRow,
    builder: (_) => MediaInfoView(
      host: popover ? MediaInfoHost.popover : MediaInfoHost.sheet,
      onOpenQueue: onOpenQueue,
    ),
  );
}

/// Where the track info is shown; only the sheet has a drag handle, so the
/// other two carry a close button.
enum MediaInfoHost { sheet, popover, dialog }

/// Track info for the playing song, shared by the phone sheet, the desktop
/// popover and the dialog. Empty fields are hidden.
class MediaInfoView extends ConsumerWidget {
  const new({required this.host, this.onOpenQueue, super.key});

  final MediaInfoHost host;
  final VoidCallback? onOpenQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final (:songId, :queueTotal, :queueIndex, :isRadio) = ref.watch(
      playerStateProvider.select(
        (s) => (
          songId: s.currentSongId,
          queueTotal: s.queueSongIds.length,
          queueIndex: s.currentIndex,
          isRadio: s.isRadioMode,
        ),
      ),
    );
    final songAsync = songId == null
        ? null
        : ref.watch(songByIdProvider(songId));
    final song = songAsync?.asData?.value;
    final songMissing = song == null && !(songAsync?.isLoading ?? false);
    final detailsAsync = songId == null
        ? null
        : ref.watch(songServerDetailsProvider(songId));
    // Remote tracks never use the server's answer, so they never wait for it.
    final remote =
        song != null && isRemoteSong(id: song.id, isExternal: song.isExternal);
    final detailsNote = remote || detailsAsync == null
        ? null
        : detailsAsync.isLoading
        ? l10n.mediaInfoDetailsLoading
        : detailsAsync.hasError
        ? l10n.mediaInfoDetailsUnavailable
        : null;
    final downloaded =
        songId != null &&
        ref.watch(songDownloadStateProvider(songId)).status ==
            SongDownloadStatus.downloaded;
    final albumId = song?.albumId;
    final isAdmin = ref.watch(serverUserIsAdminProvider).asData?.value ?? false;
    final info = song == null
        ? null
        : buildMediaInfo(
            l10n: l10n,
            song: song,
            albumYear: albumId == null
                ? null
                : ref.watch(albumProvider(albumId)).asData?.value?.album.year,
            isAdmin: isAdmin,
            mediaItem: ref.watch(currentMediaItemProvider).asData?.value,
            details: detailsAsync?.asData?.value,
            downloaded: downloaded,
          );
    final castName = ref.watch(castActiveDeviceNameProvider);
    final castActive = ref.watch(castActiveProvider);
    final speedHidden = ref.watch(
      castFeatureUnavailableProvider(CastFeature.speed),
    );
    final adjustments = ref.watch(
      playbackAdjustmentsProvider.select((s) => s.asData?.value.values),
    );
    final rating = song == null
        ? null
        : ref.watch(songRatingProvider(song.id)).asData?.value ??
              song.userRating;
    final queueCurrent = queueTotal > 0
        ? ((queueIndex ?? 0) + 1).clamp(1, queueTotal)
        : 0;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    final chips = <(int, Widget)>[
      if (!isRadio && queueTotal > 0)
        (
          4,
          _InfoChip(
            label: l10n.queueTitle,
            value: l10n.nowPlayingQueuePositionShort(queueCurrent, queueTotal),
            icon: Icons.queue_music,
            trailing: onOpenQueue == null ? null : Icons.chevron_right,
            onTap: onOpenQueue == null
                ? null
                : () {
                    // Pop first, then the caller's own closure: nothing here
                    // touches this sheet's ref once it has gone.
                    Navigator.of(context).pop();
                    onOpenQueue!();
                  },
          ),
        ),
      if (!speedHidden && adjustments != null)
        (
          3,
          _InfoChip(
            label: l10n.playbackSpeedPitchTitle,
            value: formatPlaybackAdjustments(
              l10n,
              adjustments,
              includePitch: !castActive,
            ),
            text: formatPlaybackAdjustments(
              l10n,
              adjustments,
              includePitch: false,
            ),
            icon: Icons.speed,
          ),
        ),
      if (song != null)
        (
          3,
          _InfoChip(
            label: l10n.ratingTitle,
            value: rating != null && rating > 0
                ? l10n.ratingValueShort(rating)
                : l10n.ratingNoValue,
            stars: rating ?? 0,
          ),
        ),
    ];

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _MediaInfoHeader(
          song: song,
          info: info,
          closable: host != MediaInfoHost.sheet,
        ),
        if (info != null)
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                NavisSpace.md,
                0,
                NavisSpace.md,
                NavisSpace.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _SectionLabel(l10n.mediaInfoNowPlaying),
                  const SizedBox(height: NavisSpace.xs),
                  if (ref.watch(castingEnabledProvider)) ...<Widget>[
                    _PlayingOnRow(
                      deviceName: castName,
                      onTap: () =>
                          unawaited(showCastDevicePicker(context, ref)),
                    ),
                    const SizedBox(height: NavisSpace.xs),
                  ],
                  if (chips.isNotEmpty)
                    Row(
                      children: <Widget>[
                        for (var i = 0; i < chips.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(width: NavisSpace.xs),
                          Expanded(flex: chips[i].$1, child: chips[i].$2),
                        ],
                      ],
                    ),
                  const SizedBox(height: NavisSpace.md),
                  _SectionLabel(info.fileTitle),
                  const SizedBox(height: NavisSpace.xs),
                  if (info.hero.isNotEmpty)
                    Text.rich(
                      TextSpan(
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        children: <InlineSpan>[
                          for (
                            var i = 0;
                            i < info.hero.length;
                            i++
                          ) ...<InlineSpan>[
                            if (i > 0)
                              TextSpan(
                                text: ' · ',
                                style: TextStyle(
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            TextSpan(text: info.hero[i]),
                          ],
                        ],
                      ),
                    ),
                  if (info.detail.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: NavisSpace.xxs),
                      child: Text(
                        info.detail.join(' · '),
                        style: muted,
                        // One line keeps 320x640 unscrolled; the full text
                        // is still the semantics label.
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (info.hasStats) ...<Widget>[
                    const Divider(height: NavisSpace.lg),
                    _MediaInfoStats(info: info),
                  ],
                  if (info.more.isNotEmpty)
                    _MoreDetails(
                      fields: info.more,
                      title: l10n.mediaInfoMoreDetails,
                    ),
                  if (detailsNote != null)
                    Padding(
                      padding: const EdgeInsets.only(top: NavisSpace.xs),
                      child: Text(detailsNote, style: muted),
                    ),
                ],
              ),
            ),
          )
        else if (songMissing)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              NavisSpace.md,
              0,
              NavisSpace.md,
              NavisSpace.xl,
            ),
            child: Text(l10n.mediaInfoNoTrack),
          ),
      ],
    );
    final scoped = host == MediaInfoHost.popover
        // showNavisModalSheet names the popover route itself.
        ? KeyedSubtree(
            key: const ValueKey<String>('desktopMediaInfoDialog'),
            child: body,
          )
        : Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: l10n.mediaInfoTrackInfoRow,
            child: body,
          );
    return switch (host) {
      MediaInfoHost.sheet => KeyedSubtree(
        key: const ValueKey<String>('mediaInfoSheet'),
        child: SafeArea(top: false, child: scoped),
      ),
      MediaInfoHost.popover => scoped,
      MediaInfoHost.dialog => Dialog(
        key: const ValueKey<String>('desktopMediaInfoDialog'),
        insetPadding: const EdgeInsets.all(NavisSpace.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: scoped,
        ),
      ),
    };
  }
}

class _MediaInfoHeader extends StatelessWidget {
  const new({required this.song, required this.info, required this.closable});

  final SongsTableData? song;
  final MediaInfo? info;
  final bool closable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        NavisSpace.md,
        closable ? NavisSpace.sm : NavisSpace.xxs,
        closable ? NavisSpace.xs : NavisSpace.md,
        NavisSpace.sm,
      ),
      child: Row(
        children: <Widget>[
          if (song != null) ...<Widget>[
            CoverArtImage(
              coverArtId: song!.coverArt,
              size: 56,
              width: 56,
              height: 56,
              shape: ArtworkShapeRole.cover,
              isExternalSource: info?.origin == MediaInfoOrigin.remote,
              remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
            ),
            const SizedBox(width: NavisSpace.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Semantics(
                  header: true,
                  child: Text(
                    song?.title ?? l10n.mediaInfoTrackInfoRow,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (info != null && info!.subtitle.isNotEmpty)
                  Text(
                    info!.subtitle,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (closable)
            IconButton(
              key: const ValueKey<String>('mediaInfoClose'),
              tooltip: l10n.mediaInfoClose,
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = text.toUpperCase();
    return Semantics(
      header: true,
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

/// A rounded, outlined tile; tappable ones are buttons.
class _Tile extends StatelessWidget {
  const new({
    required this.child,
    required this.semanticsLabel,
    this.onTap,
    this.minHeight = 44,
  });

  final Widget child;
  final String semanticsLabel;
  final VoidCallback? onTap;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      button: onTap != null,
      label: semanticsLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(
          borderRadius: NavisRadius.mdAll,
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: NavisSpace.sm),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayingOnRow extends StatelessWidget {
  const new({required this.deviceName, required this.onTap});

  final String? deviceName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final casting = deviceName != null;
    final label = casting
        ? l10n.castPlayingOn(deviceName!)
        : l10n.castButtonTooltip;
    return _Tile(
      semanticsLabel: label,
      onTap: onTap,
      minHeight: 52,
      child: Row(
        children: <Widget>[
          Icon(
            casting ? Icons.cast_connected : Icons.cast,
            color: casting ? theme.colorScheme.primary : null,
          ),
          const SizedBox(width: NavisSpace.sm),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Icon(Icons.chevron_right, color: theme.colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// One of the Queue, Speed and Rating tiles. [value] is the full
/// screen-reader value, [text] what is drawn (defaults to it), [stars] draws
/// five small stars instead.
class _InfoChip extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    this.text,
    this.icon,
    this.trailing,
    this.stars,
    this.onTap,
  });

  final String label;
  final String value;
  final String? text;
  final IconData? icon;
  final IconData? trailing;
  final int? stars;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return _Tile(
      semanticsLabel: '$label: $value',
      onTap: onTap,
      child: Center(
        // Never overflows at large text: the content scales down instead.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 18, color: colors.onSurfaceVariant),
                const SizedBox(width: NavisSpace.xs),
              ],
              if (stars != null)
                for (var i = 0; i < 5; i++)
                  Icon(
                    i < stars! ? Icons.star : Icons.star_border,
                    size: 14,
                    color: i < stars!
                        ? colors.primary
                        : colors.onSurfaceVariant.withValues(alpha: 0.5),
                  )
              else
                Text(
                  text ?? value,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              if (trailing != null)
                Icon(trailing, size: 18, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// Size and play count side by side, ReplayGain below.
/// One label/value cell of the sheet's grids. [selectable] values can be
/// copied (the More Details fields).
class _StatCell extends StatelessWidget {
  const new(this.label, this.value, {this.selectable = false});

  final String label;
  final String value;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (selectable)
            SelectableText(value, style: style)
          else
            Text(value, style: style),
        ],
      ),
    );
  }
}

/// The collapsed "More Details" expander under the stats grid: closed every
/// time the sheet opens. Short fields sit two to a row, long ones (genres,
/// comment, IDs, path) take the full width and wrap.
class _MoreDetails extends StatefulWidget {
  const new({required this.fields, required this.title});

  final List<MediaInfoField> fields;
  final String title;

  @override
  State<_MoreDetails> createState() => _MoreDetailsState();
}

class _MoreDetailsState extends State<_MoreDetails> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = <Widget>[];
    final pending = <MediaInfoField>[];
    void flush() {
      for (var i = 0; i < pending.length; i += 2) {
        rows.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final f in pending.skip(i).take(2))
                Expanded(child: _StatCell(f.label, f.value, selectable: true)),
              if (pending.length - i == 1) const Spacer(),
            ],
          ),
        );
      }
      pending.clear();
    }

    for (final f in widget.fields) {
      if (f.wide) {
        flush();
        rows.add(_StatCell(f.label, f.value, selectable: true));
      } else {
        pending.add(f);
      }
    }
    flush();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            key: const ValueKey<String>('mediaInfoMoreDetails'),
            borderRadius: NavisRadius.smAll,
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              // 44, not 48: the closed sheet must still fit 320x640 unscrolled.
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(_open ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(top: NavisSpace.sm),
              child: row,
            ),
      ],
    );
  }
}

class _MediaInfoStats extends StatelessWidget {
  const new({required this.info});

  final MediaInfo info;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    Widget stat(String label, String value) => _StatCell(label, value);
    final top = <Widget>[
      if (info.size case final size?) stat(l10n.mediaInfoSize, size),
      if (info.playCount case final plays?)
        stat(l10n.mediaInfoPlayCount, '$plays'),
    ];
    final gains = <String>[
      if (info.trackGain case final gain?) l10n.mediaInfoReplayGainTrack(gain),
      if (info.albumGain case final gain?) l10n.mediaInfoReplayGainAlbum(gain),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (top.isNotEmpty)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final cell in top) Expanded(child: cell),
              if (top.length == 1) const Spacer(),
            ],
          ),
        if (gains.isNotEmpty) ...<Widget>[
          if (top.isNotEmpty) const SizedBox(height: NavisSpace.sm),
          Semantics(
            container: true,
            label: '${l10n.mediaInfoReplayGain}: ${gains.join(', ')}',
            excludeSemantics: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  l10n.mediaInfoReplayGain,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Row(
                  children: <Widget>[
                    for (final gain in gains)
                      Expanded(
                        child: Text(
                          gain,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (gains.length == 1) const Spacer(),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// A More Details field; [wide] ones (long values) take the full width.
class MediaInfoField {
  const new(this.label, this.value, {this.wide = false});
  final String label;
  final String value;
  final bool wide;
}

enum MediaInfoOrigin { downloaded, server, remote }

/// What the sheet shows, resolved from the library row, the player's stream
/// and the server answer. Each file fact comes from one source: the library
/// row, plus the server's getSong bit depth when the file is the library's own
/// (never for remote tracks, whose ids the server does not know).
class MediaInfo {
  const new({
    required this.origin,
    required this.subtitle,
    required this.fileTitle,
    required this.hero,
    required this.detail,
    required this.size,
    required this.playCount,
    required this.trackGain,
    required this.albumGain,
    required this.more,
  });

  final MediaInfoOrigin origin;

  /// Artist and album.
  final String subtitle;

  /// The section title naming whose file the facts describe.
  final String fileTitle;

  /// The file's format, bit depth and sample rate, each only when known.
  final List<String> hero;

  /// The bitrate and the source note; for a transcoded stream or a download
  /// stored at another quality, the stream's quality and that note instead.
  final List<String> detail;
  final String? size;
  final int? playCount;
  final String? trackGain;
  final String? albumGain;

  /// The fields behind the More Details expander, empty ones dropped.
  final List<MediaInfoField> more;

  bool get hasStats =>
      size != null ||
      playCount != null ||
      trackGain != null ||
      albumGain != null;
}

/// Builds the media info with every empty field dropped. [details] is the raw
/// getSong payload; [mediaItem] carries the stream the player resolved for
/// the song; [downloaded] is whether a permanent download exists.
MediaInfo buildMediaInfo({
  required AppLocalizations l10n,
  required SongsTableData song,
  required int? albumYear,
  required MediaItem? mediaItem,
  required Map<String, dynamic>? details,
  required bool isAdmin,
  required bool downloaded,
}) {
  String? text(Object? raw) {
    final value = raw?.toString().trim();
    return value == null || value.isEmpty ? null : value;
  }

  int? positive(Object? raw) {
    final value = raw is num ? raw.round() : int.tryParse('$raw');
    return value != null && value > 0 ? value : null;
  }

  String? gain(double? db) {
    if (db == null) return null;
    final value = db.toStringAsFixed(1);
    // A value that rounds to zero carries no sign ("-0.0" is noise).
    final signed = double.parse(value) == 0 ? '0.0' : value;
    return '${db > 0 && signed != '0.0' ? '+' : ''}$signed dB';
  }

  final remote = isRemoteSong(id: song.id, isExternal: song.isExternal);
  final origin = remote
      ? MediaInfoOrigin.remote
      : downloaded
      ? MediaInfoOrigin.downloaded
      : MediaInfoOrigin.server;
  // One source per group: the server's answer describes the library file, so
  // it never mixes into a remote track.
  final server = remote ? null : details;

  // A skip can leave the previous song's item for a moment.
  final extras = mediaItem?.id == song.id ? mediaItem?.extras : null;
  final transcoded =
      extras?['bridgeFormat'] != null || extras?['transcodingApplied'] == true;
  final sourceFormat =
      text(song.suffix)?.toUpperCase() ?? inferAudioFormat(song.contentType);
  final sourceBitRate = positive(song.bitRate);
  final storedFormat = audioFormatLabel(extras?['resolvedFormat'] as String?);
  final storedBitRate = positive(extras?['resolvedBitRate']);
  // A permanent download can be stored at another format or bitrate than the
  // library row: then the row and the server answer describe the original,
  // not the copy.
  final copyDiffers =
      origin == MediaInfoOrigin.downloaded &&
      ((storedFormat != null &&
              sourceFormat != null &&
              storedFormat.toLowerCase() != sourceFormat.toLowerCase()) ||
          (storedBitRate != null &&
              sourceBitRate != null &&
              storedBitRate < sourceBitRate));
  final replaced = transcoded || copyDiffers;
  final sampleRate = positive(song.sampleRate);
  // The file's own stream rate wins when the player reported it; a replaced
  // stream describes another file, so the library row stands.
  final heroSampleRate = replaced
      ? sampleRate
      : readSampleRateFromExtras(extras) ?? sampleRate;
  // Bit depth is a lossless-file fact; lossy formats never show one.
  final bitDepth = isLosslessPlaybackFormat(sourceFormat)
      ? positive(server?['bitDepth'])
      : null;
  final size = positive(song.size);
  final channels = positive(server?['channelCount']);
  final duration = positive(song.duration);

  final streamedFormat =
      audioFormatLabel(
        (extras?['bridgeFormat'] ?? extras?['resolvedFormat']) as String?,
      ) ??
      sourceFormat;
  final streamedBitRate =
      (extras?['bridgeBitRate'] as int?) ??
      (extras?['resolvedBitRate'] as int?) ??
      sourceBitRate;

  final sourceNote = switch (origin) {
    MediaInfoOrigin.remote => l10n.mediaInfoSourceRemoteNote,
    MediaInfoOrigin.downloaded => l10n.mediaInfoSourceDownloadedNote,
    MediaInfoOrigin.server when transcoded =>
      l10n.mediaInfoSourceTranscodedNote,
    MediaInfoOrigin.server => l10n.mediaInfoSourceServerNote,
  };
  final fileTitle = switch (origin) {
    MediaInfoOrigin.remote => l10n.mediaInfoFileRemote,
    // A transcoded copy is not the file the facts describe.
    MediaInfoOrigin.downloaded when !replaced => l10n.mediaInfoFileDownloaded,
    _ => l10n.mediaInfoFileServer,
  };

  return MediaInfo(
    origin: origin,
    subtitle: <String>[
      ?text(song.artistName),
      ?text(song.albumName),
    ].join(' · '),
    fileTitle: fileTitle,
    hero: <String>[
      ?sourceFormat,
      if (bitDepth != null) l10n.mediaInfoBitDepthValue(bitDepth),
      if (heroSampleRate != null) formatSampleRate(heroSampleRate),
    ],
    detail: replaced
        ? <String>[
            ?streamedFormat,
            if (streamedBitRate != null && streamedBitRate > 0)
              formatBitRate(streamedBitRate),
            sourceNote,
          ]
        : <String>[
            if (sourceBitRate != null) formatBitRate(sourceBitRate),
            sourceNote,
          ],
    size: size == null ? null : formatBytes(size),
    playCount: positive(song.playCount),
    trackGain: gain(song.replayGainTrackGain),
    albumGain: gain(song.replayGainAlbumGain),
    more: <MediaInfoField>[
      if (albumYear != null && albumYear > 0)
        MediaInfoField(l10n.mediaInfoYear, '$albumYear'),
      if (positive(song.track) case final number?)
        MediaInfoField(l10n.mediaInfoTrackNumber, '$number'),
      if (positive(song.discNumber) case final disc?)
        MediaInfoField(l10n.mediaInfoDiscNumber, '$disc'),
      if (channels != null) MediaInfoField(l10n.mediaInfoChannels, '$channels'),
      if (duration != null)
        MediaInfoField(l10n.mediaInfoDuration, formatSeconds(duration)),
      if (positive(server?['bpm']) case final bpm?)
        MediaInfoField(l10n.mediaInfoBpm, '$bpm'),
      if (song.genres case final genres? when genres.isNotEmpty)
        MediaInfoField(l10n.libraryTabGenres, genres.join(', '), wide: true),
      if (text(server?['comment']) case final comment?)
        MediaInfoField(l10n.mediaInfoComment, comment, wide: true),
      if (replaced)
        MediaInfoField(
          l10n.mediaInfoOriginal,
          <String>[
            ?sourceFormat,
            if (bitDepth != null) l10n.mediaInfoBitDepthValue(bitDepth),
            if (sampleRate != null) formatSampleRate(sampleRate),
            if (sourceBitRate != null) formatBitRate(sourceBitRate),
          ].join(' • '),
          wide: true,
        ),
      if (text(song.recordingMbid) case final id?)
        MediaInfoField(l10n.mediaInfoRecordingId, id, wide: true),
      if (text(song.albumMbid) case final id?)
        MediaInfoField(l10n.mediaInfoAlbumId, id, wide: true),
      if (text(song.artistMbid) case final id?)
        MediaInfoField(l10n.mediaInfoArtistId, id, wide: true),
      if (isAdmin)
        if (text(server?['path']) case final path?)
          MediaInfoField(l10n.mediaInfoServerPath, path, wide: true),
    ],
  );
}
