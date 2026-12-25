// The Now Playing panel closes into the dock and opens out of it: nothing
// under it may change in the one frame it appears or goes.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';

import '../../helpers/dock_shell_harness.dart';

const _phone = Size(390, 844);

double _progress(WidgetTester t) => ExpandablePlayerSheet.progressOf(
  t.element(find.byType(NowPlayingScreen, skipOffstage: false)),
)!.value;

Future<Uint8List> _shot(WidgetTester t) async {
  final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
  return (await t.runAsync(() async {
    final image = await layer.toImage(
      Offset.zero & (_phone * dockRatio),
      pixelRatio: 1 / dockRatio,
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;
}

/// Points on the collapsed object: player row, nav row and between them.
Map<String, Offset> _points(WidgetTester t) {
  final card = t.getRect(
    find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
  );
  final nav = t.getRect(find.byType(NavigationBar));
  return <String, Offset>{
    'player': Offset(card.center.dx + 20, card.top + 4),
    'navrow': Offset(nav.left + 100, nav.top + 4),
    'join': Offset(200, card.bottom + 4),
  };
}

void _expectNoStep(Uint8List a, Uint8List b, Map<String, Offset> points) {
  for (final entry in points.entries) {
    final o = entry.value;
    final i = (o.dy.toInt() * _phone.width.toInt() + o.dx.toInt()) * 4;
    for (var c = 0; c < 3; c++) {
      expect(
        (a[i + c] - b[i + c]).abs(),
        lessThanOrEqualTo(2),
        reason: '${entry.key} changes in one frame as the panel goes',
      );
    }
  }
}

/// Dismisses the expanded player by [how] and checks the landing frame.
Future<void> _dismiss(
  WidgetTester t,
  ProviderContainer container,
  String how,
) async {
  final points = _points(t);
  final notifier = container.read(playerOverlayStackProvider.notifier)
    ..expand();
  await settleDock(t, 15);
  expect(_progress(t), 1);
  if (how == 'back') {
    notifier.collapse();
  } else {
    final g = await t.startGesture(const Offset(195, 90));
    var ms = 0;
    Future<void> move(double dy) async {
      ms += 16;
      await g.moveBy(Offset(0, dy), timeStamp: Duration(milliseconds: ms));
      await t.pump(const Duration(milliseconds: 16));
    }

    final fast = how == 'fast';
    for (var i = 0; i < (fast ? 8 : 44); i++) {
      await move(fast ? 30 : 11);
    }
    if (!fast) {
      for (var i = 0; i < 10; i++) {
        await move(0);
      }
    }
    await g.up(timeStamp: Duration(milliseconds: ms + 1));
  }
  await t.pump();
  Uint8List? last;
  for (var i = 0; i < 60 && _progress(t) > 0; i++) {
    // Only the tail is compared; a screenshot per frame is slow.
    if (_progress(t) < 0.15) last = await _shot(t);
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(_progress(t), 0, reason: 'landed');
  _expectNoStep(last!, await _shot(t), points);
}

void main() {
  const gesture = EdgeInsets.only(top: 24, bottom: 24);
  const buttons = EdgeInsets.only(top: 24, bottom: 48);

  for (final (nav, mini) in <(String, String)>[
    ('floating', 'floating'),
    ('floating', 'compact'),
    ('docked', 'docked'),
    ('docked', 'floating'),
    ('docked', 'compact'),
  ]) {
    for (final (how, padding) in <(String, EdgeInsets)>[
      ('back', gesture),
      ('back', buttons),
      ('slow', gesture),
      ('fast', gesture),
    ]) {
      testDockApp('$nav nav x $mini mini, $how, inset ${padding.bottom}', (
        t,
      ) async {
        final container = await pumpDockShell(
          t,
          _phone,
          padding: padding,
          navStyle: nav,
          style: mini,
        );
        await _dismiss(t, container, how);
      });
    }

    testDockApp('$nav nav x $mini mini: the first opening frame', (t) async {
      final container = await pumpDockShell(
        t,
        _phone,
        padding: gesture,
        navStyle: nav,
        style: mini,
      );
      final points = _points(t);
      final rest = await _shot(t);
      container.read(playerOverlayStackProvider.notifier).expand();
      await t.pump();
      for (var i = 0; i < 5 && _progress(t) == 0; i++) {
        await t.pump(const Duration(milliseconds: 1));
      }
      expect(_progress(t), inExclusiveRange(0, 0.05));
      _expectNoStep(rest, await _shot(t), points);
    });
  }

  for (final separation in <String>['plate', 'divider']) {
    testDockApp('merged $separation lands without a step', (t) async {
      final container = await pumpDockShell(
        t,
        _phone,
        padding: gesture,
        separation: separation,
      );
      await _dismiss(t, container, 'back');
    });
  }

  for (final theme in <String>['light', 'dark']) {
    testDockApp('$theme: the object casts one shadow as it lifts', (t) async {
      debugDisableShadows = false;
      try {
        final container = await pumpDockShell(
          t,
          _phone,
          padding: gesture,
          themeMode: theme,
        );
        final card = t.getRect(
          find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
        );
        final object = card.expandToInclude(
          t.getRect(find.byType(NavigationBar)),
        );
        final rest = await _shot(t);
        container.read(playerOverlayStackProvider.notifier).expand();
        await t.pump();
        for (var i = 0; i < 5 && _progress(t) == 0; i++) {
          await t.pump(const Duration(milliseconds: 1));
        }
        expect(_progress(t), inExclusiveRange(0, 0.05));
        final open = await _shot(t);
        final outer = object.inflate(12);
        final inner = object.inflate(1);
        var changed = 0;
        for (var y = outer.top.toInt(); y < outer.bottom.toInt(); y++) {
          for (var x = outer.left.toInt(); x < outer.right.toInt(); x++) {
            if (inner.contains(Offset(x + 0.5, y + 0.5))) continue;
            final i = (y * _phone.width.toInt() + x) * 4;
            if ((rest[i] - open[i]).abs() > 2 ||
                (rest[i + 1] - open[i + 1]).abs() > 2 ||
                (rest[i + 2] - open[i + 2]).abs() > 2) {
              changed++;
            }
          }
        }
        expect(changed, 0);
      } finally {
        debugDisableShadows = true;
      }
    });
  }

  testDockApp('a hidden bar shows no divider as the sheet lifts', (t) async {
    final container = await pumpDockShell(
      t,
      _phone,
      padding: gesture,
      separation: 'divider',
      hideOnScroll: true,
    );
    Navigator.of(t.element(find.byType(HomeScreen).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: ListView(
            children: <Widget>[
              for (var i = 0; i < 40; i++) ListTile(title: Text('row $i')),
            ],
          ),
        ),
      ),
    );
    await settleDock(t, 6);
    await t.drag(find.byType(ListView).last, const Offset(0, -300));
    await settleDock(t, 6);
    final divider = find.byKey(const ValueKey<String>('mergedDockDivider'));
    expect(divider, findsNothing);
    final g = await t.startGesture(
      t.getCenter(
        find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
      ),
    );
    await g.moveBy(const Offset(0, -40));
    await g.moveBy(const Offset(0, 20));
    await t.pump();
    expect(_progress(t), greaterThan(0));
    expect(divider, findsNothing);
    await g.up();
    await settleDock(t);
    expect(container.read(playerSheetExpandedProvider), isFalse);
  });

  testDockApp('nothing beside or below the object changes while closing', (
    t,
  ) async {
    final container = await pumpDockShell(t, _phone, padding: gesture);
    final card = t.getRect(
      find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
    );
    final nav = t.getRect(find.byType(NavigationBar));
    final around = <String, Offset>{
      'left': Offset(2, card.center.dy),
      'right': Offset(_phone.width - 3, card.center.dy),
      'below': Offset(_phone.width / 2, nav.bottom + 6),
    };
    final rest = await _shot(t);
    container.read(playerOverlayStackProvider.notifier).expand();
    await settleDock(t, 15);
    final g = await t.startGesture(const Offset(195, 90));
    await g.moveBy(const Offset(0, 40));
    await g.moveBy(const Offset(0, 500));
    await t.pump();
    // On to about 1 dp of travel: 540 dp took the sheet from 1 to p.
    final p = _progress(t);
    await g.moveBy(Offset(0, 540 * p / (1 - p) - 1));
    await t.pump();
    expect(_progress(t), inExclusiveRange(0, 0.01));
    _expectNoStep(rest, await _shot(t), around);
    await g.up();
  });

  testDockApp('a re-grab in the tail retraces the same frame', (t) async {
    final container = await pumpDockShell(t, _phone, padding: gesture);
    container.read(playerOverlayStackProvider.notifier).expand();
    await settleDock(t, 15);
    final g = await t.startGesture(const Offset(195, 90));
    Future<void> move(double dy) async {
      await g.moveBy(Offset(0, dy));
      await t.pump();
    }

    await move(40);
    await move(600);
    final p = _progress(t);
    expect(p, inExclusiveRange(0.02, 0.14));
    final first = await _shot(t);
    await move(-200);
    await move(200);
    expect(_progress(t), closeTo(p, 1e-9));
    expect(await _shot(t), first);
    await g.up();
  });
}
