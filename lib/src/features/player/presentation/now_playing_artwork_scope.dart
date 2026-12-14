import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// Alpha of the translucent fill Now Playing panels use while the Artwork
/// background's blurred cover is shown, so the art stays visible behind them.
const double kNowPlayingArtworkPanelAlpha = 0.45;

/// Marks the subtree below a visible Artwork background layer.
///
/// Panels that normally paint an opaque surface (the split lyrics pane and
/// the right pane) read it through
/// [nowPlayingArtworkPanelFill] and switch to a translucent veil. Without a
/// scope, or under Flat (which draws no Artwork layer), panels stay opaque.
class NowPlayingArtworkLayerScope extends InheritedWidget {
  const new({
    required this.active,
    required super.child,
    this.accent,
    this.backdrop,
    super.key,
  });

  /// Whether the blurred cover is drawn behind this subtree.
  final bool active;

  /// The accent-coloured title's colour over the veiled cover (see
  /// `nowPlayingArtworkAccent`), or null to keep the theme's primary.
  final Color? accent;

  /// The opaque colour the veiled cover averages to (see
  /// `nowPlayingArtworkBackdrop`), or null while it is unknown. Text drawn
  /// straight on the Artwork layer checks its contrast against it.
  final Color? backdrop;

  static bool of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<NowPlayingArtworkLayerScope>()
            ?.active ??
        false;
  }

  /// The title accent to use here: the scope's adapted colour, else the
  /// theme's primary.
  static Color accentOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<NowPlayingArtworkLayerScope>()
            ?.accent ??
        Theme.of(context).colorScheme.primary;
  }

  /// The veiled cover's colour behind this subtree, or null.
  static Color? backdropOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<NowPlayingArtworkLayerScope>();
    return scope != null && scope.active ? scope.backdrop : null;
  }

  @override
  bool updateShouldNotify(NowPlayingArtworkLayerScope oldWidget) =>
      active != oldWidget.active ||
      accent != oldWidget.accent ||
      backdrop != oldWidget.backdrop;
}

/// The translucent fill for a Now Playing panel while the Artwork layer is
/// shown, or null when the panel should keep its opaque [fallback] surface.
Color nowPlayingArtworkPanelFill(BuildContext context, Color fallback) {
  if (!NowPlayingArtworkLayerScope.of(context)) return fallback;
  final style = NavisColorStyleData.of(context);
  if (style.flatNowPlaying) return fallback;
  return style
      .nowPlayingArtworkVeilBase(Theme.of(context).colorScheme.surface)
      .withValues(alpha: kNowPlayingArtworkPanelAlpha);
}
