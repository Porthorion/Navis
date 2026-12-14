// N3 E3 + E2 (e): the entrance curve and `ExpandablePlayerSheet.progressOf`.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/features/player/presentation/now_playing_entrance.dart';
import 'package:navis/src/routing/desktop_layout.dart' show kMiniPlayerHeight;

import '../../../../helpers/sheet_drag.dart';

typedef _F = ({double opacity, double dy, double scale});

_F _at(double p, NowPlayingEntranceGroup g, {bool reduce = false}) =>
    nowPlayingEntranceAt(p, g, reduceMotion: reduce);

void main() {
  test('pure table: the interval mapping uses Easing.emphasizedDecelerate', () {
    final t = Easing.emphasizedDecelerate.transform(0.5);
    final cover = _at(0.325, NowPlayingEntranceGroup.cover);
    expect(cover.opacity, closeTo(t, 1e-9));
    expect(cover.scale, closeTo(1 - 0.02 * (1 - t), 1e-9));
    expect(_at(0.25, NowPlayingEntranceGroup.cover).opacity, lessThan(1));
    expect(_at(0.25, NowPlayingEntranceGroup.cover).scale, lessThan(1));
    expect(cover.dy, 0);
    // AR1: the cover shows as soon as the mini player is gone, long before
    // the text rows start at 0.6.
    expect(
      _at(
        ExpandablePlayerSheet.edgeFade,
        NowPlayingEntranceGroup.cover,
      ).opacity,
      0,
    );
    expect(_at(0.3, NowPlayingEntranceGroup.cover).opacity, greaterThan(0.5));
    expect(_at(0.5, NowPlayingEntranceGroup.cover).opacity, 1);
    final transport = _at(0.9, NowPlayingEntranceGroup.transport);
    expect((transport.opacity, transport.dy, transport.scale), (1.0, 0.0, 1.0));
    final actions = _at(0.9, NowPlayingEntranceGroup.actions);
    expect(actions.opacity, lessThan(1));
    expect(actions.dy, greaterThan(0));
    expect(_at(0.6, NowPlayingEntranceGroup.cover).opacity, 1);
    expect(_at(0.6, NowPlayingEntranceGroup.meta).opacity, 0);
    expect(_at(0.6, NowPlayingEntranceGroup.transport).opacity, 0);
    expect(_at(0.6, NowPlayingEntranceGroup.actions).opacity, 0);
    expect(_at(0.6, NowPlayingEntranceGroup.meta).dy, 12);
    expect(_at(0.6, NowPlayingEntranceGroup.transport).dy, 16);
    expect(_at(0.6, NowPlayingEntranceGroup.cover).scale, 1);
    for (final g in NowPlayingEntranceGroup.values) {
      final f = _at(1, g);
      expect((f.opacity, f.dy, f.scale), (1.0, 0.0, 1.0), reason: '$g');
      final r = _at(0.8, g, reduce: true);
      expect((r.dy, r.scale), (0.0, 1.0), reason: '$g reduced');
      expect(r.opacity, _at(0.8, g).opacity, reason: '$g reduced opacity');
    }
  });

  testWidgets('without a sheet the wrapper is the child itself', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: NowPlayingEntrance(
          group: NowPlayingEntranceGroup.cover,
          child: SizedBox(key: Key('probe')),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(NowPlayingEntrance),
        matching: find.byWidgetPredicate(
          (w) => w is Opacity || w is Transform || w is AnimatedBuilder,
        ),
      ),
      findsNothing,
    );
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'nowPlayingEntrance.',
            ),
      ),
      findsNothing,
    );
  });

  testWidgets('in a sheet the keyed Opacity and Transform follow the function; '
      'progressOf is the sheet value (and null under miniPlayer)', (
    tester,
  ) async {
    final progress = ValueNotifier<double>(0);
    var expanded = false;
    Animation<double>? fullSide;
    Animation<double>? miniSide = const AlwaysStoppedAnimation<double>(7);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ExpandablePlayerSheet(
              isExpanded: expanded,
              onExpand: () => setState(() => expanded = true),
              onCollapse: () => setState(() => expanded = false),
              onProgressChanged: (v) => progress.value = v,
              miniPlayer: Builder(
                builder: (context) {
                  miniSide = ExpandablePlayerSheet.progressOf(context);
                  return const SizedBox(
                    key: Key('mini'),
                    height: kMiniPlayerHeight,
                  );
                },
              ),
              fullPlayer: Builder(
                builder: (context) {
                  fullSide = ExpandablePlayerSheet.progressOf(context);
                  return Column(
                    children: <Widget>[
                      for (final g in NowPlayingEntranceGroup.values)
                        NowPlayingEntrance(
                          group: g,
                          child: const SizedBox(width: 20, height: 20),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(miniSide, isNull);
    final g = await dragSheetTo(
      tester,
      find.byKey(const Key('mini')),
      () => progress.value,
      0.8,
    );
    expect(fullSide, isNotNull);
    expect(fullSide!.value, progress.value);
    for (final group in NowPlayingEntranceGroup.values) {
      final want = nowPlayingEntranceAt(
        progress.value,
        group,
        reduceMotion: false,
      );
      final key = find.byKey(
        ValueKey<String>('nowPlayingEntrance.${group.name}'),
      );
      expect(key, findsOneWidget, reason: '$group');
      expect(tester.widget<Opacity>(key).opacity, closeTo(want.opacity, 1e-9));
      final m = tester
          .widget<Transform>(
            find.descendant(of: key, matching: find.byType(Transform)).first,
          )
          .transform;
      expect(m.getTranslation().y, closeTo(want.dy, 1e-9), reason: '$group');
      expect(m.storage[0], closeTo(want.scale, 1e-9), reason: '$group');
    }
    await g.up();
    await tester.pumpAndSettle();
  });
}
