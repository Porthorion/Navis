import 'package:flutter/foundation.dart' show TargetPlatform;

/// Where the phone bottom navigation sits. The stored key is one of
/// `AppSettingsModel.navBarStyles`; what the tabs show (Icon Only, Labels,
/// Classic) is the separate `floatingNavLabels` mode.
enum NavBarStyle {
  /// A full-width bar on the bottom edge.
  docked,

  /// A detached rounded bar floating over the page.
  floating;

  /// The style stored under [key]; an unknown key reads as [floating].
  static NavBarStyle fromKey(String key) => values.asNameMap()[key] ?? floating;
}

/// Pure layout numbers of a [NavBarStyle]: the bar the destinations sit in,
/// the margins around it and the `slotHeight` the whole bottom slot takes
/// (what the page and the mini player stack above).
typedef NavBarGeometry = ({
  double barHeight,
  double side,
  double bottomClear,
  bool floating,
  double slotHeight,
});

/// The geometry of [style]. [gestureInset] is the system bottom inset the slot
/// also covers (the home indicator or gesture area). [iconsOnly] is the Icon
/// Only label mode: Docked 48 dp, Floating 52 dp alone and 48 dp as the nav row
/// of the merged object ([merged]) so the tabs keep 48 dp touch targets. Labels
/// and Classic share the height: Docked 56 dp, Floating 64 dp.
NavBarGeometry navBarGeometry(
  NavBarStyle style, {
  double gestureInset = 0,
  bool iconsOnly = false,
  bool merged = false,
}) {
  final (bar, side, clear) = switch (style) {
    NavBarStyle.docked => (iconsOnly ? 48.0 : 56.0, 0.0, 0.0),
    NavBarStyle.floating => (
      iconsOnly ? (merged ? 48.0 : 52.0) : 64.0,
      12.0,
      8.0,
    ),
  };
  return (
    barHeight: bar,
    side: side,
    bottomClear: clear,
    floating: style == NavBarStyle.floating,
    slotHeight: bar + clear + gestureInset,
  );
}

/// Corner radius of the floating bar for Floating Shape [shape] (`square`,
/// `rounded` or `circle`): 8, 16, or half the [height].
double navCapsuleRadius(String shape, double height) => switch (shape) {
  'square' => 8,
  'circle' => height / 2,
  _ => 16,
};

// ponytail: 32 dp threshold between measured modes (24 vs 40-48); an OEM with a
// >= 32 dp gesture inset or a < 32 dp 3-button bar would need a platform
// channel reading Settings.Secure navigation_mode.
/// Height of the page-colour band the Floating bar needs behind Android's
/// 3-button bar (#1406), else 0. The system bar is transparent, so without it
/// the page scrolls visibly behind back/home/recents.
///
/// Measured on Android 15 and 17 (logical px): the bottom navigation-bar inset
/// is 40 to 48 dp in 3-button mode and 24 dp for the 2-button pill and the
/// gesture handle. `systemGestureInsets.bottom` includes the mandatory system
/// gestures (48 in 3-button and 2-button, 32 in gesture mode), so it cannot
/// tell the modes apart and is not used. A tall bottom inset alone decides.
/// Only phone layouts ask (tablets and rails have no Floating bar).
double threeButtonBandHeight({
  required TargetPlatform platform,
  required double viewPaddingBottom,
}) => platform == TargetPlatform.android && viewPaddingBottom >= 32
    ? viewPaddingBottom
    : 0;
