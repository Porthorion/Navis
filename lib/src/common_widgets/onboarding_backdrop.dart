import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';

/// The quiet branded page behind the wide onboarding panel, Login and the
/// first sync: a gradient from the theme's surface, the Navis mark large and
/// faint at one corner and, with [showBrand], the small mark and name at the
/// top left.
class OnboardingBackdrop extends StatelessWidget {
  const new({required this.child, this.showBrand = true, super.key});

  final Widget child;
  final bool showBrand;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[colors.surface, colors.surfaceContainerLowest],
        ),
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
          if (showBrand)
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
