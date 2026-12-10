import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';
import 'package:navis/src/features/player/presentation/playback_quick_actions.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// The Now Playing action row: Queue, Like, Lyrics, the cast button (when
/// [NowPlayingViewModel.showCastButton]) and Settings. Takes data from the
/// view model and actions as callbacks; the Queue shuffle badge and the cast
/// button read their own state. With [onSlotGrid] the four actions sit on
/// slots 1, 3, 5 and 7 of the transport row (1, 3, 4, 5, 7 with the cast button).
/// With [phoneGrid] (the portrait phone body) the five slots (cast included,
/// empty when casting is off) are equal and span the full width, centred on
/// the body's axis with [phoneHalfSpan] from it to the outer slots' centres.
/// [includeCast] false leaves the
/// cast button to the top bar ([NowPlayingCastAction]). [quiet] (Just the
/// Music) drops Like, centres the glyphs and, for a radio, shows only the
/// Equalizer and cast buttons; with a [trailing] it ends the centred cluster
/// (the desktop stage's inline volume).
class NowPlayingActionRow extends StatelessWidget {
  const new({
    super.key,
    required this.vm,
    required this.onQueue,
    required this.onLike,
    required this.onSettings,
    this.showLyrics = false,
    this.onLyrics,
    this.onSlotGrid = false,
    this.includeCast = true,
    this.castCaption = false,
    this.trailing,
    this.trailingCompact,
    this.denseTrailing = false,
    this.quiet = false,
    this.phoneGrid = false,
    this.phoneHalfSpan,
  });

  final NowPlayingViewModel vm;

  /// Portrait phone: five equal slots over the full width (see class doc).
  final bool phoneGrid;

  /// Distance from the body's centre axis to the outer slots' centres, as
  /// reported by the transport row above ([NowPlayingTransport.outerHalfSpan]);
  /// until it reports, the outer centres sit [phoneOuterInset] from the edges.
  final ValueListenable<double?>? phoneHalfSpan;

  /// The outer slots' centre from the edge when no transport reports: the
  /// content margin plus half a button.
  static const double phoneOuterInset = 48;

  /// The desktop stage's volume. Not [quiet]: the actions sit at the start and
  /// this takes the rest of the row (at least 164 wide), else its own
  /// full-width row under them; [onSlotGrid] is ignored. [quiet]: it ends the
  /// centred cluster, 32 after the last button, in a 156 x 44 box.
  final Widget? trailing;

  /// [quiet] only: replaces [trailing] when the row has no room for it
  /// (narrower than the buttons, a gap and the 156 px box), the icon-only
  /// mute button. There is no volume popover to fall back to.
  final Widget? trailingCompact;

  /// [trailing] only (not [quiet]), for the narrow desktop Mini Player column:
  /// 4 px between the buttons and 8 before the volume, which needs only 120
  /// (not 164); without even that the buttons take the slot grid across the
  /// full width, never bunched at the start, with the volume under them.
  final bool denseTrailing;
  final bool showLyrics;
  final VoidCallback onQueue;

  /// Not called for a remote song: the row explains instead.
  final VoidCallback onLike;
  final VoidCallback? onLyrics;

  /// Gets the Settings button's own context, so the popover can anchor to it.
  final ValueSetter<BuildContext> onSettings;
  final bool onSlotGrid;
  final bool includeCast;

  /// While casting, the device name sits under the cast icon (Cover First).
  final bool castCaption;

  /// Just the Music: no Like (it sits beside the title), glyphs centred with a
  /// fixed gap, never on the slot grid.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final captionStyle = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: colorScheme.primary);

    final vm = this.vm;
    final castButton = vm.showCastButton && includeCast
        ? CastButton(
            builder:
                (
                  context, {
                  required tooltip,
                  required icon,
                  required onPressed,
                }) => _NowPlayingActionButton(
                  icon: icon,
                  label: tooltip,
                  onTap: onPressed,
                ),
          )
        : null;

    if (quiet && vm.isRadio) {
      // Radio has no Settings sheet to hold the Equalizer, so it sits here,
      // only while it would show (same two reads as EqualizerQuickButton).
      return Consumer(
        builder: (context, ref, _) {
          final eq =
              ref.watch(eqCapabilitiesProvider).supported &&
              !ref.watch(castFeatureUnavailableProvider(CastFeature.eq));
          const eqButton = EqualizerQuickButton(
            key: ValueKey<String>('nowPlayingEqualizerButton'),
          );
          // Phone: cast and EQ on slots 4 and 5 of the shared grid.
          if (phoneGrid) {
            return _phoneGrid(<Widget?>[
              null,
              null,
              null,
              castButton,
              if (eq) eqButton,
            ], captionStyle);
          }
          return _quietRow(context, <Widget>[
            if (eq) eqButton,
            ?castButton,
          ], captionStyle);
        },
      );
    }

    final actionButtons = <Widget>[
      _NowPlayingActionButton(
        icon: QueueShuffleBadge(
          child: Icon(
            Icons.queue_music_outlined,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        buttonKey: const ValueKey('nowPlayingQueueAction'),
        label: vm.shuffleOn
            ? l10n.queueShuffleOnStatus(l10n.nowPlayingQueue)
            : l10n.nowPlayingQueue,
        onTap: onQueue,
      ),
      if (!quiet || phoneGrid) NowPlayingLikeButton(vm: vm, onLike: onLike),
      _NowPlayingActionButton(
        icon: Icon(
          showLyrics ? Icons.lyrics : Icons.lyrics_outlined,
          color: showLyrics
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
        buttonKey: const ValueKey('nowPlayingLyricsAction'),
        label: l10n.nowPlayingLyrics,
        onTap: vm.songId == null ? null : onLyrics,
      ),
      ?castButton,
      Builder(
        builder: (buttonContext) => _NowPlayingActionButton(
          icon: Icon(
            Icons.settings_outlined,
            color: colorScheme.onSurfaceVariant,
          ),
          buttonKey: const ValueKey('nowPlayingSettingsAction'),
          label: l10n.settingsTitle,
          onTap: () => onSettings(buttonContext),
        ),
      ),
    ];
    if (phoneGrid) {
      // Slot 4 stays an empty slot when casting is off, so the grid holds.
      final castSlot = actionButtons.indexWhere((b) => b is CastButton);
      return _phoneGrid(<Widget?>[
        actionButtons[0],
        actionButtons[1],
        actionButtons[2],
        castSlot < 0 ? null : actionButtons[castSlot],
        actionButtons.last,
      ], captionStyle);
    }
    if (quiet) return _quietRow(context, actionButtons, captionStyle);

    // The device name goes under the cast button wherever it sits (slot 4 in
    // Classic and Cover First).
    final castAt = actionButtons.indexWhere((b) => b is CastButton);
    final trailing = this.trailing;
    // 4 buttons on slots 0/2/4/6; 5 on 0/2/3/4/6 (spacing-spec 2).
    Widget slotGridRow() {
      const slots = nowPlayingSlotWidths;
      final onSlot = actionButtons.length > 4
          ? const <int>[0, 2, 3, 4, 6]
          : const <int>[0, 2, 4, 6];
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          for (var s = 0; s < slots.length; s++)
            SizedBox(
              width: slots[s],
              child: onSlot.contains(s)
                  ? _slotButton(
                      actionButtons[onSlot.indexOf(s)],
                      caption: onSlot.indexOf(s) == castAt && castCaption
                          ? vm.castDeviceName
                          : null,
                      captionStyle: captionStyle,
                    )
                  : null,
            ),
        ],
      );
    }

    if (trailing != null) {
      final gap = denseTrailing ? 4.0 : 12.0;
      final beforeTrailing = denseTrailing ? 8.0 : 16.0;
      final actionsW =
          actionButtons.length * 48.0 + (actionButtons.length - 1) * gap;
      final actions = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: gap,
        children: <Widget>[
          for (var i = 0; i < actionButtons.length; i++)
            if (i == castAt && castCaption && vm.castDeviceName != null)
              _slotButton(
                actionButtons[i],
                caption: vm.castDeviceName,
                captionStyle: captionStyle,
              )
            else
              actionButtons[i],
        ],
      );
      return LayoutBuilder(
        builder: (context, box) =>
            box.maxWidth >=
                actionsW + beforeTrailing + (denseTrailing ? 120 : 164)
            ? Row(
                children: <Widget>[
                  actions,
                  SizedBox(width: beforeTrailing),
                  Expanded(child: trailing),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (denseTrailing)
                    slotGridRow()
                  else
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: actions,
                    ),
                  const SizedBox(height: 4),
                  trailing,
                ],
              ),
      );
    }

    if (onSlotGrid) return slotGridRow();
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: <Widget>[
        for (var i = 0; i < actionButtons.length; i++)
          if (i == castAt && castCaption && vm.castDeviceName != null)
            _slotButton(
              actionButtons[i],
              caption: vm.castDeviceName,
              captionStyle: captionStyle,
            )
          else
            actionButtons[i],
      ],
    );
  }

  /// The phone grid: five equal [slots] (null is empty), the middle one on the
  /// body's axis. The device caption fits from a 64 px step (not at 320).
  Widget _phoneGrid(List<Widget?> slots, TextStyle? captionStyle) =>
      LayoutBuilder(
        builder: (context, box) => ValueListenableBuilder<double?>(
          valueListenable: phoneHalfSpan ?? _noHalfSpan,
          builder: (context, reported, _) {
            final half = reported ?? box.maxWidth / 2 - phoneOuterInset;
            // Never wider than the body (a wide unfolded pane, first frame).
            final step = math.min(half / 2, box.maxWidth / 5);
            final captions =
                castCaption && step >= 64 && vm.castDeviceName != null;
            return Center(
              heightFactor: 1,
              child: SizedBox(
                width: 5 * step,
                height: 48,
                child: Row(
                  children: <Widget>[
                    for (final b in slots)
                      SizedBox(
                        width: step,
                        child: b == null
                            ? null
                            : b is CastButton && captions
                            ? _slotButton(
                                b,
                                caption: vm.castDeviceName,
                                captionStyle: captionStyle,
                                captionWidth: step,
                                captionTop: 38,
                              )
                            : Center(child: SizedBox(width: 48, child: b)),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );

  /// The quiet row: [buttons] centred, 32 apart, the casting device name under
  /// the cast button, then the [trailing] volume in its 156 x 44 box; nothing
  /// when there are neither. Without room for the box, [trailingCompact] (or
  /// the box scaled down) takes its place.
  static const double _quietGap = 32;
  static const double _quietTrailingWidth = 156;

  Widget _quietRow(
    BuildContext context,
    List<Widget> buttons,
    TextStyle? captionStyle,
  ) {
    final trailing = this.trailing;
    if (buttons.isEmpty && trailing == null) return const SizedBox.shrink();
    Widget cluster(Widget? tail) => Center(
      heightFactor: 1,
      // Scales down rather than overflow when a button is wider than its 48
      // px slot (the Equalizer button) or the width is tight.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: _quietGap,
          children: <Widget>[
            for (final b in buttons)
              if (b is CastButton && castCaption && vm.castDeviceName != null)
                _slotButton(
                  b,
                  caption: vm.castDeviceName,
                  captionStyle: captionStyle,
                )
              else
                b,
            ?tail,
          ],
        ),
      ),
    );
    if (trailing == null) return cluster(null);
    final box = SizedBox(
      width: _quietTrailingWidth,
      height: 44,
      child: trailing,
    );
    final compact = trailingCompact;
    if (compact == null) return cluster(box);
    // The width is read here: inside the FittedBox it is unbounded.
    return LayoutBuilder(
      builder: (context, c) {
        // ponytail: 48 px per button; the radio Equalizer button is a bit wider
        // (no shared width constant), so the compact tail may switch in a few
        // px late and the FittedBox scales the row. Measure it if that shows.
        final buttonsW = buttons.length * 48.0;
        final needed =
            buttonsW + buttons.length * _quietGap + _quietTrailingWidth;
        return cluster(c.maxWidth < needed ? compact : box);
      },
    );
  }
}

/// The Like button of the action row and the Just the Music title row: the
/// heart bounces when [NowPlayingViewModel.isLiked] changes (not under reduced
/// motion), is dimmed with an explanation for a remote song, and is inert
/// without a song. [onLike] is not called for a remote song.
class NowPlayingLikeButton extends StatefulWidget {
  const new({super.key, required this.vm, required this.onLike});

  final NowPlayingViewModel vm;
  final VoidCallback onLike;

  @override
  State<NowPlayingLikeButton> createState() => _NowPlayingLikeButtonState();
}

class _NowPlayingLikeButtonState extends State<NowPlayingLikeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _likeController;
  late final Animation<double> _likeScale;

  @override
  void initState() {
    super.initState();
    _likeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _likeScale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1, end: 1.4), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.4, end: 1), weight: 60),
    ]).animate(CurvedAnimation(parent: _likeController, curve: Curves.easeOut));
  }

  @override
  void didUpdateWidget(NowPlayingLikeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.vm.isLiked != oldWidget.vm.isLiked &&
        !MotionPolicy.of(context).reduceMotion) {
      _likeController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _likeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colorScheme = Theme.of(context).colorScheme;
    final vm = widget.vm;
    final isRemote = vm.likeUnavailableRemote;
    return _NowPlayingActionButton(
      icon: MotionPolicy.of(context).reduceMotion
          ? Icon(
              vm.isLiked ? Icons.favorite : Icons.favorite_border,
              color: vm.isLiked
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            )
          : ScaleTransition(
              key: const ValueKey<String>('nowPlayingLikeFeedbackScale'),
              scale: _likeScale,
              child: Icon(
                vm.isLiked ? Icons.favorite : Icons.favorite_border,
                color: vm.isLiked
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
            ),
      buttonKey: const ValueKey('nowPlayingLikeAction'),
      label: isRemote
          ? l10n.actionLikeUnavailableRemote
          : vm.isLiked
          ? l10n.actionLiked
          : l10n.actionLike,
      isDisabled: isRemote,
      onTap: vm.songId == null
          ? null
          : isRemote
          ? () {
              showRemoteSourceActionUnavailable(context);
            }
          : widget.onLike,
    );
  }
}

/// A 48 px button centred in its slot, with an optional device caption under
/// it that does not change the row height.
Widget _slotButton(
  Widget button, {
  required String? caption,
  required TextStyle? captionStyle,
  double captionWidth = 72,
  double captionTop = 48,
}) => Center(
  heightFactor: 1,
  child: SizedBox(
    width: 48,
    child: caption == null
        ? button
        : Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              button,
              Positioned(
                top: captionTop,
                left: (48 - captionWidth) / 2,
                width: captionWidth,
                // The caption overlaps the button's lower edge: taps there
                // must still reach the button.
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.3,
                      child: Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: captionStyle,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
  ),
);

/// Stands in for a missing [NowPlayingActionRow.phoneHalfSpan].
final _noHalfSpan = ValueNotifier<double?>(null);

class _NowPlayingActionButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    this.onTap,
    this.isDisabled = false,
    this.buttonKey,
  });

  final Widget icon;
  final String label;
  final VoidCallback? onTap;
  final Key? buttonKey;

  /// When true the button renders at 42 % opacity (greyed out) but [onTap]
  /// is still called if set — allowing an error snackbar to fire on tap.
  final bool isDisabled;

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      key: buttonKey,
      tooltip: label,
      onPressed: onTap,
      icon: icon,
    );
    return Opacity(
      opacity: (onTap == null || isDisabled) ? 0.42 : 1,
      child: isDisabled ? RemoteLikeSemantics(child: button) : button,
    );
  }
}

/// The cast entry in the Now Playing top bar (top-end): the idle icon, or a
/// pill with [deviceName] while casting. Reuses [CastButton], which renders
/// nothing when casting is off and disables itself for a blocked radio
/// station.
class NowPlayingCastAction extends StatelessWidget {
  const new({super.key, this.deviceName, this.onArt = false});

  final String? deviceName;

  /// Over the Cover First art: the idle glyph is white (the casting pill keeps
  /// its own tonal colours).
  final bool onArt;

  @override
  Widget build(BuildContext context) => CastButton(
    builder: (context, {required tooltip, required icon, required onPressed}) {
      final name = deviceName;
      if (name == null) {
        return IconButton(
          key: const ValueKey('nowPlayingCastAction'),
          tooltip: tooltip,
          onPressed: onPressed,
          icon: onArt
              ? ColorFiltered(
                  colorFilter: const ColorFilter.mode(
                    Colors.white,
                    BlendMode.srcIn,
                  ),
                  child: icon,
                )
              : icon,
        );
      }
      return FilledButton.tonalIcon(
        key: const ValueKey('nowPlayingCastAction'),
        style: NavisColorStyleData.tonalStyleOf(context),
        onPressed: onPressed,
        icon: icon,
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
    },
  );
}
