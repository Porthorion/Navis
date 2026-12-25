import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kLongPressTimeout;
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_screen.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/test_database.dart';

class _QueueSpyController extends QueueController {
  new(this.ids);

  final List<String> ids;
  int removeCalls = 0;
  int playCalls = 0;
  final reorderCalls = <(int, int)>[];

  @override
  List<String> build() => ids;

  @override
  Future<void> reorder(int oldIndex, int newIndex) async {
    reorderCalls.add((oldIndex, newIndex));
  }

  @override
  Future<QueueRemoval?> removeForUndo(int index, String songId) async {
    removeCalls++;
    return null;
  }

  @override
  Future<void> playFromIndex(int index) async {
    playCalls++;
  }
}

const _pendingSnapshot = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2', 'song-3'],
  currentSongId: 'song-2',
  currentIndex: 1,
  playing: true,
  processingState: AudioProcessingState.loading,
  position: Duration.zero,
  duration: Duration(minutes: 3),
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
  isLoading: true,
  hasPendingLogicalQueue: true,
  loadingSongId: 'song-2',
);

SongsTableData _song(String id, String title, {bool isExternal = false}) {
  return SongsTableData(
    isProvisional: false,
    isExternal: isExternal,
    id: id,
    title: title,
    albumId: 'album',
    artistName: 'Artist',
    albumName: 'Album',
    duration: 180,
  );
}

Future<_QueueSpyController> _pumpQueueSheet(
  WidgetTester tester, {
  required PlaybackSnapshot snapshot,
  Set<String> externalSongIds = const <String>{},
  Set<String> missingSongIds = const <String>{},
  Set<String> failedSongIds = const <String>{},
  TextScaler? textScaler,
  bool showCloseButton = true,
  FakeCastController? cast,
  bool desktop = false,
  bool embeddedMode = false,
  bool showBottomBar = false,
  bool collapseButton = false,
  bool dark = false,
  TextDirection? direction,
  ScrollController? scrollController,
}) async {
  final queueSpy = _QueueSpyController(snapshot.queueSongIds);
  final sheet = Scaffold(
    body: QueueSheet(
      scrollController: scrollController ?? ScrollController(),
      showCloseButton: showCloseButton,
      embeddedMode: embeddedMode,
      showBottomBar: showBottomBar,
      collapseButton: collapseButton,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerStateProvider.overrideWithValue(snapshot),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        queueProvider.overrideWith(() => queueSpy),
        if (cast != null) ...[
          castingEnabledProvider.overrideWithValue(true),
          castControllerProvider.overrideWithValue(cast),
        ],
        songByIdProvider.overrideWith(
          (ref, songId) => failedSongIds.contains(songId)
              ? Stream<SongsTableData?>.error(
                  StateError('Local metadata lookup failed.'),
                )
              : Stream.value(
                  missingSongIds.contains(songId)
                      ? null
                      : _song(
                          songId,
                          'Track $songId',
                          isExternal: externalSongIds.contains(songId),
                        ),
                ),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: textScaler == null && direction == null
            ? null
            : (context, child) => Directionality(
                textDirection: direction ?? Directionality.of(context),
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: textScaler ?? MediaQuery.textScalerOf(context),
                  ),
                  child: child!,
                ),
              ),
        home: desktop
            ? AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: true,
                  viewportSize: const Size(1280, 800),
                  safePadding: EdgeInsets.zero,
                ),
                child: sheet,
              )
            : sheet,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return queueSpy;
}

/// Every reorder start listener, the touch grip's delayed subclass included.
final Finder _reorderListeners = find.byWidgetPredicate(
  (widget) => widget is ReorderableDragStartListener,
);

void main() {
  for (final (oldIndex, itemIndex, insertionIndex) in [
    (0, 2, 3),
    (2, 0, 0),
    (1, 1, 1),
  ]) {
    testWidgets(
      'queue item move $oldIndex to $itemIndex preserves handler indices',
      (tester) async {
        final queue = await _pumpQueueSheet(
          tester,
          snapshot: _pendingSnapshot.copyWith(
            isLoading: false,
            hasPendingLogicalQueue: false,
            processingState: AudioProcessingState.ready,
          ),
        );
        final list = tester.widget<ReorderableListView>(
          find.byType(ReorderableListView),
        );
        list.onReorderItem!(oldIndex, itemIndex);
        await tester.pump();
        expect(queue.reorderCalls, [(oldIndex, insertionIndex)]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  group('header actions (S4)', () {
    const idle = PlaybackSnapshot.idle();
    IconButton button(WidgetTester tester, IconData icon) =>
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

    testWidgets('an empty queue greys Save and Clear and hides Shuffle', (
      tester,
    ) async {
      await _pumpQueueSheet(tester, snapshot: idle);
      expect(button(tester, Icons.playlist_add).onPressed, isNull);
      expect(button(tester, Icons.clear_all).onPressed, isNull);
      expect(find.byType(QueueShuffleToggle), findsNothing);
    });

    testWidgets('a non-empty queue keeps Save and Clear enabled', (
      tester,
    ) async {
      await _pumpQueueSheet(
        tester,
        snapshot: _pendingSnapshot.copyWith(
          isLoading: false,
          hasPendingLogicalQueue: false,
          processingState: AudioProcessingState.ready,
        ),
      );
      expect(button(tester, Icons.playlist_add).onPressed, isNotNull);
      expect(button(tester, Icons.clear_all).onPressed, isNotNull);
    });

    testWidgets('radio shows the unavailable line and greys the actions', (
      tester,
    ) async {
      await _pumpQueueSheet(
        tester,
        snapshot: idle.copyWith(
          radioStation: const RadioStationMetadata(
            stationId: 'radio-1',
            stationName: 'Test Radio',
            streamUrl: 'https://example.com/radio',
          ),
        ),
      );
      expect(find.text('Queue is unavailable for radio'), findsOneWidget);
      expect(button(tester, Icons.playlist_add).onPressed, isNull);
      expect(button(tester, Icons.clear_all).onPressed, isNull);
    });

    testWidgets('showCloseButton: false drops the close button', (
      tester,
    ) async {
      await _pumpQueueSheet(tester, snapshot: idle, showCloseButton: false);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.byTooltip('Close'), findsNothing);
    });
  });

  testWidgets('Queue close action has an explicit platform label', (
    tester,
  ) async {
    await _pumpQueueSheet(
      tester,
      snapshot: const PlaybackSnapshot(
        queueSongIds: <String>[],
        currentSongId: null,
        currentIndex: null,
        playing: false,
        processingState: AudioProcessingState.ready,
        position: Duration.zero,
        duration: Duration.zero,
        bufferedPosition: Duration.zero,
        shuffleMode: AudioServiceShuffleMode.none,
        repeatMode: AudioServiceRepeatMode.none,
      ),
    );

    expect(find.byTooltip('Close'), findsOneWidget);
  });

  testWidgets('duplicate song IDs mark only the current queue occurrence', (
    tester,
  ) async {
    await _pumpQueueSheet(
      tester,
      snapshot: const PlaybackSnapshot(
        queueSongIds: <String>['song-1', 'song-1', 'song-2'],
        currentSongId: 'song-1',
        currentIndex: 1,
        playing: false,
        processingState: AudioProcessingState.ready,
        position: Duration.zero,
        duration: Duration(minutes: 3),
        bufferedPosition: Duration.zero,
        shuffleMode: AudioServiceShuffleMode.none,
        repeatMode: AudioServiceRepeatMode.none,
      ),
    );

    final selectedTiles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .where((tile) => tile.selected);
    expect(selectedTiles, hasLength(1));
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
  });

  testWidgets('pending logical queue disables item actions while visible', (
    tester,
  ) async {
    final queueSpy = await _pumpQueueSheet(tester, snapshot: _pendingSnapshot);

    expect(find.text('Track song-1'), findsOneWidget);
    expect(find.text('Track song-2'), findsOneWidget);
    expect(find.text('Track song-3'), findsOneWidget);
    expect(_reorderListeners, findsNothing);

    await tester.tap(find.text('Track song-2'));
    await tester.drag(find.text('Track song-3'), const Offset(-300, 0));
    await tester.pump(const Duration(seconds: 1));

    expect(queueSpy.playCalls, 0);
    expect(queueSpy.removeCalls, 0);
  });

  testWidgets('queue chrome badges only external songs', (tester) async {
    await _pumpQueueSheet(
      tester,
      snapshot: _pendingSnapshot,
      externalSongIds: const <String>{'song-2'},
    );

    expect(find.byKey(RemoteSourceIndicator.semanticsKey), findsOneWidget);
  });

  testWidgets('missing queued tracks explain availability without raw IDs', (
    tester,
  ) async {
    await _pumpQueueSheet(
      tester,
      snapshot: const PlaybackSnapshot(
        queueSongIds: <String>['missing-song'],
        currentSongId: 'missing-song',
        currentIndex: 0,
        playing: false,
        processingState: AudioProcessingState.ready,
        position: Duration.zero,
        duration: Duration.zero,
        bufferedPosition: Duration.zero,
        shuffleMode: AudioServiceShuffleMode.none,
        repeatMode: AudioServiceRepeatMode.none,
      ),
      missingSongIds: const <String>{'missing-song'},
    );

    expect(find.text('Unknown track'), findsOneWidget);
    expect(
      find.text('This track is no longer available in your library.'),
      findsOneWidget,
    );
    expect(find.textContaining('ID:'), findsNothing);
  });

  testWidgets('queue load errors use safe recovery copy and allow removal', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final queueSpy = await _pumpQueueSheet(
      tester,
      snapshot: const PlaybackSnapshot(
        queueSongIds: <String>['failed-song'],
        currentSongId: 'failed-song',
        currentIndex: 0,
        playing: false,
        processingState: AudioProcessingState.ready,
        position: Duration.zero,
        duration: Duration.zero,
        bufferedPosition: Duration.zero,
        shuffleMode: AudioServiceShuffleMode.none,
        repeatMode: AudioServiceRepeatMode.none,
      ),
      failedSongIds: const <String>{'failed-song'},
    );

    expect(find.text('Error loading track'), findsOneWidget);
    expect(
      find.text(
        "This track couldn't be loaded. You can remove it from the queue or try again later.",
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Local metadata lookup failed'), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump(const Duration(milliseconds: 100));

    expect(queueSpy.removeCalls, 1);
    await expectLater(
      find.byType(QueueSheet),
      matchesGoldenFile('goldens/queue_sheet_load_error_after.png'),
    );
  });

  testWidgets('phone Queue remains usable at 200 percent text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await _pumpQueueSheet(
      tester,
      snapshot: _pendingSnapshot,
      textScaler: const TextScaler.linear(2),
    );

    // song-1 is History (folded); song-2 is the pinned current row.
    expect(find.text('Track song-2'), findsOneWidget);
    expect(find.text('Track song-3'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(QueueSheet),
      matchesGoldenFile('goldens/queue_sheet_text_scale_200.png'),
    );
  });

  group('F2 phone sheet (QU1 C)', () {
    final ready = _pendingSnapshot.copyWith(
      queueSongIds: List<String>.generate(80, (i) => 'song-${i + 1}'),
      currentSongId: 'song-16',
      currentIndex: 15,
      isLoading: false,
      hasPendingLogicalQueue: false,
      processingState: AudioProcessingState.ready,
    );

    void view(WidgetTester tester, [Size size = const Size(390, 844)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    Future<void> golden(WidgetTester tester, String name) => expectLater(
      find.byType(QueueSheet),
      matchesGoldenFile('goldens/queue_sheet_phone_$name.png'),
    );

    testWidgets('mounts History, the pinned current song, rows and the bar', (
      tester,
    ) async {
      view(tester);
      await _pumpQueueSheet(tester, snapshot: ready);
      expect(find.text('Up Next'), findsOneWidget);
      expect(find.text('16 of 80'), findsOneWidget);
      expect(find.text('History · 15 played'), findsOneWidget);
      expect(find.text('Track song-16'), findsOneWidget);
      expect(find.text('Track song-17'), findsOneWidget);
      expect(find.text('Track song-1'), findsNothing, reason: 'folded');
      // The header's chevron, not a mini strip: the pinned row replaced it.
      expect(
        find.byKey(const ValueKey('nowPlayingQueueSheetRow')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('queueBottomBar')), findsOneWidget);
      expect(find.byType(Dismissible), findsWidgets, reason: 'interactive');
      expect(tester.takeException(), isNull);
      await golden(tester, '390x844_full');
    });

    testWidgets('the bar is three equal slots, Clear in the error colour', (
      tester,
    ) async {
      view(tester);
      await _pumpQueueSheet(tester, snapshot: ready);
      final slots = [
        QueueShuffleToggle.toggleKey,
        const ValueKey('queueBarSave'),
        const ValueKey('queueBarClear'),
      ].map((k) => tester.getRect(find.byKey(k))).toList();
      expect(slots[0].width, closeTo(slots[1].width, 1));
      expect(slots[1].width, closeTo(slots[2].width, 1));
      final scheme = Theme.of(tester.element(find.byType(QueueSheet)))
          .colorScheme;
      final clear = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('queueBarClear')),
          matching: find.byType(Text),
        ),
      );
      expect(
        DefaultTextStyle.of(tester.element(find.byWidget(clear))).style.color ??
            clear.style?.color,
        anyOf(isNull, scheme.error),
      );
      expect(find.text('Shuffle'), findsOneWidget);
      expect(find.text('Save as Playlist'), findsOneWidget);
      expect(find.text('Clear'), findsOneWidget);
    });

    testWidgets('scrolled: the current song stays pinned under the header', (
      tester,
    ) async {
      view(tester);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await _pumpQueueSheet(
        tester,
        snapshot: ready,
        scrollController: controller,
        dark: true,
      );
      final before = tester.getTopLeft(find.text('Track song-16')).dy;
      controller.jumpTo(56.0 * 20);
      await tester.pump();
      expect(
        tester.getTopLeft(find.text('Track song-16')).dy,
        lessThan(before),
      );
      expect(find.text('Track song-16'), findsOneWidget, reason: 'pinned');
      await golden(tester, '390x844_full_scrolled');
    });

    testWidgets('History opens in place', (tester) async {
      view(tester);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await _pumpQueueSheet(
        tester,
        snapshot: ready,
        dark: true,
        scrollController: controller,
      );
      final before = tester.getTopLeft(find.text('Track song-16')).dy;
      await tester.tap(find.text('History · 15 played'));
      await tester.pump(const Duration(milliseconds: 300));
      // The played songs sit above the current one, which stays where it was.
      expect(tester.getTopLeft(find.text('Track song-16')).dy, before);
      controller.jumpTo(controller.position.pixels - 2 * 56);
      await tester.pump();
      expect(find.text('Track song-15'), findsOneWidget);
      expect(find.text('Track song-14'), findsOneWidget);
      await golden(tester, '390x844_history_open');
    });

    // One test each: a second pump with another theme would cross-fade.
    for (final (name, size, dark, scale, rtl) in [
      ('390x844_light', const Size(390, 844), false, 1.0, false),
      ('390x844_rtl', const Size(390, 844), true, 1.0, true),
      ('320x568', const Size(320, 568), true, 1.0, false),
      ('320x568_text200', const Size(320, 568), true, 2.0, false),
    ]) {
      testWidgets('$name renders without overflow', (tester) async {
        view(tester, size);
        await _pumpQueueSheet(
          tester,
          snapshot: ready,
          dark: dark,
          textScaler: TextScaler.linear(scale),
          direction: rtl ? TextDirection.rtl : null,
        );
        expect(tester.takeException(), isNull);
        await golden(tester, name);
      });
    }
  });

  group('header (G5 P3)', () {
    final ready = _pendingSnapshot.copyWith(
      queueSongIds: List<String>.generate(10, (i) => 'song-${i + 1}'),
      currentSongId: 'song-3',
      currentIndex: 2,
      isLoading: false,
      hasPendingLogicalQueue: false,
      processingState: AudioProcessingState.ready,
    );
    // The phone header says "Up Next"; every other host keeps "Queue".
    Finder rowOf(String title) =>
        find.ancestor(of: find.text(title), matching: find.byType(Row));
    final headerRow = rowOf('Up Next');
    // The History fold has its own chevron: this one is in the header row.
    final headerChevron = find.descendant(
      of: headerRow.first,
      matching: find.byIcon(Icons.expand_more),
    );
    final queueRow = rowOf('Queue');

    // The header Column only: the phone bottom bar has its own divider.
    Finder dividerOf(Finder row) => find.descendant(
      of: find.ancestor(of: row.first, matching: find.byType(Column)).first,
      matching: find.byType(Divider),
    );

    void phone(WidgetTester tester, [Size size = const Size(390, 844)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    CastSessionState casting(String name) => CastSessionState(
      status: CastStatus.casting,
      device: CastDevice(
        id: 'tv',
        name: name,
        kind: CastDeviceKind.upnp,
        lastSeen: DateTime(2026),
      ),
      capabilities: const CastCapabilities(seek: true, volume: true),
      volume: 0.4,
      volumeStep: 5,
      streamMode: CastStreamMode.proxy,
      queueOnReceiver: false,
    );

    testWidgets('phone: Up Next, 3 of 10 and the chevron at the end, no '
        'divider', (tester) async {
      phone(tester);
      await _pumpQueueSheet(tester, snapshot: ready);

      final row = tester.widget<Row>(headerRow.first);
      final last = row.children.last as IconButton;
      expect((last.icon as Icon).icon, Icons.expand_more);
      expect(find.byIcon(Icons.close), findsNothing);
      final line = find.text('3 of 10');
      expect(line, findsOneWidget);
      // Title, position, chevron: left to right.
      expect(
        tester.getCenter(find.text('Up Next')).dx,
        lessThan(tester.getCenter(line).dx),
      );
      expect(
        tester.getCenter(line).dx,
        lessThan(tester.getCenter(headerChevron).dx),
      );
      final theme = Theme.of(tester.element(find.text('Up Next')));
      expect(
        tester.widget<Text>(find.text('Up Next')).style,
        theme.textTheme.titleLarge,
      );
      final style = tester.widget<Text>(line).style!;
      expect(style.color, theme.colorScheme.onSurfaceVariant);
      expect(style.fontSize, theme.textTheme.bodyMedium!.fontSize);
      // Read out in full.
      expect(find.bySemanticsLabel('Playing 3 of 10'), findsOneWidget);
      expect(dividerOf(headerRow), findsNothing);
    });

    testWidgets('one item reads 1 of 1', (tester) async {
      phone(tester);
      await _pumpQueueSheet(
        tester,
        snapshot: ready.copyWith(
          queueSongIds: <String>['song-1'],
          currentSongId: 'song-1',
          currentIndex: 0,
        ),
      );
      expect(find.text('1 of 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Playing 1 of 1'), findsOneWidget);
    });

    testWidgets('an empty queue shows the header without the line', (
      tester,
    ) async {
      phone(tester);
      await _pumpQueueSheet(tester, snapshot: const PlaybackSnapshot.idle());
      expect(find.text('Up Next'), findsOneWidget);
      expect(find.byKey(const ValueKey('queueHeaderPosition')), findsNothing);
    });

    testWidgets('desktop keeps start close, actions and divider', (
      tester,
    ) async {
      await _pumpQueueSheet(tester, snapshot: ready, desktop: true);
      final row = tester.widget<Row>(queueRow.first);
      expect(row.children.first, isA<IconButton>());
      expect(find.byIcon(Icons.close), findsOneWidget);
      expect(find.byIcon(Icons.playlist_add), findsOneWidget);
      expect(dividerOf(queueRow), findsOneWidget);
      expect(find.textContaining('3 of 10'), findsNothing);
      final theme = Theme.of(tester.element(find.text('Queue')));
      expect(
        tester.widget<Text>(find.text('Queue')).style,
        theme.textTheme.titleMedium,
      );
    });

    testWidgets('compact wide landscape keeps the old header', (tester) async {
      phone(tester, const Size(844, 390));
      await _pumpQueueSheet(tester, snapshot: ready);
      final row = tester.widget<Row>(queueRow.first);
      expect(row.children.first, isA<IconButton>());
      expect(find.byIcon(Icons.playlist_add), findsOneWidget);
      expect(dividerOf(queueRow), findsOneWidget);
      expect(find.textContaining('3 of 10'), findsNothing);
    });

    testWidgets('320 wide at 200 percent text scale does not overflow', (
      tester,
    ) async {
      phone(tester, const Size(320, 568));
      await _pumpQueueSheet(
        tester,
        snapshot: ready,
        textScaler: const TextScaler.linear(2),
      );
      expect(find.text('3 of 10'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    group('while casting', () {
      testWidgets('the cast line sits under the title, the position stays', (
        tester,
      ) async {
        phone(tester);
        final cast = FakeCastController();
        addTearDown(cast.dispose);
        cast.forceSession(casting('Living Room TV'));
        await _pumpQueueSheet(tester, snapshot: ready, cast: cast);

        final line = find.byKey(const ValueKey('castStatusLine'));
        expect(line, findsOneWidget);
        expect(find.text('Playing on Living Room TV'), findsOneWidget);
        expect(find.text('3 of 10'), findsOneWidget);
        expect(find.byIcon(Icons.cast_connected), findsOneWidget);
        final text = tester.widget<Text>(line);
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
      });

      testWidgets('cast start and stop add and drop the line under the title', (
        tester,
      ) async {
        phone(tester);
        final cast = FakeCastController();
        addTearDown(cast.dispose);
        await _pumpQueueSheet(tester, snapshot: ready, cast: cast);
        expect(find.text('3 of 10'), findsOneWidget);
        expect(find.byKey(const ValueKey('castStatusLine')), findsNothing);

        cast.forceSession(casting('Living Room TV'));
        await tester.pump();
        expect(find.text('3 of 10'), findsOneWidget);
        expect(find.byKey(const ValueKey('castStatusLine')), findsOneWidget);

        cast.forceSession(const CastSessionState.idle());
        await tester.pump();
        expect(find.text('3 of 10'), findsOneWidget);
        expect(find.byKey(const ValueKey('castStatusLine')), findsNothing);
      });

      testWidgets(
        'at 200 percent the end chevron never overlaps the cast line',
        (tester) async {
          phone(tester, const Size(320, 568));
          final cast = FakeCastController();
          addTearDown(cast.dispose);
          cast.forceSession(casting('A Very Long Living Room Speaker Name'));
          await _pumpQueueSheet(
            tester,
            snapshot: ready,
            cast: cast,
            textScaler: const TextScaler.linear(2),
          );
          final close = tester.getRect(headerChevron);
          final line = tester.getRect(
            find.byKey(const ValueKey('castStatusLine')),
          );
          final title = tester.getRect(find.text('Up Next'));
          expect(line.overlaps(close), isFalse);
          expect(title.overlaps(close), isFalse);
          expect(line.right, lessThanOrEqualTo(close.left));
          expect(tester.takeException(), isNull);
        },
      );
    });
  });

  group('embedded phone sheet params (NPW1 P2a)', () {
    final ready = _pendingSnapshot.copyWith(
      isLoading: false,
      hasPendingLogicalQueue: false,
      processingState: AudioProcessingState.ready,
    );

    void phone(WidgetTester tester) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    testWidgets('collapseButton draws expand_more and no close', (
      tester,
    ) async {
      phone(tester);
      await _pumpQueueSheet(
        tester,
        snapshot: ready,
        showCloseButton: false,
        collapseButton: true,
      );
      final chevron = find.byTooltip('Collapse Queue');
      expect(chevron, findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      final size = tester.getSize(
        find.ancestor(
          of: find.byTooltip('Collapse Queue'),
          matching: find.byType(IconButton),
        ),
      );
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });

    testWidgets('the collapse chevron calls onClose', (tester) async {
      phone(tester);
      var closed = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerStateProvider.overrideWithValue(ready),
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
            queueProvider.overrideWith(
              () => _QueueSpyController(ready.queueSongIds),
            ),
            songByIdProvider.overrideWith(
              (ref, id) => Stream.value(_song(id, 'Track $id')),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: QueueSheet(
                scrollController: ScrollController(),
                showCloseButton: false,
                collapseButton: true,
                onClose: () => closed++,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('Collapse Queue'));
      expect(closed, 1);
    });

    testWidgets(
      'the defaults draw neither the chevron nor a bar when embedded',
      (tester) async {
        phone(tester);
        await _pumpQueueSheet(tester, snapshot: ready, embeddedMode: true);
        expect(find.byIcon(Icons.expand_more), findsNothing);
        // Embedded keeps the header actions, no labelled bar.
        expect(find.text('Shuffle'), findsNothing);
        expect(find.byIcon(Icons.playlist_add), findsOneWidget);
      },
    );

    testWidgets('showBottomBar with embeddedMode keeps the phone bar', (
      tester,
    ) async {
      phone(tester);
      await _pumpQueueSheet(
        tester,
        snapshot: ready,
        embeddedMode: true,
        showBottomBar: true,
        showCloseButton: false,
        collapseButton: true,
      );
      final bar = find.byKey(const ValueKey('queueBottomBar'));
      expect(bar, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.byType(QueueShuffleToggle)),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('queueBarSave')), findsOneWidget);
      expect(find.byKey(const ValueKey('queueBarClear')), findsOneWidget);
      // The header actions moved to the bar: one Save button, not two.
      expect(find.byIcon(Icons.playlist_add), findsOneWidget);
      expect(find.byType(QueueShuffleToggle), findsOneWidget);
    });
  });

  group('row layout', () {
    final longId = 'a-long-title-${'word ' * 40}';

    List<double> heights(WidgetTester tester) => [
      for (final tile in find.byType(ListTile).evaluate())
        tester.getSize(find.byWidget(tile.widget)).height,
    ];

    testWidgets('phone rows have uniform height and a two-line w600 title', (
      tester,
    ) async {
      // The Queue screen: the phone sheet's rows are the F2 list's (56 dp,
      // queue_up_next_list_test).
      await _pumpRemovable(tester, ids: ['a', longId, 'c'], screen: true);

      final rows = heights(tester);
      expect(rows, [72.0, 72.0, 72.0]);
      final title = tester.widget<MarqueeText>(find.byType(MarqueeText).at(1));
      expect(title.maxLines, 2);
      expect(title.active, isFalse);
      expect(title.style.fontWeight, FontWeight.w600);
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('phone rows stay uniform at text scale $scale', (
        tester,
      ) async {
        await _pumpRemovable(
          tester,
          ids: ['a', longId, 'c'],
          textScale: scale,
          screen: true,
        );
        final rows = heights(tester);
        expect(rows.toSet(), hasLength(1), reason: '$rows');
        expect(rows.first, greaterThan(72));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('phone rows fit 360 dp wide', (tester) async {
      await _pumpRemovable(tester, ids: ['a', longId], width: 360);
      expect(heights(tester).toSet(), hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('disabled phone rows dim the title like the artist line', (
      tester,
    ) async {
      await _pumpRemovable(tester, pendingLogicalQueue: true);
      final title = tester.widget<MarqueeText>(find.byType(MarqueeText).at(1));
      expect(title.style.color?.a, closeTo(0.38, 0.01));
    });

    testWidgets('desktop queue rows are unchanged', (tester) async {
      await _pumpRemovable(tester, ids: ['a', longId, 'c'], desktop: true);

      expect(find.byType(MarqueeText), findsNothing);
      final title = tester.widget<Text>(find.text('Track a'));
      expect(title.maxLines, isNull);
      expect(title.style?.fontWeight, FontWeight.bold);
    });
  });

  group('swipe to remove', () {
    testWidgets('a release below 45 percent without a fling keeps the row', (
      tester,
    ) async {
      final h = await _pumpRemovable(tester);
      final g = await tester.startGesture(
        tester.getCenter(find.text('Track a')),
      );
      await g.moveBy(const Offset(-20, 0));
      await g.moveBy(const Offset(-136, 0));
      // Wait so the release carries no fling velocity.
      await tester.pump(const Duration(milliseconds: 500));
      await g.up();
      await tester.pumpAndSettle();

      expect(h.removed, isEmpty);
      expect(find.text('Track a'), findsOneWidget);
      await h.end(tester);
    });

    testWidgets('a fast fling below 45 percent removes the row', (
      tester,
    ) async {
      // 'a' is the playing row (pinned, no swipe): fling the next one.
      final h = await _pumpRemovable(tester);
      await tester.fling(find.text('Track b'), const Offset(-150, 0), 2000);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.removed, [1]);
      expect(find.text('Track b'), findsNothing);
      await h.end(tester);
    });

    testWidgets('past 45 percent removes once and shows Undo for 5 s', (
      tester,
    ) async {
      final h = await _pumpRemovable(tester);
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.removed, [1]);
      expect(find.text('Track b'), findsNothing);
      expect(find.text('Removed “Track b”'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Undo'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Undo'), findsNothing);
      await h.end(tester);
    });

    testWidgets('Undo re-inserts at the original index', (tester) async {
      final h = await _pumpRemovable(tester, database: true);
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.inserted.single.index, 1);
      expect(h.inserted.single.songs.single.id, 'b');
      expect(find.text('Track b'), findsOneWidget);
      expect(h.queue, ['a', 'b', 'c']);
      await h.end(tester);
    }, skip: !sqliteAvailable);

    testWidgets('Undo still works after the sheet closed', (tester) async {
      final h = await _pumpRemovable(tester, database: true);
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      h.hideSheet.value = true;
      await tester.pump();
      expect(find.byType(QueueSheet), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.inserted.single.index, 1);
      await h.end(tester);
    }, skip: !sqliteAvailable);

    testWidgets('removing the only row offers no Undo', (tester) async {
      final h = await _pumpRemovable(tester, ids: const ['a'], screen: true);
      await tester.drag(find.text('Track a'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.removed, [0]);
      expect(find.text('Removed “Track a”'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      await h.end(tester);
    });

    testWidgets('a handler that cannot insert at an index offers no Undo', (
      tester,
    ) async {
      final h = await _pumpRemovable(tester, batch: false);
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(find.text('Removed “Track b”'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      await h.end(tester);
    });

    testWidgets('a failed removal brings the row back and reports', (
      tester,
    ) async {
      final locks = <bool>[];
      final h = await _pumpRemovable(
        tester,
        failRemove: true,
        onLock: locks.add,
      );
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(find.text('Track b'), findsOneWidget);
      expect(find.textContaining('Removed'), findsNothing);
      expect(h.errors.single.error, isA<StateError>());
      // The row survives, so only _commitRemoval can have released the lock.
      expect(locks, isNotEmpty);
      expect(locks.last, isFalse);
      await h.end(tester);
    });

    testWidgets('duplicate song: removing occurrence 0 keeps occurrence 1', (
      tester,
    ) async {
      final h = await _pumpRemovable(
        tester,
        ids: const ['a', 'b', 'a'],
        screen: true,
      );
      await tester.drag(find.text('Track a').first, const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.removed, [0]);
      expect(h.queue, ['b', 'a']);
      expect(find.text('Track a'), findsOneWidget);
      expect(find.text('Track b'), findsOneWidget);
      await h.end(tester);
    });

    testWidgets('a second swipe during a slow removal still removes its row', (
      tester,
    ) async {
      final h = await _pumpRemovable(
        tester,
        ids: const ['a', 'b', 'c', 'd'],
        removeDelay: const Duration(milliseconds: 300),
      );
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.drag(find.text('Track d'), const Offset(-300, 0));
      // The handler's delayed removals are timers, not frames.
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(h.queue, ['a', 'c']);
      expect(h.removed, [1, 2]);
      expect(find.text('Track a'), findsOneWidget);
      expect(find.text('Track c'), findsOneWidget);
      expect(find.text('Track b'), findsNothing);
      expect(find.text('Track d'), findsNothing);
      await h.end(tester);
    });

    testWidgets('the full Queue screen removes without a notice scope', (
      tester,
    ) async {
      final h = await _pumpRemovable(tester, screen: true, noticeScope: false);
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.removed, [1]);
      expect(h.queue, ['a', 'c']);
      expect(find.text('Track b'), findsNothing);
      expect(find.textContaining('Removed'), findsNothing);
      expect(tester.takeException(), isNull);
      await h.end(tester);
    });

    testWidgets('the swipe lock is released after a committed swipe', (
      tester,
    ) async {
      final locks = <bool>[];
      final h = await _pumpRemovable(tester, onLock: locks.add);
      await tester.drag(find.text('Track b'), const Offset(-300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(locks, isNotEmpty);
      expect(locks.last, isFalse);
      await h.end(tester);
    });

    testWidgets('the semantics action removes and shows Undo', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await _pumpRemovable(tester);
      final node = tester.getSemantics(find.text('Track b'));
      final actions = {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
          CustomSemanticsAction.getAction(id)!.label: id,
      };
      expect(actions.keys, contains('Remove from Queue'));
      tester.semantics.performAction(
        find.semantics.byPredicate((n) => n.id == node.id),
        SemanticsAction.customAction,
        args: actions['Remove from Queue'],
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.removed, [1]);
      expect(find.text('Undo'), findsOneWidget);
      handle.dispose();
      await h.end(tester);
    });

    testWidgets('no semantics action while the queue is loading', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpRemovable(tester, pendingLogicalQueue: true);
      final node = tester.getSemantics(find.text('Track b'));
      final ids = node.getSemanticsData().customSemanticsActionIds ?? <int>[];
      expect(
        ids.map((id) => CustomSemanticsAction.getAction(id)!.label),
        isNot(contains('Remove from Queue')),
      );
      handle.dispose();
    });

    testWidgets('Reduce Motion removes without sliding or collapsing', (
      tester,
    ) async {
      final h = await _pumpRemovable(tester, reduceMotion: true);
      final g = await tester.startGesture(
        tester.getCenter(find.text('Track b')),
      );
      await g.moveBy(const Offset(-20, 0));
      await g.moveBy(const Offset(-200, 0));
      await tester.pump();
      await g.up();
      await tester.pump();
      await tester.pump();

      expect(find.text('Track b'), findsNothing);
      expect(h.removed, [1]);
      await h.end(tester);
    });

    testWidgets('the reveal turns red with a filled icon at the threshold', (
      tester,
    ) async {
      final h = await _pumpRemovable(tester, textScale: 1.3, width: 360);
      final g = await tester.startGesture(
        tester.getCenter(find.text('Track b')),
      );
      await g.moveBy(const Offset(-20, 0));
      await g.moveBy(const Offset(-60, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      expect(find.byIcon(Icons.delete), findsNothing);
      await g.moveBy(const Offset(-120, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.delete), findsOneWidget);
      final label = find.text('Remove from Queue');
      expect(label, findsOneWidget);
      expect(tester.takeException(), isNull);
      final scheme = Theme.of(tester.element(label)).colorScheme;
      final bg = tester.widget<AnimatedContainer>(
        find
            .ancestor(of: label, matching: find.byType(AnimatedContainer))
            .first,
      );
      expect((bg.decoration! as BoxDecoration).color, scheme.errorContainer);
      await g.up();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await h.end(tester);
    });

    testWidgets('phone rows have no trash button', (tester) async {
      await _pumpRemovable(tester);
      expect(find.byTooltip('Remove'), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
    });

    testWidgets('desktop rows keep the trash button', (tester) async {
      await _pumpRemovable(tester, desktop: true);
      expect(find.byTooltip('Remove'), findsNWidgets(3));
    });

    testWidgets('the desktop trash button removes with Undo', (tester) async {
      final h = await _pumpRemovable(tester, desktop: true);
      await tester.tap(find.byTooltip('Remove').at(1));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));

      expect(h.removed, [1]);
      expect(find.text('Undo'), findsOneWidget);
      await h.end(tester);
    });
  });

  group('reorder while the handler is still moving', () {
    // The Queue screen only: the phone sheet's rows are the F2 list's, whose
    // playing row is pinned and cannot be dragged (queue_up_next_list_test).
    for (final screen in [true]) {
      testWidgets('${screen ? 'screen' : 'sheet'}: the playing row stays '
          'highlighted where it was dropped', (tester) async {
        final h = await _pumpRemovable(
          tester,
          ids: const ['a', 'b', 'c', 'd', 'e', 'f'],
          playing: 'f',
          gateReorder: true,
          screen: screen,
        );
        final playingRow = find.descendant(
          of: find.byWidgetPredicate((w) => w is ListTile && w.selected),
          matching: find.text('Track f'),
        );

        tester
            .widget<ReorderableListView>(find.byType(ReorderableListView))
            .onReorderItem!(5, 0);
        await tester.pump();

        expect(
          tester.getTopLeft(find.text('Track f')).dy,
          lessThan(tester.getTopLeft(find.text('Track a')).dy),
          reason: 'the dropped row shows first before the handler finishes',
        );
        expect(playingRow, findsOneWidget);

        h.reorderGate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(playingRow, findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Track f')).dy,
          lessThan(tester.getTopLeft(find.text('Track a')).dy),
        );
      });
    }
  });

  group('a real drag on the playing row', () {
    for (final screen in [false, true]) {
      final surface = screen ? 'screen' : 'sheet';
      final own = screen ? Icons.drag_handle : Icons.drag_indicator_rounded;
      final selected = find.byWidgetPredicate(
        (w) => w is ListTile && w.selected,
      );

      // Issue #627: the handler now publishes the moved queue with the
      // playing song at its new row; the view must show exactly that row
      // highlighted in every frame after the drop.
      testWidgets('desktop $surface: one highlighted row, the playing one, '
          'in every frame after the drop', (tester) async {
        final h = await _pumpRemovable(
          tester,
          ids: const ['a', 'b', 'c', 'd', 'e', 'f'],
          playing: 'f',
          gateReorder: true,
          screen: screen,
          desktop: true,
          width: 600,
        );
        final handle = find.descendant(
          of: find.ancestor(
            of: find.text('Track f'),
            matching: find.byType(QueueTrackRow),
          ),
          matching: find.byIcon(own),
        );
        final start = tester.getCenter(handle);
        final gesture = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        final dy = tester.getTopLeft(find.text('Track a')).dy - 20 - start.dy;
        for (var i = 1; i <= 10; i++) {
          await gesture.moveTo(start + Offset(0, dy * i / 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        void expectOnlyPlayingHighlighted(String when) {
          expect(selected, findsOneWidget, reason: when);
          expect(
            find.descendant(of: selected, matching: find.text('Track f')),
            findsOneWidget,
            reason: when,
          );
        }

        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expectOnlyPlayingHighlighted('after the drop, frame $i');
        }
        h.reorderGate.complete();
        await tester.pump();
        expectOnlyPlayingHighlighted('handler published the move');
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expectOnlyPlayingHighlighted('after the move, frame $i');
        }
        await tester.pumpAndSettle();
        expect(h.queue.first, 'f');
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      testWidgets('desktop $surface rows show exactly one drag handle', (
        tester,
      ) async {
        await _pumpRemovable(tester, desktop: true, screen: screen);
        expect(find.byIcon(own), findsNWidgets(3));
        expect(find.byIcon(Icons.drag_handle), findsNWidgets(screen ? 3 : 0));
        expect(find.byType(ReorderableDragStartListener), findsNWidgets(3));
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      for (final textScale in <double>[1, 1.5]) {
        testWidgets('phone $surface: an unknown track row moves by its grip, '
            'which fits the row (text $textScale)', (tester) async {
          final h = await _pumpRemovable(
            tester,
            screen: screen,
            gateReorder: true,
            unknown: 'b',
            textScale: textScale,
          );
          h.reorderGate.complete();
          final tile = find.widgetWithText(ListTile, 'Unknown track');
          final grip = find.descendant(of: tile, matching: find.byIcon(own));
          final slot = tester.getRect(tile);
          final target = tester.getRect(
            find.ancestor(of: grip, matching: find.byType(MetaData)).first,
          );
          expect(target.height, 48);
          expect(target.top, greaterThanOrEqualTo(slot.top));
          expect(target.bottom, lessThanOrEqualTo(slot.bottom));
          await _holdDrag(tester, grip, Offset(0, slot.height * 1.5));
          await tester.pumpAndSettle();
          expect(h.queue, ['a', 'c', 'b']);
        }, variant: TargetPlatformVariant.only(TargetPlatform.android));
      }

      testWidgets('desktop $surface: an unknown track row has no grip', (
        tester,
      ) async {
        await _pumpRemovable(
          tester,
          desktop: true,
          screen: screen,
          unknown: 'b',
        );
        expect(find.byIcon(own), findsNWidgets(2));
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      // Sheet: the F2 list's grips (queue_up_next_list_test).
      if (screen) {
        testWidgets('phone $surface rows reorder from the grip only, after a '
            'hold', (tester) async {
          final h = await _pumpRemovable(
            tester,
            screen: screen,
            gateReorder: true,
          );
          h.reorderGate.complete();
          final row = find.byType(MarqueeText).first;
          final hold = await tester.startGesture(tester.getCenter(row));
          await tester.pump(kLongPressTimeout * 2);
          await hold.moveBy(const Offset(0, 100));
          await tester.pump();
          await hold.up();
          await tester.pumpAndSettle();
          expect(h.queue, ['a', 'b', 'c']);

          final grip = find.byIcon(own).first;
          await tester.fling(grip, const Offset(0, 150), 1000);
          await tester.pumpAndSettle();
          expect(h.queue, ['a', 'b', 'c']);
          expect(
            tester.getSize(
              find.ancestor(of: grip, matching: find.byType(SizedBox)).first,
            ),
            const Size(48, 48),
          );

          await _holdDrag(tester, grip, const Offset(0, 100));
          await tester.pumpAndSettle();
          expect(h.queue.first, 'b');
        }, variant: TargetPlatformVariant.only(TargetPlatform.android));
      }
    }
  });
}

class _MockHandler extends Mock implements NavisPlaybackHandler {}

class _BatchHandler extends _MockHandler implements QueueBatchEditor {}

class _Removable {
  _Removable(this.queue);

  List<String> queue;
  final removed = <int>[];
  final inserted = <QueueInsertRun>[];
  final errors = <PlaybackActionError>[];
  final hideSheet = ValueNotifier<bool>(false);
  final notices = AppNoticeController();

  /// The playing song's id; null plays the first row.
  String? playing;

  /// Completed by the test to let a gated `reorderQueue` publish its move.
  final reorderGate = Completer<void>();

  /// Ends the notice timer, which would outlive the test otherwise.
  Future<void> end(WidgetTester tester) async {
    notices.dismiss();
    await tester.pump();
  }
}

/// A real [QueueController] over a handler that really drops the id from the
/// published queue, so the rows behave as in the app.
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

Future<_Removable> _pumpRemovable(
  WidgetTester tester, {
  List<String> ids = const ['a', 'b', 'c'],
  bool batch = true,
  bool database = false,
  bool failRemove = false,
  Duration removeDelay = Duration.zero,
  bool noticeScope = true,
  bool screen = false,
  bool desktop = false,
  bool reduceMotion = false,
  bool pendingLogicalQueue = false,
  String? playing,
  bool gateReorder = false,
  String? unknown,
  double textScale = 1,
  double width = 390,
  ValueChanged<bool>? onLock,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final h = _Removable(List.unmodifiable(ids))..playing = playing;
  final snapshots = StreamController<PlaybackSnapshot>.broadcast();
  addTearDown(snapshots.close);
  PlaybackSnapshot snap() => const PlaybackSnapshot.idle().copyWith(
    queueSongIds: h.queue,
    currentSongId: h.queue.isEmpty ? null : h.playing ?? h.queue.first,
    currentIndex: h.queue.isEmpty
        ? null
        : h.queue.indexOf(h.playing ?? h.queue.first),
    isLoading: pendingLogicalQueue,
    hasPendingLogicalQueue: pendingLogicalQueue,
  );
  void publish(List<String> next) {
    h.queue = List.unmodifiable(next);
    snapshots.add(snap());
  }

  final handler = batch ? _BatchHandler() : _MockHandler();
  when(() => handler.snapshotStream).thenAnswer((_) => snapshots.stream);
  when(() => handler.snapshot).thenAnswer((_) => snap());
  when(() => handler.removeAt(any())).thenAnswer((invocation) async {
    if (removeDelay > Duration.zero) await Future<void>.delayed(removeDelay);
    if (failRemove) throw StateError('remove failed');
    final index = invocation.positionalArguments.first as int;
    h.removed.add(index);
    publish([...h.queue]..removeAt(index));
  });
  if (gateReorder) {
    when(() => handler.reorderQueue(any(), any())).thenAnswer((call) async {
      await h.reorderGate.future;
      final from = call.positionalArguments[0] as int;
      final to = call.positionalArguments[1] as int;
      final next = [...h.queue];
      next.insert(from < to ? to - 1 : to, next.removeAt(from));
      publish(next);
    });
  }
  if (handler is QueueBatchEditor) {
    when(
      () => (handler as QueueBatchEditor).insertQueueRuns(any()),
    ).thenAnswer((invocation) async {
      final runs = invocation.positionalArguments.first as List<QueueInsertRun>;
      h.inserted.addAll(runs);
      final next = [...h.queue];
      for (final run in runs) {
        next.insertAll(
          run.index.clamp(0, next.length),
          run.songs.map((song) => song.id),
        );
      }
      publish(next);
      return const QueueBatchEditResult(skippedSongIds: <String>[]);
    });
  }
  NavisDatabase? db;
  if (database) {
    db = createTestDatabase();
    addTearDown(db.close);
    await db.libraryDao.upsertSongs([
      for (final id in ids.toSet())
        SongsTableCompanion.insert(id: id, title: 'Track $id'),
    ]);
  }
  final notices = h.notices;
  addTearDown(notices.dispose);
  final container = ProviderContainer(
    overrides: [
      if (db != null) ...withTestDatabase(db),
      audioHandlerProvider.overrideWithValue(handler),
      appSettingsProvider.overrideWithValue(
        const AsyncData(AppSettingsModel.defaults()),
      ),
      songByIdProvider.overrideWith(
        (ref, id) =>
            Stream.value(id == unknown ? null : _song(id, 'Track $id')),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(
    playbackActionErrorProvider,
    (_, next) => next.whenData(h.errors.add),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: noticeScope
              ? AppNoticeScope(
                  notifier: notices,
                  child: Stack(
                    children: [
                      child!,
                      AppNoticeHost(controller: notices),
                    ],
                  ),
                )
              : child!,
        ),
        home: AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: desktop,
            viewportSize: Size(width, 844),
            safePadding: EdgeInsets.zero,
          ),
          child: screen
              ? const QueueScreen()
              : Scaffold(
                  body: ValueListenableBuilder<bool>(
                    valueListenable: h.hideSheet,
                    builder: (context, hidden, _) => hidden
                        ? const SizedBox()
                        : QueueSheet(
                            scrollController: ScrollController(),
                            onItemSwipeActiveChanged: onLock,
                          ),
                  ),
                ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return h;
}
