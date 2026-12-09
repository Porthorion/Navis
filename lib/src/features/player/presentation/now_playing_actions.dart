import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// The Now Playing action row: Queue, Like, Lyrics, Settings and (when
/// [NowPlayingViewModel.showCastButton]) the cast button. Takes data from the
/// view model and actions as callbacks; the Queue shuffle badge and the cast
/// button read their own state. With [onSlotGrid] the four actions sit on
/// slots 1, 3, 5 and 7 of the transport row (1, 3, 4, 5, 7 with the cast button). [includeCast] false leaves the
/// cast button to the top bar ([NowPlayingCastAction]).
class NowPlayingActionRow extends StatefulWidget {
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
  });

  final NowPlayingViewModel vm;

  /// The desktop stage's volume: the actions sit at the start and this takes
  /// the rest of the row (at least 164 wide), else its own full-width row
  /// under them. [onSlotGrid] is ignored.
  final Widget? trailing;
  final bool showLyrics;
  final VoidCallback onQueue;

  /// Not called for a remote song: the row explains instead.
  final VoidCallback onLike;
  final VoidCallback? onLyrics;
  final VoidCallback onSettings;
  final bool onSlotGrid;
  final bool includeCast;

  /// While casting, the device name sits under the cast icon (Cover First).
  final bool castCaption;

  @override
  State<NowPlayingActionRow> createState() => _NowPlayingActionRowState();
}

class _NowPlayingActionRowState extends State<NowPlayingActionRow>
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
  void didUpdateWidget(NowPlayingActionRow oldWidget) {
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
    final captionStyle = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: colorScheme.primary);

    final vm = widget.vm;
    final isRemote = vm.likeUnavailableRemote;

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
        onTap: widget.onQueue,
      ),
      _NowPlayingActionButton(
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
      ),
      _NowPlayingActionButton(
        icon: Icon(
          widget.showLyrics ? Icons.lyrics : Icons.lyrics_outlined,
          color: widget.showLyrics
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
        buttonKey: const ValueKey('nowPlayingLyricsAction'),
        label: l10n.nowPlayingLyrics,
        onTap: vm.songId == null ? null : widget.onLyrics,
      ),
      _NowPlayingActionButton(
        icon: Icon(
          Icons.settings_outlined,
          color: colorScheme.onSurfaceVariant,
        ),
        buttonKey: const ValueKey('nowPlayingSettingsAction'),
        label: l10n.settingsTitle,
        onTap: widget.onSettings,
      ),
      if (vm.showCastButton && widget.includeCast)
        CastButton(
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
        ),
    ];

    final trailing = widget.trailing;
    if (trailing != null) {
      final actionsW =
          actionButtons.length * 48.0 + (actionButtons.length - 1) * 12;
      final actions = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: <Widget>[
          for (var i = 0; i < actionButtons.length; i++)
            if (i == 4 && widget.castCaption && vm.castDeviceName != null)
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
        builder: (context, box) => box.maxWidth >= actionsW + 16 + 164
            ? Row(
                children: <Widget>[
                  actions,
                  const SizedBox(width: 16),
                  Expanded(child: trailing),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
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

    if (widget.onSlotGrid) {
      // 4 buttons on slots 0/2/4/6; 5 on 0/2/3/4/6 (spacing-spec 2).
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
                      caption: onSlot.indexOf(s) == 4 && widget.castCaption
                          ? vm.castDeviceName
                          : null,
                      captionStyle: captionStyle,
                    )
                  : null,
            ),
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: <Widget>[
        for (var i = 0; i < actionButtons.length; i++)
          if (i == 4 && widget.castCaption && vm.castDeviceName != null)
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
}

/// A 48 px button centred in its slot, with an optional device caption under
/// it that does not change the row height.
Widget _slotButton(
  Widget button, {
  required String? caption,
  required TextStyle? captionStyle,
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
                top: 48,
                left: -12,
                width: 72,
                child: ExcludeSemantics(
                  child: Text(
                    caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: captionStyle,
                  ),
                ),
              ),
            ],
          ),
  ),
);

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
