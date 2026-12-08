part of 'now_playing_screen.dart';

class _ActionRow extends ConsumerStatefulWidget {
  const new({
    this.song,
    this.songId,
    this.isLiked = false,
    this.showLyrics = false,
    this.onLyricsToggle,
    this.wideEmbeddedMode = false,
    this.onOpenQueuePanel,
    this.onOpenSettingsPanel,
    this.onOpenSettingsSheet,
  });

  final SongsTableData? song;
  final String? songId;
  final bool isLiked;
  final bool showLyrics;
  final VoidCallback? onLyricsToggle;
  final bool wideEmbeddedMode;
  final VoidCallback? onOpenQueuePanel;
  final VoidCallback? onOpenSettingsPanel;
  final VoidCallback? onOpenSettingsSheet;

  @override
  ConsumerState<_ActionRow> createState() => _ActionRowState();
}

class _ActionRowState extends ConsumerState<_ActionRow>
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
  void didUpdateWidget(_ActionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isLiked != oldWidget.isLiked &&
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

    final isRemote =
        widget.songId != null &&
        isRemoteSong(id: widget.songId!, isExternal: widget.song?.isExternal);

    final actionButtons = <Widget>[
      _NowPlayingActionButton(
        icon: QueueShuffleBadge(
          child: Icon(
            Icons.queue_music_outlined,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        label: ref.watch(queueShuffleEnabledProvider)
            ? l10n.queueShuffleOnStatus(l10n.nowPlayingQueue)
            : l10n.nowPlayingQueue,
        onTap: (widget.wideEmbeddedMode && widget.onOpenQueuePanel != null)
            ? widget.onOpenQueuePanel
            : () => NavService.showQueue(context, ref),
      ),
      _NowPlayingActionButton(
        icon: MotionPolicy.of(context).reduceMotion
            ? Icon(
                widget.isLiked ? Icons.favorite : Icons.favorite_border,
                color: widget.isLiked
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              )
            : ScaleTransition(
                key: const ValueKey<String>('nowPlayingLikeFeedbackScale'),
                scale: _likeScale,
                child: Icon(
                  widget.isLiked ? Icons.favorite : Icons.favorite_border,
                  color: widget.isLiked
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
        label: isRemote
            ? l10n.actionLikeUnavailableRemote
            : widget.isLiked
            ? l10n.actionLiked
            : l10n.actionLike,
        isDisabled: isRemote,
        onTap: widget.songId == null
            ? null
            : isRemote
            ? () {
                showRemoteSourceActionUnavailable(context);
              }
            : () {
                if (widget.isLiked) {
                  NavisHaptics.tick(HapticCategory.likesAndAlerts);
                } else {
                  NavisHaptics.confirm(HapticCategory.likesAndAlerts);
                }
                final handler = ref.read(audioHandlerProvider);
                unawaited(handler?.toggleLike());
              },
      ),
      _NowPlayingActionButton(
        icon: Icon(
          widget.showLyrics ? Icons.lyrics : Icons.lyrics_outlined,
          color: widget.showLyrics
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
        label: l10n.nowPlayingLyrics,
        onTap: widget.songId == null ? null : widget.onLyricsToggle,
      ),
      _NowPlayingActionButton(
        icon: Icon(
          Icons.settings_outlined,
          color: colorScheme.onSurfaceVariant,
        ),
        buttonKey: const ValueKey('nowPlayingSettingsAction'),
        label: l10n.settingsTitle,
        onTap: () {
          if (widget.wideEmbeddedMode && widget.onOpenSettingsPanel != null) {
            widget.onOpenSettingsPanel!.call();
            return;
          }
          widget.onOpenSettingsSheet?.call();
        },
      ),
      if (ref.watch(castingEnabledProvider))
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

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: actionButtons,
    );
  }
}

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
