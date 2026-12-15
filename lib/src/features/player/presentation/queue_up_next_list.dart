import 'dart:async' show unawaited;

import 'package:audio_service/audio_service.dart' show AudioServiceRepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart'
    show nowPlayingUpNextRowHeight, nowPlayingUpNextStartGutter;
import 'package:navis/src/features/player/presentation/playback_surface_presentation.dart'
    show togglePlayPause;
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/player/presentation/queue_unavailable_tracks.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/providers/app_providers.dart'
    show playerStateProvider, songByIdProvider;

/// The F2 queue list (QU1): one scroll view for every phone stop and the phone
/// queue overlay, under the sheet's pill and "Up Next" header.
///
/// Top to bottom: a collapsed History fold (the played songs, 48 dp, hidden
/// when none), the current song pinned under it with a play/pause button, the
/// upcoming songs (reorderable at [interactive]), and, with repeat all, the
/// songs the queue wraps to after the last one. It opens at offset 0, so the
/// first row under the current song is the next one.
///
/// Rows are fixed-height, so a 5000-song queue builds only the visible ones.
class QueueUpNextList extends ConsumerStatefulWidget {
  const new({
    required this.scrollController,
    this.interactive = false,
    this.bandsReveal = 1,
    this.sheetDragActive = false,
    this.onReorderDragChanged,
    this.onItemSwipeActiveChanged,
    this.bottomPadding = 8,
    super.key,
  });

  final ScrollController scrollController;

  /// False below full: rows tap to play, grips are drawn but inert, and there
  /// is no swipe or Move / Remove action. True at full.
  final bool interactive;

  /// 0..1: the History fold and the current row size from nothing and fade
  /// in; at 0 the list starts at the next song.
  final double bandsReveal;

  /// The sheet is being dragged: no scrolling or swiping under the finger.
  final bool sheetDragActive;
  final ValueChanged<bool>? onReorderDragChanged;
  final ValueChanged<bool>? onItemSwipeActiveChanged;
  final double bottomPadding;

  @override
  ConsumerState<QueueUpNextList> createState() => _QueueUpNextListState();
}

class _QueueUpNextListState extends ConsumerState<QueueUpNextList> {
  bool _historyOpen = false;

  /// The playing row's key and index at the last build: a change of song
  /// shifts the rows under the pinned one, which [_followCurrent] cancels.
  ValueKey<(String, int)>? _currentKey;
  int? _currentIndex;

  double get _rowExtent => nowPlayingUpNextRowHeight(context, compact: true);

  ({List<String> ids, int? playing}) _read() {
    final ids = ref.read(queueProvider);
    final playing = queuePlayingIndex(ref.read(playerStateProvider), ids);
    return (
      ids: ids,
      playing: playing != null && playing >= 0 && playing < ids.length
          ? playing
          : null,
    );
  }

  /// The playing song changed by one row while the list is scrolled with
  /// History folded: the rows under the pinned one moved by a row, so scroll
  /// the same way and the visible ones stay put. History open needs none (the
  /// history grows by what the upcoming loses); a bigger jump (row tap,
  /// notification) starts over at the top. A current index that moved because
  /// rows above it were removed is the same song and changes nothing.
  void _followCurrent() {
    final (:ids, :playing) = _read();
    final key = playing == null ? null : queueRowKey(ids, playing);
    final oldKey = _currentKey;
    final oldIndex = _currentIndex;
    _currentKey = key;
    _currentIndex = playing;
    final controller = widget.scrollController;
    if (key == oldKey ||
        oldIndex == null ||
        playing == null ||
        !controller.hasClients) {
      return;
    }
    final position = controller.position;
    if (position.pixels <= position.minScrollExtent) return;
    final step = playing - oldIndex;
    if (step.abs() != 1) {
      controller.jumpTo(position.minScrollExtent);
    } else if (!_historyOpen) {
      controller.jumpTo(
        (position.pixels - step * _rowExtent).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  void _toggleHistory(int played) {
    final controller = widget.scrollController;
    final extent = _rowExtent;
    final opening = !_historyOpen;
    setState(() => _historyOpen = opening);
    // The history sits above the current row: scroll by what it adds (or
    // removes) so the current row stays where it is.
    if (controller.hasClients) {
      final position = controller.position;
      final target = position.pixels + (opening ? 1 : -1) * played * extent;
      controller.jumpTo(
        target < position.minScrollExtent ? position.minScrollExtent : target,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    final (:ids, :playing) = _read();
    _currentIndex = playing;
    _currentKey = playing == null ? null : queueRowKey(ids, playing);
  }

  @override
  void didUpdateWidget(QueueUpNextList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Folds once the sheet has settled below full, not as the bands fade out
    // under a finger: the history rows would vanish mid-drag.
    if (!widget.interactive && widget.bandsReveal == 0) _historyOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(playerStateProvider, (_, _) => _followCurrent());
    ref.listen(queueProvider, (_, _) => _followCurrent());
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final queueIds = ref.watch(queueProvider);
    final playback = ref.watch(playerStateProvider);
    // The playing index, not the centring helper's: that one is null while a
    // queue replacement loads, and the rows must stay (tiles disable taps).
    final playingIndex = queuePlayingIndex(playback, queueIds);
    final current =
        playingIndex != null &&
            playingIndex >= 0 &&
            playingIndex < queueIds.length
        ? playingIndex
        : null;
    final actionsDisabled = queueActionsDisabled(playback);
    final repeatAll =
        playback.repeatMode == AudioServiceRepeatMode.all ||
        playback.repeatMode == AudioServiceRepeatMode.group;
    final extent = _rowExtent;
    final played = current ?? 0;
    final base = (current ?? -1) + 1;
    final upcoming = queueIds.length - base;
    final tail = repeatAll ? played : 0;
    final reveal = widget.bandsReveal.clamp(0.0, 1.0);
    final historyOpen = _historyOpen && played > 0;
    const gutter = EdgeInsetsDirectional.only(
      start: nowPlayingUpNextStartGutter,
      end: 28,
    );

    Widget row(int queueIndex, {int reorderIndex = 0, bool reorder = false}) {
      return QueueTrackRow(
        key: queueRowKey(queueIds, queueIndex),
        songId: queueIds[queueIndex],
        index: reorderIndex,
        compact: true,
        sheetRow: true,
        interactive: widget.interactive,
        reorderable: reorder,
        fixedHeight: extent,
        contentPadding: gutter,
        indicatorState: queueRowIndicatorState(
          playback,
          queueIds,
          queueIndex,
          playingIndex,
        ),
        actionsDisabled: actionsDisabled,
        sheetDragActive: widget.sheetDragActive,
        onSwipeActiveChanged: widget.onItemSwipeActiveChanged,
        onRemove: () => actionsDisabled
            ? Future.value(false)
            : removeQueueRowWithUndo(
                context,
                ref,
                queueIndex,
                queueIds[queueIndex],
              ),
        onTap: () async {
          if (actionsDisabled) return;
          await ref.read(queueProvider.notifier).playFromIndex(queueIndex);
        },
      );
    }

    SliverFixedExtentList plainRows(int count, int Function(int) queueIndex) =>
        SliverFixedExtentList(
          itemExtent: extent,
          delegate: SliverChildBuilderDelegate(
            (context, i) => row(queueIndex(i), reorderIndex: i),
            childCount: count,
          ),
        );

    final currentRow = current == null
        ? null
        : _CurrentRow(
            songId: queueIds[current],
            extent: extent,
            padding: gutter,
            actionsDisabled: actionsDisabled,
            indicatorState: queueRowIndicatorState(
              playback,
              queueIds,
              current,
              playingIndex,
            ),
            playing: playback.playing,
            onRemove: () => actionsDisabled
                ? Future<bool>.value(false)
                : removeQueueRowWithUndo(
                    context,
                    ref,
                    current,
                    queueIds[current],
                  ),
          );

    return CustomScrollView(
      controller: widget.scrollController,
      physics: widget.sheetDragActive
          ? const NeverScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      slivers: <Widget>[
        if (played > 0)
          SliverToBoxAdapter(
            child: _Reveal(
              reveal: reveal,
              child: _HistoryFold(
                label: l10n.queueHistoryPlayed(played),
                open: historyOpen,
                onTap: reveal == 0 ? null : () => _toggleHistory(played),
              ),
            ),
          ),
        if (historyOpen) plainRows(played, (i) => i),
        if (currentRow != null)
          PinnedHeaderSliver(
            child: _Reveal(
              reveal: reveal,
              child: Material(
                color: theme.colorScheme.surface,
                child: currentRow,
              ),
            ),
          ),
        // One reorderable list at every stop: swapping list types at full
        // would remount every row (blank thumbnails as the sheet lands). Below
        // full the grips and the swipe are off; the list's own Move actions
        // are not (no switch for them), so they do nothing there.
        if (upcoming > 0)
          SliverReorderableList(
            itemCount: upcoming,
            itemExtent: extent,
            onReorderStart: (_) {
              NavisHaptics.dragStart(HapticCategory.listsAndMenus);
              widget.onReorderDragChanged?.call(true);
            },
            onReorderEnd: (_) {
              NavisHaptics.dragEnd(HapticCategory.listsAndMenus);
              widget.onReorderDragChanged?.call(false);
            },
            // The same newIndex convention as the queue screen's list; `base`
            // keeps a song from being dragged across the current row.
            onReorderItem: (oldIndex, newIndex) async {
              if (actionsDisabled || !widget.interactive) return;
              await reorderQueueItem(ref, base + oldIndex, base + newIndex);
            },
            proxyDecorator: (child, _, animation) => Material(
              elevation: 6 * animation.value,
              color: theme.colorScheme.surface,
              child: child,
            ),
            itemBuilder: (context, i) =>
                row(base + i, reorderIndex: i, reorder: true),
          )
        else if (tail == 0)
          SliverToBoxAdapter(
            child: SizedBox(
              height: extent,
              child: Padding(
                padding: gutter,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    l10n.nowPlayingUpNextEmpty,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (tail > 0) plainRows(tail, (i) => i),
        const SliverToBoxAdapter(child: QueueUnavailableTracks()),
        SliverToBoxAdapter(child: SizedBox(height: widget.bottomPadding)),
      ],
    );
  }
}

/// Sizes [child] from nothing to its height and fades it in with [reveal].
/// Hidden, it takes no touch and no semantics.
class _Reveal extends StatelessWidget {
  const new({required this.reveal, required this.child});

  final double reveal;
  final Widget child;

  // One fixed structure at every reveal: swapping it away at 1 would remount
  // the band's thumbnail the moment the sheet settles at full.
  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: reveal == 0,
    child: ExcludeSemantics(
      excluding: reveal == 0,
      child: ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: reveal,
          child: Opacity(opacity: reveal, child: child),
        ),
      ),
    ),
  );
}

/// "History · 15 played" with a chevron: 48 dp, two lines at large text.
class _HistoryFold extends StatelessWidget {
  const new({required this.label, required this.open, required this.onTap});

  final String label;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        key: const ValueKey<String>('queueHistoryFold'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(
              start: nowPlayingUpNextStartGutter,
              end: 24,
              top: 8,
              bottom: 8,
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.history,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The playing song: selected styling, a play/pause button in the grip slot,
/// no swipe and no grip.
class _CurrentRow extends ConsumerWidget {
  const new({
    required this.songId,
    required this.extent,
    required this.padding,
    required this.actionsDisabled,
    required this.indicatorState,
    required this.playing,
    required this.onRemove,
  });

  final String songId;
  final double extent;
  final EdgeInsetsGeometry padding;
  final bool actionsDisabled;
  final SongPlaybackIndicatorState indicatorState;
  final bool playing;

  /// For a song whose metadata failed to load: the row offers Remove, as every
  /// other row does.
  final Future<bool> Function() onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final lookup = ref.watch(songByIdProvider(songId));
    final song = lookup.asData?.value;
    if (lookup.hasError) {
      return SizedBox(
        height: extent,
        child: ListTile(
          contentPadding: padding,
          title: Text(l10n.queueTrackLoadError, maxLines: 1),
          subtitle: Text(l10n.queueTrackLoadErrorDescription, maxLines: 1),
          trailing: IconButton(
            tooltip: l10n.commonRemove,
            onPressed: actionsDisabled ? null : () => unawaited(onRemove()),
            icon: const Icon(Icons.delete_outline),
          ),
        ),
      );
    }
    if (song == null) return SizedBox(height: extent);
    return SizedBox(
      height: extent,
      child: QueueTrackTile(
        song: song,
        indicatorState: indicatorState,
        actionsDisabled: actionsDisabled,
        sheetRow: true,
        fixedHeight: extent,
        contentPadding: padding,
        onTap: null,
        trailing: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: IconButton(
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              tooltip: playing ? l10n.nowPlayingPause : l10n.nowPlayingPlay,
              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
              onPressed: () => togglePlayPause(ref, isPlaying: playing),
            ),
          ),
        ),
      ),
    );
  }
}
