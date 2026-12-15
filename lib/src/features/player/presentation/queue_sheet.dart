import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/casting/presentation/cast_status_line.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart'
    show nowPlayingQueueHeaderHeight;
import 'package:navis/src/features/player/presentation/queue_current_row_centering.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/player/presentation/queue_up_next_list.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/features/player/presentation/queue_unavailable_tracks.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart'
    show nowPlayingQueueSheetPhoneList;
import 'package:navis/src/features/playlists/presentation/create_playlist_dialog.dart';
import 'package:navis/src/providers/app_providers.dart'
    show playerStateProvider;
import 'package:navis/src/routing/desktop_layout.dart'
    show resolveAdaptiveContextFor;
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

/// A queue panel. Slide animation and swipe-to-dismiss are driven entirely
/// by the shell overlay in `app_shell.dart`; this widget has no animation
/// logic of its own.
///
/// [scrollController] must be supplied by the overlay so that the overlay's
/// pointer listener can check the scroll offset when deciding whether a
/// downward drag should move the sheet or scroll the list.
class QueueSheet extends ConsumerWidget {
  const new({
    required this.scrollController,
    this.sheetDragActive = false,
    this.onReorderDragChanged,
    this.onItemSwipeActiveChanged,
    this.onClose,
    this.embeddedMode = false,
    this.showCloseButton = true,
    this.showBottomBar = false,
    this.collapseButton = false,
    this.bandsReveal = 1,
    this.listInteractive = true,
    this.barReveal = 1,
    this.onHeaderTap,
    super.key,
  });

  final ScrollController scrollController;
  final bool sheetDragActive;
  final ValueChanged<bool>? onReorderDragChanged;
  final ValueChanged<bool>? onItemSwipeActiveChanged;
  final VoidCallback? onClose;
  final bool embeddedMode;

  /// False when the host draws its own close button (the side panel).
  final bool showCloseButton;

  /// Keeps the labelled phone bottom bar (Shuffle, Save, Clear) when the sheet
  /// is [embeddedMode], for a host that embeds the sheet on a portrait phone.
  final bool showBottomBar;

  /// Draws a 48 dp collapse chevron (`expand_more`, calling [onClose]) at the
  /// start of the header. Pair it with `showCloseButton: false`: the phone
  /// header's own close button is a separate `Icons.close`.
  final bool collapseButton;

  /// The phone list's History fold and current row, 0 (the list starts at the
  /// next song) to 1; the sheet drives it from its position.
  final double bandsReveal;

  /// False below full: the phone list's rows only tap to play.
  final bool listInteractive;

  /// The phone bottom bar, 0..1. Below 1 it is laid out but invisible, out of
  /// semantics and focus, so the list's viewport never changes size.
  final double barReveal;

  /// A tap on the phone header's title and position (not the chevron): the Peek
  /// stop's way to Full. Null when the header is not a button (at Full).
  final VoidCallback? onHeaderTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final queueIds = ref.watch(queueProvider);
    final retained = ref.watch(retainedArtistQueueProvider);
    final playerSnapshot = ref.watch(playerStateProvider);
    final playingIndex = queuePlayingIndex(playerSnapshot, queueIds);
    final actionsDisabled = queueActionsDisabled(playerSnapshot);
    final close = onClose ?? () => Navigator.of(context).pop();
    final isRadio = playerSnapshot.isRadioMode;
    final adaptive = resolveAdaptiveContextFor(context);
    // The portrait phone sheet is the only host whose bottom edge is the
    // window edge and that has room for a labelled bar; the other hosts keep
    // the header actions.
    final phoneBar =
        nowPlayingQueueSheetPhoneList(context) &&
        (!embeddedMode || showBottomBar);
    final inset = adaptive.desktopRuntime ? 0.0 : _queueBottomInset(context);
    // Embedded panels (floating window, compact wide sheet, side panel) and
    // desktop keep 80. ponytail: the tablet Now Playing right pane is not
    // `embeddedMode` and floats, so it also gets the inset (a few dp of extra
    // end padding); telling it apart needs a host change.
    final listBottomPadding = phoneBar
        ? 8.0
        : embeddedMode
        ? 80.0
        : 80.0 + inset;

    final position =
        phoneBar &&
            !isRadio &&
            playingIndex != null &&
            playingIndex < queueIds.length
        ? playingIndex + 1
        : null;

    final body = Column(
      children: <Widget>[
        _QueueSheetHeader(
          queueIds: queueIds,
          actionsDisabled: actionsDisabled,
          isRadio: isRadio,
          showCloseButton: showCloseButton,
          collapseButton: collapseButton,
          phoneBar: phoneBar,
          positionText: position == null
              ? null
              : l10n.nowPlayingQueuePositionShort(position, queueIds.length),
          positionLabel: position == null
              ? null
              : l10n.nowPlayingQueuePosition(position, queueIds.length),
          onClose: close,
          onTap: phoneBar ? onHeaderTap : null,
          // The _CompactWideOverlaySheet already draws a drag pill at the
          // top of the panel, so suppress the header's own pill in embedded
          // mode to avoid showing two pills.
          showDragPill: !embeddedMode,
        ),
        Expanded(
          child: isRadio
              ? EmptyState(
                  title: l10n.desktopQueueUnavailableForRadio,
                  icon: Icons.radio,
                )
              : queueIds.isEmpty && retained.isEmpty
              ? EmptyState(
                  title: l10n.queueEmptyTitle,
                  subtitle: l10n.queueEmptySubtitle,
                  icon: Icons.queue_music_outlined,
                )
              : phoneBar
              ? QueueUpNextList(
                  scrollController: scrollController,
                  interactive: listInteractive,
                  bandsReveal: bandsReveal,
                  sheetDragActive: sheetDragActive,
                  onReorderDragChanged: onReorderDragChanged,
                  onItemSwipeActiveChanged: onItemSwipeActiveChanged,
                  bottomPadding: listBottomPadding,
                )
              : QueueCurrentRowCentering(
                  currentIndex: queueCurrentIndex(playerSnapshot, queueIds),
                  child: ReorderableListView.builder(
                    footer: const QueueUnavailableTracks(),
                    scrollController: scrollController,
                    physics: sheetDragActive
                        ? const NeverScrollableScrollPhysics()
                        : const ClampingScrollPhysics(),
                    padding: EdgeInsets.only(bottom: listBottomPadding),
                    itemCount: queueIds.length,
                    // The row draws its own handle on desktop; phones keep long-press drag.
                    buildDefaultDragHandles: !resolveAdaptiveContextFor(context)
                        .desktopRuntime,
                    onReorderStart: (_) {
                      NavisHaptics.dragStart(HapticCategory.listsAndMenus);
                      onReorderDragChanged?.call(true);
                    },
                    onReorderEnd: (_) {
                      NavisHaptics.dragEnd(HapticCategory.listsAndMenus);
                      onReorderDragChanged?.call(false);
                    },
                    onReorderItem: (oldIndex, newIndex) async {
                      if (actionsDisabled) return;
                      await reorderQueueItem(ref, oldIndex, newIndex);
                    },
                    itemBuilder: (context, index) {
                      return QueueTrackRow(
                        key: queueRowKey(queueIds, index),
                        songId: queueIds[index],
                        index: index,
                        compact: true,
                        indicatorState: queueRowIndicatorState(
                          playerSnapshot,
                          queueIds,
                          index,
                          playingIndex,
                        ),
                        actionsDisabled: actionsDisabled,
                        sheetDragActive: sheetDragActive,
                        onSwipeActiveChanged: onItemSwipeActiveChanged,
                        onRemove: () => actionsDisabled
                            ? Future.value(false)
                            : removeQueueRowWithUndo(
                                context,
                                ref,
                                index,
                                queueIds[index],
                              ),
                        onTap: () async {
                          if (actionsDisabled) return;
                          await ref
                              .read(queueProvider.notifier)
                              .playFromIndex(index);
                        },
                      );
                    },
                  ),
                ),
        ),
        if (phoneBar)
          _BarReveal(
            reveal: barReveal,
            child: _QueueBottomBar(
              queueIds: queueIds,
              actionsDisabled: actionsDisabled,
              isRadio: isRadio,
              bottomInset: inset,
            ),
          ),
      ],
    );

    if (embeddedMode) {
      return Material(
        color: Theme.of(context).colorScheme.surface,
        child: body,
      );
    }

    return SafeArea(
      top: true,
      bottom: false,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: NavisShapeData.of(context).sheetTop,
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _QueueSheetHeader extends ConsumerWidget {
  const new({
    required this.queueIds,
    required this.actionsDisabled,
    required this.isRadio,
    required this.showCloseButton,
    required this.collapseButton,
    required this.phoneBar,
    required this.positionText,
    required this.positionLabel,
    required this.onClose,
    this.onTap,
    this.showDragPill = true,
  });

  final List<String> queueIds;
  final bool actionsDisabled;
  final bool isRadio;
  final bool showCloseButton;
  final bool collapseButton;

  /// The portrait phone sheet: Shuffle, Save and Clear live in the bottom
  /// bar, the close button sits at the end and there is no divider.
  final bool phoneBar;

  /// "16 of 604" at the end of the phone header, before the chevron; read out
  /// as the longer [positionLabel] ("Playing 16 of 604").
  final String? positionText;
  final String? positionLabel;
  final VoidCallback onClose;

  /// Makes the title and position one button (the Peek's way to Full).
  final VoidCallback? onTap;
  final bool showDragPill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    void close() {
      NavService.dismissKeyboard(context);
      onClose();
    }

    final closeButton = IconButton(
      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
      icon: const Icon(Icons.close),
      onPressed: close,
    );
    // The collapse chevron: at the start of the tablet / desktop header, at
    // the end of the phone header (where it also replaces the close button).
    final collapse = IconButton(
      tooltip: l10n.nowPlayingQueueCollapse,
      icon: const Icon(Icons.expand_more),
      onPressed: close,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // Drag handle indicator — hidden when embedded inside a panel that
        // already shows its own pill (e.g. _CompactWideOverlaySheet).
        if (showDragPill)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Container(
                width: 22,
                height: 4,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.onSurfaceVariant
                      .withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        Padding(
          padding: EdgeInsetsDirectional.only(
            start: phoneBar ? 20 : 8,
            end: 8,
            top: phoneBar ? 0 : 4,
            bottom: phoneBar ? 0 : 4,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: phoneBar ? nowPlayingQueueHeaderHeight(context) : 0,
            ),
            child: Row(
              children: <Widget>[
                if (collapseButton && !phoneBar) ...<Widget>[
                  collapse,
                  const SizedBox(width: 4),
                ],
                if (showCloseButton && !phoneBar) ...<Widget>[
                  closeButton,
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Semantics(
                    container: true,
                    button: onTap != null,
                    hint: onTap == null ? null : l10n.nowPlayingQueueExpand,
                    child: InkWell(
                      onTap: onTap,
                      child: Column(
                        key: const ValueKey<String>('queueHeaderTitleBlock'),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          CastTitleWithStatus(
                            title: phoneBar
                                ? l10n.nowPlayingUpNextTitle
                                : l10n.queueTitle,
                            titleStyle: phoneBar
                                ? theme.textTheme.titleLarge
                                : theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (positionText != null)
                  Semantics(
                    label: positionLabel,
                    excludeSemantics: true,
                    // The position taps like the title (the one button above
                    // speaks for both), so it adds no second node.
                    child: InkWell(
                      onTap: onTap,
                      excludeFromSemantics: true,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 4),
                        child: Text(
                          positionText!,
                          key: const ValueKey<String>('queueHeaderPosition'),
                          maxLines: 1,
                          // Secondary: capped so the title keeps its room at
                          // large text.
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.3),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!phoneBar) ...<Widget>[
                  if (queueIds.isNotEmpty && !isRadio)
                    const QueueShuffleToggle(),
                  IconButton(
                    icon: const Icon(Icons.playlist_add),
                    tooltip: l10n.queueSaveAsPlaylist,
                    onPressed: _saveAction(context, ref, queueIds, isRadio),
                  ),
                  IconButton(
                    icon: const Icon(Icons.clear_all),
                    tooltip: l10n.queueClearAction,
                    onPressed: _clearAction(
                      context,
                      ref,
                      queueIds,
                      isRadio,
                      actionsDisabled,
                    ),
                  ),
                ],
                if (phoneBar && (showCloseButton || collapseButton)) collapse,
              ],
            ),
          ),
        ),
        if (!phoneBar) const Divider(height: 1),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Phone bottom bar
// ---------------------------------------------------------------------------

/// The system area under the sheet that its controls must clear: the larger
/// of the view padding (3-button navigation bar, home indicator) and the
/// gesture inset, with the shell's 24 dp Android floor for devices that report
/// none.
///
/// Read from the view, not `MediaQuery`: the shell overlay strips
/// `MediaQuery.viewPadding` and `padding` above the sheet (verified through
/// the real overlay in app_shell_navigation_test 'phone queue bar (Q1)', where
/// MediaQuery reads 0 while the view reports 24 / 48), as
/// `ExpandablePlayerSheet` also notes. `viewPadding`, not `padding`, so an
/// open keyboard cannot move the bar.
double _queueBottomInset(BuildContext context) {
  final view = View.of(context);
  final ratio = view.devicePixelRatio;
  return math.max(
    math.max(
      view.viewPadding.bottom / ratio,
      view.systemGestureInsets.bottom / ratio,
    ),
    defaultTargetPlatform == TargetPlatform.android ? 24 : 0,
  );
}

VoidCallback? _saveAction(
  BuildContext context,
  WidgetRef ref,
  List<String> queueIds,
  bool isRadio,
) => queueIds.isEmpty || isRadio
    ? null
    : () => showCreatePlaylistDialog(context, ref, songIds: queueIds);

VoidCallback? _clearAction(
  BuildContext context,
  WidgetRef ref,
  List<String> queueIds,
  bool isRadio,
  bool actionsDisabled,
) => queueIds.isEmpty || isRadio || actionsDisabled
    ? null
    : () => confirmAndClearQueue(context, ref);

/// Fades the bottom bar in and slides it up a little as the sheet reaches full.
/// Always laid out (the list above keeps one viewport at every stop); below 1
/// it takes no touch, focus or semantics.
class _BarReveal extends StatelessWidget {
  const new({required this.reveal, required this.child});

  final double reveal;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    excluding: reveal < 1,
    child: IgnorePointer(
      ignoring: reveal < 1,
      child: ExcludeSemantics(
        excluding: reveal < 1,
        child: Opacity(
          opacity: reveal.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1 - reveal.clamp(0.0, 1.0)) * 24),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// Shuffle, Save as Playlist and Clear as a bar of equal thirds under the list:
/// an icon above each label (the label wraps at large text, never drops), 1 px
/// dividers, a heavier one before Clear. The bar's background runs under the
/// gesture area; its buttons clear it.
class _QueueBottomBar extends ConsumerWidget {
  const new({
    required this.queueIds,
    required this.actionsDisabled,
    required this.isRadio,
    required this.bottomInset,
  });

  final List<String> queueIds;
  final bool actionsDisabled;
  final bool isRadio;
  final double bottomInset;

  static const double _minHeight = 56;
  static const double _gap = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final canShuffle = queueIds.isNotEmpty && !isRadio;
    final saveAction = _saveAction(context, ref, queueIds, isRadio);
    final clearAction = _clearAction(
      context,
      ref,
      queueIds,
      isRadio,
      actionsDisabled,
    );
    Widget divider({bool heavy = false}) => VerticalDivider(
      width: 1,
      thickness: heavy ? 2 : 1,
      color: heavy ? scheme.outline : scheme.outlineVariant,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Divider(height: 1),
        Material(
          key: const ValueKey<String>('queueBottomBar'),
          color: scheme.surface,
          child: Padding(
            padding: EdgeInsets.only(bottom: _gap + bottomInset),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: _minHeight),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (canShuffle) ...<Widget>[
                      const Expanded(child: QueueShuffleToggle(stacked: true)),
                      divider(),
                    ],
                    Expanded(
                      child: QueueBarButton(
                        buttonKey: const ValueKey<String>('queueBarSave'),
                        icon: Icons.playlist_add,
                        label: l10n.queueSaveAsPlaylist,
                        tooltip: l10n.queueSaveAsPlaylist,
                        onPressed: saveAction,
                      ),
                    ),
                    divider(heavy: true),
                    Expanded(
                      child: QueueBarButton(
                        buttonKey: const ValueKey<String>('queueBarClear'),
                        icon: Icons.clear_all,
                        label: l10n.queueClearShortAction,
                        tooltip: l10n.queueClearAction,
                        color: scheme.error,
                        onPressed: clearAction,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
