import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart'
    show trackRowReservedHeight;
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/database/navis_database.dart' show SongsTableData;
import 'package:navis/src/features/player/data/navis_audio_handler.dart'
    show QueueBatchEditor;
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet_drag.dart'
    show queueGripMarker;
import 'package:navis/src/providers/app_providers.dart'
    show audioHandlerProvider, songByIdProvider;
import 'package:navis/src/routing/desktop_layout.dart'
    show resolveAdaptiveContextFor;
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/format_utils.dart' show formatSeconds;

/// Queue edits are blocked while a logical queue replacement is still loading.
bool queueActionsDisabled(PlaybackSnapshot playback) =>
    playback.isLoading && playback.hasPendingLogicalQueue;

/// Index of the playing row in [queueIds], or null when the snapshot's index
/// points outside the queue it was taken in.
///
/// The list can show a drop before the handler publishes it, so
/// [PlaybackSnapshot.currentIndex] indexes the old order: the row is followed
/// by its [queueRowKey] (song id and occurrence). That is exact for unique
/// songs; for a duplicated song, a move that changes which copy comes first
/// can mark another copy of the same song until the handler publishes.
int? queuePlayingIndex(PlaybackSnapshot playback, List<String> queueIds) {
  final index = playback.currentIndex;
  final published = playback.queueSongIds;
  if (index == null ||
      index < 0 ||
      index >= published.length ||
      listEquals(queueIds, published)) {
    return index;
  }
  final playing = queueRowKey(published, index);
  for (var i = 0; i < queueIds.length; i++) {
    if (queueRowKey(queueIds, i) == playing) return i;
  }
  return null;
}

/// Indicator state for the queue row at [index] of [queueIds]; [playingIndex]
/// is [queuePlayingIndex], computed once per build rather than per row.
SongPlaybackIndicatorState queueRowIndicatorState(
  PlaybackSnapshot playback,
  List<String> queueIds,
  int index,
  int? playingIndex,
) => resolveQueueSongPlaybackIndicatorState(
  rowIndex: index,
  rowSongId: queueIds[index],
  queueSongIds: queueIds,
  currentIndex: playingIndex,
  currentSongId: playback.currentSongId,
  isLoading: playback.isLoading,
  loadingSongId: playback.loadingSongId,
);

/// Applies a reorder drop; the handler retains the insertion index before
/// removal.
Future<void> reorderQueueItem(WidgetRef ref, int oldIndex, int newIndex) async {
  await ref.read(reorderQueueProvider)(
    oldIndex,
    oldIndex < newIndex ? newIndex + 1 : newIndex,
  );
}

/// Asks for confirmation, then clears the queue.
Future<void> confirmAndClearQueue(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await showDialog<bool?>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.queueClearConfirmTitle),
      content: Text(l10n.queueClearConfirmMessage),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.cancelAction),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.queueClearAction),
        ),
      ],
    ),
  );

  if ((confirmed ?? false) && context.mounted) {
    await ref.read(queueProvider.notifier).clear();
  }
}

/// Removes the queue row at [index] and offers a 5 s Undo notice.
///
/// Everything the Undo needs is read before the first await, and the action
/// holds only the [QueueController] and the notice controller (never [ref] or
/// [context]), so it still works after the Queue sheet has closed. Returns
/// whether the song was removed.
Future<bool> removeQueueRowWithUndo(
  BuildContext context,
  WidgetRef ref,
  int index,
  String songId,
) async {
  final queue = ref.read(queueProvider.notifier);
  final notices = AppNoticeScope.maybeOf(context);
  final l10n = AppLocalizations.of(context)!;
  final title =
      ref.read(songByIdProvider(songId)).asData?.value?.title ??
      l10n.queueUnknownTrack;
  final undoable = ref.read(audioHandlerProvider) is QueueBatchEditor;
  final removal = await queue.removeForUndo(index, songId);
  if (removal == null) return false;
  notices?.show(
    message: l10n.queueRemovedNotice(title),
    duration: const Duration(seconds: 5),
    // The last remaining row has no neighbour to anchor an Undo.
    actionLabel: undoable && !removal.wasOnly ? l10n.commonUndo : null,
    onAction: () => unawaited(queue.undoRemoval(removal)),
  );
  return true;
}

/// One queue row shared by the full Queue screen and the Queue sheet.
///
/// [compact] selects the sheet's trailing controls (remove button plus a small
/// drag indicator); otherwise the screen's plain drag handle is used.
class QueueTrackRow extends ConsumerStatefulWidget {
  const new({
    required super.key,
    required this.songId,
    required this.index,
    required this.indicatorState,
    required this.actionsDisabled,
    required this.onRemove,
    required this.onTap,
    this.compact = false,
    this.sheetRow = false,
    this.interactive = true,
    this.reorderable = true,
    this.contentPadding,
    this.fixedHeight,
    this.sheetDragActive = false,
    this.onSwipeActiveChanged,
  });

  final String songId;
  final int index;
  final SongPlaybackIndicatorState indicatorState;
  final bool actionsDisabled;

  /// Removes this row; completes once the queue shows the change. Resolves
  /// false when nothing was removed.
  final Future<bool> Function() onRemove;
  final VoidCallback onTap;
  final bool compact;

  /// The F2 phone sheet row (`QueueUpNextList`): a [fixedHeight] row with a
  /// 40 dp cover, "Artist · 3:07" and a 48 dp trailing grip slot. Tablet and
  /// desktop rows leave it false and keep their look. In this mode [index] is
  /// the position in the reorderable list the row sits in (the grip's drag
  /// index); queue positions are the callers' business.
  final bool sheetRow;

  /// Sheet rows only: false below full. The row only taps to play: no swipe,
  /// the grip is drawn but inert and left out of semantics, and no Remove or
  /// Move actions.
  final bool interactive;

  /// Sheet rows only: false for rows that cannot be dragged (History, the
  /// repeat-all tail) draws no grip.
  final bool reorderable;

  /// Sheet rows only, forwarded to [QueueTrackTile].
  final EdgeInsetsGeometry? contentPadding;
  final double? fixedHeight;
  final bool sheetDragActive;
  final ValueChanged<bool>? onSwipeActiveChanged;

  @override
  ConsumerState<QueueTrackRow> createState() => _QueueTrackRowState();
}

class _QueueTrackRowState extends ConsumerState<QueueTrackRow> {
  bool _isSwiping = false;

  bool _committed = false;

  /// The swipe is past the commit point (red background, filled icon).
  bool _reached = false;

  /// Hidden from the moment the row is committed until the queue answers.
  bool _removing = false;

  void _releaseSwipeLock() {
    if (!_isSwiping) return;
    _isSwiping = false;
    widget.onSwipeActiveChanged?.call(false);
  }

  /// Swipe, semantics action and desktop button all remove through here.
  Future<void> _commitRemoval() async {
    if (_removing) return;
    setState(() => _removing = true);
    _releaseSwipeLock();
    try {
      await widget.onRemove();
      // A refused removal answers before any frame, but a dismissed
      // Dismissible must leave the tree for one built frame before the row
      // may come back; without this wait the row would reappear under it.
      await WidgetsBinding.instance.endOfFrame;
    } on Object catch (error) {
      // Handler failures were reported by runReportingErrors; log the rest
      // (notice/l10n). The row comes back below.
      AppLogger.warning('Queue row removal failed: $error');
    } finally {
      // Removed rows are gone from the list by now; a refused or failed
      // removal brings the row back.
      _committed = false;
      _reached = false;
      if (mounted) setState(() => _removing = false);
    }
  }

  void _onDismissUpdate(DismissUpdateDetails details) {
    // The click sits exactly where letting go removes the track. After the
    // commit the row slides out (or springs back if the removal is refused),
    // which is not a pull back, so it stays quiet until the row is at rest.
    if (_committed) {
      if (details.progress == 0) _committed = false;
    } else if (details.reached != details.previousReached) {
      setState(() => _reached = details.reached);
      if (details.reached) {
        NavisHaptics.thresholdOn(HapticCategory.listsAndMenus);
      } else {
        NavisHaptics.thresholdOff(HapticCategory.listsAndMenus);
      }
    }
    final swiping = details.progress > 0.0;
    if (swiping == _isSwiping) return;
    _isSwiping = swiping;
    widget.onSwipeActiveChanged?.call(swiping);
  }

  @override
  void deactivate() {
    // Release lock when item is removed from the tree mid-swipe.
    _releaseSwipeLock();
    super.deactivate();
  }

  /// The reorder grip's drag. Desktop drags at once; touch takes a short
  /// hold, so a flick that begins on the grip scrolls the list.
  Widget _gripDrag(
    BuildContext context, {
    required Widget child,
    bool enabled = true,
  }) {
    if (resolveAdaptiveContextFor(context).desktopRuntime) {
      return ReorderableDragStartListener(
        index: widget.index,
        enabled: enabled,
        child: child,
      );
    }
    return _HoldDragStartListener(
      index: widget.index,
      enabled: enabled,
      // The sheet's drag tracker leaves a pointer on a live grip to the grip
      // (reorder or list scroll).
      child: MetaData(
        metaData: enabled ? queueGripMarker : null,
        behavior: HitTestBehavior.opaque,
        // A sideways flick on the grip is not a swipe to remove.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragStart: enabled ? (_) {} : null,
          child: child,
        ),
      ),
    );
  }

  Widget? _trailing(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.sheetRow) {
      if (!widget.reorderable) return null;
      // The listener covers the whole 48 dp slot (the glyph is 18 dp).
      final dimmed = widget.actionsDisabled;
      final grip = SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Icon(
            Icons.drag_indicator_rounded,
            size: 18,
            color: dimmed
                ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
                : scheme.onSurfaceVariant,
          ),
        ),
      );
      // One structure at every stop (the rows never remount): below full the
      // grip is drawn but inert, out of semantics, and the sheet's drag tracker
      // sees no marker on it.
      final live = !dimmed && widget.interactive;
      return ExcludeSemantics(
        excluding: !live,
        child: _gripDrag(context, enabled: live, child: grip),
      );
    }
    final desktop = resolveAdaptiveContextFor(context).desktopRuntime;
    // A touch grip is the only place a row drags from, so it takes 48 dp.
    Widget gripSlot(Widget icon) =>
        desktop ? icon : SizedBox.square(dimension: 48, child: icon);
    if (!widget.compact) {
      return widget.actionsDisabled
          ? gripSlot(
              Icon(
                Icons.drag_handle,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.38),
              ),
            )
          : _gripDrag(
              context,
              child: gripSlot(
                Icon(Icons.drag_handle, color: scheme.onSurfaceVariant),
              ),
            );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // Phones remove by swipe or the screen-reader action; the button stays
        // where there is a pointer.
        if (desktop)
          IconButton(
            tooltip: l10n.commonRemove,
            onPressed: widget.actionsDisabled
                ? null
                : () => unawaited(_commitRemoval()),
            icon: const Icon(Icons.delete_outline),
          ),
        SizedBox(
          width: desktop ? 28 : 48,
          height: desktop ? null : 48,
          child: Center(
            child: widget.actionsDisabled
                ? Icon(
                    Icons.drag_indicator_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.38),
                  )
                : _gripDrag(
                    context,
                    child: SizedBox.expand(
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final songAsync = ref.watch(songByIdProvider(widget.songId));
    if (_removing) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MotionPolicy.of(context).reduceMotion;
    const slide = Duration(milliseconds: 200);
    return songAsync.when(
      data: (song) {
        if (song == null) {
          // One line each in a sheet row: its slot is fixed, and wrapped text
          // would push the grip into the next row.
          return ListTile(
            key: widget.key,
            title: Text(
              l10n.queueUnknownTrack,
              maxLines: widget.sheetRow ? 1 : null,
              overflow: widget.sheetRow ? TextOverflow.ellipsis : null,
            ),
            subtitle: Text(
              l10n.queueUnavailableTrackDescription,
              maxLines: widget.sheetRow ? 1 : null,
              overflow: widget.sheetRow ? TextOverflow.ellipsis : null,
            ),
            minTileHeight: widget.fixedHeight,
            contentPadding: widget.contentPadding,
            // Touch rows move only by the grip, this one included.
            trailing: resolveAdaptiveContextFor(context).desktopRuntime
                ? null
                : _trailing(context, l10n),
          );
        }

        final tile = QueueTrackTile(
          song: song,
          indicatorState: widget.indicatorState,
          actionsDisabled: widget.actionsDisabled,
          onTap: widget.onTap,
          trailing: _trailing(context, l10n),
          sheetRow: widget.sheetRow,
          fixedHeight: widget.fixedHeight,
          contentPadding: widget.contentPadding,
        );
        // Below full the swipe and the Remove action are off, but the wrapper
        // stays: unwrapping would remount the tile (and its thumbnail) as the
        // sheet settles at full.
        final swipeable = !widget.sheetRow || widget.interactive;

        return Dismissible(
          key: widget.key!,
          // Lock dismiss when the sheet is being dragged vertically.
          direction:
              !swipeable || widget.sheetDragActive || widget.actionsDisabled
              ? DismissDirection.none
              : DismissDirection.endToStart,
          dismissThresholds: const {DismissDirection.endToStart: 0.45},
          movementDuration: reduceMotion ? Duration.zero : slide,
          resizeDuration: reduceMotion ? null : slide,
          onUpdate: _onDismissUpdate,
          background: AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 150),
            color: _reached
                ? scheme.errorContainer
                : scheme.surfaceContainerHighest,
            alignment: AlignmentDirectional.centerEnd,
            padding: const EdgeInsetsDirectional.only(end: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(
                  child: Text(
                    l10n.queueSwipeRemoveLabel,
                    maxLines: 2,
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: _reached
                          ? scheme.onErrorContainer
                          : scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  _reached ? Icons.delete : Icons.delete_outline,
                  color: _reached ? scheme.onErrorContainer : scheme.onSurface,
                ),
              ],
            ),
          ),
          confirmDismiss: (_) async {
            _committed = true;
            NavisHaptics.reject(HapticCategory.listsAndMenus);
            return true;
          },
          onDismissed: (_) => unawaited(_commitRemoval()),
          child: Semantics(
            customSemanticsActions: widget.actionsDisabled || !swipeable
                ? const <CustomSemanticsAction, VoidCallback>{}
                : <CustomSemanticsAction, VoidCallback>{
                    CustomSemanticsAction(
                      label: l10n.queueSwipeRemoveLabel,
                    ): () =>
                        unawaited(_commitRemoval()),
                  },
            child: tile,
          ),
        );
      },
      loading: () => ListTile(
        key: widget.key,
        leading: const SizedBox(
          width: 48,
          height: 48,
          child: Center(child: CircularProgressIndicator()),
        ),
        title: Text(l10n.commonLoading),
      ),
      error: (error, _) => ListTile(
        key: widget.key,
        title: Text(l10n.queueTrackLoadError),
        subtitle: Text(l10n.queueTrackLoadErrorDescription),
        trailing: IconButton(
          tooltip: l10n.commonRemove,
          onPressed: widget.actionsDisabled
              ? null
              : () => unawaited(widget.onRemove()),
          icon: const Icon(Icons.delete_outline),
        ),
      ),
    );
  }
}

/// The data branch of an Up Next row: cover, title, artist and trailing slot,
/// without the swipe, drag and remove behaviour of [QueueTrackRow].
class QueueTrackTile extends StatelessWidget {
  const new({
    super.key,
    required this.song,
    required this.indicatorState,
    required this.actionsDisabled,
    required this.onTap,
    this.trailing,
    this.fixedHeight,
    this.contentPadding,
    this.sheetRow = false,
  });

  final SongsTableData song;
  final SongPlaybackIndicatorState indicatorState;
  final bool actionsDisabled;

  /// Ignored while [actionsDisabled].
  final VoidCallback? onTap;
  final Widget? trailing;

  /// A compact row of this height: one title line instead of two. Null keeps
  /// the song-row sizing.
  final double? fixedHeight;

  /// Overrides the phone row's start/end insets (12/4 dp): the Up Next panel
  /// lines its rows up with its header's gutters.
  final EdgeInsetsGeometry? contentPadding;

  /// The F2 phone sheet row: a 40 dp cover and "Artist · 3:07" under the
  /// title, always in the touch layout.
  final bool sheetRow;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final isSelected = indicatorState.isSelected;
    final touch =
        sheetRow || !resolveAdaptiveContextFor(context).desktopRuntime;
    final textTheme = Theme.of(context).textTheme;
    final titleStyle = (textTheme.bodyMedium ?? const TextStyle()).copyWith(
      fontWeight: FontWeight.w600,
    );
    final rowPadding = NavisDensityScope.of(context).trackRowPadding;

    final artist =
        songArtistLine(song.artists, song.artistName) ??
        l10n.queueUnknownArtist;
    final subtitle = sheetRow && (song.duration ?? 0) > 0
        ? '$artist \u00b7 ${formatSeconds(song.duration)}'
        : artist;
    Widget artistLine(TextStyle? style) => RemoteSourceMetadataLine(
      metadata: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
      isRemote: song.isExternal,
      spacing: 8,
    );

    return SongPlaybackSemantics(
      state: indicatorState,
      child: ListTile(
        selected: isSelected,
        selectedColor: Theme.of(context).colorScheme.primary,
        selectedTileColor: Theme.of(context).colorScheme.primary
            .withValues(alpha: 0.08),
        leading: ArtworkPlaybackMarker(
          state: indicatorState,
          child: CoverArtImage(
            coverArtId: song.coverArt,
            revision: song.coverArtRevision ?? 0,
            size: kCoverArtStandardSize,
            width: sheetRow ? 40 : 48,
            height: sheetRow ? 40 : 48,
            shape: ArtworkShapeRole.cover,
            isExternalSource: song.isExternal,
            remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
          ),
        ),
        // On phones the artist line sits in the title slot: ListTile
        // places a subtitle by fixed baselines and ignores
        // minTileHeight once the text is taller than they allow.
        title: touch
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  MarqueeText(
                    song.title,
                    maxLines: fixedHeight == null ? 2 : 1,
                    active: false,
                    style: titleStyle.copyWith(
                      color: isSelected
                          ? scheme.primary
                          : actionsDisabled
                          ? scheme.onSurface.withValues(alpha: 0.38)
                          : null,
                    ),
                  ),
                  artistLine(
                    textTheme.bodySmall?.copyWith(
                      color: actionsDisabled
                          ? scheme.onSurface.withValues(alpha: 0.38)
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              )
            : Text(
                song.title,
                style: isSelected
                    ? TextStyle(
                        color: scheme.primary,
                        fontWeight: FontWeight.bold,
                      )
                    : null,
              ),
        subtitle: touch ? null : artistLine(null),
        trailing: trailing,
        // Phones size the row like a song row: two title lines, so
        // short and long titles are equally tall.
        contentPadding:
            contentPadding ??
            (touch
                ? const EdgeInsetsDirectional.only(start: 12, end: 4)
                : null),
        horizontalTitleGap: touch ? 12 : null,
        minVerticalPadding: touch ? rowPadding.vertical / 2 : null,
        minTileHeight:
            fixedHeight ??
            (touch
                ? trackRowReservedHeight(context, padding: rowPadding)
                : null),
        enabled: !actionsDisabled,
        onTap: actionsDisabled ? null : onTap,
      ),
    );
  }
}

/// [ReorderableDragStartListener] after a hold shorter than a long press
/// (Flutter's delayed listener has a fixed 500 ms).
class _HoldDragStartListener extends ReorderableDragStartListener {
  const new({required super.index, required super.child, super.enabled});

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      DelayedMultiDragGestureRecognizer(
        delay: const Duration(milliseconds: 170),
        debugOwner: this,
      );
}
