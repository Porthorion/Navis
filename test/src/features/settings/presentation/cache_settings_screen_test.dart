import 'package:navis/src/api/source_for.dart';

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_cache_manager/flutter_cache_manager.dart'
    show CacheManager, FileInfo;
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart'
    show AlbumsTableCompanion;
import 'package:navis/src/utils/connectivity.dart';

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart'
    show coverArtCacheKey, coverArtImageCacheKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/settings/presentation/cache_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_style_schemes.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('delete all presets requires confirmation and preserves values', (
    tester,
  ) async {
    final database = createTestDatabase();
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: [
          audioHandlerProvider.overrideWithValue(null),
          playbackAdjustmentCapabilitiesProvider.overrideWithValue(
            PlaybackAdjustmentCapabilities.android,
          ),
          rollingCacheStatsProvider.overrideWith(
            (ref) =>
                Stream.value(const CacheStats(trackCount: 0, totalBytes: 0)),
          ),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await database.appSettingsDao.updatePlaybackAdjustments(
      speed: 1.25,
      pitchSemitones: 2,
      selectedPresetId: 'old',
      presetsJson: '[{}]',
    );
    await database.appSettingsDao.updateAppearanceLooks(
      selectedLookId: 'look',
      looksJson: '[{}]',
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const CacheSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('deleteAllPresets')),
      400,
    );
    await tester.tap(find.byKey(const ValueKey('deleteAllPresets')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Your current speed, pitch and appearance values stay as they are.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      (await database.appSettingsDao.getSettings())!.playbackPresets,
      '[{}]',
    );
    await tester.tap(find.byKey(const ValueKey('deleteAllPresets')));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Delete All Presets');
    expect(
      tester.widget<FilledButton>(confirm).style!.backgroundColor!.resolve({}),
      Theme.of(tester.element(confirm)).colorScheme.error,
    );
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    final row = (await database.appSettingsDao.getSettings())!;
    expect(row.playbackPresets, '[]');
    expect(row.appearanceLooks, '[]');
    expect(row.playbackSpeed, 1.25);
    expect(row.playbackPitchSemitones, 2);
  });

  testWidgets('Clear Streaming Cache asks first and Cancel changes nothing', (
    tester,
  ) async {
    final database = createTestDatabase();
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          rollingCacheStatsProvider.overrideWith(
            (ref) =>
                Stream.value(const CacheStats(trackCount: 0, totalBytes: 0)),
          ),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await _pump(tester, container);

    final row = find.widgetWithText(ListTile, 'Clear Streaming Cache');
    final button = find.descendant(
      of: row,
      matching: find.widgetWithText(FilledButton, 'Clear'),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      find.text('Clear all cached streaming audio? This cannot be undone.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Clearing cache…'), findsNothing);
    expect(
      find.text('Clear all cached streaming audio? This cannot be undone.'),
      findsNothing,
    );
  });

  testWidgets('the usage hero sums streaming, cover art and downloads', (
    tester,
  ) async {
    final database = createTestDatabase();
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          rollingCacheStatsProvider.overrideWith(
            (ref) => Stream.value(
              const CacheStats(trackCount: 2, totalBytes: 1024 * 1024),
            ),
          ),
          permanentCacheStatsProvider.overrideWith(
            (ref) => Stream.value(
              const CacheStats(trackCount: 5, totalBytes: 2 * 1024 * 1024),
            ),
          ),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    // The cover art scan is real file I/O: point it at a directory holding
    // 512 bytes and let it finish outside fake time.
    final temp = Directory.systemTemp.createTempSync('navis-cache-hero-');
    File(p.join(temp.path, coverArtCacheKey, 'a.bin'))
        .createSync(recursive: true);
    File(p.join(temp.path, coverArtCacheKey, 'a.bin'))
        .writeAsBytesSync(List<int>.filled(512, 1));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => temp.path);
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      temp.deleteSync(recursive: true);
    });
    await _pump(tester, container);
    // Settings load, then the scan: each hop is real I/O.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    expect(find.text('3.0 MB in use'), findsOneWidget);
    expect(find.text('Streaming 1.0 MB'), findsOneWidget);
    expect(find.text('Cover art 512 B'), findsOneWidget);
    expect(find.text('Downloads 2.0 MB'), findsOneWidget);
  });

  for (final (name, seed, brightness, oled)
      in <(String, Color, Brightness, bool)>[
        ('white seed dark', const Color(0xFFFFFFFF), Brightness.dark, false),
        ('white seed oled', const Color(0xFFFFFFFF), Brightness.dark, true),
        ('grey seed dark', const Color(0xFF808080), Brightness.dark, false),
        ('white seed light', const Color(0xFFFFFFFF), Brightness.light, false),
        ('blue seed dark', const Color(0xFF3F7FD0), Brightness.dark, false),
      ]) {
    testWidgets('usage bar segments and legend dots are distinct: $name', (
      tester,
    ) async {
      final database = createTestDatabase();
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: <Override>[
            rollingCacheStatsProvider.overrideWith(
              (ref) => Stream.value(
                const CacheStats(trackCount: 2, totalBytes: 1024 * 1024),
              ),
            ),
            permanentCacheStatsProvider.overrideWith(
              (ref) => Stream.value(
                const CacheStats(trackCount: 5, totalBytes: 2 * 1024 * 1024),
              ),
            ),
          ],
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      final temp = Directory.systemTemp.createTempSync('navis-cache-hero-');
      File(p.join(temp.path, coverArtCacheKey, 'a.bin'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(512, 1));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => temp.path);
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        temp.deleteSync(recursive: true);
      });
      await _pump(
        tester,
        container,
        theme: ThemeData(
          colorScheme: buildStyledColorScheme(
            seed: seed,
            brightness: brightness,
            oled: oled,
          ),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      final bars = <Color>[];
      final dots = <Color>[];
      for (var i = 0; i < 3; i++) {
        bars.add(
          tester.widget<ColoredBox>(find.byKey(ValueKey('storageBar$i'))).color,
        );
        dots.add(
          (tester
                      .widget<Container>(find.byKey(ValueKey('storageDot$i')))
                      .decoration!
                  as BoxDecoration)
              .color!,
        );
      }
      expect(dots, bars, reason: 'each legend dot matches its bar segment');
      expect(
        bars,
        brightness == Brightness.dark
            ? const <Color>[
                Color(0xFF6D63FA),
                Color(0xFFFFFBE6),
                Color(0xFFC96A26),
              ]
            : const <Color>[
                Color(0xFF1B7B70),
                Color(0xFF101C36),
                Color(0xFF96692E),
              ],
        reason: 'fixed hexes, whatever the seed or look',
      );
      final track = tester
          .widget<ColoredBox>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('storageBar0')),
                  matching: find.byType(ColoredBox),
                )
                .first,
          )
          .color;
      expect(
        track,
        brightness == Brightness.dark
            ? const Color(0xFF2C2A2F)
            : const Color(0xFFD9D4CF),
      );
      // Cover art is 512 B of ~3 MB: still 8 dp wide, with 2 dp gaps and the
      // bar filling the width.
      final widths = [
        for (var i = 0; i < 3; i++)
          tester.getSize(find.byKey(ValueKey('storageBar$i'))).width,
      ];
      expect(widths[1], 8);
      for (var i = 0; i < 3; i++) {
        expect(tester.getSize(find.byKey(ValueKey('storageBar$i'))).height, 8);
      }
      final barBox = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const ValueKey('storageBar0')),
              matching: find.byType(LayoutBuilder),
            )
            .first,
      );
      expect(widths.reduce((a, b) => a + b) + 4, closeTo(barBox.width, 0.01));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('storageBar1'))).dx -
            tester.getTopRight(find.byKey(const ValueKey('storageBar0'))).dx,
        2,
      );
    });
  }

  group('storageSegmentWidths', () {
    double sum(List<double> w, int kept) =>
        w.fold<double>(0, (a, b) => a + b) + 2 * (kept - 1);

    test('three parts at 100 dp share the room after the gaps', () {
      final w = storageSegmentWidths(100, [50, 25, 25]);
      expect(w, [48.0, 24.0, 24.0]);
      expect(sum(w, 3), closeTo(100, 1e-9));
    });

    test('a tiny part is 8 dp and the largest pays for it', () {
      final w = storageSegmentWidths(300, [1000000, 1, 999999]);
      expect(w[1], 8);
      expect(sum(w, 3), closeTo(300, 1e-9));
      expect(w[0], greaterThan(8));
    });

    test('one part is the full width with no gap', () {
      expect(storageSegmentWidths(320, [0, 7, 0]), [0, 320, 0]);
    });

    test('all zero gives no segments', () {
      expect(storageSegmentWidths(320, [0, 0, 0]), [0, 0, 0]);
    });

    test('zero parts are dropped and get no gap', () {
      final w = storageSegmentWidths(200, [10, 0, 10]);
      expect(w, [99.0, 0, 99.0]);
    });

    test('a very narrow bar shares evenly instead of going negative', () {
      final w = storageSegmentWidths(20, [1, 1, 1]);
      expect(w.every((x) => x > 0), isTrue);
      expect(sum(w, 3), closeTo(20, 1e-9));
    });
  });

  testWidgets('clearing the cover art cache says what is happening', (
    tester,
  ) async {
    final database = createTestDatabase();
    final notices = AppNoticeController();
    addTearDown(notices.dispose);
    final gate = Completer<void>();
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          rollingCacheStatsProvider.overrideWith(
            (ref) =>
                Stream.value(const CacheStats(trackCount: 0, totalBytes: 0)),
          ),
          clearCoverArtCachesProvider.overrideWithValue(() => gate.future),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (_, child) =>
              AppNoticeScope(notifier: notices, child: child!),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const CacheSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear Cover Art Cache'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Clear Cover Art Cache'),
    );
    await tester.pump();

    expect(find.text('Clearing cache…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Clearing cache…'), findsNothing);
    // The cleared state is visible on the screen: no success toast.
    await tester.pump(const Duration(seconds: 8));
    expect(notices.notice, isNull);
  });

  testWidgets('shows an active write before completed cache totals update', (
    tester,
  ) async {
    final database = createTestDatabase();
    final statsController = StreamController<CacheStats>.broadcast();
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          rollingCacheStatsProvider.overrideWith(
            (ref) => statsController.stream,
          ),
          rollingCacheActivityProvider.overrideWith(
            _ActiveRollingCacheActivityController.new,
          ),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await statsController.close();
      await database.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const CacheSettingsScreen(),
        ),
      ),
    );
    statsController.add(const CacheStats(trackCount: 0, totalBytes: 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.textContaining('No cached tracks'), findsOneWidget);
    expect(find.text('Caching current track… 25%'), findsOneWidget);

    statsController.add(const CacheStats(trackCount: 1, totalBytes: 4096));
    container
        .read(rollingCacheActivityProvider.notifier)
        .update(const RollingCacheActivity.idle());
    await tester.pump();

    expect(find.textContaining('1 cached track'), findsOneWidget);
    expect(find.textContaining('Caching current track'), findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, -1000));
    await tester.pump();
    expect(find.text('Reset Caches & Rebuild Library'), findsOneWidget);
    expect(
      find.text(
        'Clear local streaming and artwork caches plus library metadata, then rebuild from the server. Downloaded music is kept.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('uses a focused workspace and Settings return path on desktop', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1280, 800));
    final database = createTestDatabase();
    final statsController = StreamController<CacheStats>.broadcast();
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          rollingCacheStatsProvider.overrideWith(
            (ref) => statsController.stream,
          ),
        ],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await statsController.close();
      await database.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: true,
              viewportSize: const Size(1280, 800),
              safePadding: EdgeInsets.zero,
            ),
            child: const CacheSettingsScreen(),
          ),
        ),
      ),
    );
    statsController.add(const CacheStats(trackCount: 0, totalBytes: 0));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Back'), findsOneWidget);
    expect(tester.getSize(find.byType(ListView)).width, 1040);
    await expectLater(
      find.byType(CacheSettingsScreen),
      matchesGoldenFile('goldens/cache_settings_desktop_workspace.png'),
    );
  });

  group('Pre-cache all album art', () {
    Future<_CountingCacheManager> run(
      WidgetTester tester, {
      required bool metered,
      bool? confirm,
      List<String> covers = const <String>['cover-1'],
      SourceFor Function()? sourceFor,
      void Function(ProviderContainer)? onDownload,
    }) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final database = createTestDatabase();
      await tester.runAsync(
        () => database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          for (final cover in covers)
            AlbumsTableCompanion.insert(
              id: 'album-$cover',
              name: cover,
              coverArt: Value(cover),
            ),
        ]),
      );
      await tester.runAsync(
        () => database.appSettingsDao.updateCoverArtCacheMaxObjects(0),
      );
      final manager = _CountingCacheManager();
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: <Override>[
            rollingCacheStatsProvider.overrideWith(
              (ref) =>
                  Stream.value(const CacheStats(trackCount: 0, totalBytes: 0)),
            ),
            subsonicApiProvider.overrideWithValue(
              SubsonicApiClient(
                idKey: '',
                baseUrl: 'https://example.com',
                authConfig: const SubsonicAuthConfig(
                  username: 'alice',
                  password: 'secret',
                  apiVersion: '1.16.1',
                ),
                enableLogging: false,
              ),
            ),
            coverArtCacheManagerProvider.overrideWithValue(manager),
            if (sourceFor != null)
              sourceForProvider.overrideWith((ref) => sourceFor()),
            syncNetworkPolicyProvider.overrideWithValue(
              resolveSyncNetworkPolicy(
                networkType: metered ? NetworkType.cellular : NetworkType.wifi,
                nativeMetered: null,
                backgroundSyncUnmeteredOnly: true,
              ),
            ),
          ],
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      manager.onDownload = () => onDownload?.call(container);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const CacheSettingsScreen(),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Pre-Cache All Album Art'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Pre-Cache All Album Art'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      if (confirm != null) {
        expect(find.text('Download Art on Mobile Data?'), findsOneWidget);
        await tester.tap(find.text(confirm ? 'Download Anyway' : 'Cancel'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
      } else {
        expect(find.text('Download Art on Mobile Data?'), findsNothing);
      }
      return manager;
    }

    testWidgets('mobile data asks first; Cancel downloads nothing', (
      tester,
    ) async {
      final manager = await run(tester, metered: true, confirm: false);
      expect(manager.downloads, 0);
    });

    testWidgets('mobile data downloads after confirming', (tester) async {
      final manager = await run(tester, metered: true, confirm: true);
      expect(manager.downloads, 1);
    });

    testWidgets('an unmetered link downloads without asking', (tester) async {
      final manager = await run(tester, metered: false);
      expect(manager.downloads, 1);
    });

    SubsonicApiClient? ownedBy(String idKey, String id) => sourceOf(
      id,
      api: SubsonicApiClient(
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
        idKey: idKey,
        readKnownIdKeys: () => {'key'},
      ),
    );

    testWidgets('covers no connected server owns are not offered', (
      tester,
    ) async {
      final manager = await run(
        tester,
        metered: true,
        covers: const <String>['12~key'],
        sourceFor: () =>
            (id) => ownedBy('', id),
      );
      expect(manager.downloads, 0);
    });

    testWidgets('the owner is asked with the raw id under the full key', (
      tester,
    ) async {
      final manager = await run(
        tester,
        metered: false,
        covers: const <String>['12~key'],
        sourceFor: () =>
            (id) => ownedBy('key', id),
      );
      final request = manager.requests.single;
      expect(Uri.parse(request.url).queryParameters['id'], '12');
      expect(request.key, coverArtImageCacheKey('12~key', 300));
    });

    testWidgets('a cover whose owner left during the run is skipped', (
      tester,
    ) async {
      var idKey = 'key';
      final manager = await run(
        tester,
        metered: false,
        covers: const <String>['12~key', '13~key'],
        sourceFor: () {
          final key = idKey;
          return (id) => ownedBy(key, id);
        },
        onDownload: (container) {
          idKey = '';
          container.invalidate(sourceForProvider);
        },
      );
      expect(manager.downloads, 1);
    });
  });
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const CacheSettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _ActiveRollingCacheActivityController
    extends RollingCacheActivityController {
  @override
  RollingCacheActivity build() => const RollingCacheActivity(
    status: RollingCacheActivityStatus.caching,
    songId: 'song-1',
    progress: 0.25,
  );
}

class _CountingCacheManager extends Fake implements CacheManager {
  int downloads = 0;
  final List<({String url, String? key})> requests =
      <({String url, String? key})>[];
  void Function()? onDownload;

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    downloads++;
    requests.add((url: url, key: key));
    onDownload?.call();
    throw Exception('not a real download');
  }
}
