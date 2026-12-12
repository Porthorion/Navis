part of 'now_playing_screen.dart';

/// The view model every Now Playing part reads. Watches the cast and queue
/// state `map` needs, so the caller rebuilds when one of them changes.
NowPlayingViewModel _watchNowPlayingViewModel(
  WidgetRef ref, {
  required PlaybackSnapshot playback,
  required SongsTableData? song,
}) => NowPlayingViewModel.map(
  playback: playback,
  song: song,
  castingEnabled: ref.watch(castingEnabledProvider),
  castSeekUnavailable: ref.watch(
    castFeatureUnavailableProvider(CastFeature.seek),
  ),
  castDeviceName: ref.watch(castActiveDeviceNameProvider),
  shuffleOn: ref.watch(queueShuffleEnabledProvider),
);

/// Connects [NowPlayingSeekBar] to the player: mirrors the displayed position
/// (a seek in flight, else the stream, else the snapshot) and the buffer into
/// a [ValueNotifier] the part listens to.
///
/// All three sources are listened to for the whole life of the widget. A
/// `pending ?? watch(stream)` chain once skipped the stream while a seek was
/// pending, so Riverpod dropped it and the bar froze on the seek target
/// (most visibly with Repeat One, where no song change rebuilds the bar).
class _SeekBar extends ConsumerStatefulWidget {
  const new({
    required this.vm,
    this.inlineTimes = false,
    this.remaining = false,
  });

  final NowPlayingViewModel vm;

  /// The times flank the slider (the desktop lyrics strip).
  final bool inlineTimes;

  /// Shows the time left (`−2:31`) instead of the total under the slider.
  final bool remaining;

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  final _progress = ValueNotifier<NowPlayingProgress>((
    position: Duration.zero,
    buffer: const PlaybackBufferState.idle(),
  ));

  NowPlayingProgress _read() {
    final player = ref.read(playerStateProvider);
    final streamed = ref.read(playbackPositionProvider).asData?.value;
    return (
      position: player.pendingSeekPosition ?? streamed ?? player.position,
      buffer:
          ref.read(playbackBufferStateProvider).asData?.value ??
          const PlaybackBufferState.idle(),
    );
  }

  void _refresh(Object? _, Object? next) => _progress.value = _read();

  @override
  void initState() {
    super.initState();
    ref
      ..listenManual(playbackPositionProvider, _refresh, fireImmediately: true)
      ..listenManual(
        playerStateProvider.select((s) => (s.pendingSeekPosition, s.position)),
        _refresh,
        fireImmediately: true,
      )
      ..listenManual(
        playbackBufferStateProvider,
        _refresh,
        fireImmediately: true,
      );
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NowPlayingSeekBar(
    vm: widget.vm,
    inlineTimes: widget.inlineTimes,
    showRemaining: widget.remaining,
    unavailableReason: !widget.vm.canSeek && !widget.vm.isRadio
        ? AppLocalizations.of(context)!.castSeekUnsupported
        : null,
    progress: _progress,
    readHandler: () => ref.read(audioHandlerProvider),
  );
}

/// Connects [NowPlayingTransport] to the player. [onSkipPrevious] and
/// [onSkipNext] replace the plain skip (a layout that animates the artwork
/// supplies them); without them a skip is a firm haptic and the handler call.
class _TransportControls extends ConsumerWidget {
  const new({
    required this.vm,
    this.compact = false,
    this.large = false,
    this.showVolumeControl = false,
    this.quickActionsShown,
    this.onSkipPrevious,
    this.onSkipNext,
    this.spanColumn = false,
    this.quiet = false,
    this.outerHalfSpan,
  });

  final NowPlayingViewModel vm;
  final ValueNotifier<double?>? outerHalfSpan;
  final bool compact;
  final bool large;
  final bool showVolumeControl;
  final bool spanColumn;
  final bool quiet;
  final ValueNotifier<bool>? quickActionsShown;
  final VoidCallback? onSkipPrevious;
  final VoidCallback? onSkipNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) => NowPlayingTransport(
    vm: vm,
    compact: compact,
    large: large,
    showVolumeControl: showVolumeControl,
    spanColumn: spanColumn,
    quiet: quiet,
    quickActionsShown: quickActionsShown,
    outerHalfSpan: outerHalfSpan,
    onPlayPause: () => unawaited(togglePlayPause(ref, isPlaying: vm.playing)),
    onPrevious:
        onSkipPrevious ??
        () {
          NavisHaptics.firm(HapticCategory.playbackButtons);
          unawaited(ref.read(audioHandlerProvider)?.skipToPrevious());
        },
    onNext:
        onSkipNext ??
        () {
          NavisHaptics.firm(HapticCategory.playbackButtons);
          unawaited(ref.read(audioHandlerProvider)?.skipToNext());
        },
    onRepeat: () {
      NavisHaptics.tick(HapticCategory.playbackButtons);
      unawaited(
        ref
            .read(audioHandlerProvider)
            ?.setRepeatMode(nextRepeatMode(vm.repeatMode)),
      );
    },
    onStopRadio: () => unawaited(ref.read(audioHandlerProvider)?.stopRadio()),
  );
}

/// Connects [NowPlayingActionRow] to the player and the layout: the Queue and
/// Settings buttons open the wide panels when the layout has them
/// ([wideEmbeddedMode]) and the queue and settings sheets otherwise.
class _ActionRow extends ConsumerWidget {
  const new({
    required this.vm,
    this.showLyrics = false,
    this.onLyricsToggle,
    this.wideEmbeddedMode = false,
    this.onOpenQueuePanel,
    this.onOpenSettingsPanel,
    this.onOpenSettingsSheet,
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
  final bool phoneGrid;
  final ValueListenable<double?>? phoneHalfSpan;
  final bool showLyrics;
  final Widget? trailing;
  final Widget? trailingCompact;
  final bool denseTrailing;
  final VoidCallback? onLyricsToggle;
  final bool wideEmbeddedMode;
  final VoidCallback? onOpenQueuePanel;
  final VoidCallback? onOpenSettingsPanel;
  final ValueSetter<BuildContext>? onOpenSettingsSheet;
  final bool onSlotGrid;
  final bool includeCast;
  final bool castCaption;
  final bool quiet;

  @override
  Widget build(BuildContext context, WidgetRef ref) => NowPlayingActionRow(
    vm: vm,
    showLyrics: showLyrics,
    onSlotGrid: onSlotGrid,
    includeCast: includeCast,
    castCaption: castCaption,
    quiet: quiet,
    phoneGrid: phoneGrid,
    phoneHalfSpan: phoneHalfSpan,
    trailing: trailing,
    trailingCompact: trailingCompact,
    denseTrailing: denseTrailing,
    onQueue: onOpenQueuePanel ?? () => NavService.showQueue(context, ref),
    onLike: () => _toggleLike(ref, vm),
    onLyrics: onLyricsToggle,
    onSettings: (buttonContext) {
      if (wideEmbeddedMode && onOpenSettingsPanel != null) {
        onOpenSettingsPanel!.call();
        return;
      }
      onOpenSettingsSheet?.call(buttonContext);
    },
  );
}

/// Like or unlike the current song, with the haptic of the new state.
void _toggleLike(WidgetRef ref, NowPlayingViewModel vm) {
  if (vm.isLiked) {
    NavisHaptics.tick(HapticCategory.likesAndAlerts);
  } else {
    NavisHaptics.confirm(HapticCategory.likesAndAlerts);
  }
  unawaited(ref.read(audioHandlerProvider)?.toggleLike());
}

/// The Like beside the Just the Music title.
class _LikeAction extends ConsumerWidget {
  const new({required this.vm});

  final NowPlayingViewModel vm;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      NowPlayingLikeButton(vm: vm, onLike: () => _toggleLike(ref, vm));
}
