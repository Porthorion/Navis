import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';

void main() {
  test('fromKey reads the stored keys and falls back to the capsule', () {
    expect(NavBarStyle.fromKey('iconOnly'), NavBarStyle.iconOnly);
    expect(NavBarStyle.fromKey('slim'), NavBarStyle.slim);
    expect(NavBarStyle.fromKey('capsule'), NavBarStyle.capsule);
    expect(NavBarStyle.fromKey('docked'), NavBarStyle.capsule);
    expect(NavBarStyle.fromKey(''), NavBarStyle.capsule);
  });

  test('geometry at a 24 dp gesture inset', () {
    final icon = navBarGeometry(NavBarStyle.iconOnly, gestureInset: 24);
    expect(
      (icon.barHeight, icon.slotHeight, icon.floating),
      (48.0, 72.0, false),
    );
    expect((icon.side, icon.bottomClear), (0.0, 0.0));
    final slim = navBarGeometry(NavBarStyle.slim, gestureInset: 24);
    expect(
      (slim.barHeight, slim.slotHeight, slim.floating),
      (64.0, 88.0, false),
    );
    final cap = navBarGeometry(NavBarStyle.capsule, gestureInset: 24);
    expect((cap.barHeight, cap.slotHeight, cap.floating), (64.0, 96.0, true));
    expect((cap.side, cap.bottomClear), (12.0, 8.0));
  });

  test('capsule Icons Only: 52 dp alone, 48 dp as the merged nav row', () {
    final alone = navBarGeometry(NavBarStyle.capsule, iconsOnly: true);
    expect((alone.barHeight, alone.slotHeight), (52.0, 60.0));
    final merged = navBarGeometry(
      NavBarStyle.capsule,
      iconsOnly: true,
      merged: true,
    );
    expect((merged.barHeight, merged.slotHeight), (48.0, 56.0));
    // The other styles ignore the label mode.
    expect(navBarGeometry(NavBarStyle.slim, iconsOnly: true).barHeight, 64);
  });

  test('the gesture inset adds to the slot of every style', () {
    for (final style in NavBarStyle.values) {
      final none = navBarGeometry(style);
      final inset = navBarGeometry(style, gestureInset: 10);
      expect(inset.slotHeight - none.slotHeight, 10);
    }
  });

  test('capsule corners follow Floating Shape: 8 / 16 / 32', () {
    expect(navCapsuleRadius('square', 64), 8);
    expect(navCapsuleRadius('rounded', 64), 16);
    expect(navCapsuleRadius('circle', 64), 32);
  });
}
