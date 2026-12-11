import 'dart:async';

import 'package:flutter/rendering.dart' show FlexParentData, RenderFlex;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/presentation/cast_aware_volume_slider.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';
import 'package:navis/src/features/player/presentation/playback_quick_actions.dart';
import 'package:navis/src/features/player/presentation/playback_surface_presentation.dart';
import 'package:navis/src/features/player/presentation/server_mix_seed_provider.dart';
import 'package:navis/src/features/player/presentation/smart_queue_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/utils/app_logger.dart';

/// Widths of the seven transport slots (EQ, Mix, Previous, Play, Next,
/// Repeat, Speed) when the row spans a Classic wide column. The action row
/// and the radio row line up on the same slots.
const nowPlayingSlotWidths = <double>[48, 48, 48, 72, 48, 48, 48];

/// The Now Playing transport row: Mix, previous, Play, next, repeat, the
/// EQ and Speed quick buttons and (wide rows) the volume slider; a radio gets
/// EQ, Play and Stop. Takes data from [vm] and actions as callbacks; the
/// Mix button, the quick buttons and the volume slider read their own state.
class NowPlayingTransport extends StatelessWidget {
  const new({
    super.key,
    required this.vm,
    required this.onPlayPause,
    required this.onPrevious,
    required this.onNext,
    required this.onRepeat,
    required this.onStopRadio,
    this.compact = false,
    this.large = false,
    this.showVolumeControl = false,
    this.quickActionsShown,
    this.spanColumn = false,
    this.quiet = false,
    this.outerHalfSpan,
  });

  final NowPlayingViewModel vm;
  final VoidCallback onPlayPause;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onRepeat;
  final VoidCallback onStopRadio;
  final bool compact;

  /// Tall phones: a slightly larger Play button and skip icons. Only the
  /// portrait phone layout sets it, so other layouts keep their sizes.
  final bool large;
  final bool showVolumeControl;

  /// Receives whether this row currently shows the EQ and Speed buttons. The
  /// settings sheet and panel read it to list those controls only when the
  /// row does not.
  final ValueNotifier<bool>? quickActionsShown;

  /// Classic wide: the row fills its column on [nowPlayingSlotWidths] (a
  /// radio on slots 1, 4 and 7). The column is always wide enough for the
  /// quick buttons, so [showVolumeControl] is ignored.
  final bool spanColumn;

  /// Just the Music: songs get only Previous, a big Play and Next (88, or 96
  /// when [spanColumn]); a radio gets Play and Stop. Quick actions live in the
  /// action row and the settings sheet, so [quickActionsShown] is not
  /// reported.
  final bool quiet;

  /// Receives the distance from the row's centre to its outermost buttons'
  /// centres, so the phone action row can put its outer slots under them. The
  /// buttons' sizes follow the row's width, so it is measured after layout.
  final ValueNotifier<double?>? outerHalfSpan;

  void _reportOuterHalfSpan(BuildContext context) {
    final notifier = outerHalfSpan;
    if (notifier == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      final flex = context.findRenderObject();
      if (flex is! RenderFlex || flex.firstChild == null) return;
      double centre(RenderBox b) =>
          (b.parentData! as FlexParentData).offset.dx + b.size.width / 2;
      final span =
          (centre(flex.lastChild!) - centre(flex.firstChild!)).abs() / 2;
      final old = notifier.value;
      if (old == null || (old - span).abs() > 0.01) notifier.value = span;
    });
  }

  // The row's width is only known during layout, so the value is published
  // after the frame.
  void _reportQuickActionsShown(BuildContext context, bool shown) {
    final notifier = quickActionsShown;
    if (notifier == null || notifier.value == shown) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) notifier.value = shown;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isPlaying = vm.playing;
    final showLoading = vm.loading;
    final colorStyle = NavisColorStyleData.of(context);
    final scheme = Theme.of(context).colorScheme;
    // The solid action role, shared with every other Play button.
    final playFill = colorStyle.playButtonFill(scheme);
    final onPlayFill = colorStyle.onPlayButtonFill(scheme);
    final loadingColor = onPlayFill;
    final playEdge = colorStyle.controlEdge;
    final playPadding = large ? 14.0 : (compact ? 12.0 : 16.0);
    final playIconSize = large ? 34.0 : (compact ? 30.0 : 36.0);
    final skipIconSize = large ? 32.0 : (compact ? 28.0 : 32.0);
    // A spanning row puts each control on its own slot.
    Widget slot(int i, Widget child) => spanColumn
        ? SizedBox(
            width: nowPlayingSlotWidths[i],
            child: Center(child: child),
          )
        : child;

    if (quiet) {
      // [compact] shrinks the quiet row to a bar's size (the stage's lyrics
      // strip); stored Just the Music passes it false.
      final playOuter = compact ? 48.0 : (spanColumn ? 96.0 : 88.0);
      final playIcon = compact ? 26.0 : (spanColumn ? 44.0 : 34.0);
      final skipIcon = compact ? 26.0 : (spanColumn ? 40.0 : 36.0);
      final skipOuter = compact ? 44.0 : 64.0;
      final play = MergeSemantics(
        child: Tooltip(
          message: isPlaying ? l10n.nowPlayingPause : l10n.nowPlayingPlay,
          child: _PressScale(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: playFill,
                foregroundColor: onPlayFill,
                side: playEdge == null ? null : BorderSide(color: playEdge),
                shape: const CircleBorder(),
                padding: EdgeInsets.zero,
                // The theme's 64 px minimum would stretch a compact circle.
                minimumSize: Size.zero,
                fixedSize: Size.square(playOuter),
              ),
              onPressed: onPlayPause,
              child: _playPauseChild(
                showLoading: showLoading,
                isPlaying: isPlaying,
                size: playIcon,
                loadingColor: loadingColor,
                loadingLabel: l10n.commonLoading,
              ),
            ),
          ),
        ),
      );
      if (vm.isRadio) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            play,
            const SizedBox(width: 48),
            IconButton.filledTonal(
              style: IconButton.styleFrom(fixedSize: const Size.square(64)),
              icon: const Icon(Icons.stop, size: 26),
              tooltip: l10n.radioStopStation,
              onPressed: onStopRadio,
            ),
          ],
        );
      }
      Widget skip(IconData icon, String tooltip, VoidCallback onPressed) =>
          IconButton(
            style: IconButton.styleFrom(fixedSize: Size.square(skipOuter)),
            icon: Icon(icon, size: skipIcon),
            tooltip: tooltip,
            onPressed: onPressed,
          );
      return LayoutBuilder(
        builder: (context, constraints) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing:
              ((constraints.maxWidth -
                          (compact ? 136 : (spanColumn ? 232 : 216))) /
                      2)
                  .clamp(0, compact ? 16 : 40)
                  .toDouble(),
          children: <Widget>[
            skip(Icons.skip_previous, l10n.nowPlayingPrevious, onPrevious),
            play,
            skip(Icons.skip_next, l10n.nowPlayingNext, onNext),
          ],
        ),
      );
    }

    if (vm.isRadio) {
      // Simplified radio transport: EQ, play/pause and stop. Both side slots
      // share one width so Play stays centred; there is no Speed button.
      const radioSideSlotWidth = 56.0;
      _reportQuickActionsShown(context, true);
      final sideWidth = spanColumn
          ? nowPlayingSlotWidths[0]
          : radioSideSlotWidth;
      return Row(
        mainAxisAlignment: spanColumn
            ? MainAxisAlignment.spaceBetween
            : MainAxisAlignment.center,
        children: <Widget>[
          SizedBox(
            width: sideWidth,
            child: Center(
              child: EqualizerQuickButton(
                key: const ValueKey<String>('nowPlayingEqualizerButton'),
                iconSize: compact ? 28 : 32,
                visualDensity: compact ? VisualDensity.compact : null,
                placeholderWhenUnsupported: true,
              ),
            ),
          ),
          if (!spanColumn) SizedBox(width: compact ? 10 : 16),
          // Merged so VoiceOver gets one labelled button, not a bare button under a
          // separate tooltip node.
          slot(
            3,
            MergeSemantics(
              child: Tooltip(
                message: isPlaying ? l10n.nowPlayingPause : l10n.nowPlayingPlay,
                child: _PressScale(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: playFill,
                      foregroundColor: onPlayFill,
                      side: playEdge == null
                          ? null
                          : BorderSide(color: playEdge),
                      shape: const CircleBorder(),
                      padding: EdgeInsets.all(playPadding),
                    ),
                    onPressed: onPlayPause,
                    child: _playPauseChild(
                      showLoading: showLoading,
                      isPlaying: isPlaying,
                      size: playIconSize,
                      loadingColor: loadingColor,
                      loadingLabel: l10n.commonLoading,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!spanColumn) SizedBox(width: compact ? 10 : 16),
          SizedBox(
            width: sideWidth,
            child: Center(
              child: IconButton(
                icon: Icon(Icons.stop, size: compact ? 28 : 32),
                tooltip: l10n.radioStopStation,
                onPressed: onStopRadio,
              ),
            ),
          ),
        ],
      );
    }

    final repeat = repeatPresentation(vm.repeatMode, l10n);
    final repeatTooltip = repeat.tooltip;
    final repeatIcon = repeat.icon;
    final isRepeatActive = repeat.active;

    // Minimum width required to display all transport buttons + volume slider.
    // Below this threshold the volume slider overflows the Row and is moved to
    // the settings modal instead.
    const transportVolumeMinWidth = 480.0;
    // Narrow phones (360 dp and below) tighten the row instead of losing the
    // EQ and Speed quick actions: flank slots shrink and inter-button gaps
    // close. Only below the tight minimum are the quick actions dropped (both
    // stay in the settings sheet). The desktop volume slider keeps priority
    // when both cannot fit.
    const transportQuickActionsRelaxedWidth = 360.0;
    // The compact row needs 312 dp with both quick actions even when tight
    // (measured at 299 and 305 dp: it overflowed by 13 and 7.2 dp).
    final transportQuickActionsMinWidth = compact ? 312.0 : 440.0;
    const transportQuickActionsExtraWidth = 112.0;

    final row = LayoutBuilder(
      builder: (context, constraints) {
        final effectiveShowVolume =
            !spanColumn &&
            showVolumeControl &&
            constraints.maxWidth >= transportVolumeMinWidth;
        final showQuickActions =
            spanColumn ||
            (constraints.maxWidth >= transportQuickActionsMinWidth &&
                (!effectiveShowVolume ||
                    constraints.maxWidth >=
                        transportVolumeMinWidth +
                            transportQuickActionsExtraWidth));
        _reportQuickActionsShown(context, showQuickActions);
        final tight =
            !spanColumn &&
            showQuickActions &&
            compact &&
            constraints.maxWidth < transportQuickActionsRelaxedWidth;
        // 44 pt buttons (the iOS minimum) where the row has room; they carry
        // their own padding, so the 4 dp gaps close. Narrower phones keep the
        // 40 pt compact buttons.
        final density = spanColumn || !compact
            ? null
            : constraints.maxWidth >= 340
            ? VisualDensity.comfortable
            : VisualDensity.compact;
        final gap = spanColumn
            ? null
            : SizedBox(
                width: tight || density == VisualDensity.comfortable
                    ? 0
                    : (compact ? 4 : 8),
              );
        return Builder(
          builder: (rowContext) {
            _reportOuterHalfSpan(rowContext);
            return Row(
              mainAxisAlignment: spanColumn
                  ? MainAxisAlignment.spaceBetween
                  : MainAxisAlignment.center,
              children: <Widget>[
                if (showQuickActions)
                  slot(
                    0,
                    EqualizerQuickButton(
                      key: const ValueKey<String>('nowPlayingEqualizerButton'),
                      visualDensity: density,
                      placeholderWhenUnsupported: true,
                      dense: tight,
                    ),
                  ),
                slot(
                  1,
                  _NowPlayingMixButton(
                    songId: vm.songId,
                    visualDensity: density,
                  ),
                ),
                ?gap,
                slot(
                  2,
                  IconButton(
                    icon: Icon(Icons.skip_previous, size: skipIconSize),
                    visualDensity: density,
                    tooltip: l10n.nowPlayingPrevious,
                    onPressed: onPrevious,
                  ),
                ),
                ?gap,
                // Merged so VoiceOver gets one labelled button, not a bare button
                // under a separate tooltip node.
                slot(
                  3,
                  MergeSemantics(
                    child: Tooltip(
                      message: isPlaying
                          ? l10n.nowPlayingPause
                          : l10n.nowPlayingPlay,
                      child: _PressScale(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: playFill,
                            foregroundColor: onPlayFill,
                            side: playEdge == null
                                ? null
                                : BorderSide(color: playEdge),
                            shape: const CircleBorder(),
                            padding: EdgeInsets.all(playPadding),
                          ),
                          onPressed: onPlayPause,
                          child: _playPauseChild(
                            showLoading: showLoading,
                            isPlaying: isPlaying,
                            size: playIconSize,
                            loadingColor: loadingColor,
                            loadingLabel: l10n.commonLoading,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                ?gap,
                slot(
                  4,
                  IconButton(
                    icon: Icon(Icons.skip_next, size: skipIconSize),
                    visualDensity: density,
                    tooltip: l10n.nowPlayingNext,
                    onPressed: onNext,
                  ),
                ),
                ?gap,
                slot(
                  5,
                  IconButton(
                    icon: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        Icon(
                          repeatIcon,
                          color: isRepeatActive
                              ? Theme.of(context).colorScheme.primary
                              : null,
                        ),
                        // Board "acc + dot when on": drawn below the glyph
                        // box, so toggling never shifts the row.
                        if (isRepeatActive)
                          Positioned(
                            bottom: -6,
                            child: Container(
                              key: const ValueKey<String>(
                                'nowPlayingRepeatDot',
                              ),
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    ),
                    visualDensity: density,
                    tooltip: repeatTooltip,
                    onPressed: onRepeat,
                  ),
                ),
                if (showQuickActions)
                  slot(
                    6,
                    PlaybackSpeedQuickButton(
                      key: const ValueKey<String>('nowPlayingSpeedButton'),
                      visualDensity: density,
                      dense: tight,
                    ),
                  ),
                if (effectiveShowVolume) ...<Widget>[
                  SizedBox(width: compact ? 6 : 10),
                  _TransportVolume(compact: compact),
                ],
              ],
            );
          },
        );
      },
    );
    return row;
  }
}

Widget _playPauseChild({
  required bool showLoading,
  required bool isPlaying,
  required double size,
  required Color loadingColor,
  required String loadingLabel,
}) {
  if (showLoading) {
    return Semantics(
      label: loadingLabel,
      child: SizedBox.square(
        dimension: size,
        child: CircularProgressIndicator(
          key: const ValueKey<String>('remote-playback-loading-indicator'),
          color: loadingColor,
          strokeWidth: 2.4,
        ),
      ),
    );
  }
  return Icon(isPlaying ? Icons.pause : Icons.play_arrow, size: size);
}

/// The desktop volume slider of the transport row, with the log lines the
/// settings panel's slider shares.
class _TransportVolume extends ConsumerWidget {
  const new({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final volume = ref.watch(playbackVolumeProvider);

    Future<void> setPlaybackVolume(
      double rawValue, {
      required String source,
      bool logChange = false,
    }) async {
      final volumeNotifier = ref.read(playbackVolumeProvider.notifier);
      final resolved = await volumeNotifier.setVolume(
        rawValue,
        persistImmediately: logChange,
      );
      if (logChange) {
        AppLogger.debug(
          '[ACP_INPUT] volume source=$source value=${resolved.toStringAsFixed(2)}',
        );
      }
    }

    Future<void> toggleMute({required String source}) async {
      final resolved = await ref
          .read(playbackVolumeProvider.notifier)
          .toggleMute();
      AppLogger.debug(
        '[ACP_INPUT] volume source=$source value=${resolved.toStringAsFixed(2)}',
      );
    }

    return CastAwareVolumeSlider(
      key: const ValueKey<String>('nowPlayingDesktopVolumeSlider'),
      volume: volume,
      compact: compact,
      semanticLabel: l10n.playbackVolumeSemanticLabel,
      muteTooltip: l10n.playbackMuteTooltip,
      unmuteTooltip: l10n.playbackUnmuteTooltip,
      onChanged: (value) => unawaited(
        setPlaybackVolume(value, source: 'desktop_now_playing_live'),
      ),
      onChangeEnd: (value) => unawaited(
        setPlaybackVolume(
          value,
          source: 'desktop_now_playing_settle',
          logChange: true,
        ),
      ),
      onMuteToggle: () =>
          unawaited(toggleMute(source: 'desktop_now_playing_icon')),
    );
  }
}

/// What the Instant Mix / Same Vibes control shows and does for `songId`:
/// the transport button and the settings-sheet tile share it. No seed song
/// leaves `onPressed` null; a remote seed in legacy mode (`unavailable`)
/// keeps `onPressed` as a no-op (the button stays focusable) and carries the
/// `unavailableReason` as its tooltip and semantics hint.
({
  String label,
  bool active,
  bool loading,
  bool unavailable,
  String? unavailableReason,
  VoidCallback? onPressed,
})
nowPlayingMixAction(
  BuildContext context,
  WidgetRef ref,
  String? songId, {
  WidgetRef? actionRef,
}) {
  final l10n = AppLocalizations.of(context)!;
  final mix = ref.watch(preferredMixViewProvider);
  final unavailable =
      songId != null && mix.legacyMode && !serverMixSeedAvailable(ref, songId);
  return (
    label: mix.legacyMode
        ? l10n.nowPlayingInstantMixLabel
        : l10n.nowPlayingSameVibesLabel,
    active: mix.active,
    loading: mix.loading,
    unavailable: unavailable,
    unavailableReason: unavailable
        ? l10n.remoteSourceInstantMixUnavailable
        : null,
    onPressed: songId == null
        ? null
        : unavailable
        ? () {}
        : () => unawaited(
            togglePreferredMixMode(actionRef ?? ref, seedSongId: songId),
          ),
  );
}

/// Instant Mix / Same Vibes toggle for the transport row.
///
/// It sits where Shuffle used to be; Shuffle now lives in the queue header
/// because it reorders the queue rather than controlling the current track.
class _NowPlayingMixButton extends ConsumerWidget {
  const new({required this.songId, this.visualDensity});

  static const Key buttonKey = ValueKey<String>('nowPlayingMixButton');

  final String? songId;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final mix = nowPlayingMixAction(context, ref, songId);
    final mixActive = mix.active;

    final reason = mix.unavailableReason;
    // The tooltip shows the reason; the semantics keep "Instant Mix" as the
    // name and carry the reason as the hint.
    return Tooltip(
      message: reason ?? mix.label,
      excludeFromSemantics: true,
      child: IconButton(
        key: buttonKey,
        visualDensity: visualDensity,
        isSelected: mixActive,
        onPressed: mix.onPressed,
        icon: Semantics(
          label: mix.label,
          hint: reason,
          child: mix.loading
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: mixActive
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                )
              : Icon(
                  mixActive ? Icons.explore : Icons.explore_outlined,
                  color: mixActive
                      ? colorScheme.primary
                      : mix.unavailable
                      ? colorScheme.onSurfaceVariant.withValues(alpha: 0.42)
                      : null,
                ),
        ),
      ),
    );
  }
}

/// Shrinks the Play button to 0.96 while a pointer is down. A [Listener] stays
/// out of the gesture arena, so taps, tooltips and long-press are unchanged.
class _PressScale extends StatefulWidget {
  const _PressScale({required this.child});

  final Widget child;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _pressed = false;

  void _set(bool pressed) {
    if (mounted && _pressed != pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final motion = MotionPolicy.of(context);
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        key: const ValueKey<String>('nowPlayingPlayPressScale'),
        scale: _pressed && !motion.reduceMotion ? 0.96 : 1,
        duration: motion.feedback,
        curve: Easing.standard,
        child: widget.child,
      ),
    );
  }
}
