import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Extra left inset that marks an option as depending on the control above it.
const double appearanceSubOptionIndent = NavisSpace.md;

/// Layout contract shared by every Appearance control, so Settings and the
/// setup step lay the same widgets out against their own left edge.
///
/// Settings uses the defaults. Setup, whose headings sit flush with its
/// panel, supplies a zero [gutter] and a larger [optionTitleStyle].
class AppearanceLayout extends InheritedWidget {
  const new({
    required super.child,
    this.gutter = NavisSpace.md,
    this.optionTitleStyle,
    super.key,
  });

  /// Horizontal inset of every shared control from the surrounding edge.
  final double gutter;

  /// Style of option labels; null keeps the Settings look (titleLarge).
  final TextStyle? optionTitleStyle;

  static AppearanceLayout? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceLayout>();

  /// The gutter in effect for [context].
  static double gutterOf(BuildContext context) =>
      maybeOf(context)?.gutter ?? NavisSpace.md;

  /// Start inset of a sub-option revealed under its parent control.
  static double subOptionInsetOf(BuildContext context) =>
      gutterOf(context) + appearanceSubOptionIndent;

  @override
  bool updateShouldNotify(AppearanceLayout oldWidget) =>
      gutter != oldWidget.gutter ||
      optionTitleStyle != oldWidget.optionTitleStyle;
}

/// Which kind of heading an [AppearanceHeading] is.
enum AppearanceHeadingLevel {
  /// A group of related options such as "Shape & Layout".
  section,

  /// The label of a single option such as "Color Style".
  option,
}

/// Space above an [AppearanceHeading] unless it overrides it.
const double kAppearanceHeadingTop = NavisSpace.lg;

/// The one heading used across Themes settings and setup, with an
/// optional [adornment] such as a "New" tag.
class AppearanceHeading extends StatelessWidget {
  const new({
    required this.title,
    this.level = AppearanceHeadingLevel.option,
    this.adornment,
    this.topPadding,
    this.bottomPadding = NavisSpace.xxs,
    super.key,
  });

  final String title;
  final AppearanceHeadingLevel level;
  final Widget? adornment;

  /// Space above; both levels default to [kAppearanceHeadingTop].
  final double? topPadding;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = AppearanceLayout.maybeOf(context);
    final isSection = level == AppearanceHeadingLevel.section;
    final board = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
      color: theme.colorScheme.onSurface,
    );
    final style = isSection ? board : layout?.optionTitleStyle ?? board;
    final gutter = AppearanceLayout.gutterOf(context);
    return Semantics(
      header: isSection,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          gutter,
          topPadding ?? kAppearanceHeadingTop,
          gutter,
          bottomPadding,
        ),
        child: Row(
          children: <Widget>[
            Flexible(child: Text(title, style: style)),
            if (adornment != null) ...<Widget>[
              const SizedBox(width: NavisSpace.xs),
              adornment!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Content padding for full-width switch rows, aligned to the layout gutter.
EdgeInsetsDirectional appearanceSwitchPadding(BuildContext context) =>
    EdgeInsetsDirectional.symmetric(
      horizontal: AppearanceLayout.gutterOf(context),
    );

/// Style of the one-line description under an Appearance heading.
TextStyle? appearanceDescriptionStyle(BuildContext context) {
  final theme = Theme.of(context);
  return theme.textTheme.bodyMedium?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );
}
