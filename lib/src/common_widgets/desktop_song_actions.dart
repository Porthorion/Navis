import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/common_widgets/song_context_menu.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/library/domain/toggle_song_star.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/utils/format_utils.dart';

/// Consistent trailing actions for a local song row in Desktop View.
///
/// Wide windows expose Like and Download directly; compact Desktop View keeps
/// metadata readable and retains the complete action set in More. Remote rows
/// intentionally have no local-server actions.
class DesktopSongActions extends ConsumerWidget {
  new({
    required SongsTableData song,
    super.key,
    this.includeDuration = false,
    this.onMore,
    this.keyPrefix = 'desktop-song',
  }) : song = song,
       songId = song.id,
       isExternal = song.isExternal,
       duration = song.duration;

  const new forSongId({
    required this.songId,
    required this.isExternal,
    required this.onMore,
    super.key,
    this.duration,
    this.includeDuration = false,
    this.keyPrefix = 'desktop-song',
  }) : song = null;

  static const double directActionMinWidth = 1100;

  final SongsTableData? song;
  final String songId;
  final bool isExternal;
  final int? duration;
  final bool includeDuration;

  /// Opens the row menu. [anchor] is the button's centre on a desktop runtime
  /// (right-click style menu); on touch it is null and [anchorContext] is the
  /// button, so a wide window shows the full menu as a popover next to it.
  final FutureOr<void> Function(Offset? anchor, BuildContext anchorContext)?
  onMore;
  final String keyPrefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rowMode = TrackRowModeScope.maybeOf(context);
    final l10n = AppLocalizations.of(context)!;
    final showDirectActions = rowMode != null
        ? rowMode == TrackRowMode.wide
        : MediaQuery.sizeOf(context).width >= directActionMinWidth;
    final rowEmphasized = TrackRowEmphasisScope.maybeOf(context) ?? true;
    if (isExternal) {
      // A remote song has no download or More here, but keeps the dimmed
      // heart where a library song shows its Like. Compact rows keep it in
      // the row menu, as for a library song.
      final duration = includeDuration
          ? Text(
              formatSeconds(this.duration),
              style: Theme.of(context).textTheme.bodySmall,
            )
          : null;
      if (!showDirectActions) {
        return duration ?? SizedBox(width: rowMode == null ? 0 : 48);
      }
      return _QuietUntilEmphasized(
        rowEmphasized: rowEmphasized,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (duration != null) ...<Widget>[
              duration,
              const SizedBox(width: 6),
            ],
            _ActionEmphasis(
              keep: false,
              child: SongHeartButton(
                songId: songId,
                keyPrefix: keyPrefix,
                isRemote: true,
              ),
            ),
            // The width of Download and More, so Time and Artist stay aligned
            // with library rows.
            if (rowMode != null) const SizedBox(width: 96),
          ],
        ),
      );
    }

    final isLiked =
        ref.watch(songStarredProvider(songId)).asData?.value ?? false;
    final hasDownloadState =
        ref.watch(songDownloadStateProvider(songId)).status !=
        SongDownloadStatus.none;

    return _QuietUntilEmphasized(
      rowEmphasized: rowEmphasized,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (includeDuration) ...<Widget>[
            Text(
              formatSeconds(duration),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(width: 6),
          ],
          if (showDirectActions) ...<Widget>[
            _ActionEmphasis(
              keep: isLiked,
              child: SongHeartButton(songId: songId, keyPrefix: keyPrefix),
            ),
            _ActionEmphasis(
              keep: hasDownloadState,
              child: SizedBox(
                width: 48,
                height: 48,
                child: SongDownloadStatusIcon(
                  songId: songId,
                  onDownload: () => unawaited(_download(context, ref)),
                ),
              ),
            ),
          ],
          _ActionEmphasis(
            keep: false,
            child: Builder(
              builder: (buttonContext) => IconButton(
                key: ValueKey<String>('$keyPrefix-menu-$songId'),
                tooltip: l10n.actionMore,
                icon: const Icon(Icons.more_horiz_rounded),
                onPressed: () {
                  final renderBox =
                      buttonContext.findRenderObject() as RenderBox?;
                  final anchor =
                      resolveAdaptiveContextFor(context).desktopRuntime
                      ? renderBox?.localToGlobal(
                          renderBox.size.center(Offset.zero),
                        )
                      : null;
                  final action = onMore;
                  if (action != null) {
                    unawaited(
                      Future<void>.sync(() => action(anchor, buttonContext)),
                    );
                  } else if (song case final localSong?) {
                    unawaited(
                      showSongContextMenu(
                        context,
                        ref,
                        localSong,
                        anchor: anchor,
                        anchorContext: buttonContext,
                      ),
                    );
                  }
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _download(BuildContext context, WidgetRef ref) {
    // The quality sheet can outlive this row.
    final (host, hostRef) = songActionHost(context, ref);
    return downloadSongWithQualityPrompt(host, hostRef, songId, confirm: false);
  }
}

/// Tracks keyboard focus inside the actions so a focused control is never
/// dimmed, then tells [_ActionEmphasis] children whether to stay quiet.
class _QuietUntilEmphasized extends StatefulWidget {
  const new({required this.rowEmphasized, required this.child});

  final bool rowEmphasized;
  final Widget child;

  @override
  State<_QuietUntilEmphasized> createState() => _QuietUntilEmphasizedState();
}

class _QuietUntilEmphasizedState extends State<_QuietUntilEmphasized> {
  bool _focusWithin = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (value) => setState(() => _focusWithin = value),
    child: _ActionEmphasisScope(
      emphasized: widget.rowEmphasized || _focusWithin,
      child: widget.child,
    ),
  );
}

class _ActionEmphasisScope extends InheritedWidget {
  const new({required this.emphasized, required super.child});

  final bool emphasized;

  @override
  bool updateShouldNotify(_ActionEmphasisScope oldWidget) =>
      oldWidget.emphasized != emphasized;
}

/// Dims a row action until its row is emphasized, unless [keep] marks it as
/// showing meaningful state (liked, downloaded or downloading).
class _ActionEmphasis extends StatelessWidget {
  const new({required this.keep, required this.child});

  static const double _quietOpacity = 0.35;

  final bool keep;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final emphasized =
        context
            .dependOnInheritedWidgetOfExactType<_ActionEmphasisScope>()
            ?.emphasized ??
        true;
    final motion = MotionPolicy.of(context);
    return AnimatedOpacity(
      opacity: keep || emphasized ? 1 : _quietOpacity,
      duration: motion.reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 120),
      child: child,
    );
  }
}

/// Like or unlike a library song: a heart that shows the current state and
/// reports a failed update. [outlined] draws it as an outlined icon button.
class SongHeartButton extends ConsumerWidget {
  const new({
    required this.songId,
    super.key,
    this.keyPrefix = 'desktop-song',
    this.outlined = false,
    this.isRemote = false,
  });

  final String songId;
  final String keyPrefix;
  final bool outlined;

  /// Marks a song the catalogue flags as remote although its id looks
  /// server-addressable (`pl-deezer-*` is also caught by id).
  final bool isRemote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isLiked =
        ref.watch(songStarredProvider(songId)).asData?.value ?? false;
    // A remote copy cannot be liked: shown disabled, the tap explains why.
    final remote = isRemote || isRemoteSong(id: songId);
    void toggle() {
      if (remote) {
        showRemoteSourceActionUnavailable(context);
        return;
      }
      unawaited(
        toggleSongStar(songId, ref).catchError((_) {
          if (context.mounted) {
            showAppNotice(
              context,
              message: l10n.albumDetailStarFailure,
              level: AppNoticeLevel.error,
            );
          }
          return false;
        }),
      );
    }

    final key = ValueKey<String>('$keyPrefix-heart-$songId');
    final tooltip = remote
        ? l10n.actionLikeUnavailableRemote
        : isLiked
        ? l10n.actionLiked
        : l10n.actionLike;
    final disabledColor = Theme.of(context).disabledColor;
    final icon = Icon(
      // A remote copy is never liked, even with a stale star.
      isLiked && !remote ? Icons.favorite : Icons.favorite_border,
      color: remote ? disabledColor : null,
    );
    final button = outlined
        ? IconButton.outlined(
            key: key,
            tooltip: tooltip,
            icon: icon,
            style: remote
                ? IconButton.styleFrom(side: BorderSide(color: disabledColor))
                : null,
            onPressed: toggle,
          )
        : IconButton(key: key, tooltip: tooltip, icon: icon, onPressed: toggle);
    return remote ? RemoteLikeSemantics(child: button) : button;
  }
}
