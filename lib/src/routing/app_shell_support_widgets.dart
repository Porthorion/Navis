part of 'app_shell.dart';

/// Show the battery optimisation prompt.
///
/// The sheet takes its background from the ambient `bottomSheetTheme` instead
/// of an explicit `backgroundColor`: a colour read from the opener's theme is
/// frozen when the route is pushed, so a live theme switch left the sheet on
/// its old surface while its text followed the new theme.
Future<void> showBatteryOptimizationSheet(
  BuildContext context, {
  required Future<void> Function() onOpenSettings,
  Future<void> Function()? onSnooze,
}) async {
  final openedSettings = await showNavisModalSheet<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      return _BatteryOptimizationSheet(
        onOpenSettings: () {
          Navigator.of(sheetContext).pop(true);
          unawaited(onOpenSettings());
        },
      );
    },
  );
  if (openedSettings != true) await onSnooze?.call();
}

class _BatteryOptimizationSheet extends StatelessWidget {
  const new({required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 8, 20, bottomInset + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.12),
              borderRadius: NavisShapeData.of(context).lgAll,
            ),
            child: Icon(
              Icons.battery_saver_outlined,
              color: colors.primary,
              size: 28,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            l10n.batteryOptimizationPromptTitle,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.batteryOptimizationPromptBody,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: NavisShapeData.of(context).lgAll,
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.sync_outlined,
                  color: colors.onSurfaceVariant,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.batteryOptimizationPromptRecommendation,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.batteryOptimizationPromptLaterAction),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: onOpenSettings,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(l10n.batteryOptimizationPromptOpenSettingsAction),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Hides the bottom navigation bar while the player panel is up.
///
/// The scaffold paints the bar above the body, where the sheet lives, while
/// the panel grows over the bar's strip. So while the sheet is anywhere above
/// collapsed the bar is not hit-testable (the panel takes the taps), cannot
/// take focus and is out of semantics, so screen readers cannot reach it under
/// the panel.
///
/// Visually the bar follows the sheet's soft ends: over the first
/// [ExpandablePlayerSheet.edgeFade] of the travel it fades, and fades back as
/// the panel lands, instead of cutting in after the collapse. With
/// [scrollSlides] it also slides down out of sight and back.
///
/// Only paint and composite change: the bar keeps its layout size, so the page
/// behind it is not laid out again while the sheet animates.
class _BottomNavReveal extends StatelessWidget {
  const new({
    required this.progress,
    required this.enabled,
    required this.child,
    this.scrollHide,
    this.scrollSlides = true,
  });

  /// Player sheet progress, 0 collapsed to 1 expanded.
  final ValueNotifier<double> progress;

  /// False when there is no player, so the bar always stays visible.
  final bool enabled;
  final Widget child;

  /// Hide on Scroll, 0 shown to 1 hidden: slides and fades the bar like the
  /// sheet does. Null where the bar never hides on scroll.
  final Animation<double>? scrollHide;

  /// False for the merged Floating bar, which only fades here: the player
  /// sheet closes into the object it sits in, and on Hide on Scroll the
  /// capsule clips it (`ShellNavBar.collapse`), so no icon leaves either.
  final bool scrollSlides;

  @override
  Widget build(BuildContext context) {
    // The keyboard covers the bar: it is out of reach and out of sight at once.
    final keyboard = _KeyboardUp.of(context);
    final scroll = scrollHide;
    return AnimatedBuilder(
      animation: scroll == null
          ? progress
          : Listenable.merge(<Listenable>[progress, scroll]),
      // The bar keeps its own layer, so its pixels are reused every frame.
      child: RepaintBoundary(child: child),
      builder: (context, bar) {
        final sheet = enabled
            ? (progress.value / ExpandablePlayerSheet.edgeFade).clamp(0.0, 1.0)
            : 0.0;
        final scrolled = scroll?.value ?? 0.0;
        final hidden = keyboard ? 1.0 : math.max(sheet, scrolled);
        final slid = scrollSlides || keyboard ? hidden : 0.0;
        final covered =
            keyboard || (enabled && progress.value > 0) || scrolled > 0;
        return ExcludeFocus(
          excluding: covered,
          child: IgnorePointer(
            ignoring: covered,
            child: ExcludeSemantics(
              excluding: covered,
              child: Opacity(
                opacity: 1 - hidden,
                child: FractionalTranslation(
                  translation: Offset(0, slid),
                  child: bar,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Lets the body run behind the bottom navigation bar (`Scaffold.extendBody`)
/// while pages see the same insets as when the body ended above the bar.
///
/// The scaffold reports the bar's height as bottom padding. This scope lifts
/// it out of [MediaQuery] and offers it as [_BottomNavInset] instead, for the
/// page area to keep clear of the bar and for the player sheet to stop above
/// it.
class _BottomNavInsetScope extends StatelessWidget {
  const new({required this.enabled, required this.child});

  /// False when the shell has no bottom navigation bar.
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _BottomNavInset(
      inset: enabled ? MediaQuery.paddingOf(context).bottom : 0,
      child: MediaQuery.removePadding(
        context: context,
        removeBottom: enabled,
        child: child,
      ),
    );
  }
}

/// Height of the bottom navigation bar the body extends behind, or the system
/// bottom inset when the shell has no bar (the side-strip navigation).
class _BottomNavInset extends InheritedWidget {
  const new({required this.inset, required super.child});

  final double inset;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BottomNavInset>()?.inset ?? 0;

  @override
  bool updateShouldNotify(_BottomNavInset oldWidget) =>
      inset != oldWidget.inset;
}

/// Keeps [child] clear of the bottom navigation bar the body extends behind.
class _BottomNavInsetPadding extends StatelessWidget {
  const new({required this.child, this.enabled = true});

  final Widget child;

  /// False where the page runs behind the bar and reads it as padding instead.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Padding(
      padding: EdgeInsets.only(bottom: _BottomNavInset.of(context)),
      child: child,
    );
  }
}

/// The page-colour band behind Android's 3-button bar under the Floating
/// Capsule (#1406): the system bar is transparent, so this keeps the page from
/// scrolling visibly behind the buttons. It sits above the page and below the
/// bar and the player. A [Positioned] for the shell body's stack; gone
/// while the keyboard is up (the keyboard covers that edge).
class _ThreeButtonBand extends StatelessWidget {
  const new({required this.height, super.key});

  final double height;

  @override
  Widget build(BuildContext context) {
    if (_KeyboardUp.of(context)) return const SizedBox.shrink();
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: height,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
        ),
      ),
    );
  }
}

/// The Docked phone strip while Hide on Scroll tucks it: it rests on the
/// gesture inset ([extent], the home bar), so its fill grows down to the
/// screen edge as it tucks and no control sits in the gesture zone.
class _DockedTuckFill extends StatelessWidget {
  const new({required this.tuck, required this.extent, required this.child});

  final Animation<double> tuck;
  final double extent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (extent <= 0) return child;
    return AnimatedBuilder(
      animation: tuck,
      child: child,
      builder: (context, child) => Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          child!,
          ColoredBox(
            key: const ValueKey<String>('dockedTuckFill'),
            color: dockedStripFill(context),
            child: SizedBox(
              width: double.infinity,
              height: extent * tuck.value,
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether the soft keyboard is up, as seen below the shell's [Scaffold]
/// (which removes the insets from its body). It folds on the first frame the
/// inset is above 0 and unfolds only after the inset has stayed 0 for
/// [_kKeyboardUnfoldDelay]: some Android IMEs report 0 briefly when switching
/// panels.
class _KeyboardUp extends InheritedWidget {
  const new({required this.up, required super.child});

  final bool up;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_KeyboardUp>()?.up ?? false;

  @override
  bool updateShouldNotify(_KeyboardUp oldWidget) => up != oldWidget.up;
}

const Duration _kKeyboardUnfoldDelay = Duration(milliseconds: 100);

/// Hosts [_KeyboardUp]. Its own build runs per keyboard frame; [child] is the
/// same instance, so nothing below rebuilds until the flag flips.
class _KeyboardUpScope extends StatefulWidget {
  const new({required this.child});

  final Widget child;

  @override
  State<_KeyboardUpScope> createState() => _KeyboardUpScopeState();
}

class _KeyboardUpScopeState extends State<_KeyboardUpScope> {
  bool _up = false;
  Timer? _unfold;

  @override
  void dispose() {
    _unfold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (open) {
      _unfold?.cancel();
      _unfold = null;
      _up = true;
    } else if (_up && _unfold == null) {
      _unfold = Timer(_kKeyboardUnfoldDelay, () {
        _unfold = null;
        if (mounted) setState(() => _up = false);
      });
    }
    return _KeyboardUp(up: _up, child: widget.child);
  }
}

/// Hides the mini player while the keyboard is up. Always the same widgets, so
/// the strip is never remounted; [instant] (merged pages, where the page card
/// takes its place at once) skips the fade.
class _KeyboardFold extends StatelessWidget {
  const new({required this.folded, required this.instant, required this.child});

  final bool folded;
  final bool instant;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      key: const ValueKey<String>('miniKeyboardFold'),
      opacity: folded ? 0 : 1,
      // Instant only while folding. On a merged route the unfold fades in over
      // the band's 260 ms growth, only in its last quarter, so the mini never
      // paints over the field while the band is still opening.
      duration: instant
          ? (folded || MotionPolicy.of(context).reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 260))
          : MotionPolicy.of(context).tint,
      curve: instant && !folded
          ? const Interval(0.75, 1, curve: Curves.easeIn)
          : Curves.linear,
      child: IgnorePointer(
        ignoring: folded,
        child: ExcludeSemantics(
          excluding: folded,
          child: ExcludeFocus(excluding: folded, child: child),
        ),
      ),
    );
  }
}

/// Reports the floating dock slot as bottom padding so the page can run under
/// the card. The inset is the slot, not the sheet progress: nothing is laid
/// out again while the player moves. A null [slot] leaves [child] untouched.
/// With a [frame] (the bottom-nav dock) the slot is 0 while the keyboard is up
/// and the pages get the [DockFrame] of the one-dock card; a frame is built
/// even without a slot (Docked, nothing playing), so the tree never flips. A
/// null [slot] without a frame leaves [child] untouched.
class _ScrollUnderInset extends StatelessWidget {
  const new({
    required this.slot,
    required this.child,
    this.frame,
    this.radius = 0,
    this.merged = false,
    this.lift = 0,
    this.docked = false,
    this.navInset = 0,
    this.presence,
    this.presenceRow = 0,
    this.tuck,
    this.tuckRow = 0,
    this.tuckFloor = 0,
  });

  final double? slot;

  /// Merged object (#1325): [presenceRow] dp of [slot] belong to the player row,
  /// which grows with [presence] (0 away, 1 here) while it arrives or leaves.
  final ValueListenable<double>? presence;
  final double presenceRow;

  /// Hide on Scroll (0 shown, 1 tucked) and the [tuckRow] it folds away: the
  /// [lift] follows both, like the object it clears.
  final Animation<double>? tuck;
  final double tuckRow;

  /// The system bottom inset the unmerged card stops at once tucked
  /// (`_DockVeil.tuckFloor`): the page card around it follows it there.
  final double tuckFloor;

  /// The bottom bar the page runs behind (included in [slot]): the card sits
  /// above it, so the frame's bottom gap starts there.
  final double navInset;
  final Widget child;
  final MiniDockGeometry? frame;

  /// Corner radius of the mini card, for the page card under it.
  final double radius;
  final bool merged;

  /// Extra height above the nav bar the page card clears once the player row
  /// is there (row + gap): the merged object's player row, when the page card
  /// has no player band of its own. It grows with [presence] and loses the
  /// [tuckRow] the tuck folds away.
  final double lift;

  /// The Docked styles: the page's field is one flat block ([DockFrame.docked]).
  final bool docked;

  @override
  Widget build(BuildContext context) {
    final presence = this.presence;
    final tuck = this.tuck;
    if (presence == null && tuck == null) return _padded(context, slot, lift);
    // The page card holds the unmerged card, so it sinks with it.
    final sinks = presence == null && merged && !docked;
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        ?presence,
        if (lift > 0 || sinks) ?tuck,
      ]),
      builder: (context, _) {
        final h = tuck?.value ?? 0;
        if (presence == null) {
          return _padded(
            context,
            slot,
            sinks ? -math.max(0.0, navInset - tuckFloor) * h : lift,
          );
        }
        final p = presence.value;
        return _padded(
          context,
          (slot ?? 0) + presenceRow * p,
          lift > 0 ? p * (lift - tuckRow * h) : 0,
        );
      },
    );
  }

  Widget _padded(BuildContext context, double? slot, double lift) {
    if (slot == null && frame == null) return child;
    final mq = MediaQuery.of(context);
    final keyboardUp = frame != null && _KeyboardUp.of(context);
    final effective = keyboardUp ? 0.0 : slot ?? 0.0;
    var page = child;
    if (frame case final g?) {
      page = DockFrame(
        side: g.side,
        // Docked: the field rests on the strip, whatever the page runs behind.
        bottom: docked
            ? effective
            : g.bottom + navInset + (keyboardUp ? 0 : lift),
        radius: radius,
        miniHeight: merged && !keyboardUp ? g.cardHeight : 0,
        docked: docked,
        child: page,
      );
    }
    // Always the same tree with a frame (Docked, nothing playing, floating),
    // so a style flip never rebuilds the page; only a slot changes the padding.
    return MediaQuery(
      data: slot == null
          ? mq
          : mq.copyWith(
              padding: mq.padding.copyWith(bottom: effective),
              viewPadding: mq.viewPadding.copyWith(bottom: effective),
            ),
      child: page,
    );
  }
}

/// A page-colour halo around the floating card, so rows going under it do not
/// end in a hard edge. Where the page runs behind the bar ([pageUnderBar], the
/// phone's styled bars) the gap under the card stays open (#1404) and the page
/// shows through it; elsewhere the page ends at the gap, so a solid page-colour
/// strip hides the rows it would clip there. The halo hugs the card
/// ([kDockHalo]) and paints above the slot too, so it is paint only there; the
/// slot itself absorbs the taps the card's drag surface leaves
/// through in its gaps. A non-null [merged] makes it dock-aware: it fades out
/// while the one-dock card (merged) or the keyboard is there.
class _DockVeil extends StatelessWidget {
  const new({
    required this.height,
    required this.style,
    required this.gestureFloor,
    required this.wide,
    required this.radius,
    this.pageUnderBar = false,
    this.bottomOffset = 0,
    this.navRow = 0,
    this.progress,
    this.merged,
    this.presence,
    this.tuck,
    this.tuckFloor = 0,
    super.key,
  });

  /// Merged object (#1325): the player band grows with [presence] and the nav
  /// row under it folds away with [tuck] (Hide on Scroll, 0 shown to 1 tucked);
  /// [height] and [bottomOffset] then describe the whole object at rest.
  final ValueListenable<double>? presence;
  final Animation<double>? tuck;

  /// The system bottom inset: where the unmerged card's slot starts once
  /// tucked (the bar above it is gone, the system buttons are not).
  final double tuckFloor;

  /// The slot: the geometry's `slotHeight`. Only this band absorbs taps; the
  /// nav row under it stays open beside the capsule.
  final double height;

  /// The nav row the merged object adds under the card: the halo (paint only)
  /// reaches down over it.
  final double navRow;

  /// The page runs behind the bar (the phone's styled bars): the gap under the
  /// card shows it. Otherwise the veil paints a page-colour strip there. An
  /// explicit flag, not [bottomOffset], which drops to 0 mid Hide on Scroll.
  final bool pageUnderBar;

  /// Where the slot starts above the window bottom: the bottom bar the page
  /// runs behind, 0 where the page ends above the bar.
  final double bottomOffset;

  final MiniDockStyle style;
  final double gestureFloor;

  /// A tablet or rail card, sized from the pane the veil sits in.
  final bool wide;

  /// Corner radius of the card the halo follows.
  final double radius;

  /// Player sheet progress; the veil is gone once the card has faded. Null
  /// where the caller fades the veil itself (the rail).
  final ValueNotifier<double>? progress;

  final bool? merged;

  @override
  Widget build(BuildContext context) {
    final presence = this.presence;
    final tuck = this.tuck;
    if (presence == null) {
      if (tuck == null) {
        return _placed(context, height, navRow, bottomOffset, 1);
      }
      // Unmerged (#1388): the card sinks to the system inset, so the halo
      // sinks with it instead of staying behind.
      return AnimatedBuilder(
        animation: tuck,
        builder: (context, _) => _placed(
          context,
          height,
          navRow,
          // Never above the offset: the keyboard zeroes it, not the floor.
          bottomOffset - math.max(0, bottomOffset - tuckFloor) * tuck.value,
          1,
        ),
      );
    }
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[presence, ?tuck]),
      builder: (context, _) {
        final p = presence.value;
        final h = tuck?.value ?? 0;
        // The tuck folds the nav row away under the player band.
        return _placed(
          context,
          height * p,
          navRow * (1 - h),
          bottomOffset - navRow * h,
          p,
        );
      },
    );
  }

  Widget _placed(
    BuildContext context,
    double band,
    double navRow,
    double bottom,
    double arrival,
  ) {
    final veil = RepaintBoundary(
      // The same card rect as the mini player, so the pane and tablets line up.
      child: LayoutBuilder(
        builder: (context, box) {
          final g = miniDockGeometry(
            style,
            gestureFloor: gestureFloor,
            paneWidth: wide ? box.maxWidth : null,
            merged: presence != null || navRow > 0,
          );
          return Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned(
                left: g.side,
                right: g.side + rightSystemInsetFor(context),
                top: g.top,
                height: (presence != null ? band : g.cardHeight) + navRow,
                child: DecoratedBox(
                  key: const ValueKey<String>('dockHalo'),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      math.min(
                        radius,
                        ((presence != null ? band : g.cardHeight) + navRow) / 2,
                      ),
                    ),
                    boxShadow: NavisColorStyleData.of(context).shadows(
                      FlatArea.surfaces,
                      <BoxShadow>[dockHaloShadow(context)],
                    ),
                  ),
                ),
              ),
              if (!pageUnderBar)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: g.bottom,
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                  ),
                ),
            ],
          );
        },
      ),
    );
    final hidden = merged != null && (merged! || _KeyboardUp.of(context));
    return Positioned(
      left: 0,
      right: 0,
      bottom: bottom,
      height: band,
      child: ExcludeSemantics(
        // A hidden veil must not eat taps (the keyboard-up field sits here).
        child: IgnorePointer(
          ignoring: hidden,
          child: AbsorbPointer(
            child: AnimatedOpacity(
              key: const ValueKey<String>('dockVeilHide'),
              opacity: hidden ? 0 : arrival,
              duration: MotionPolicy.of(context).tint,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: 1),
                duration: MotionPolicy.of(context).tint,
                builder: (context, arrival, veil) =>
                    Opacity(opacity: arrival, child: veil),
                child: switch (progress) {
                  final progress? => ValueListenableBuilder<double>(
                    valueListenable: progress,
                    child: veil,
                    builder: (context, value, veil) => Opacity(
                      opacity:
                          1 -
                          (value / ExpandablePlayerSheet.edgeFade).clamp(
                            0.0,
                            1.0,
                          ),
                      child: veil,
                    ),
                  ),
                  _ => veil,
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The one surface of the merged nav + player object (#1325): [playerRow] over
/// [navRow] dp, corners of the mini card rule capped at half the height. The
/// strip and the bar draw on it chrome-less, so this card is the only fill,
/// shadow and OLED ring. Player Separation: `divider` is a hairline between
/// the rows, `plate` a tonal plate inset in the player row, `none` stays flat.
/// It folds with the keyboard, like the bar.
///
/// Motion: the player row grows with [presence] (0 nav only, 1 playing); Hide
/// on Scroll ([tuck], 0 shown to 1 tucked) folds the nav row away so the player
/// row rests where the bar was; with nothing playing the capsule collapses into
/// its own bottom edge.
class _MergedDockSurface extends StatelessWidget {
  const new({
    required this.playerRow,
    required this.navRow,
    required this.bottom,
    required this.side,
    required this.radius,
    required this.separation,
    required this.presence,
    required this.tuck,
    super.key,
  });

  final double playerRow;
  final double navRow;

  /// Gap under the object: the capsule's clear and the system inset.
  final double bottom;

  final double side;
  final double radius;

  /// One of `AppSettingsModel.playerSeparations`.
  final String separation;
  final ValueListenable<double> presence;
  final Animation<double> tuck;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[presence, tuck]),
      builder: (context, _) {
        final p = presence.value;
        final h = tuck.value;
        final player = playerRow * p;
        final height = player + navRow * (1 - h);
        final r = math.min(radius, height / 2);
        final both = math.min(p, 1 - h);
        return Positioned(
          left: side,
          right: side + rightSystemInsetFor(context),
          bottom: bottom,
          height: height,
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: Opacity(
                opacity: 1 - h * (1 - p),
                child: AnimatedOpacity(
                  opacity: _KeyboardUp.of(context) ? 0 : 1,
                  duration: MotionPolicy.of(context).tint,
                  child: MiniDockCard(
                    // The mini player's card while there is one.
                    shadow:
                        !(NavisColorStyleData.of(context).flatNowPlaying &&
                            p > 0),
                    radius: r,
                    child: Stack(
                      children: mergedDockSeparation(
                        cs,
                        separation: separation,
                        radius: r,
                        playerRow: player,
                        both: both,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The player row of the merged object rises from behind the nav row: it is
/// shifted down by the row's height while [presence] is 0 and clipped at its
/// own bottom edge (the nav row's top), so it appears from under the bar and
/// leaves the same way. Only the clip is switched off at rest.
class _MergedRise extends StatelessWidget {
  const new({required this.presence, required this.rise, required this.child});

  final ValueListenable<double> presence;
  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: presence,
      child: child,
      builder: (context, p, child) => ClipRect(
        clipBehavior: p >= 1 ? Clip.none : Clip.hardEdge,
        child: Transform.translate(
          offset: Offset(0, rise * (1 - p)),
          child: child,
        ),
      ),
    );
  }
}

/// The pane above the compact wide mini player strip. The strip owns the
/// screen bottom and pads its own controls by the bottom system inset, so
/// this pane consumes that inset once: `padding.bottom` and
/// `viewPadding.bottom` read 0 below it, for as long as the strip is shown
/// (not only while [reserve] is above 0, which drops to 0 as the player
/// expands over the pane).
///
/// It also takes [reserve] off the keyboard inset. The shell does not resize
/// for the keyboard, yet it lays the page out [reserve] above the screen
/// bottom, so the page's own `Scaffold` would subtract that height from its
/// body a second time.
class _ConsumedBottomInset extends StatelessWidget {
  const new({required this.reserve, required this.child});

  final double reserve;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(bottom: 0),
        viewPadding: media.viewPadding.copyWith(bottom: 0),
        viewInsets: media.viewInsets.copyWith(
          bottom: math.max(0, media.viewInsets.bottom - reserve),
        ),
      ),
      child: child,
    );
  }
}

/// Drops the left and right system padding from [MediaQuery] below it. Placed
/// under a rail-layout `SafeArea`, which consumes only its own side, or under
/// the compact wide shell's plain `Padding` by the same insets: the other
/// side's inset belongs to a neighbour, and the page or rail content must not
/// pad by it again (a `SafeArea`, or a horizontal `ListView`, which pads its
/// scroll axis by `MediaQuery.padding`). `viewPadding` stays, so
/// `bareSideInsetsOf` can still tell which side borders a system band.
class SideInsetsConsumed extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.removePadding(
    context: context,
    removeLeft: true,
    removeRight: true,
    child: child,
  );
}

/// Tracks whether a mouse pointer is over [builder]'s subtree, rebuilding only
/// that subtree. Touch never hovers.
class _PointerHover extends StatefulWidget {
  const new({required this.builder});

  final Widget Function(BuildContext context, bool hovered) builder;

  @override
  State<_PointerHover> createState() => _PointerHoverState();
}

class _PointerHoverState extends State<_PointerHover> {
  bool _hovered = false;

  void _set(bool value) {
    if (_hovered != value) setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) => _set(true),
    onExit: (_) => _set(false),
    child: widget.builder(context, _hovered),
  );
}
