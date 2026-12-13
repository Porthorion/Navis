import 'package:flutter/rendering.dart' show RenderSliverPadding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

/// DL1: on a portrait phone the Downloads search field lives in the bottom
/// dock card (like Settings and Search); wide pages keep it in the header.
const _queued = SongsTableData(
  id: 'queued-song',
  title: 'Queued Song',
  artistName: 'Artist',
  isProvisional: false,
  isExternal: false,
);
const _saved = SongsTableData(
  id: 'saved-song',
  title: 'Saved Song',
  artistName: 'Artist',
  isProvisional: false,
  isExternal: false,
);

SongsTableData _savedN(int i) => SongsTableData(
  id: 'saved-$i',
  title: 'Saved Song $i',
  artistName: 'Artist',
  isProvisional: false,
  isExternal: false,
);

void main() {
  late NavisDatabase database;
  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> pump(
    WidgetTester tester,
    Size size, {
    DockFrame? frame,
    double textScale = 1,
    Brightness brightness = Brightness.light,
    int savedCount = 1,
  }) async {
    setAdaptiveTestViewport(tester, size);
    Widget home = const DownloadsScreen();
    if (frame != null) {
      home = DockFrame(
        side: frame.side,
        bottom: frame.bottom,
        radius: frame.radius,
        miniHeight: frame.miniHeight,
        docked: frame.docked,
        child: home,
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            downloadQueueProvider.overrideWithValue(
              AsyncData(<DownloadQueueTableData>[
                DownloadQueueTableData(
                  id: 1,
                  songId: _queued.id,
                  status: DownloadStatus.queued,
                  progress: 0,
                  addedAt: DateTime(2026),
                  priority: 0,
                  retryCount: 0,
                ),
              ]),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              AsyncData(<CachedTracksTableData>[
                for (var i = 0; i < savedCount; i++)
                  CachedTracksTableData(
                    songId: i == 0 ? _saved.id : 'saved-$i',
                    filePath: '/tmp/saved-$i.mp3',
                    storageKind: 'filesystem',
                    fileSize: 1000000,
                    format: 'mp3',
                    bitRate: 320,
                    lastAccessedAt: DateTime(2026),
                    cacheType: CacheType.permanent,
                    downloadStatus: DownloadStatus.complete,
                  ),
              ]),
            ),
            downloadRelatedSongsProvider.overrideWith(
              (ref) => Stream.value({
                _queued.id: _queued,
                _saved.id: _saved,
                for (var i = 1; i < savedCount; i++) 'saved-$i': _savedN(i),
              }),
            ),
            songByIdProvider.overrideWith(
              (ref, id) => Stream.value(
                id == _queued.id
                    ? _queued
                    : id == _saved.id
                    ? _saved
                    : _savedN(int.parse(id.substring(6))),
              ),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(ThemeData(brightness: brightness)),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final dockCard = find.byKey(const ValueKey<String>('dockFieldCard'));
  final dockField = find.descendant(
    of: dockCard,
    matching: find.byType(TextField),
  );
  final headerField = find.byWidgetPredicate(
    (w) => w is ListFilterField && !w.inDock,
  );

  for (final size in const <Size>[Size(390, 844), Size(412, 915)]) {
    for (final scale in const <double>[1, 2]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'phone ${size.width.toInt()} text $scale ${brightness.name}: the '
          'search field is in the dock and filters both tabs',
          (tester) async {
            await pump(tester, size, textScale: scale, brightness: brightness);
            expect(dockField, findsOneWidget);
            expect(headerField, findsNothing);
            expect(find.byType(TextField), findsOneWidget);
            final card = tester.getRect(dockCard);
            expect(card.bottom, closeTo(size.height - 8, 0.01));

            // Queue tab (today's hint, kept).
            expect(find.text('Queued Song'), findsOneWidget);
            await tester.enterText(dockField, 'nomatch');
            await tester.pumpAndSettle();
            expect(find.text('Queued Song'), findsNothing);
            await tester.enterText(dockField, 'queued');
            await tester.pumpAndSettle();
            expect(find.text('Queued Song'), findsOneWidget);

            // Switching tabs keeps the query (as before the move).
            await tester.tap(find.text('Downloaded'));
            await tester.pumpAndSettle();
            expect(
              tester.widget<TextField>(dockField).controller!.text,
              'queued',
            );
            expect(find.text('Saved Song'), findsNothing);
            await tester.enterText(dockField, 'saved');
            await tester.pumpAndSettle();
            expect(find.text('Saved Song'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('the dock field keeps the per-tab placeholder and its clear '
      'button', (tester) async {
    await pump(tester, const Size(390, 844));
    expect(
      tester.widget<TextField>(dockField).decoration!.hintText,
      AppLocalizations.of(tester.element(dockField))!.downloadsQueueSearchHint,
    );
    await tester.enterText(dockField, 'zzz');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(dockField).controller!.text, isEmpty);
    await tester.tap(find.text('Downloaded'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(dockField).decoration!.hintText,
      AppLocalizations.of(tester.element(dockField))!.downloadsSearchHint,
    );
  });

  // The list end clears the card's halo; the flat Docked block has none.
  for (final docked in <bool>[false, true]) {
    testWidgets('Downloaded list end pad ${docked ? '0 (docked)' : 'halo'}', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(390, 844),
        frame: DockFrame(
          side: 12,
          bottom: 8,
          radius: 24,
          miniHeight: 0,
          docked: docked,
          child: const SizedBox.shrink(),
        ),
      );
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();
      final list = tester.renderObject<RenderSliverPadding>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(SliverPadding),
            )
            .first,
      );
      expect(
        list.resolvedPadding!.bottom,
        docked ? 0 : closeTo(kDockHaloReach, 0.01),
      );
    });
  }

  testWidgets('the shell-reported dock slot is not added to the list twice', (
    tester,
  ) async {
    final padding = FakeViewPadding(bottom: 76);
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    addTearDown(() {
      tester.view.resetPadding();
      tester.view.resetViewPadding();
    });
    await pump(tester, const Size(390, 844));
    await tester.tap(find.text('Downloaded'));
    await tester.pumpAndSettle();
    final list = tester.renderObject<RenderSliverPadding>(
      find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(SliverPadding),
          )
          .first,
    );
    expect(list.resolvedPadding!.bottom, closeTo(kDockHaloReach, 0.01));
  });

  // Rotating/resizing flips `inDock`; the Downloaded list keeps its place.
  for (final to in const <Size>[
    Size(844, 390),
    Size(580, 420),
    Size(700, 500),
  ]) {
    testWidgets('Downloaded scroll offset survives 390x844 -> '
        '${to.width.toInt()}x${to.height.toInt()}', (tester) async {
      await pump(tester, const Size(390, 844), savedCount: 60);
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();
      final scrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.drag(scrollable, const Offset(0, -580));
      await tester.pumpAndSettle();
      double offset() =>
          tester.state<ScrollableState>(scrollable).position.pixels;
      final before = offset();
      expect(before, greaterThan(300));
      setAdaptiveTestViewport(tester, to);
      await tester.pumpAndSettle();
      expect(offset(), closeTo(before, 0.01));
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpAndSettle();
      expect(offset(), closeTo(before, 0.01));
    });
  }

  // Touch landscape (no dock): the tab views see the Scaffold body's
  // MediaQuery (AppBar took the status bar, the body shrank for the
  // keyboard), not the raw window data.
  for (final to in const <Size>[Size(844, 390), Size(580, 420)]) {
    testWidgets('tab views get the Scaffold body MediaQuery at '
        '${to.width.toInt()}x${to.height.toInt()}', (tester) async {
      tester.view.padding = FakeViewPadding(top: 24, bottom: 20);
      tester.view.viewPadding = FakeViewPadding(top: 24, bottom: 20);
      tester.view.viewInsets = FakeViewPadding(bottom: 120);
      addTearDown(() {
        tester.view.resetPadding();
        tester.view.resetViewPadding();
        tester.view.resetViewInsets();
      });
      await pump(tester, to);
      final media = MediaQuery.of(tester.element(find.byType(ListView).first));
      expect(media.padding.top, 0);
      expect(media.viewInsets.bottom, 0);
      expect(media.viewPadding.bottom, lessThan(20));
    });
  }

  for (final size in const <Size>[
    Size(800, 1280),
    Size(1280, 800),
    Size(1920, 1080),
  ]) {
    testWidgets('wide ${size.width.toInt()}: the field stays in the header, '
        'no dock card', (tester) async {
      await pump(tester, size);
      expect(dockCard, findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
