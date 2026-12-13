import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart'
    show castActiveDeviceNameProvider;
import 'package:navis/src/features/casting/presentation/cast_status_line.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/features/player/presentation/queue_current_row_centering.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/features/player/presentation/queue_unavailable_tracks.dart';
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
        adaptive.isPhoneFormFactor &&
        !adaptive.useCompactWideLandscape &&
        !adaptive.desktopRuntime &&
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

    final body = Column(
      children: <Widget>[
        _QueueSheetHeader(
          queueIds: queueIds,
          actionsDisabled: actionsDisabled,
          isRadio: isRadio,
          showCloseButton: showCloseButton,
          collapseButton: collapseButton,
          phoneBar: phoneBar,
          positionText:
              phoneBar &&
                  !isRadio &&
                  playingIndex != null &&
                  playingIndex < queueIds.length
              ? l10n.nowPlayingQueuePosition(playingIndex + 1, queueIds.length)
              : null,
          onClose: close,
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
          _QueueBottomBar(
            queueIds: queueIds,
            actionsDisabled: actionsDisabled,
            isRadio: isRadio,
            bottomInset: inset,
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
    required this.onClose,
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

  /// "Playing N of M" under the title (phone only); a cast line replaces it
  /// while casting so the header keeps one secondary line.
  final String? positionText;
  final VoidCallback onClose;
  final bool showDragPill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final closeButton = IconButton(
      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
      icon: const Icon(Icons.close),
      onPressed: () {
        NavService.dismissKeyboard(context);
        onClose();
      },
    );
    final collapse = collapseButton
        ? IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(Icons.expand_more),
            onPressed: () {
              NavService.dismissKeyboard(context);
              onClose();
            },
          )
        : null;
    final casting = ref.watch(castActiveDeviceNameProvider) != null;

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
            start: phoneBar && !collapseButton ? 16 : 8,
            end: 8,
            top: 4,
            bottom: 4,
          ),
          child: Row(
            children: <Widget>[
              if (collapse != null) ...<Widget>[
                collapse,
                const SizedBox(width: 4),
              ],
              if (showCloseButton && !phoneBar) ...<Widget>[
                closeButton,
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Column(
                  key: const ValueKey<String>('queueHeaderTitleBlock'),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    CastTitleWithStatus(
                      title: l10n.queueTitle,
                      titleStyle: phoneBar
                          ? theme.textTheme.titleLarge
                          : theme.textTheme.titleMedium,
                    ),
                    if (positionText != null && !casting)
                      Text(
                        positionText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (!phoneBar) ...<Widget>[
                if (queueIds.isNotEmpty && !isRadio) const QueueShuffleToggle(),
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
              if (showCloseButton && phoneBar) closeButton,
            ],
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

/// Shuffle, Save as Playlist and Clear as a labelled bar under the list. The
/// bar's background runs under the gesture area; its buttons clear it.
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
    final canShuffle = queueIds.isNotEmpty && !isRadio;
    final saveAction = _saveAction(context, ref, queueIds, isRadio);
    final clearAction = _clearAction(
      context,
      ref,
      queueIds,
      isRadio,
      actionsDisabled,
    );
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    final scaler = MediaQuery.textScalerOf(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Divider(height: 1),
        Material(
          key: const ValueKey<String>('queueBottomBar'),
          color: Theme.of(context).colorScheme.surface,
          child: Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, _gap + bottomInset),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: _minHeight),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final labelled = _labelsFit(
                    constraints.maxWidth,
                    <String>[
                      if (canShuffle) l10n.nowPlayingShuffle,
                      l10n.queueSaveAsPlaylist,
                      l10n.queueClearShortAction,
                    ],
                    labelStyle,
                    scaler,
                    Directionality.of(context),
                  );
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      if (canShuffle) QueueShuffleToggle(labelled: labelled),
                      _BarButton(
                        buttonKey: const ValueKey<String>('queueBarSave'),
                        icon: Icons.playlist_add,
                        label: l10n.queueSaveAsPlaylist,
                        tooltip: l10n.queueSaveAsPlaylist,
                        labelled: labelled,
                        onPressed: saveAction,
                      ),
                      _BarButton(
                        buttonKey: const ValueKey<String>('queueBarClear'),
                        icon: Icons.clear_all,
                        label: l10n.queueClearShortAction,
                        tooltip: l10n.queueClearAction,
                        labelled: labelled,
                        onPressed: clearAction,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Whether every label fits in one row beside its icon and padding at the
  /// current text scale; if not the bar falls back to 48 dp icon buttons.
  static bool _labelsFit(
    double maxWidth,
    List<String> labels,
    TextStyle? style,
    TextScaler scaler,
    TextDirection direction,
  ) {
    // 24 dp icon + 8 dp gap + 2 x 12 dp button padding around each label.
    var needed = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      needed += painter.width + 24 + 8 + 24;
      painter.dispose();
    }
    return needed <= maxWidth;
  }
}

class _BarButton extends StatelessWidget {
  const new({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.labelled,
    required this.onPressed,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final String tooltip;
  final bool labelled;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (!labelled) {
      return IconButton(
        key: buttonKey,
        icon: Icon(icon),
        tooltip: tooltip,
        onPressed: onPressed,
      );
    }
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        key: buttonKey,
        icon: Icon(icon),
        label: Text(label, maxLines: 1),
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: onPressed,
      ),
    );
  }
}
