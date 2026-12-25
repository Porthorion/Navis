import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/song_playback_indicator.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/presentation/custom_download_folder_controller.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/format_utils.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _MockDownloadService extends Mock implements DownloadService {}

const _strip = ValueKey<String>('downloadsDesktopCommandStrip');
const _bottomBar = ValueKey<String>('downloadsQueueBottomBar');
const _pause = ValueKey<String>('downloadsPauseToggle');
const _retry = ValueKey<String>('downloadsRetryAll');
const _clear = ValueKey<String>('downloadsClear');

SongsTableData _song(int i) => SongsTableData(
  id: 's$i',
  title: 'Song $i',
  artistName: 'Artist $i',
  duration: 200,
  isProvisional: false,
  isExternal: false,
);

DownloadQueueTableData _item(
  int id,
  DownloadStatus status, {
  double progress = 0,
  DownloadFailureReason? reason,
}) => DownloadQueueTableData(
  id: id,
  songId: 's$id',
  status: status,
  progress: progress,
  addedAt: DateTime(2026),
  priority: 0,
  retryCount: 0,
  failureReason: reason,
);

CachedTracksTableData _track(int i) => CachedTracksTableData(
  songId: 's$i',
  filePath: '/music/s$i.flac',
  storageKind: 'filesystem',
  fileSize: 32 * 1024 * 1024,
  format: 'flac',
  bitRate: 900,
  lastAccessedAt: DateTime(2026),
  cacheType: CacheType.permanent,
  downloadStatus: DownloadStatus.complete,
);

void main() {
  late NavisDatabase database;

  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    bool desktop = false,
    List<DownloadQueueTableData> queue = const [],
    List<CachedTracksTableData> tracks = const [],
    bool paused = false,
    DownloadFolderProblem? problem,
    bool folderBusy = false,
    ThemeData? theme,
    double textScale = 1,
    int songCount = 8,
    double dock = 0,
    String? playingSongId,
  }) async {
    setAdaptiveTestViewport(tester, size);
    if (dock > 0) {
      tester.view.padding = FakeViewPadding(bottom: dock);
      tester.view.viewPadding = FakeViewPadding(bottom: dock);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
    }
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final songs = <String, SongsTableData>{
      for (var i = 0; i < songCount; i++) 's$i': _song(i),
      for (final item in queue) item.songId!: _song(item.id),
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadServiceProvider.overrideWithValue(_MockDownloadService()),
            downloadFolderProblemProvider.overrideWithValue(AsyncData(problem)),
            if (folderBusy)
              customDownloadFolderControllerProvider.overrideWith(
                _BusyFolderController.new,
              ),
            downloadsPausedProvider.overrideWithValue(AsyncData(paused)),
            downloadQueueProvider.overrideWithValue(AsyncData(queue)),
            permanentCachedTracksProvider.overrideWithValue(AsyncData(tracks)),
            downloadRelatedSongsProvider.overrideWith(
              (ref) => Stream.value(songs),
            ),
            songByIdProvider.overrideWith((ref, id) => Stream.value(songs[id])),
            songPlaybackIndicatorStateProvider.overrideWith(
              (ref, id) => id == playingSongId
                  ? SongPlaybackIndicatorState.current
                  : SongPlaybackIndicatorState.inactive,
            ),
          ],
        ),
        child: MaterialApp(
          theme: theme ?? testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: desktop,
              viewportSize: size,
              safePadding: EdgeInsets.zero,
            ),
            child: const DownloadsScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  final mixed = <DownloadQueueTableData>[
    _item(1, DownloadStatus.downloading, progress: 0.64),
    _item(2, DownloadStatus.queued),
    _item(3, DownloadStatus.failed, reason: DownloadFailureReason.network),
  ];
  const en = 'Artist';

  group('queue actions', () {
    testWidgets('phone: a bottom bar under the list', (tester) async {
      await pump(tester, queue: mixed);
      final bar = tester.getRect(find.byKey(_bottomBar));
      final list = tester.getRect(find.byType(ListView).first);
      expect(bar.top, greaterThanOrEqualTo(list.bottom));
      for (final key in [_pause, _retry, _clear]) {
        expect(
          tester.getRect(find.byKey(key)).top,
          greaterThanOrEqualTo(bar.top),
        );
      }
      expect(find.byTooltip('Retry All Failed Downloads'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: the bar clears the floating dock', (tester) async {
      await pump(tester, queue: mixed, dock: 76);
      expect(
        tester.getRect(find.byKey(_clear)).bottom,
        lessThanOrEqualTo(844 - 76),
      );
      expect(
        tester.getRect(find.byType(ListView).first).bottom,
        lessThan(844 - 76),
      );
    });

    testWidgets('Retry is absent without failed items', (tester) async {
      await pump(tester, queue: mixed.take(2).toList());
      expect(find.byKey(_retry), findsNothing);
      expect(find.byKey(_pause), findsOneWidget);
      expect(find.byKey(_clear), findsOneWidget);
    });

    testWidgets('wide: in the toolbar, the last ending on the measure edge', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(1280, 800),
        desktop: true,
        queue: mixed,
      );
      expect(find.byKey(_bottomBar), findsNothing);
      final strip = tester.getRect(find.byKey(_strip));
      expect(tester.getRect(find.byKey(_clear)).right, strip.right - 48);
      final field = tester.getRect(find.byType(TextField));
      expect(field.right, lessThan(tester.getRect(find.byKey(_pause)).left));
      expect(
        tester.getRect(find.byKey(_clear)).center.dy,
        closeTo(field.center.dy, 4),
      );
    });

    testWidgets('wide, large text: the buttons go under the field', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(900, 700),
        desktop: true,
        queue: mixed,
        textScale: 2,
      );
      expect(
        tester.getRect(find.byKey(_pause)).top,
        greaterThan(tester.getRect(find.byType(TextField)).bottom - 1),
      );
    });
  });

  group('folder hold card at large text (#1189)', () {
    for (final size in const [Size(390, 844), Size(844, 390)]) {
      for (final downloaded in [false, true]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()}, '
            '${downloaded ? 'Downloaded' : 'Queue'} tab', (tester) async {
          await pump(
            tester,
            size: size,
            queue: mixed.take(2).toList(),
            tracks: [_track(1), _track(2)],
            problem: DownloadFolderProblem.missing,
            textScale: 2,
          );
          if (downloaded) {
            await tester.tap(find.text('Downloaded'));
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
          // The tabs keep a usable share of the short screen, reachable by
          // scrolling when the card is taller than it.
          await tester.ensureVisible(
            find.byType(TabBarView, skipOffstage: false),
          );
          await tester.pump();
          expect(
            tester.getSize(find.byType(TabBarView)).height,
            greaterThanOrEqualTo(size.height > size.width ? 200 : 140),
          );
          final action = find.text('Use App Storage');
          await tester.ensureVisible(action);
          await tester.pump();
          expect(action.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  testWidgets('large text: empty tabs and a paused queue fit too (#1189)', (
    tester,
  ) async {
    for (final size in const [Size(390, 844), Size(844, 390)]) {
      for (final paused in [false, true]) {
        await pump(
          tester,
          size: size,
          queue: paused ? mixed : const [],
          paused: paused,
          problem: DownloadFolderProblem.missing,
          textScale: 2,
        );
        expect(tester.takeException(), isNull, reason: '$size $paused');
        await tester.tap(find.text('Downloaded'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size $paused');
        final choose = find.text('Choose folder');
        await tester.ensureVisible(choose);
        await tester.pump();
        expect(choose.hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });

  group('folder hold card leaves room for the tabs (#1468)', () {
    const banner = ValueKey<String>('downloadsFolderHoldBanner');
    final cases = <(Size, double, {bool paused, double keyboard})>[
      for (final scale in [1.0, 1.3, 2.0]) ...[
        (const Size(360, 640), scale, paused: false, keyboard: 0),
        (const Size(360, 640), scale, paused: true, keyboard: 0),
      ],
      for (final scale in [1.0, 1.3, 1.6, 2.0])
        (const Size(390, 844), scale, paused: true, keyboard: 336),
      (const Size(640, 360), 1.0, paused: false, keyboard: 0),
      (const Size(640, 360), 1.0, paused: true, keyboard: 0),
      (const Size(844, 390), 2.0, paused: false, keyboard: 0),
      (const Size(844, 390), 2.0, paused: true, keyboard: 0),
    ];
    for (final (size, scale, :paused, :keyboard) in cases) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()} x$scale'
          '${paused ? ' paused' : ''}${keyboard > 0 ? ' keyboard' : ''}', (
        tester,
      ) async {
        if (keyboard > 0) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          addTearDown(tester.view.resetViewInsets);
        }
        await pump(
          tester,
          size: size,
          queue: mixed,
          paused: paused,
          problem: DownloadFolderProblem.missing,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        if (size.width > size.height) {
          // Noticeable without scrolling.
          final title = find.descendant(
            of: find.byKey(banner),
            matching: find.byType(Text),
          );
          expect(tester.getRect(title.first).top, lessThan(size.height - 24));
        }
        await tester.ensureVisible(
          find.byType(TabBarView, skipOffstage: false),
        );
        await tester.pump();
        final row = find
            .byType(DownloadQueueItemTile, skipOffstage: false)
            .first;
        await tester.ensureVisible(row);
        await tester.pump();
        final list = find.ancestor(of: row, matching: find.byType(ListView));
        final visible = tester
            .getRect(row)
            .intersect(tester.getRect(list))
            .intersect(Offset.zero & Size(size.width, size.height - keyboard));
        expect(visible.height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('dragging the card reaches the rows and the bottom bar', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(360, 640),
        queue: [for (var i = 0; i < 30; i++) _item(i, DownloadStatus.queued)],
        songCount: 30,
        problem: DownloadFolderProblem.missing,
      );
      await tester.drag(find.byKey(banner), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(
        find.byType(DownloadQueueItemTile).hitTestable(),
        findsAtLeastNWidgets(1),
      );
      expect(find.byKey(_clear).hitTestable(), findsOneWidget);
    });

    testWidgets('keyboard focus never lands off screen', (tester) async {
      for (final size in const [Size(640, 360), Size(844, 390)]) {
        await pump(
          tester,
          size: size,
          queue: mixed,
          problem: DownloadFolderProblem.missing,
          textScale: size.width > 700 ? 2 : 1,
        );
        for (var i = 0; i < 40; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle(
            const Duration(milliseconds: 100),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 2),
          );
          final focus = FocusManager.instance.primaryFocus!;
          if (focus.context?.widget == null || focus is FocusScopeNode) {
            continue;
          }
          expect(
            (Offset.zero & size).overlaps(focus.rect),
            isTrue,
            reason: '$size step $i ${focus.context!.widget} ${focus.rect}',
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  });

  testWidgets('normal text: the whole hold card shows above the tabs', (
    tester,
  ) async {
    for (final size in const [Size(390, 844), Size(844, 390), Size(800, 360)]) {
      await pump(
        tester,
        size: size,
        queue: mixed,
        problem: DownloadFolderProblem.missing,
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('downloadsFolderHoldBanner')))
            .bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(TabBarView)).top),
      );
      expect(tester.takeException(), isNull);
    }
  });

  group('queue rows', () {
    testWidgets('subtitles: active, queued, failed', (tester) async {
      await pump(tester, queue: mixed);
      expect(find.text('$en 1 · 64%'), findsOneWidget);
      expect(find.text('$en 2 · Queued'), findsOneWidget);
      expect(
        find.text(
          'Failed · The connection was lost. Check your network and try again.',
        ),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('paused queue keeps the banner and queued rows', (
      tester,
    ) async {
      await pump(tester, queue: mixed.take(2).toList(), paused: true);
      expect(
        find.byKey(const ValueKey<String>('downloadsPausedBanner')),
        findsOneWidget,
      );
      // The card's Resume plus the toolbar toggle.
      expect(find.text('Resume'), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey<String>('downloadsPausedResume')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('downloadsPausedBanner')),
          matching: find.byIcon(Icons.close_rounded),
        ),
        findsNothing,
      );
      expect(find.text('$en 2 · Queued'), findsOneWidget);
    });

    testWidgets('wide: a SONG / STATUS table', (tester) async {
      await pump(
        tester,
        size: const Size(1280, 800),
        desktop: true,
        queue: mixed,
      );
      expect(find.text('Song'), findsOneWidget);
      expect(find.text('Status'), findsOneWidget);
      expect(find.text('64%'), findsOneWidget);
      expect(find.text('Queued'), findsOneWidget);
      // The status is no longer part of the artist line.
      expect(find.text('$en 1 · 64%'), findsNothing);
      final song = tester.getRect(find.text('Song'));
      final status = tester.getRect(find.text('Status'));
      expect(status.left, greaterThanOrEqualTo(song.right));
    });

    testWidgets('phone: the playing and failed rows keep their tints', (
      tester,
    ) async {
      await pump(tester, queue: mixed, playingSongId: 's2');
      final tiles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .where((t) => t.selectedTileColor != null || t.tileColor != null)
          .toList();
      final colors = Theme.of(tester.element(find.byType(ListTile).first))
          .colorScheme;
      final playing = tiles.firstWhere((t) => t.selected);
      expect(playing.selectedTileColor, colors.primary.withValues(alpha: 0.08));
      final failed = tiles.firstWhere(
        (t) => t.selectedTileColor == t.tileColor && !t.selected,
      );
      expect(failed.selectedTileColor, colors.error.withValues(alpha: 0.08));
    });

    testWidgets('wide: text cells merge, the button and long-press stay '
        'their own', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        size: const Size(1280, 800),
        desktop: true,
        queue: [
          _item(
            3,
            DownloadStatus.failed,
            reason: DownloadFailureReason.network,
          ),
        ],
      );
      final text = tester.getSemantics(find.text('Song 3'));
      expect(text.label, allOf(contains('Song 3'), contains('Failed')));
      expect(text.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      final button = tester.getSemantics(find.byTooltip('Retry Failed'));
      expect(button.getSemanticsData().tooltip, 'Retry Failed');
      expect(button.label, isNot(contains('Song 3')));
      expect(button.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      // The row itself carries the long-press (copy details) action.
      SemanticsNode? node = text;
      var found = false;
      while (node != null) {
        found |= node.getSemanticsData().hasAction(SemanticsAction.longPress);
        node = node.parent;
      }
      expect(found, isTrue);
      // No tap handler, so the row is no focus stop.
      expect(
        find.ancestor(of: find.text('Song 3'), matching: find.byType(InkWell)),
        findsNothing,
      );
      handle.dispose();
    });

    testWidgets('500 items stay lazy', (tester) async {
      await pump(
        tester,
        queue: [for (var i = 0; i < 500; i++) _item(i, DownloadStatus.queued)],
        songCount: 0,
      );
      expect(find.byType(ListTile).evaluate().length, lessThan(40));
    });

    testWidgets('empty queue and no search results', (tester) async {
      await pump(tester);
      expect(find.text('No Pending Downloads'), findsOneWidget);
      expect(find.byKey(_clear), findsNothing);
      await pump(tester, queue: mixed);
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump();
      expect(find.text('No results for "zzz"'), findsOneWidget);
      expect(find.byKey(_bottomBar), findsNothing);
    });
  });

  group('downloaded', () {
    testWidgets('wide: Format and Size columns and a ⋯ menu', (tester) async {
      await pump(
        tester,
        size: const Size(1280, 800),
        desktop: true,
        tracks: [_track(1), _track(2)],
      );
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();
      expect(find.text('Format'), findsOneWidget);
      expect(find.text('Size'), findsOneWidget);
      expect(find.text('FLAC'), findsNWidgets(2));
      expect(find.text(formatBytes(32 * 1024 * 1024)), findsNWidgets(2));
      await tester.tap(
        find.byKey(const ValueKey<String>('downloadsTrackMenu-s1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Play Now'), findsOneWidget);
    });

    testWidgets('phone: one FORMAT · size line, no table', (tester) async {
      await pump(tester, tracks: [_track(1)]);
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();
      expect(
        find.text('FLAC · ${formatBytes(32 * 1024 * 1024)}'),
        findsOneWidget,
      );
      expect(find.text('Format'), findsNothing);
    });

    testWidgets('empty', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();
      expect(find.text('No Downloaded Tracks'), findsOneWidget);
    });
  });

  testWidgets('content shares one 1200 measure at 1920', (tester) async {
    await pump(
      tester,
      size: const Size(1920, 1080),
      desktop: true,
      queue: mixed,
    );
    final strip = tester.getRect(find.byKey(_strip));
    expect(strip.width, 1200);
    expect(strip.center.dx, closeTo(960, 1));
    expect(
      tester.getRect(find.byType(ListView).first).width,
      lessThanOrEqualTo(1200),
    );
  });

  for (final problem in DownloadFolderProblem.values) {
    testWidgets('folder hold banner shows for ${problem.name}', (tester) async {
      await pump(tester, problem: problem);
      expect(
        find.byKey(const ValueKey<String>('downloadsFolderHoldBanner')),
        findsOneWidget,
      );
    });
  }

  // Tall viewports (the test font is wide): the cards' own wrapping is under test,
  // not how the queue tab's bottom bar shares a short screen at 2x text.
  for (final size in const [Size(320, 6000), Size(390, 6000)]) {
    testWidgets(
      'paused and folder hold cards show their full text at ${size.width.toInt()} '
      'with text scale 2',
      (tester) async {
        await pump(
          tester,
          size: size,
          textScale: 2,
          queue: mixed.take(2).toList(),
          paused: true,
          problem: DownloadFolderProblem.missing,
        );
        final l10n = lookupAppLocalizations(const Locale('en'));
        for (final message in [
          l10n.downloadsPausedBanner,
          downloadFolderProblemMessage(l10n, DownloadFolderProblem.missing),
        ]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(message),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: message);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the paused card fits a 390x844 phone at text scale 2', (
    tester,
  ) async {
    await pump(
      tester,
      size: const Size(390, 844),
      textScale: 2,
      queue: mixed.take(2).toList(),
      paused: true,
    );
    expect(find.byKey(const ValueKey('downloadsPausedBanner')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the paused card leaves the queue list the rest of the tab', (
    tester,
  ) async {
    await pump(tester, queue: mixed.take(2).toList());
    final listHeight = tester.getSize(find.byType(ListView).last).height;
    await pump(tester, queue: mixed.take(2).toList(), paused: true);
    final cardHeight = tester
        .getSize(find.byKey(const ValueKey('downloadsPausedBanner')))
        .height;
    expect(
      tester.getSize(find.byType(ListView).last).height,
      moreOrLessEquals(listHeight - cardHeight, epsilon: 17),
    );
  });

  testWidgets('status cards sit on the 16 dp edge of the list and search', (
    tester,
  ) async {
    await pump(
      tester,
      queue: mixed.take(2).toList(),
      paused: true,
      problem: DownloadFolderProblem.missing,
    );
    for (final key in ['downloadsPausedBanner', 'downloadsFolderHoldBanner']) {
      final card = find.descendant(
        of: find.byKey(ValueKey<String>(key)),
        matching: find.byType(MiniDockCard),
      );
      expect(tester.getRect(card).left, 16, reason: key);
      expect(tester.getRect(card).right, 390 - 16, reason: key);
    }
  });

  for (final busy in <bool>[false, true]) {
    testWidgets(
      'folder hold card has both actions, ${busy ? 'disabled while a '
                'folder change runs' : 'enabled'} and no close button',
      (tester) async {
        await pump(
          tester,
          problem: DownloadFolderProblem.missing,
          folderBusy: busy,
        );
        final card = find.byKey(
          const ValueKey<String>('downloadsFolderHoldBanner'),
        );
        expect(card, findsOneWidget);
        expect(find.byType(StatusCard), findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.byIcon(Icons.close_rounded)),
          findsNothing,
        );
        for (final label in ['Choose folder', 'Use App Storage']) {
          final button = tester.widget<TextButton>(
            find.ancestor(
              of: find.descendant(of: card, matching: find.text(label)),
              matching: find.byType(TextButton),
            ),
          );
          expect(button.onPressed == null, busy, reason: label);
        }
      },
    );
  }

  testWidgets('phone reading order: title, tabs, search, list, bar', (
    tester,
  ) async {
    await pump(tester, queue: mixed);
    double top(Finder f) => tester.getRect(f.first).top;
    final order = [
      top(find.text('Downloads')),
      top(find.byType(TabBar)),
      top(find.byType(ListTile)),
      top(find.byKey(_bottomBar)),
      top(find.byType(TextField)),
    ];
    expect(order, orderedEquals([...order]..sort()));
  });

  testWidgets('phone, large text on 320: tabs do not clip a label', (
    tester,
  ) async {
    await pump(tester, size: const Size(320, 640), textScale: 2);
    expect(tester.widget<TabBar>(find.byType(TabBar)).isScrollable, isTrue);
    // The manager has two tabs; settings left it.
    expect(tester.widget<TabBar>(find.byType(TabBar)).tabs, hasLength(2));
    for (final label in ['Queue', 'Downloaded']) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.byType(TabBar), matching: find.text(label)),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: label);
    }
  });

  testWidgets('phone, normal text on 390: tabs keep equal shares', (
    tester,
  ) async {
    // The test font is square, so shrink the labels to what a real phone font
    // measures: "Downloaded" then fits a third of 390 with room to spare.
    await pump(
      tester,
      size: const Size(390, 844),
      theme: testTheme().copyWith(
        tabBarTheme: const TabBarThemeData(labelStyle: TextStyle(fontSize: 6)),
      ),
    );
    expect(tester.widget<TabBar>(find.byType(TabBar)).isScrollable, isFalse);
  });

  for (final size in const [Size(320, 640), Size(390, 844)]) {
    for (final tab in ['Queue', 'Downloaded']) {
      testWidgets(
        'no overflow at text scale 2 on ${size.width.toInt()}: $tab',
        (tester) async {
          await pump(
            tester,
            size: size,
            queue: mixed,
            tracks: [_track(1), _track(2)],
            textScale: 2,
          );
          await tester.tap(find.text(tab));
          await tester.pumpAndSettle();
          final error = tester.takeException();
          expect(
            error is FlutterError
                ? error.toStringDeep().split('\n').take(14).join('\n')
                : error,
            isNull,
          );
        },
      );
    }
  }

  for (final dark in [false, true]) {
    testWidgets('builds in ${dark ? 'dark' : 'light'}', (tester) async {
      await pump(
        tester,
        size: const Size(1280, 800),
        desktop: true,
        queue: mixed,
        theme: testTheme(
          ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }

  group('phone restyle', () {
    testWidgets('narrow tabs: full-width indicator, no divider', (
      tester,
    ) async {
      await pump(tester, queue: mixed);
      final bar = tester.widget<TabBar>(find.byType(TabBar));
      expect(bar.indicatorSize, TabBarIndicatorSize.tab);
      expect(bar.dividerHeight, 0);
    });

    testWidgets('320x568 text 2.0: tabs keep every label, no overflow', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(320, 568),
        textScale: 2,
        queue: mixed,
      );
      final bar = tester.widget<TabBar>(find.byType(TabBar));
      expect(bar.isScrollable, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('progress track uses surfaceContainerHighest', (tester) async {
      await pump(tester, queue: mixed);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator).first,
      );
      final scheme = Theme.of(
        tester.element(find.byType(LinearProgressIndicator).first),
      ).colorScheme;
      expect(bar.backgroundColor, scheme.surfaceContainerHighest);
    });

    testWidgets('phone filter field is a pill; wide strip is not', (
      tester,
    ) async {
      await pump(tester, queue: mixed);
      expect(
        tester.widget<ListFilterField>(find.byType(ListFilterField)).pill,
        isTrue,
      );
      await pump(
        tester,
        size: const Size(1280, 800),
        desktop: true,
        queue: mixed,
      );
      expect(
        tester.widget<ListFilterField>(find.byType(ListFilterField)).pill,
        isFalse,
      );
      final tabs = tester.widget<TabBar>(
        find.descendant(of: find.byKey(_strip), matching: find.byType(TabBar)),
      );
      expect(tabs.indicatorSize, isNot(TabBarIndicatorSize.tab));
      expect(tabs.dividerHeight, isNull);
    });
  });
}

class _BusyFolderController extends CustomDownloadFolderController {
  @override
  CustomDownloadFolderState build() =>
      const CustomDownloadFolderState(busy: true);
}
