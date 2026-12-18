part of 'now_playing_screen.dart';

/// The four quick toggles on top of the settings sheet where the transport has
/// no EQ, Mix, Repeat or Speed buttons (the half stop, the immersive lyrics
/// strip): Equalizer, Instant Mix, Repeat and Speed. They replace the Sound
/// section, so each tile only reuses
/// the existing providers and panels. Blocked tiles stay in place, disabled
/// with their reason: a hole in the row would read as a bug.
class _NowPlayingQuickToggles extends ConsumerWidget {
  const new({
    required this.onOpenEqualizer,
    required this.onOpenSpeedPitch,
    required this.actionRef,
  });

  /// Both open callbacks pop the sheet with the follow-up action.
  final VoidCallback onOpenEqualizer;
  final VoidCallback onOpenSpeedPitch;

  /// Outlives the sheet; performs the Repeat action.
  final WidgetRef actionRef;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(playerStateProvider.select((p) => p.isRadioMode))) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;

    final eqBlocked = ref.watch(castFeatureUnavailableProvider(CastFeature.eq));
    final eqUnsupported = !ref.watch(eqCapabilitiesProvider).supported;
    final eqOn =
        ref.watch(equalizerProvider).asData?.value.configuration.enabled ??
        false;
    final eqReason = eqBlocked
        ? l10n.castNotAvailableWhileCasting
        : eqUnsupported
        ? l10n.eqUnavailable
        : null;

    final mix = nowPlayingMixAction(
      context,
      ref,
      ref.watch(playerStateProvider.select((p) => p.currentSongId)),
      // The sheet's ref dies when it closes; the toggle awaits before reading.
      actionRef: actionRef,
    );

    final repeatMode = ref.watch(
      playerStateProvider.select((p) => p.repeatMode),
    );
    final repeat = repeatPresentation(repeatMode, l10n);

    final speedBlocked = ref.watch(
      castFeatureUnavailableProvider(CastFeature.speed),
    );
    final speed = ref.watch(
      playbackAdjustmentsProvider.select(
        (state) => state.asData?.value.values.speed,
      ),
    );
    final speedOn = speed != null && (speed - 1).abs() > 1e-10;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _QuickToggleTile(
            id: 'eq',
            label: l10n.eqTitle,
            on: eqOn && eqReason == null,
            disabledReason: eqReason,
            onTap: eqReason == null ? onOpenEqualizer : null,
            glyph: const Icon(Icons.equalizer, size: 24),
          ),
          _QuickToggleTile(
            id: 'mix',
            label: mix.label,
            on: mix.active,
            onTap: mix.onPressed,
            disabledReason: mix.unavailableReason,
            glyph: mix.loading
                ? SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.primary,
                    ),
                  )
                : Icon(
                    mix.active ? Icons.explore : Icons.explore_outlined,
                    size: 24,
                    color: mix.unavailable && !mix.active
                        ? colors.onSurfaceVariant.withValues(alpha: 0.42)
                        : null,
                  ),
          ),
          _QuickToggleTile(
            id: 'repeat',
            label: repeat.tooltip,
            on: repeat.active,
            onTap: () {
              NavisHaptics.tick(HapticCategory.playbackButtons);
              unawaited(
                actionRef
                    .read(audioHandlerProvider)
                    ?.setRepeatMode(nextRepeatMode(repeatMode)),
              );
            },
            glyph: Icon(repeat.icon, size: 24),
          ),
          _QuickToggleTile(
            id: 'speed',
            label: l10n.nowPlayingQuickSpeed,
            on: speedOn && !speedBlocked,
            disabledReason: speedBlocked
                ? l10n.castNotAvailableWhileCasting
                : null,
            onTap: speedBlocked ? null : onOpenSpeedPitch,
            glyph: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                l10n.playbackSpeedMultiplierValue(
                  formatCompactAdjustmentNumber(speed ?? 1),
                ),
                maxLines: 1,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One quick toggle: a 56 circle with a glyph over a two-line label. Disabled
/// when [onTap] is null; [disabledReason] is then the tooltip and the
/// semantics hint.
class _QuickToggleTile extends StatelessWidget {
  const new({
    required this.id,
    required this.label,
    required this.on,
    required this.glyph,
    required this.onTap,
    this.disabledReason,
  });

  final String id;
  final String label;
  final bool on;
  final Widget glyph;
  final VoidCallback? onTap;
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = on ? colors.primary : colors.onSurface;
    // An unavailable tile stays tappable (a no-op) and focusable, only dimmed,
    // with the reason as its hint.
    final enabled = onTap != null;
    final dimmed = !enabled || disabledReason != null;
    return Expanded(
      child: Semantics(
        key: ValueKey<String>('nowPlayingQuickToggle-$id'),
        container: true,
        excludeSemantics: true,
        button: true,
        toggled: on,
        enabled: enabled,
        label: label,
        hint: disabledReason,
        onTap: onTap,
        child: Tooltip(
          message: disabledReason ?? label,
          child: Opacity(
            opacity: dimmed ? 0.38 : 1,
            child: InkWell(
              onTap: onTap,
              borderRadius: NavisRadius.lgAll,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: on
                              ? colors.primary.withValues(alpha: 0.18)
                              : colors.surfaceContainerHigh,
                        ),
                        child: SizedBox.square(
                          dimension: 56,
                          child: Center(
                            child: IconTheme.merge(
                              data: IconThemeData(color: foreground),
                              child: DefaultTextStyle.merge(
                                style: TextStyle(color: foreground),
                                child: glyph,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Four labels share the row: a long one at large text scales
                    // down to its tile instead of wrapping into a tall block.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: on ? colors.primary : null),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
