import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/eased_fade.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// Hands a page's main scroll view the floating-dock inset (S2d).
///
/// Under the Floating/Compact mini-player dock the shell keeps the page
/// running behind the card and reports the slot as `MediaQuery` bottom
/// padding (0 everywhere else, so this is a no-op there). The page adds
/// `inset` to its trailing padding; everything below sees the padding
/// removed, so nested null-padding lists and `SafeArea`s never add it twice.
class DockInsetBuilder extends StatelessWidget {
  const new({required this.builder, super.key});

  final Widget Function(BuildContext context, double inset) builder;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).bottom;
    // Always the same wrapper, so the page below keeps its state (scroll
    // offset) when the slot appears or goes, e.g. rotating a tablet between
    // the rail (no dock) and the bottom bar (card).
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: Builder(builder: (context) => builder(context, inset)),
    );
  }
}

/// Geometry of the one-dock card (S-M1), provided by the shell below its
/// scroll-under slot. Absent (standalone pages, tablet, desktop) it reads as a
/// field-only card with the floating defaults.
class DockFrame extends InheritedWidget {
  const new({
    required this.side,
    required this.bottom,
    required this.radius,
    required this.miniHeight,
    required super.child,
    super.key,
  });

  /// Gap to the screen edges and to the nav bar, as the mini card's.
  final double side;
  final double bottom;
  final double radius;

  /// Height of the empty band the mini card shows through; 0 = field only
  /// (keyboard up, nothing playing, not a merged route).
  final double miniHeight;

  static DockFrame? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DockFrame>();

  @override
  bool updateShouldNotify(DockFrame old) =>
      side != old.side ||
      bottom != old.bottom ||
      radius != old.radius ||
      miniHeight != old.miniHeight;
}

/// The gradient that fades a page into its own colour over the dock slot.
LinearGradient dockVeilGradient(BuildContext context) => easedFadeGradient(
  points: const <(double, double)>[(0, 0), (0.4, 1), (1, 1)],
  color: Theme.of(context).scaffoldBackgroundColor,
);

/// A page's bottom field and, while the mini player merges into it, the band
/// the shell's transparent mini card shows through, all on one
/// [MiniDockCard]. The field sits at a fixed child index so its focus and
/// text survive the band coming and going.
class DockFieldCard extends StatelessWidget {
  const new({required this.field, super.key});

  final Widget field;

  @override
  Widget build(BuildContext context) {
    final frame = DockFrame.maybeOf(context);
    final side = frame?.side ?? 12;
    final bottom = frame?.bottom ?? 8;
    final miniHeight = frame?.miniHeight ?? 0;
    final radius = frame?.radius ?? miniDockCardRadius('rounded', 48);
    final reduceMotion = MotionPolicy.of(context).reduceMotion;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 0, side, bottom),
      child: MiniDockCard(
        key: const ValueKey<String>('dockFieldCard'),
        radius: radius,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, end: 4),
              child: field,
            ),
            // Same timing as the mini player's own slide.
            AnimatedSize(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: miniHeight > 0
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ExcludeSemantics(
                          child: Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: Theme.of(context).colorScheme.outlineVariant
                                .withValues(alpha: 0.5),
                          ),
                        ),
                        SizedBox(height: miniHeight),
                      ],
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

/// A 32 px fade into the page colour for the bottom of a list that ends above
/// a [DockFieldCard].
class DockVeilEdge extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    height: 32,
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: DecoratedBox(
          key: const ValueKey<String>('dockFieldVeil'),
          decoration: BoxDecoration(gradient: dockVeilGradient(context)),
        ),
      ),
    ),
  );
}
