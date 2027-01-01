import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

/// The quiet branded page behind the wide onboarding panel, Login and the
/// first sync: a gradient from the theme's surface, the Navis mark large and
/// faint at one corner and, with [showBrand], the small mark and name at the
/// top left, only when there is room for it left of the centred panel.
class OnboardingBackdrop extends StatelessWidget {
  const new({required this.child, this.showBrand = true, super.key});

  final Widget child;
  final bool showBrand;

  /// The widest panel centred over the backdrop (560 plus its 24 margins).
  static const _panelWidth = 608.0;

  /// Mark, gap and name, with 32 either side.
  static const _brandRoom = 28 + 10 + 64 + 2 * 32.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final brand =
        showBrand &&
        (MediaQuery.sizeOf(context).width - _panelWidth) / 2 >= _brandRoom;
    final fill = NavisColorStyleData.of(context).gradient(
      FlatArea.surfaces,
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[colors.surface, colors.surfaceContainerLowest],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: fill,
        color: fill == null ? colors.surface : null,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          PositionedDirectional(
            end: -96,
            bottom: -96,
            child: ExcludeSemantics(
              child: Opacity(
                opacity: 0.05,
                child: NavisIcon(size: 480, tintColor: colors.primary),
              ),
            ),
          ),
          if (brand)
            PositionedDirectional(
              start: 32,
              top: 24,
              child: SafeArea(
                child: ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const NavisIcon(size: 28, tintWithAccent: true),
                      const SizedBox(width: 10),
                      Text(
                        AppLocalizations.of(context)!.appName,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}
