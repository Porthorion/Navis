import 'package:material_color_utilities/material_color_utilities.dart'
    show Hct;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/caption_tint.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_corner_style.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_style_schemes.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/bounded_lru_map.dart';

/// Bounded per-app cache of complete themes, keyed only by theme inputs.
class NavisThemeCache {
  new({this.capacity = 8})
    : assert(capacity > 0, 'The theme cache needs at least one entry.'),
      _themes = BoundedLruMap(capacity: capacity);

  final int capacity;
  final BoundedLruMap<
    (
      Color,
      Brightness,
      bool,
      NavisColorStyle,
      bool,
      FlatAreas,
      NavisCornerStyle,
      ColorAdjustment,
    ),
    ThemeData
  >
  _themes;

  ThemeData resolve({
    required Color seed,
    required Brightness brightness,
    required bool oled,
    required NavisColorStyle style,
    required bool flat,
    FlatAreas flatAreas = const FlatAreas(),
    ColorAdjustment adjustment = ColorAdjustment.none,
    required NavisCornerStyle corners,
  }) {
    final key = (
      seed,
      brightness,
      oled,
      style,
      flat,
      flatAreas,
      corners,
      adjustment,
    );
    final known = _themes.get(key);
    if (known != null) {
      return known;
    }
    final theme = brightness == Brightness.light
        ? buildLightTheme(
            seed,
            style: style,
            adjustment: adjustment,
            flat: flat,
            flatAreas: flatAreas,
            corners: corners,
          )
        : oled
        ? buildOledTheme(
            seed,
            style: style,
            adjustment: adjustment,
            flat: flat,
            flatAreas: flatAreas,
            corners: corners,
          )
        : buildDarkTheme(
            seed,
            style: style,
            adjustment: adjustment,
            flat: flat,
            flatAreas: flatAreas,
            corners: corners,
          );
    _themes.put(key, theme);
    return theme;
  }
}

/// Default seed used when no explicit color has been saved.
const Color defaultColorSchemeSeedColor = Colors.white;

/// Resolve a nullable persisted seed value to the effective seed color.
Color resolveColorSchemeSeedColor(int? seed) {
  return seed != null ? Color(seed) : defaultColorSchemeSeedColor;
}

/// Brand/decorative accent colors that preserve the user's effective seed.
///
/// Material widgets should keep using [ColorScheme] roles. This extension is
/// for Navis-specific marks such as logos and splash/progress decoration where
/// the selected accent should be shown exactly when it remains readable.
@immutable
class NavisAccentColors extends ThemeExtension<NavisAccentColors> {
  const new({
    required this.source,
    required this.brand,
    required this.brandTrack,
  });

  factory fromScheme({
    required Color source,
    required ColorScheme colorScheme,
  }) {
    final brand = _resolveBrandColor(source, colorScheme);
    return NavisAccentColors(
      source: source,
      brand: brand,
      brandTrack: brand.withValues(alpha: 0.14),
    );
  }

  final Color source;
  final Color brand;
  final Color brandTrack;

  // Matches Flutter's Theme.of(context) lookup convention for extensions.
  // ignore: prefer_constructors_over_static_methods
  static NavisAccentColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<NavisAccentColors>() ??
        NavisAccentColors.fromScheme(
          source: theme.colorScheme.primary,
          colorScheme: theme.colorScheme,
        );
  }

  static Color _resolveBrandColor(Color source, ColorScheme colorScheme) {
    if (captionContrast(
          source,
          colorScheme.surface,
          compositeForeground: false,
        ) >=
        3.0) {
      return source;
    }
    if (captionContrast(
          colorScheme.primary,
          colorScheme.surface,
          compositeForeground: false,
        ) >=
        3.0) {
      return colorScheme.primary;
    }
    return colorScheme.onSurface;
  }

  @override
  NavisAccentColors copyWith({Color? source, Color? brand, Color? brandTrack}) {
    return NavisAccentColors(
      source: source ?? this.source,
      brand: brand ?? this.brand,
      brandTrack: brandTrack ?? this.brandTrack,
    );
  }

  @override
  NavisAccentColors lerp(ThemeExtension<NavisAccentColors>? other, double t) {
    if (other is! NavisAccentColors) {
      return this;
    }
    return NavisAccentColors(
      source: Color.lerp(source, other.source, t) ?? source,
      brand: Color.lerp(brand, other.brand, t) ?? brand,
      brandTrack: Color.lerp(brandTrack, other.brandTrack, t) ?? brandTrack,
    );
  }
}

/// Resolve a persisted theme mode string to a Flutter [ThemeMode].
///
/// 'oled' maps to [ThemeMode.dark] since OLED is a dark variant — the
/// actual OLED-specific [ThemeData] is selected at the call site.
ThemeMode resolveThemeMode(String mode) {
  return switch (mode) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    'oled' => ThemeMode.dark,
    'system' => ThemeMode.system,
    _ => ThemeMode.dark,
  };
}

/// The one system-bar style: transparent bars so the app draws behind them.
///
/// [SystemUiOverlayStyle.light] alone paints the Android navigation bar solid
/// black, and Android adds a contrast scrim behind 3-button navigation unless
/// [SystemUiOverlayStyle.systemNavigationBarContrastEnforced] is false. The
/// light icons suit the dark artwork headers that use this as an AppBar style.
const SystemUiOverlayStyle kNavisOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

/// App-wide system-bar style: [kNavisOverlayStyle]'s transparent bars with
/// icons that follow the theme (dark icons in light themes), since the bars sit
/// over the page surface or the Now Playing backdrop. Pages with their own app
/// bar override the status half at the top.
SystemUiOverlayStyle navisSystemBarStyle(Brightness brightness) {
  final light = brightness == Brightness.light;
  final icons = light ? Brightness.dark : Brightness.light;
  return SystemUiOverlayStyle(
    statusBarColor: kNavisOverlayStyle.statusBarColor,
    statusBarIconBrightness: icons,
    statusBarBrightness: brightness,
    systemNavigationBarColor: kNavisOverlayStyle.systemNavigationBarColor,
    systemNavigationBarDividerColor:
        kNavisOverlayStyle.systemNavigationBarDividerColor,
    systemNavigationBarContrastEnforced: false,
    systemNavigationBarIconBrightness: icons,
  );
}

/// Build the light [ThemeData] from a seed color.
ThemeData buildLightTheme(
  Color seedColor, {
  NavisColorStyle style = NavisColorStyle.neutral,
  bool flat = false,
  FlatAreas flatAreas = const FlatAreas(),
  ColorAdjustment adjustment = ColorAdjustment.none,
  NavisCornerStyle corners = NavisCornerStyle.rounded,
}) {
  final colorScheme = buildStyledColorScheme(
    seed: seedColor,
    brightness: Brightness.light,
    style: style,
    adjustment: adjustment,
  );
  return _buildNavisTheme(
    colorScheme,
    seedColor,
    style: style,
    adjustment: adjustment,
    flat: flat,
    flatAreas: flatAreas,
    corners: corners,
  );
}

/// Build the standard dark [ThemeData] from a seed color.
ThemeData buildDarkTheme(
  Color seedColor, {
  NavisColorStyle style = NavisColorStyle.neutral,
  bool flat = false,
  FlatAreas flatAreas = const FlatAreas(),
  ColorAdjustment adjustment = ColorAdjustment.none,
  NavisCornerStyle corners = NavisCornerStyle.rounded,
}) {
  final colorScheme = buildStyledColorScheme(
    seed: seedColor,
    brightness: Brightness.dark,
    style: style,
    adjustment: adjustment,
  );
  return _buildNavisTheme(
    colorScheme,
    seedColor,
    style: style,
    adjustment: adjustment,
    flat: flat,
    flatAreas: flatAreas,
    corners: corners,
  );
}

/// Build an OLED (pure black) [ThemeData] from a seed color.
///
/// Uses true `#000000` backgrounds and surfaces for maximum battery savings
/// on AMOLED screens, in every colour style.
ThemeData buildOledTheme(
  Color seedColor, {
  NavisColorStyle style = NavisColorStyle.neutral,
  bool flat = false,
  FlatAreas flatAreas = const FlatAreas(),
  ColorAdjustment adjustment = ColorAdjustment.none,
  NavisCornerStyle corners = NavisCornerStyle.rounded,
}) {
  final colorScheme = buildStyledColorScheme(
    seed: seedColor,
    brightness: Brightness.dark,
    oled: true,
    style: style,
    adjustment: adjustment,
  );
  return _buildNavisTheme(
    colorScheme,
    seedColor,
    oled: true,
    style: style,
    adjustment: adjustment,
    flat: flat,
    flatAreas: flatAreas,
    corners: corners,
  );
}

/// Bundled UI typeface (see `assets/fonts/`).
const String navisFontFamily = 'Inter';

const List<FontFeature> _tabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

/// Weight and tracking adjustments applied on top of the Material 3 type
/// scale.
///
/// Sizes and line heights stay at the Material values so layouts and
/// mixed-script lines keep their metrics. Material's positive tracking was
/// tuned for Roboto and reads loose in Inter, so it is tightened here. Large
/// sizes use negative tracking and heavier weights for display headings.
/// Small styles, which carry durations and counts, use tabular figures so
/// numbers do not jitter as they change.
const TextTheme _navisTextTheme = TextTheme(
  displayLarge: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -1.2),
  displayMedium: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.9),
  displaySmall: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.6),
  headlineLarge: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.5),
  headlineMedium: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.4),
  headlineSmall: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.3),
  titleLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.2),
  titleMedium: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0),
  titleSmall: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0),
  bodyLarge: TextStyle(letterSpacing: 0),
  bodyMedium: TextStyle(letterSpacing: 0),
  bodySmall: TextStyle(letterSpacing: 0.1, fontFeatures: _tabularFigures),
  labelLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.1),
  labelMedium: TextStyle(
    fontWeight: FontWeight.w500,
    letterSpacing: 0.2,
    fontFeatures: _tabularFigures,
  ),
  labelSmall: TextStyle(
    fontWeight: FontWeight.w500,
    letterSpacing: 0.3,
    fontFeatures: _tabularFigures,
  ),
);

/// Shared theme construction for every scheme.
///
/// The public builders only choose a [ColorScheme]; typography, component
/// themes and extensions are defined once here so light, dark and OLED
/// cannot drift apart.
ThemeData _buildNavisTheme(
  ColorScheme colorScheme,
  Color seedColor, {
  bool oled = false,
  NavisColorStyle style = NavisColorStyle.neutral,
  bool flat = false,
  FlatAreas flatAreas = const FlatAreas(),
  ColorAdjustment adjustment = ColorAdjustment.none,
  NavisCornerStyle corners = NavisCornerStyle.rounded,
}) {
  final shape = NavisShapeData.forStyle(corners);
  final roundedCorners = corners == NavisCornerStyle.rounded;
  final styleData = NavisColorStyleData(
    style: style,
    adjustment: adjustment,
    controls: adjustment.controls,
    dark: colorScheme.brightness == Brightness.dark,
    flat: flat,
    flatAreas: flatAreas,
    oled: oled,
    accentHue: Hct.fromInt(colorScheme.primary.toARGB32()).hue,
  );
  final whiteControls = adjustment.controls == NavisControlColor.white;
  final controlFill = styleData.playButtonFill(colorScheme);
  final controlInk = styleData.onPlayButtonFill(colorScheme);
  final selectionFill = styleData.selectionFill(colorScheme);
  final selectionInk = styleData.onSelectionFill(colorScheme);
  // Outlines on secondary controls use the softer variant role so they
  // separate controls without competing with filled primary actions.
  final softOutline = BorderSide(color: colorScheme.outlineVariant);
  final controlShape = WidgetStatePropertyAll<OutlinedBorder>(
    shape.controlShape,
  );
  // Plain icon buttons stay circular in Pill (Material's default is a
  // stadium, which is a circle on a square button) and take the control
  // corner otherwise. Every style sets explicit shapes so a Corner Style
  // switch interpolates between real shapes instead of null.
  final iconShape = WidgetStatePropertyAll<OutlinedBorder>(
    roundedCorners ? const StadiumBorder() : shape.controlShape,
  );
  final disabledOutline = BorderSide(
    color: colorScheme.onSurface.withValues(alpha: 0.12),
  );
  // Flat removes drop shadows at the theme level: Material surfaces resolve
  // their shadow from `ColorScheme.shadow` (and the legacy
  // `ThemeData.shadowColor`), so making both transparent flattens cards,
  // buttons, FABs, menus, dialogs, sheets and app bars at once. Elevation
  // values stay, so surface-tint behaviour is unchanged.
  final effectiveScheme = styleData.flatSurfaces
      ? colorScheme.copyWith(shadow: Colors.transparent)
      : colorScheme;
  return ThemeData(
    useMaterial3: true,
    brightness: colorScheme.brightness,
    colorScheme: effectiveScheme,
    shadowColor: styleData.flatSurfaces ? Colors.transparent : null,
    fontFamily: navisFontFamily,
    textTheme: _navisTextTheme,
    // Tooltips are explanatory: their long-press vibration would bypass
    // Settings -> Haptics, so it is off app-wide.
    tooltipTheme: const TooltipThemeData(enableFeedback: false),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        shape: controlShape,
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledOutline
              : softOutline,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: shape.controlShape,
      backgroundColor: colorScheme.surfaceContainerHighest,
      selectedColor: selectionFill,
      secondarySelectedColor: selectionFill,
      disabledColor: colorScheme.onSurface.withValues(alpha: 0.12),
      checkmarkColor: selectionInk,
      // The chip resolves only the colour of a plain style: a
      // WidgetStateTextStyle leaves the colour null (painted white) and drops
      // the size and weight.
      labelStyle: Typography.englishLike2021.labelLarge!
          .merge(_navisTextTheme.labelLarge)
          .copyWith(
            fontFamily: navisFontFamily,
            color: WidgetStateColor.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return colorScheme.onSurface.withValues(alpha: 0.38);
              }
              return states.contains(WidgetState.selected)
                  ? selectionInk
                  : colorScheme.onSurface;
            }),
          ),
      // Borderless fills; only disabled keeps a hairline so it still reads
      // as unavailable next to the (equally flat) enabled chips.
      side: WidgetStateBorderSide.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? disabledOutline
            : BorderSide.none,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: shape.mdShape,
    ),
    popupMenuTheme: PopupMenuThemeData(shape: shape.mdShape),
    inputDecorationTheme: InputDecorationTheme(
      // Filled and borderless at rest (High would vanish on OLED). Focus and
      // error keep a visible side so keyboard users and validation still
      // read. enabledBorder stays unthemed so the base border applies.
      filled: true,
      fillColor: colorScheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: shape.mdAll,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: shape.mdAll,
        borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: shape.mdAll,
        borderSide: BorderSide(color: colorScheme.error, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: shape.mdAll,
        borderSide: BorderSide(color: colorScheme.error, width: 1.5),
      ),
    ),
    scaffoldBackgroundColor: oled ? Colors.black : null,
    cardColor: oled ? colorScheme.surfaceContainerLow : null,
    // Pill encodes the shapes Material's M3 defaults render (28 px dialog,
    // stadium buttons) so the default look does not move.
    dialogTheme: DialogThemeData(
      backgroundColor: oled ? colorScheme.surfaceContainer : null,
      shadowColor: oled && styleData.flatSurfaces ? Colors.transparent : null,
      shape: roundedCorners
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(28))
          : shape.xlShape,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: whiteControls ? controlFill : null,
        foregroundColor: whiteControls ? controlInk : null,
        shape: shape.controlShape,
      ),
    ),
    sliderTheme: whiteControls
        ? SliderThemeData(
            activeTrackColor: Colors.white,
            thumbColor: Colors.white,
            inactiveTrackColor: colorScheme.surfaceContainerHighest,
            overlayColor: controlInk.withValues(alpha: 0.12),
            thumbShape: _AccentRingThumb(
              controlInk,
              flat: styleData.flatSurfaces,
            ),
          )
        : null,
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return null;
        if (!states.contains(WidgetState.selected)) {
          return whiteControls ? Colors.white : null;
        }
        // The knob must stand off the accent track. White is below 3:1 on a
        // pale accent, and Material's touched thumb (primaryContainer) can be
        // the accent itself.
        return whiteControls && colorScheme.primary.computeLuminance() <= 0.3
            ? Colors.white
            : colorScheme.onPrimary;
      }),
      trackColor: whiteControls
          ? WidgetStateProperty.resolveWith(
              (states) =>
                  states.contains(WidgetState.disabled) ||
                      !states.contains(WidgetState.selected)
                  ? null
                  : colorScheme.primary,
            )
          : null,
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(shape: controlShape),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(shape: controlShape),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: controlShape,
        side: const WidgetStatePropertyAll(BorderSide.none),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.12);
          }
          return states.contains(WidgetState.selected)
              ? selectionFill
              : colorScheme.surfaceContainerHighest;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.38);
          }
          return states.contains(WidgetState.selected)
              ? selectionInk
              : colorScheme.onSurface;
        }),
      ),
    ),
    // Play, shuffle, transport and mini-player buttons pass
    // `NavisShapeData.circularIconButtonStyle`.
    iconButtonTheme: IconButtonThemeData(style: ButtonStyle(shape: iconShape)),
    // MenuAnchor menus: Rounded encodes the 4 px shape Material's M3 menu
    // renders today (so it does not move); Soft and Square match popup menus.
    menuTheme: MenuThemeData(
      style: MenuStyle(
        shape: WidgetStatePropertyAll<OutlinedBorder>(
          roundedCorners
              ? RoundedRectangleBorder(borderRadius: NavisRadius.xsAll)
              : shape.mdShape,
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      // The FAB is the solid action too: Material's default is a container.
      backgroundColor: controlFill,
      foregroundColor: controlInk,
      // Pill: a stadium is a circle on a square FAB and still fits an
      // extended one. Soft and Square keep the large corner.
      shape: roundedCorners ? const StadiumBorder() : shape.lgShape,
    ),
    navigationRailTheme: NavigationRailThemeData(
      indicatorShape: shape.controlShape,
    ),
    appBarTheme: oled
        ? const AppBarTheme(
            backgroundColor: Colors.black,
            surfaceTintColor: Colors.transparent,
          )
        : null,
    bottomNavigationBarTheme: oled
        ? const BottomNavigationBarThemeData(backgroundColor: Colors.black)
        : null,
    navigationBarTheme: NavigationBarThemeData(
      // No pill: the selected destination reads by its primary icon and label.
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => _navisTextTheme.labelMedium!.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : null,
          color: states.contains(WidgetState.selected)
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
      ),
      backgroundColor: oled ? Colors.black : null,
      surfaceTintColor: oled ? Colors.transparent : null,
      indicatorShape: shape.controlShape,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: oled ? colorScheme.surfaceContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: roundedCorners
            ? const BorderRadius.vertical(top: Radius.circular(28))
            : shape.sheetTop,
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[
      NavisTokens.forScheme(colorScheme, oled: oled, style: styleData),
      shape,
      NavisAccentColors.fromScheme(
        // Styled schemes reshape the seed, so the brand mark follows the
        // styled accent rather than the raw seed.
        source: style == NavisColorStyle.neutral
            ? seedColor
            : colorScheme.primary,
        colorScheme: colorScheme,
      ),
      styleData,
    ],
  );
}

/// A white slider thumb with an inset 2 dp accent ring.
class _AccentRingThumb extends RoundSliderThumbShape {
  const new(this.ring, {bool flat = false})
    : super.new(
        enabledThumbRadius: 10,
        elevation: flat ? 0 : 1,
        pressedElevation: flat ? 0 : 6,
      );
  final Color ring;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    super.paint(
      context,
      center,
      activationAnimation: activationAnimation,
      enableAnimation: enableAnimation,
      isDiscrete: isDiscrete,
      labelPainter: labelPainter,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      textDirection: textDirection,
      value: value,
      textScaleFactor: textScaleFactor,
      sizeWithOverflow: sizeWithOverflow,
    );
    context.canvas.drawCircle(
      center,
      9,
      Paint()
        ..color = ring.withValues(alpha: enableAnimation.value)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }
}

/// Preset seed colors for the color scheme picker, ordered as a readable
/// gradient from warm through cool, vivid, and neutral accents.
const List<NamedColor> presetColors = <NamedColor>[
  NamedColor('Deep Orange', Colors.deepOrange),
  NamedColor('Orange', Colors.orange),
  NamedColor('Amber', Colors.amber),
  NamedColor('Yellow', Colors.yellow),
  NamedColor('Lime', Colors.lime),
  NamedColor('Green', Colors.green),
  NamedColor('Light Green', Colors.lightGreen),
  NamedColor('Teal', Colors.teal),
  NamedColor('Cyan', Colors.cyan),
  NamedColor('Light Blue', Colors.lightBlue),
  NamedColor('Blue', Colors.blue),
  NamedColor('Indigo', Colors.indigo),
  NamedColor('Deep Purple', Colors.deepPurple),
  NamedColor('Purple', Colors.purple),
  NamedColor('Pink', Colors.pink),
  NamedColor('Red', Colors.red),
  NamedColor('Brown', Colors.brown),
  NamedColor('Blue Grey', Colors.blueGrey),
  NamedColor('Grey', Colors.grey),
];

/// A named color for the scheme picker UI.
class NamedColor {
  const new(this.name, this.color);
  final String name;
  final Color color;
}
