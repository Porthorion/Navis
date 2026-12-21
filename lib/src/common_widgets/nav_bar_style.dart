import 'package:flutter/foundation.dart' show TargetPlatform;

/// How the phone bottom navigation looks. The stored key is one of
/// `AppSettingsModel.navBarStyles`.
enum NavBarStyle {
  /// A full-width bar of icons with a dot under the current one; labels are
  /// tooltips and semantics only.
  iconOnly,

  /// A full-width bar with a label under every icon.
  slim,

  /// A detached rounded bar floating over the page, a label under every icon.
  capsule;

  /// The style stored under [key]; an unknown key reads as [capsule].
  static NavBarStyle fromKey(String key) => values.asNameMap()[key] ?? capsule;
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
/// also covers (the home indicator or gesture area). [iconsOnly] is the
/// capsule's Icons Only label mode: 52 dp alone, 48 dp as the nav row of the
/// merged object ([merged]) so the tabs keep 48 dp touch targets.
NavBarGeometry navBarGeometry(
  NavBarStyle style, {
  double gestureInset = 0,
  bool iconsOnly = false,
  bool merged = false,
}) {
  final (bar, side, clear) = switch (style) {
    NavBarStyle.iconOnly => (48.0, 0.0, 0.0),
    NavBarStyle.slim => (64.0, 0.0, 0.0),
    NavBarStyle.capsule => (
      iconsOnly ? (merged ? 48.0 : 52.0) : 64.0,
      12.0,
      8.0,
    ),
  };
  return (
    barHeight: bar,
    side: side,
    bottomClear: clear,
    floating: style == NavBarStyle.capsule,
    slotHeight: bar + clear + gestureInset,
  );
}

/// Corner radius of the capsule for Floating Shape [shape] (`square`,
/// `rounded` or `circle`): 8, 16, or half the [height].
double navCapsuleRadius(String shape, double height) => switch (shape) {
  'square' => 8,
  'circle' => height / 2,
  _ => 16,
};

// ponytail: 32 dp threshold between measured modes (24 vs 40-48); an OEM with a
// >= 32 dp gesture inset or a < 32 dp 3-button bar would need a platform
// channel reading Settings.Secure navigation_mode.
/// Height of the page-colour band the Floating Capsule needs behind Android's
/// 3-button bar (#1406), else 0. The system bar is transparent, so without it
/// the page scrolls visibly behind back/home/recents.
///
/// Measured on Android 15 and 17 (logical px): the bottom navigation-bar inset
/// is 40 to 48 dp in 3-button mode and 24 dp for the 2-button pill and the
/// gesture handle. `systemGestureInsets.bottom` includes the mandatory system
/// gestures (48 in 3-button and 2-button, 32 in gesture mode), so it cannot
/// tell the modes apart and is not used. A tall bottom inset alone decides.
/// Only phone layouts ask (tablets and rails have no Floating Capsule).
double threeButtonBandHeight({
  required TargetPlatform platform,
  required double viewPaddingBottom,
}) => platform == TargetPlatform.android && viewPaddingBottom >= 32
    ? viewPaddingBottom
    : 0;
