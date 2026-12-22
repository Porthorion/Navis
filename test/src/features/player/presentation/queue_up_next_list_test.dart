import 'package:audio_service/audio_service.dart';
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsNode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/player/presentation/queue_up_next_list.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Records what the list asks of the queue.
class _Queue extends QueueController {
  new(this.ids);

  final List<String> ids;
  final reorders = <(int, int)>[];
  final removed = <(int, String)>[];
  final played = <int>[];

  @override
  List<String> build() => ids;

  @override
  Future<void> reorder(int oldIndex, int newIndex) async =>
      reorders.add((oldIndex, newIndex));

  @override
  Future<QueueRemoval?> removeForUndo(int index, String songId) async {
    removed.add((index, songId));
    return null;
  }

  @override
  Future<void> playFromIndex(int index) async => played.add(index);
}

class _Snapshot extends Notifier<PlaybackSnapshot> {
  new(this.initial);

  final PlaybackSnapshot initial;

  @override
  PlaybackSnapshot build() => initial;

  // The test drives the notifier by hand; a setter would hide the call.
  // ignore: use_setters_to_change_properties
  void set(PlaybackSnapshot value) => state = value;
}

final _snapshotProvider = NotifierProvider<_Snapshot, PlaybackSnapshot>(
  () => throw UnimplementedError('overridden'),
);

PlaybackSnapshot _snap(
  List<String> ids,
  int? current, {
  AudioServiceRepeatMode repeat = AudioServiceRepeatMode.none,
  AudioServiceShuffleMode shuffle = AudioServiceShuffleMode.none,
  bool playing = true,
}) => PlaybackSnapshot(
  queueSongIds: ids,
  currentSongId: current == null ? null : ids[current],
  currentIndex: current,
  playing: playing,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: const Duration(minutes: 3),
  bufferedPosition: Duration.zero,
  shuffleMode: shuffle,
  repeatMode: repeat,
);

List<String> _ids(int n) => <String>[for (var i = 0; i < n; i++) 's$i'];

SongsTableData _song(String id) => SongsTableData(
  isProvisional: false,
  isExternal: false,
  id: id,
  title: 'Track $id',
  albumId: 'album',
  artistName: 'Artist',
  albumName: 'Album',
  duration: 187,
);

class _Pumped {
  new(this.queue, this.scroll, this.container);

  final _Queue queue;
  final ScrollController scroll;
  final ProviderContainer container;

  void setSnapshot(PlaybackSnapshot value) =>
      container.read(_snapshotProvider.notifier).set(value);
}

/// A touch grip drag: a short hold, then the move.
Future<void> _holdDrag(WidgetTester tester, Finder grip, Offset by) async {
  final gesture = await tester.startGesture(tester.getCenter(grip));
  await tester.pump(const Duration(milliseconds: 200));
  for (var i = 0; i < 10; i++) {
    await gesture.moveBy(by / 10);
    await tester.pump(const Duration(milliseconds: 60));
  }
  await gesture.up();
}

Future<_Pumped> _pump(
  WidgetTester tester, {
  required List<String> ids,
  int? current,
  AudioServiceRepeatMode repeat = AudioServiceRepeatMode.none,
  AudioServiceShuffleMode shuffle = AudioServiceShuffleMode.none,
  bool interactive = true,
  double reveal = 1,
  double? textScale,
  TextDirection? direction,
  Size size = const Size(390, 700),
  ScrollController? scroll,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final queue = _Queue(ids);
  final controller = scroll ?? ScrollController();
  addTearDown(controller.dispose);
  final initial = _snap(ids, current, repeat: repeat, shuffle: shuffle);
  late ProviderContainer container;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        _snapshotProvider.overrideWith(() => _Snapshot(initial)),
        playerStateProvider.overrideWith((ref) => ref.watch(_snapshotProvider)),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        queueProvider.overrideWith(() => queue),
        songByIdProvider.overrideWith(
          (ref, id) => Stream<SongsTableData?>.value(_song(id)),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) {
          container = ProviderScope.containerOf(context);
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: textScale == null
                  ? null
                  : TextScaler.linear(textScale),
            ),
            child: Directionality(
              textDirection: direction ?? TextDirection.ltr,
              child: child!,
            ),
          );
        },
        home: Scaffold(
          body: QueueUpNextList(
            scrollController: controller,
            interactive: interactive,
            bandsReveal: reveal,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return _Pumped(queue, controller, container);
}

Finder _row(String id) =>
    find.byWidgetPredicate((w) => w is QueueTrackRow && w.songId == id);
Finder _title(String id) => find.text('Track $id');
double _top(WidgetTester tester, String id) => tester.getTopLeft(_title(id)).dy;
Finder _tileOf(String id) =>
    find.ancestor(of: _title(id), matching: find.byType(QueueTrackTile));
int _rowsBuilt() =>
    find.byType(QueueTrackRow).evaluate().length +
    find.byType(QueueTrackTile).evaluate().length;
Finder _grips() => find.byIcon(Icons.drag_indicator_rounded);
const _extent = 56.0;

/// Every reorder start listener, the touch grip's delayed subclass included.
final Finder _reorderListeners = find.byWidgetPredicate(
  (widget) => widget is ReorderableDragStartListener,
);

void main() {
  group('History fold', () {
    testWidgets('is hidden when nothing was played', (tester) async {
      await _pump(tester, ids: _ids(10), current: 0);
      expect(find.textContaining('played'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('queueHistoryFold')),
        findsNothing,
      );
    });

    testWidgets('says 1 played with one earlier song', (tester) async {
      await _pump(tester, ids: _ids(10), current: 1);
      expect(find.text('History · 1 played'), findsOneWidget);
    });

    for (final played in <int>[15, 500]) {
      testWidgets('$played played: expanding keeps the current row put and '
          'builds a window of rows', (tester) async {
        final ids = _ids(played + 40);
        await _pump(tester, ids: ids, current: played);
        expect(find.text('History · $played played'), findsOneWidget);
        // Folded: the list starts at the pinned current row, then the next.
        expect(_title('s${played - 1}'), findsNothing);
        final before = _top(tester, 's$played');
        expect(_title('s${played + 1}'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('queueHistoryFold')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          _top(tester, 's$played'),
          moreOrLessEquals(before, epsilon: 0.5),
        );
        expect(
          _top(tester, 's${played - 1}'),
          lessThan(before),
          reason:
              'the last history row is above the current row, which '
              'sits where it did',
        );
        expect(_rowsBuilt(), lessThan(30));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('open: history rows play and remove by queue index', (
      tester,
    ) async {
      final p = await _pump(tester, ids: _ids(30), current: 10);
      await tester.tap(find.byKey(const ValueKey<String>('queueHistoryFold')));
      await tester.pump(const Duration(milliseconds: 50));
      // The history is scrolled to just above the current row.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 120));
      await tester.pump();
      await tester.tap(_title('s9'));
      await tester.pump();
      expect(p.queue.played, [9]);
      await tester.fling(_title('s8'), const Offset(-400, 0), 2000);
      await tester.pumpAndSettle();
      expect(p.queue.removed, [(8, 's8')]);
    });
  });

  group('Window', () {
    testWidgets('a 5000-song queue builds fewer than 30 rows', (tester) async {
      await _pump(tester, ids: _ids(5000), current: 2500);
      expect(_rowsBuilt(), lessThan(30));
      expect(_title('s2501'), findsOneWidget);
    });

    testWidgets('shuffle on: upcoming rows follow the queue order', (
      tester,
    ) async {
      const order = <String>['s0', 's9', 's3', 's7', 's1', 's4'];
      await _pump(
        tester,
        ids: order,
        current: 0,
        shuffle: AudioServiceShuffleMode.all,
      );
      final tops = [for (final id in order.skip(1)) _top(tester, id)];
      expect([...tops]..sort(), tops);
    });

    testWidgets('an empty queue says Nothing Up Next', (tester) async {
      await _pump(tester, ids: const <String>[], current: null);
      expect(find.text('Nothing Up Next'), findsOneWidget);
    });

    testWidgets('one song shows it pinned and Nothing Up Next', (tester) async {
      await _pump(tester, ids: const <String>['s0'], current: 0);
      expect(find.text('Nothing Up Next'), findsOneWidget);
      expect(_title('s0'), findsOneWidget);
    });

    testWidgets('repeat all at the last song tails with queue[0], [1] and no '
        'grips', (tester) async {
      await _pump(
        tester,
        ids: _ids(5),
        current: 4,
        repeat: AudioServiceRepeatMode.all,
      );
      expect(find.text('Nothing Up Next'), findsNothing);
      expect(_title('s0'), findsOneWidget);
      expect(_title('s1'), findsOneWidget);
      expect(_top(tester, 's0'), lessThan(_top(tester, 's1')));
      expect(_grips(), findsNothing);
    });

    testWidgets('bandsReveal 0 starts the list at the next song', (
      tester,
    ) async {
      await _pump(tester, ids: _ids(30), current: 10, reveal: 0);
      expect(_top(tester, 's11'), lessThan(_extent));
      expect(find.textContaining('played'), findsNothing);
    });
  });

  group('Current row', () {
    testWidgets('stays pinned at the top while 20 rows scroll under it', (
      tester,
    ) async {
      final p = await _pump(tester, ids: _ids(80), current: 5);
      p.scroll.jumpTo(48 + 20 * _extent);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getTopLeft(_tileOf('s5')).dy, 0);
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(_title('s26'), findsOneWidget);
    });

    testWidgets('has no swipe, no grip and no reorder', (tester) async {
      await _pump(tester, ids: _ids(10), current: 3);
      expect(
        find.descendant(of: _tileOf('s3'), matching: _grips()),
        findsNothing,
      );
      expect(
        find.ancestor(of: _tileOf('s3'), matching: find.byType(Dismissible)),
        findsNothing,
      );
    });

    testWidgets('its button toggles playback', (tester) async {
      await _pump(tester, ids: _ids(10), current: 3);
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(find.byTooltip('Play'), findsNothing);
    });

    testWidgets('a song change while scrolled keeps the visible rows put', (
      tester,
    ) async {
      final ids = _ids(60);
      final p = await _pump(tester, ids: ids, current: 5);
      p.scroll.jumpTo(5 * _extent);
      await tester.pump();
      final before = _top(tester, 's20');
      p.setSnapshot(_snap(ids, 6));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_top(tester, 's20'), moreOrLessEquals(before, epsilon: 0.5));
      p.setSnapshot(_snap(ids, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_top(tester, 's20'), moreOrLessEquals(before, epsilon: 0.5));
    });

    testWidgets('a jump of more than one row starts over at the top', (
      tester,
    ) async {
      final ids = _ids(60);
      final p = await _pump(tester, ids: ids, current: 5);
      p.scroll.jumpTo(5 * _extent);
      await tester.pump();
      p.setSnapshot(_snap(ids, 30));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(p.scroll.offset, 0);
    });
  });

  group('Upcoming rows', () {
    testWidgets('reordering 0 to 2 asks the queue for current+1 to current+4', (
      tester,
    ) async {
      final p = await _pump(tester, ids: _ids(20), current: 4);
      final grip = find.descendant(of: _row('s5'), matching: _grips());
      await _holdDrag(tester, grip, const Offset(0, 2.4 * _extent));
      await tester.pumpAndSettle();
      expect(p.queue.reorders, [(5, 8)]);
    });

    for (final fromGrip in <bool>[false, true]) {
      testWidgets('a vertical flick on ${fromGrip ? 'a grip' : 'a row'} '
          'scrolls and reorders nothing', (tester) async {
        final p = await _pump(tester, ids: _ids(30), current: 4);
        final from = fromGrip
            ? find.descendant(of: _row('s8'), matching: _grips())
            : _title('s8');
        await tester.fling(from, const Offset(0, -200), 1000);
        await tester.pumpAndSettle();
        expect(p.scroll.offset, greaterThan(0));
        expect(p.queue.reorders, isEmpty);
      });
    }

    testWidgets('a sideways flick on a grip does not remove the row', (
      tester,
    ) async {
      final p = await _pump(tester, ids: _ids(20), current: 4);
      await tester.fling(
        find.descendant(of: _row('s7'), matching: _grips()),
        const Offset(-300, 0),
        2000,
      );
      await tester.pumpAndSettle();
      expect(p.queue.removed, isEmpty);
      expect(p.queue.reorders, isEmpty);
    });

    testWidgets('swiping an upcoming row removes that queue index', (
      tester,
    ) async {
      final p = await _pump(tester, ids: _ids(20), current: 4);
      await tester.fling(_title('s7'), const Offset(-400, 0), 2000);
      await tester.pumpAndSettle();
      expect(p.queue.removed, [(7, 's7')]);
    });

    for (final interactive in <bool>[false, true]) {
      testWidgets('a tap plays the row (interactive: $interactive)', (
        tester,
      ) async {
        final p = await _pump(
          tester,
          ids: _ids(20),
          current: 4,
          interactive: interactive,
        );
        await tester.tap(_title('s6'));
        await tester.pump();
        expect(p.queue.played, [6]);
      });
    }

    testWidgets('interactive: false has no swipe, no inert grip semantics and '
        'no actions', (tester) async {
      final handle = tester.ensureSemantics();
      final p = await _pump(
        tester,
        ids: _ids(20),
        current: 4,
        interactive: false,
      );
      // The wrappers stay mounted (no remount at full) but are switched off.
      expect(
        tester
            .widgetList<Dismissible>(find.byType(Dismissible))
            .every((d) => d.direction == DismissDirection.none),
        isTrue,
      );
      expect(
        tester
            .widgetList<ReorderableDragStartListener>(_reorderListeners)
            .any((l) => l.enabled),
        isFalse,
      );
      expect(_grips(), findsWidgets);
      // Remove is off. Move is the reorderable list's own and cannot be
      // switched off: a Move action at this stop does nothing.
      final labels = <String?>{};
      for (
        SemanticsNode? node = tester.getSemantics(_row('s6'));
        node != null;
        node = node.parent
      ) {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ??
                const <int>[]) {
          labels.add(CustomSemanticsAction.getAction(id)?.label);
        }
      }
      expect(labels, isNot(contains('Remove from Queue')));
      // The drag does not move a row.
      final before = _top(tester, 's6');
      await tester.drag(_grips().first, const Offset(0, 2 * _extent));
      await tester.pump();
      expect(_top(tester, 's6'), moreOrLessEquals(before, epsilon: 4));
      expect(p.queue.reorders, isEmpty);
      handle.dispose();
    });

    testWidgets('interactive: a row offers Remove, Move up and Move down', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, ids: _ids(20), current: 4);
      // Remove sits on the row, Move to start / up / down / end on the
      // reorderable list's wrapper around it.
      final labels = <String?>{};
      for (
        SemanticsNode? node = tester.getSemantics(_row('s7'));
        node != null;
        node = node.parent
      ) {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ??
                const <int>[]) {
          labels.add(CustomSemanticsAction.getAction(id)?.label);
        }
      }
      expect(
        labels,
        containsAll(<String>['Remove from Queue', 'Move up', 'Move down']),
      );
      handle.dispose();
    });

    testWidgets('semantics run History, current (Pause), then the rows', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, ids: _ids(20), current: 4);
      final fold = tester.getRect(
        find.byKey(const ValueKey<String>('queueHistoryFold')),
      );
      final current = tester.getRect(_tileOf('s4'));
      final next = tester.getRect(_row('s5'));
      expect(fold.bottom, lessThanOrEqualTo(current.top + 0.5));
      expect(current.bottom, lessThanOrEqualTo(next.top + 0.5));
      expect(find.byTooltip('Pause'), findsOneWidget);
      handle.dispose();
    });
  });

  group('Layout', () {
    testWidgets('RTL: the grip slot sits at the start (left)', (tester) async {
      await _pump(
        tester,
        ids: _ids(20),
        current: 4,
        direction: TextDirection.rtl,
      );
      final grip = tester.getCenter(_grips().first);
      final title = tester.getCenter(_title('s5'));
      expect(grip.dx, lessThan(title.dx));
      expect(
        grip.dx,
        moreOrLessEquals(52, epsilon: 4),
        reason: 'the 48 dp slot is centred 52 dp from the end edge',
      );
    });

    testWidgets('LTR: the grip slot is centred 52 dp from the end edge', (
      tester,
    ) async {
      await _pump(tester, ids: _ids(20), current: 4);
      expect(
        tester.getCenter(_grips().first).dx,
        moreOrLessEquals(390 - 52, epsilon: 4),
      );
      final slot = tester.getSize(
        find.ancestor(of: _grips().first, matching: _reorderListeners),
      );
      expect(slot, const Size(48, 48));
      expect(tester.getSize(_tileOf('s5')).height, _extent);
    });

    testWidgets('text 2.5 at 320: the History label wraps instead of '
        'ellipsising', (tester) async {
      await _pump(
        tester,
        ids: _ids(40),
        current: 20,
        textScale: 2.5,
        size: const Size(320, 640),
      );
      final fold = tester.getSize(
        find.byKey(const ValueKey<String>('queueHistoryFold')),
      );
      expect(fold.height, greaterThan(80));
      expect(tester.takeException(), isNull);
    });
  });
}
