import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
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
    this.docked = false,
    super.key,
  });

  /// Gap to the screen edges and to the nav bar, as the mini card's.
  final double side;
  final double bottom;
  final double radius;

  /// Height of the empty band the mini card shows through; 0 = field only
  /// (keyboard up, nothing playing, not a merged route).
  final double miniHeight;

  /// The Docked styles: the page block is one flat full-width row on the
  /// strip's fill ([DockFieldCard] reads this); the divider replaces the band.
  final bool docked;

  static DockFrame? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DockFrame>();

  @override
  bool updateShouldNotify(DockFrame old) =>
      side != old.side ||
      bottom != old.bottom ||
      radius != old.radius ||
      miniHeight != old.miniHeight ||
      docked != old.docked;
}

/// The halo of the dock card (SM2): how far the page colour spreads past the
/// card edge and how softly it fades. The one knob. The board's CSS
/// `0 0 14px 6px` has a blur sigma of 7; Flutter turns a blur radius into
/// `0.58 * radius + 0.5`, so 11 gives the same sigma. That reads about 80 %
/// opaque at the card edge and 0 about 20 px out.
const kDockHalo = (spread: 6.0, blur: 11.0);

/// How far the halo visibly reaches past the card edge (spread plus two
/// sigma); a list ending above the card pads its end by this so its last row
/// clears the fade.
double get kDockHaloReach =>
    kDockHalo.spread + 2 * Shadow.convertRadiusToSigma(kDockHalo.blur);

/// The page-colour shadow around the dock card: it lets rows scroll under the
/// card without a band over the page.
BoxShadow dockHaloShadow(BuildContext context) => BoxShadow(
  color: Theme.of(context).scaffoldBackgroundColor,
  spreadRadius: kDockHalo.spread,
  blurRadius: kDockHalo.blur,
);

/// A page's bottom field and, while the mini player merges into it, the band
/// the shell's transparent mini card shows through, all on one
/// [MiniDockCard]. The field sits at a fixed child index so its focus and
/// text survive the band coming and going. With [DockFrame.docked] it is one
/// flat full-width block instead (no corners, halo or band; the divider
/// replaces the band and the strip stays its own row below the page).
class DockFieldCard extends StatelessWidget {
  const new({required this.field, super.key});

  final Widget field;

  @override
  Widget build(BuildContext context) {
    final frame = DockFrame.maybeOf(context);
    final docked = frame?.docked ?? false;
    final side = docked ? 0.0 : frame?.side ?? 12;
    final bottom = frame?.bottom ?? 8;
    final miniHeight = frame?.miniHeight ?? 0;
    final radius = frame?.radius ?? miniDockCardRadius('rounded', 48);
    final reduceMotion = MotionPolicy.of(context).reduceMotion;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 0, side, bottom),
      // Under the card's own shadow, so the list above it fades into the page.
      // Docked: a flat block, no halo (the page ends above it).
      child: DecoratedBox(
        key: const ValueKey<String>('dockFieldHalo'),
        decoration: BoxDecoration(
          borderRadius: docked ? null : BorderRadius.circular(radius),
          boxShadow: docked
              ? null
              : NavisColorStyleData.of(context).shadows(
                  FlatArea.surfaces,
                  <BoxShadow>[dockHaloShadow(context)],
                ),
        ),
        child: MiniDockCard(
          key: const ValueKey<String>('dockFieldCard'),
          radius: radius,
          flat: docked,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                // Docked: the 48 px prefix box centres on the strip's cover (x 12).
                padding: EdgeInsetsDirectional.only(
                  start: docked ? 12 : 8,
                  end: 4,
                ),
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
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant
                                  .withValues(alpha: 0.5),
                            ),
                          ),
                          // Docked: the strip is its own row below the page.
                          if (!docked) SizedBox(height: miniHeight),
                        ],
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
