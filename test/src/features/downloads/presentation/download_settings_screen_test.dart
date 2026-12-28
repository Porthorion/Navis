import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/domain/download_preferences.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/diagnostics_presentation_controller.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _MockDownloadService extends Mock implements DownloadService {}

void main() {
  late NavisDatabase database;
  late _MockDownloadService service;
  late GoRouter router;
  final settingsPath = SettingsPage.downloads.location;

  setUp(() {
    database = createTestDatabase();
    service = _MockDownloadService();
    when(
      () => service.removeDownloadedTracks(
        any(),
        confirmed: any(named: 'confirmed'),
      ),
    ).thenAnswer((_) async => 0);
    when(() => service.ownDownloads(any()))
        .thenAnswer((_) async => <String, String>{});
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    DownloadFolderProblem? problem,
    DiagnosticsPresentationController? diagnostics,
    bool desktop = false,
  }) async {
    setAdaptiveTestViewport(tester, size);
    router = GoRouter(
      initialLocation: settingsPath,
      routes: <RouteBase>[
        GoRoute(
          path: settingsPath,
          builder: (context, state) => const DownloadSettingsScreen(),
          routes: <RouteBase>[
            GoRoute(
              path: AppRoutes.downloadsManageSegment,
              builder: (context, state) => const DownloadsScreen(),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    Widget wrap(Widget child) => diagnostics?.wrap(child) ?? child;
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadServiceProvider.overrideWithValue(service),
            downloadFolderProblemProvider.overrideWithValue(AsyncData(problem)),
            downloadQueueProvider.overrideWithValue(
              const AsyncData(<DownloadQueueTableData>[]),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              const AsyncData(<CachedTracksTableData>[]),
            ),
          ],
        ),
        child: wrap(
          MaterialApp.router(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: desktop,
                  viewportSize: size,
                  safePadding: EdgeInsets.zero,
                ),
                child: desktop
                    ? SettingsPaneScope(
                        pageColumn: 1280,
                        previewColumn: null,
                        child: child!,
                      )
                    : child!,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('/settings/downloads shows the settings; Open pushes the '
      'two-tab manager', (tester) async {
    await pump(tester);
    expect(find.byType(DownloadSettingsScreen), findsOneWidget);
    expect(find.byType(DownloadsScreen), findsNothing);
    expect(find.text('Quality'), findsOneWidget);
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('downloadsOpenManagerButton')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, AppRoutes.downloadsManage);
    expect(find.byType(DownloadsScreen), findsOneWidget);
    final tabs = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabs.tabs.length, 2);
    expect(find.text('Queue'), findsWidgets);
    expect(find.text('Downloaded'), findsWidgets);
  });

  testWidgets('Transcode Format is announced disabled at Original quality', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.runAsync(
      () => database.appSettingsDao.updateDownloadQuality(
        mode: DownloadQualityMode.original,
      ),
    );
    await pump(tester);
    await tester.pumpAndSettle();
    expect(
      find.semantics
          .byLabel('Transcode Format')
          .evaluate()
          .single
          .getSemanticsData()
          .flagsCollection
          .isEnabled,
      Tristate.isFalse,
    );
    handle.dispose();
  });

  testWidgets('quality and format are value rows that open the choice sheet, '
      'with no dropdown and no helper text', (tester) async {
    await pump(tester);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(
      find.text('Used for downloads below original quality'),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('downloadQualityMode')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('download-quality-192')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('downloadFormat')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('download-format-opus')));
    await tester.pumpAndSettle();

    final saved = await tester.runAsync(
      database.appSettingsDao.getDownloadQualityPreference,
    );
    expect(saved?.mode, DownloadQualityMode.transcode);
    expect(saved?.bitRate, 192);
    expect(saved?.format, 'opus');
  });

  testWidgets('Transcode Format is dimmed to 50% and cannot be opened at '
      'Original quality', (tester) async {
    await tester.runAsync(
      () => database.appSettingsDao.updateDownloadQuality(
        mode: DownloadQualityMode.original,
      ),
    );
    await pump(tester);
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('downloadFormat'));
    expect(
      tester
          .widget<Opacity>(
            find.descendant(of: row, matching: find.byType(Opacity)),
          )
          .opacity,
      0.5,
    );
    await tester.tap(row, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('download-format-mp3')), findsNothing);
  });

  group('Remove All Downloads', () {
    Future<void> tapRemoveAll(WidgetTester tester) async {
      final button = find.byKey(const ValueKey('downloadsRemoveAllButton'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('asks first, and cancel deletes nothing', (tester) async {
      await pump(tester);
      await tapRemoveAll(tester);
      expect(find.byType(Dialog), findsOneWidget);
      verifyNever(
        () => service.removeDownloadedTracks(
          any(),
          confirmed: any(named: 'confirmed'),
        ),
      );

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      verifyNever(
        () => service.removeDownloadedTracks(
          any(),
          confirmed: any(named: 'confirmed'),
        ),
      );
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('confirming removes exactly the permanent downloads once', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final (id, type) in <(String, CacheType)>[
          ('perm-a', CacheType.permanent),
          ('perm-b', CacheType.permanent),
          ('rolling', CacheType.rolling),
        ]) {
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: id,
              filePath: '/fake/$id.mp3',
              fileSize: 1,
              format: 'mp3',
              cacheType: type,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime(2026),
            ),
          );
        }
      });
      await pump(tester);
      await tapRemoveAll(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(FilledButton, 'Remove All Downloads'),
        ),
      );
      // The real in-memory database read needs real async time.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      final scope =
          verify(
                () => service.removeDownloadedTracks(
                  captureAny(),
                  confirmed: any(named: 'confirmed'),
                ),
              ).captured.single
              as Iterable<String>;
      expect(scope.toSet(), <String>{'perm-a', 'perm-b'});
    });
  });

  testWidgets('the folder hold banner shows on the settings page', (
    tester,
  ) async {
    await pump(tester, problem: DownloadFolderProblem.missing);
    expect(
      find.byKey(const ValueKey('downloadsFolderHoldBanner')),
      findsOneWidget,
    );
    // The folder controls it points at are open.
    final folderSwitch = find.byKey(
      const ValueKey('downloadsCustomFolderSwitch'),
    );
    await tester.scrollUntilVisible(folderSwitch, 200);
    expect(folderSwitch, findsOneWidget);
  });

  testWidgets('the Advanced group fits at 2x text on a phone', (tester) async {
    await pump(tester, textScale: 2);
    await tester.scrollUntilVisible(find.text('Advanced'), 200);
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    final tile = find.byKey(const ValueKey('downloadsConcurrentTile'));
    await tester.scrollUntilVisible(tile, 200);
    expect(tile, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('two columns at 1920 desktop: usage left, Advanced right', (
    tester,
  ) async {
    await pump(tester, size: const Size(1920, 1000), desktop: true);
    final storage = tester.getRect(
      find.byKey(const ValueKey('downloadsStorageCard')),
    );
    final advanced = tester.getRect(
      find.byKey(const ValueKey('downloadsAdvancedGroup')),
    );
    expect(advanced.left, greaterThan(storage.right));
    expect(advanced.top, closeTo(storage.top, 12));
    expect(tester.takeException(), isNull);
  });

  testWidgets('one column at 390', (tester) async {
    await pump(tester);
    final storage = tester.getRect(
      find.byKey(const ValueKey('downloadsStorageCard')),
    );
    await tester.scrollUntilVisible(find.text('Advanced'), 200);
    final advanced = tester.getRect(
      find.byKey(const ValueKey('downloadsAdvancedGroup')),
    );
    expect(advanced.left, lessThan(storage.right));
    expect(advanced.top, greaterThan(storage.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('diagnostics tab actions: settings checks the page, tabs need '
      'the manager', (tester) async {
    final root = Directory.systemTemp.createTempSync('navis_dl_diag_');
    addTearDown(() => root.deleteSync(recursive: true));
    final diagnostics = DiagnosticsPresentationController(
      artifactRoot: root,
      frameWaiter: () async {},
    );
    await pump(tester, diagnostics: diagnostics);
    await diagnostics.activateTrackControl(action: 'downloadsSettingsTab');
    await expectLater(
      diagnostics.activateTrackControl(action: 'downloadedTab'),
      throwsA(isA<DiagnosticsPresentationUnavailable>()),
    );

    router.go(AppRoutes.downloadsManage);
    await tester.pumpAndSettle();
    await diagnostics.activateTrackControl(action: 'downloadedTab');
    await tester.pumpAndSettle();
    final tabs = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabs.controller!.index, 1);
    await diagnostics.activateTrackControl(action: 'downloadsQueueTab');
    await tester.pumpAndSettle();
    expect(tabs.controller!.index, 0);
  });
}
