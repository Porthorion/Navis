import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';

void main() {
  test('fromKey reads the stored keys and falls back to floating', () {
    expect(NavBarStyle.fromKey('floating'), NavBarStyle.floating);
    expect(NavBarStyle.fromKey('docked'), NavBarStyle.docked);
    expect(NavBarStyle.fromKey('capsule'), NavBarStyle.floating);
    expect(NavBarStyle.fromKey(''), NavBarStyle.floating);
  });

  test('geometry at a 24 dp gesture inset', () {
    final docked = navBarGeometry(NavBarStyle.docked, gestureInset: 24);
    expect(
      (docked.barHeight, docked.slotHeight, docked.floating),
      (56.0, 80.0, false),
    );
    expect((docked.side, docked.bottomClear), (0.0, 0.0));
    final dockedIcons = navBarGeometry(
      NavBarStyle.docked,
      gestureInset: 24,
      iconsOnly: true,
    );
    expect((dockedIcons.barHeight, dockedIcons.slotHeight), (48.0, 72.0));
    final floating = navBarGeometry(NavBarStyle.floating, gestureInset: 24);
    expect(
      (floating.barHeight, floating.slotHeight, floating.floating),
      (64.0, 96.0, true),
    );
    expect((floating.side, floating.bottomClear), (12.0, 8.0));
  });

  test('Floating Icon Only: 52 dp alone, 48 dp as the merged nav row', () {
    final alone = navBarGeometry(NavBarStyle.floating, iconsOnly: true);
    expect((alone.barHeight, alone.slotHeight), (52.0, 60.0));
    final merged = navBarGeometry(
      NavBarStyle.floating,
      iconsOnly: true,
      merged: true,
    );
    expect((merged.barHeight, merged.slotHeight), (48.0, 56.0));
    // Docked never merges: the flag changes nothing.
    expect(
      navBarGeometry(
        NavBarStyle.docked,
        iconsOnly: true,
        merged: true,
      ).barHeight,
      48,
    );
  });

  test('the gesture inset adds to the slot of every style', () {
    for (final style in NavBarStyle.values) {
      final none = navBarGeometry(style);
      final inset = navBarGeometry(style, gestureInset: 10);
      expect(inset.slotHeight - none.slotHeight, 10);
    }
  });

  test('Floating corners follow Floating Shape: 8 / 16 / 32', () {
    expect(navCapsuleRadius('square', 64), 8);
    expect(navCapsuleRadius('rounded', 64), 16);
    expect(navCapsuleRadius('circle', 64), 32);
  });
}
