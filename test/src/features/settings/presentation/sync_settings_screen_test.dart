import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/test_database.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import '../../../../helpers/test_theme.dart';

class _FakeLibrarySyncController extends LibrarySyncController {
  new({
    required this.stateValue,
    this.onSyncNow,
    this.onDiscardRepairCandidate,
  });

  final LibrarySyncState stateValue;
  final void Function({required bool allowMeteredBroadOverride})? onSyncNow;
  final Future<bool> Function()? onDiscardRepairCandidate;
  int repairCalls = 0;
  int cancelCalls = 0;
  HeldDeletionConfirmation? lastRepairConfirmation;
  bool? lastRepairMeteredOverride;

  @override
  LibrarySyncState build() => stateValue;

  @override
  Future<LibrarySyncState> syncIfStale() async => stateValue;

  @override
  void cancelSync() => cancelCalls++;

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async {
    onSyncNow?.call(allowMeteredBroadOverride: allowMeteredBroadOverride);
    return stateValue;
  }

  @override
  Future<LibrarySyncState> forceFullSync({
    bool allowMeteredBroadOverride = false,
  }) async => stateValue;

  @override
  Future<LibrarySyncState> syncUsingMobileData() {
    return syncNow(allowMeteredBroadOverride: true);
  }

  @override
  Future<bool> discardAwaitingRepairCandidate() async {
    return await (onDiscardRepairCandidate?.call() ?? false);
  }

  @override
  Future<LibrarySyncState> repairLibrary({
    bool allowMeteredBroadOverride = false,
    HeldDeletionConfirmation? confirmation,
  }) async {
    repairCalls++;
    lastRepairConfirmation = confirmation;
    lastRepairMeteredOverride = allowMeteredBroadOverride;
    return stateValue;
  }
}

const _wifiPolicy = SyncNetworkPolicy(
  networkType: NetworkType.wifi,
  isMetered: false,
  allowsBackgroundSync: true,
  allowsHardProbe: true,
  allowsInteractiveHydration: true,
);

const _meteredPolicy = SyncNetworkPolicy(
  networkType: NetworkType.cellular,
  isMetered: true,
  allowsBackgroundSync: false,
  allowsHardProbe: true,
  allowsInteractiveHydration: true,
);

const _defaultServer = ServerConfigModel(
  url: 'https://example.com',
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);

/// Pumps [SyncSettingsScreen] with the shared overrides and settles it.
///
/// Give either [state] (a controller that always reports it) or [controller]
/// for one with callbacks. A [router] hosts the screen inside GoRouter;
/// otherwise it is the plain home route.
Future<void> _pumpSyncSettings(
  WidgetTester tester,
  NavisDatabase database, {
  ServerConfigModel server = _defaultServer,
  LibrarySyncState? state,
  _FakeLibrarySyncController Function()? controller,
  SyncNetworkPolicy policy = _wifiPolicy,
  List<Override> extraOverrides = const <Override>[],
  GoRouter? router,
  AppNoticeController? notices,
  // A running sync shows an endless spinner, which never settles.
  bool settle = true,
}) async {
  assert(
    (state == null) != (controller == null),
    'Pass exactly one of state or controller.',
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...withTestDatabase(database),
        serverConfigStateProvider.overrideWithValue(AsyncData(server)),
        librarySyncControllerProvider.overrideWith(
          controller ?? () => _FakeLibrarySyncController(stateValue: state!),
        ),
        ...extraOverrides,
        syncNetworkPolicyProvider.overrideWith((_) => policy),
        backgroundSyncUnmeteredOnlyProvider.overrideWith((_) => true),
      ],
      child: router == null
          ? MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: notices == null
                  ? null
                  : (context, child) => AppNoticeScope(
                      notifier: notices,
                      child: Stack(
                        children: <Widget>[
                          child!,
                          // The error toast's Dismiss tooltip needs an Overlay, as in the shell.
                          Overlay(
                            initialEntries: [
                              OverlayEntry(
                                builder: (_) =>
                                    AppNoticeHost(controller: notices),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
              home: const SyncSettingsScreen(),
            )
          : MaterialApp.router(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              routerConfig: router,
            ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

/// Opens the collapsed "Sync details" group (and scrolls it into view).
Future<void> _openDetails(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Sync details'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.text('Sync details'));
  await tester.pump(const Duration(milliseconds: 600));
  // Bring the opened group's rows into the built range.
  await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
  await tester.pump();
}

void main() {
  testWidgets('unchanged probe keeps current freshness and the server notice', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final database = createTestDatabase();
    addTearDown(database.close);
    final repository = await seedSyncSession(database);
    const album = Album(id: 'incomplete', name: 'Incomplete', songCount: 2);
    final api = FakeLibrarySyncApi()
      ..fastPathPages[0] = [album]
      ..albumDetails[album.id] = album.copyWith(
        songs: [const Song(id: 'one', title: 'One', albumId: 'incomplete')],
      )
      ..indexes = Indexes(
        lastModified: FakeLibrarySyncApi.defaultIndexesCursor,
      );
    final engine = serialDriftEngine(
      api: api,
      database: database,
      repository: repository,
    );
    final first = await tester.runAsync(
      () => engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      ),
    );
    expect(first!.status, LibrarySyncStatus.succeeded);
    expect(first.onlyIncompleteAlbumDetails, isTrue);
    final probe = await tester.runAsync(engine.probeCatalog);
    await _pumpSyncSettings(
      tester,
      database,
      state: probe,
      server: (await repository.getActiveServer())!,
    );
    await _openDetails(tester);
    expect(find.textContaining(' • Current'), findsOneWidget);
    expect(find.textContaining('Verification Pending'), findsNothing);
    expect(
      find.textContaining('A server rescan usually fixes this.'),
      findsOneWidget,
    );
    expect(
      find.textContaining("1 album's track list couldn't be loaded"),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }, skip: !sqliteAvailable);

  for (final dateSource in [
    'initial catalog',
    'server sync',
    'state sync',
    'catalog update',
  ]) {
    testWidgets('last catalog date uses $dateSource evidence', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final database = createTestDatabase();
      addTearDown(database.close);
      final serverId = await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: 'https://example.com',
              username: 'alice',
              apiVersion: '1.16.1',
            ),
          );
      final initialDate = DateTime(2026, 2, 1, 12);
      final serverDate = DateTime(2026, 2, 2, 12);
      final stateDate = DateTime(2026, 2, 3, 12);
      final catalogDate = DateTime(2026, 2, 4, 12);
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(serverId),
          currentGeneration: const Value(1),
          initialCatalogUsableAt: Value(initialDate),
        ),
      );
      final expectedDate = switch (dateSource) {
        'catalog update' => catalogDate,
        'state sync' => stateDate,
        'server sync' => serverDate,
        _ => initialDate,
      };
      await _pumpSyncSettings(
        tester,
        database,
        server: _defaultServer.copyWith(
          id: serverId,
          lastSynced: dateSource == 'initial catalog' ? null : serverDate,
        ),
        state: LibrarySyncState(
          status: LibrarySyncStatus.idle,
          stage: LibrarySyncStage.idle,
          lastSyncedAt:
              dateSource == 'state sync' || dateSource == 'catalog update'
              ? stateDate
              : null,
          lastCatalogUpdatedAt: dateSource == 'catalog update'
              ? catalogDate
              : null,
        ),
      );
      await _openDetails(tester);
      final catalogTile = find.ancestor(
        of: find.text('Last Catalog Update'),
        matching: find.byType(ListTile),
      );
      final material = MaterialLocalizations.of(
        tester.element(find.byType(SyncSettingsScreen)),
      );
      expect(
        find.descendant(
          of: catalogTile,
          matching: find.textContaining(material.formatFullDate(expectedDate)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: catalogTile,
          matching: find.textContaining('Never synced'),
        ),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  }

  testWidgets('shows the latest destructive library change from the ledger', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final database = createTestDatabase();
    addTearDown(database.close);
    final serverId = await database
        .into(database.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
    await database.librarySyncDao.recordOperationLedgerEntry(
      serverId: serverId,
      operation: 'catalogPromotion',
      reason: 'validatedFullCandidate',
      occurredAt: DateTime.utc(2026, 2, 20, 12),
      details: const <String, Object?>{
        'removed': <String, int>{'artists': 3, 'albums': 4, 'songs': 5},
      },
    );
    // A later no-op promotion must not hide the last operation that actually
    // changed the offline catalog.
    await database.librarySyncDao.recordOperationLedgerEntry(
      serverId: serverId,
      operation: 'catalogPromotion',
      reason: 'validatedFullCandidate',
      occurredAt: DateTime.utc(2026, 2, 20, 13),
      details: const <String, Object?>{
        'removed': <String, int>{'artists': 0, 'albums': 0, 'songs': 0},
      },
    );

    await _pumpSyncSettings(
      tester,
      database,
      server: ServerConfigModel(
        id: serverId,
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      state: LibrarySyncState.idle(),
    );

    expect(find.byTooltip('Back'), findsOneWidget);
    expect(find.text('Last Library Change'), findsOneWidget);
    expect(
      find.text(
        'The last library update removed 3 artists, 4 albums and 5 songs.',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('desktop summarizes sync state without exposing server errors', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final database = createTestDatabase();
    addTearDown(database.close);

    await _pumpSyncSettings(
      tester,
      database,
      controller: () => _FakeLibrarySyncController(
        stateValue: LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.completed,
          errorMessage: 'HTTP 502 from a private server',
          planKind: LibrarySyncPlanKind.targetedHydration,
          planReason: 'resume targeted hydration',
          pendingWorkCount: 49,
          lastApplyDurationMs: 235,
          apiRequests: 2,
          lastRunBytes: 29696,
        ),
      ),
    );

    expect(
      find.text(
        'Could not refresh your library. Check your connection and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('HTTP 502 from a private server'), findsNothing);
    await _openDetails(tester);
    expect(find.text('Sync Plan'), findsOneWidget);
    expect(find.text('Pending Work'), findsOneWidget);
    expect(find.text('Catalog Update'), findsOneWidget);
    expect(find.text('Last Run'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  for (final (category, silent) in [
    ('databaseBusy', true),
    ('staleClient', true),
    ('sync', false),
  ]) {
    testWidgets(
      'a $category failure ${silent ? 'reads as waiting' : 'reads as failed'}',
      (tester) async {
        final database = createTestDatabase();
        addTearDown(database.close);

        await _pumpSyncSettings(
          tester,
          database,
          state: LibrarySyncState(
            status: LibrarySyncStatus.failed,
            stage: LibrarySyncStage.completed,
            failureCategory: category,
            errorMessage: silent ? '' : 'Metadata sync failed.',
          ),
        );

        await _openDetails(tester);
        expect(find.text('Last sync failed'), silent ? findsNothing : findsOne);
        expect(find.text('Sync deferred'), silent ? findsOne : findsNothing);
        expect(
          find.textContaining('Degraded domain'),
          silent ? findsNothing : findsOne,
        );
      },
    );
  }

  for (final status in [
    LibrarySyncStatus.running,
    LibrarySyncStatus.deferred,
  ]) {
    testWidgets('a carried databaseBusy category is hidden while $status', (
      tester,
    ) async {
      final database = createTestDatabase();
      addTearDown(database.close);

      await _pumpSyncSettings(
        tester,
        database,
        state: LibrarySyncState(
          status: status,
          stage: LibrarySyncStage.fetchingArtists,
          failureCategory: 'databaseBusy',
        ),
        settle: status != LibrarySyncStatus.running,
      );

      await _openDetails(tester);
      expect(find.textContaining('Degraded domain'), findsNothing);
    });
  }

  testWidgets('phone lists the plan and run facts as lines in Sync details', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final database = createTestDatabase();
    addTearDown(database.close);

    await _pumpSyncSettings(
      tester,
      database,
      controller: () => _FakeLibrarySyncController(
        stateValue: LibrarySyncState(
          status: LibrarySyncStatus.idle,
          stage: LibrarySyncStage.idle,
          planKind: LibrarySyncPlanKind.targetedHydration,
          planReason: 'resume targeted hydration',
          pendingWorkCount: 49,
          lastApplyDurationMs: 235,
          apiRequests: 2,
          lastRunBytes: 29696,
        ),
      ),
    );

    expect(find.text('49 resumable tasks pending'), findsNothing);
    await _openDetails(tester);
    expect(
      find.text('Strategy: targeted hydration — resume targeted hydration'),
      findsOneWidget,
    );
    expect(find.text('49 resumable tasks pending'), findsOneWidget);
    expect(find.text('Catalog applied in 235 ms'), findsOneWidget);
    expect(find.text('Last run: 2 requests • 29.0 KB'), findsOneWidget);
    expect(find.text('Sync Plan'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('Repair Library enters the required full-screen rebuild flow', (
    tester,
  ) async {
    final lastSynced = DateTime(2026, 2, 20);
    final database = createTestDatabase();
    addTearDown(database.close);
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => const SyncSettingsScreen(),
        ),
        GoRoute(
          path: '/library-rebuild',
          builder: (context, state) =>
              const Scaffold(body: Text('Required library rebuild')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await _pumpSyncSettings(
      tester,
      database,
      server: ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
        lastSynced: lastSynced,
      ),
      controller: () => _FakeLibrarySyncController(
        stateValue: LibrarySyncState(
          status: LibrarySyncStatus.idle,
          stage: LibrarySyncStage.idle,
          lastSyncedAt: lastSynced,
          nextRetryAt: DateTime(2026, 2, 20, 12),
        ),
      ),
      router: router,
    );

    expect(find.text('Sync Settings'), findsOneWidget);
    expect(find.textContaining('Scheduling…'), findsOneWidget);
    expect(find.text('Automatic Retry After Failure'), findsNothing);
    expect(find.text('Last Catalog Update'), findsNothing);
    expect(
      find.text('Background Sync Only on Unmetered Networks'),
      findsOneWidget,
    );
    expect(find.text('Sync Library Now'), findsOneWidget);
    expect(find.text('Repair Library'), findsOneWidget);
    expect(
      find.text(
        'Reconcile your local library with the server. Keeps downloads, streaming cache, and artwork.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Repair Library'));
    await tester.pumpAndSettle();

    // Ordinary repair starts in place; the user is never forced onto the
    // blocking rebuild screen.
    expect(find.text('Required library rebuild'), findsNothing);
    expect(router.routeInformationProvider.value.uri.path, '/');
    final controller =
        ProviderScope.containerOf(
              tester.element(find.byType(SyncSettingsScreen)),
            ).read(librarySyncControllerProvider.notifier)
            as _FakeLibrarySyncController;
    expect(controller.repairCalls, 1);
    expect(controller.lastRepairConfirmation, isNull);
    expect(controller.lastRepairMeteredOverride, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('shows sync deadlines in local time', (tester) async {
    final lastSynced = DateTime(2026, 2, 20);
    final database = createTestDatabase();
    addTearDown(database.close);
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => const SyncSettingsScreen(),
        ),
        GoRoute(
          path: '/library-rebuild',
          builder: (context, state) =>
              const Scaffold(body: Text('Required library rebuild')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await _pumpSyncSettings(
      tester,
      database,
      server: ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
        lastSynced: lastSynced,
      ),
      controller: () => _FakeLibrarySyncController(
        stateValue: LibrarySyncState(
          status: LibrarySyncStatus.idle,
          stage: LibrarySyncStage.idle,
          lastSyncedAt: lastSynced,
          nextAutomaticCheckAt: DateTime.utc(2026, 2, 20, 12),
        ),
      ),
      router: router,
    );

    final context = tester.element(find.byType(SyncSettingsScreen));
    final material = MaterialLocalizations.of(context);
    final local = DateTime.utc(2026, 2, 20, 12).toLocal();
    expect(
      find.textContaining(
        'Next check ${local.year == DateTime.now().year ? material.formatShortMonthDay(local) : material.formatShortDate(local)} '
        '${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('shows redacted Android background schedule state', (
    tester,
  ) async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final serverId = await database
        .into(database.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
    await database.librarySyncDao.setAndroidBackgroundSyncEnabled(
      serverId: serverId,
      enabled: true,
    );
    await database.librarySyncDao.writeAndroidBackgroundStatus(
      serverId: serverId,
      requestedIntervalMinutes: 60,
      workState: 'blocked',
      workerCompletedAt: DateTime.utc(2026, 8, 12, 10),
      workerResult: 'deferredPolicy',
    );

    await _pumpSyncSettings(
      tester,
      database,
      server: ServerConfigModel(
        id: serverId,
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      state: LibrarySyncState.idle(),
      extraOverrides: [
        androidBackgroundSyncAvailableProvider.overrideWith((_) => true),
      ],
    );

    expect(find.text('Android Background Sync'), findsOneWidget);
    expect(
      find.textContaining('Requested cadence: every 60 minutes'),
      findsOneWidget,
    );
    expect(find.text('Waiting for an unmetered network.'), findsOneWidget);
    expect(find.text('Outcome: deferred policy'), findsNothing);
    await _openDetails(tester);
    expect(find.text('Last Android Attempt'), findsOneWidget);
    expect(find.text('Outcome: deferred policy'), findsOneWidget);
    await database.librarySyncDao.writeAndroidBackgroundStatus(
      serverId: serverId,
      workerResult: 'deferredSetup',
    );
    await tester.pumpAndSettle();
    expect(find.text('Outcome: waiting for first setup'), findsOneWidget);
    await database.librarySyncDao.writeAndroidBackgroundStatus(
      serverId: serverId,
      workerResult: 'deferredPlayback',
    );
    await tester.pumpAndSettle();
    expect(find.text('Outcome: deferred playback'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('shows mobile data sync action when updates are deferred', (
    tester,
  ) async {
    var mobileSyncTriggered = false;
    final database = createTestDatabase();
    addTearDown(database.close);

    await _pumpSyncSettings(
      tester,
      database,
      controller: () => _FakeLibrarySyncController(
        stateValue: LibrarySyncState(
          status: LibrarySyncStatus.deferred,
          stage: LibrarySyncStage.completed,
          planKind: LibrarySyncPlanKind.deltaReconcile,
          updatesAvailable: true,
        ),
        onSyncNow: ({required allowMeteredBroadOverride}) {
          mobileSyncTriggered = true;
          expect(allowMeteredBroadOverride, isTrue);
        },
      ),
      policy: _meteredPolicy,
    );

    expect(
      find.textContaining('Library updates are available'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Sync Using Mobile Data'), findsOneWidget);

    await tester.tap(find.text('Sync Using Mobile Data'));
    await tester.pumpAndSettle();

    expect(mobileSyncTriggered, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets(
    'a scan-triggered promotion that waits shows no update notice or mobile-data action',
    (tester) async {
      final database = createTestDatabase();
      addTearDown(database.close);

      await _pumpSyncSettings(
        tester,
        database,
        controller: () => _FakeLibrarySyncController(
          stateValue: LibrarySyncState(
            status: LibrarySyncStatus.deferred,
            stage: LibrarySyncStage.completed,
            planKind: LibrarySyncPlanKind.catalogSnapshot,
            candidateStatus: 'collecting',
            scanDeferred: true,
          ),
          onSyncNow: ({required allowMeteredBroadOverride}) {},
        ),
        policy: _meteredPolicy,
      );

      expect(
        find.textContaining('Library updates are available'),
        findsNothing,
      );
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('Sync Using Mobile Data'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets('repair on metered network requires confirmation', (
    tester,
  ) async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => const SyncSettingsScreen(),
        ),
        GoRoute(
          path: '/library-rebuild',
          builder: (context, state) =>
              const Scaffold(body: Text('Required library rebuild')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await _pumpSyncSettings(
      tester,
      database,
      state: LibrarySyncState.idle(),
      policy: _meteredPolicy,
      router: router,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Repair Library'));
    await tester.pumpAndSettle();
    expect(find.text('Repair Library on Mobile Data?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');

    await tester.tap(find.text('Repair Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repair on Mobile Data'));
    await tester.pumpAndSettle();
    expect(find.text('Required library rebuild'), findsNothing);
    final controller =
        ProviderScope.containerOf(
              tester.element(find.byType(SyncSettingsScreen)),
            ).read(librarySyncControllerProvider.notifier)
            as _FakeLibrarySyncController;
    expect(controller.repairCalls, 1);
    expect(controller.lastRepairMeteredOverride, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets(
    'F4: a refused Discard says so instead of silently doing nothing',
    (tester) async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await _pumpSyncSettings(
        tester,
        database,
        controller: () => _FakeLibrarySyncController(
          stateValue: LibrarySyncState(
            status: LibrarySyncStatus.partial,
            stage: LibrarySyncStage.validatingCandidate,
            candidateGeneration: 12,
            candidateStatus: 'awaitingDeletionConfirmation',
            deletionCandidateCount: 531,
            deletionCandidateFingerprint: 'fp-531',
          ),
          onDiscardRepairCandidate: () async => false,
        ),
        notices: notices,
      );

      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard Repair Candidate'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard Repair Candidate').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(
          'The repair candidate could not be discarded. It may have changed or '
          'a sync may be running.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 7));
    },
  );

  testWidgets('G3: a hold that cannot be confirmed opens no deletion dialog', (
    tester,
  ) async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _pumpSyncSettings(
      tester,
      database,
      controller: () => _FakeLibrarySyncController(
        // Awaiting with a count, but no fingerprint: nothing to confirm.
        stateValue: LibrarySyncState(
          status: LibrarySyncStatus.partial,
          stage: LibrarySyncStage.validatingCandidate,
          candidateGeneration: 12,
          candidateStatus: 'awaitingDeletionConfirmation',
          deletionCandidateCount: 531,
        ),
      ),
      server: _defaultServer.copyWith(id: 7),
    );

    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repair Library'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm Library Repair'), findsNothing);
    final controller =
        ProviderScope.containerOf(
              tester.element(find.byType(SyncSettingsScreen)),
            ).read(librarySyncControllerProvider.notifier)
            as _FakeLibrarySyncController;
    expect(controller.repairCalls, 1);
    expect(controller.lastRepairConfirmation, isNull);
  });

  testWidgets('repair requires confirmation before applying server deletions', (
    tester,
  ) async {
    var candidateDiscarded = false;
    final database = createTestDatabase();
    addTearDown(database.close);
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => const SyncSettingsScreen(),
        ),
        GoRoute(
          path: '/library-rebuild',
          builder: (context, state) =>
              const Scaffold(body: Text('Required library rebuild')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await _pumpSyncSettings(
      tester,
      database,
      controller: () => _FakeLibrarySyncController(
        stateValue: LibrarySyncState(
          status: LibrarySyncStatus.partial,
          stage: LibrarySyncStage.validatingCandidate,
          candidateGeneration: 12,
          candidateStatus: 'awaitingDeletionConfirmation',
          deletionCandidateCount: 531,
          deletionCandidateFingerprint: 'fp-531',
        ),
        onDiscardRepairCandidate: () async {
          candidateDiscarded = true;
          return true;
        },
      ),
      server: _defaultServer.copyWith(id: 7),
      router: router,
    );

    expect(
      find.textContaining('531 items the server no longer has are waiting'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Discard Repair Candidate'), findsOneWidget);
    await tester.tap(find.text('Discard Repair Candidate'));
    await tester.pumpAndSettle();
    expect(find.text('Discard Pending Library Repair?'), findsOneWidget);
    expect(candidateDiscarded, isFalse);
    await tester.tap(find.text('Discard Repair Candidate').last);
    await tester.pumpAndSettle();
    expect(candidateDiscarded, isTrue);

    await tester.tap(find.text('Repair Library'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm Library Repair'), findsOneWidget);
    expect(
      find.textContaining('server no longer reports 531 items'),
      findsOneWidget,
    );
    expect(router.routeInformationProvider.value.uri.path, '/');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');

    await tester.tap(find.text('Repair Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply Library Repair'));
    await tester.pumpAndSettle();
    expect(find.text('Required library rebuild'), findsNothing);
    final controller =
        ProviderScope.containerOf(
              tester.element(find.byType(SyncSettingsScreen)),
            ).read(librarySyncControllerProvider.notifier)
            as _FakeLibrarySyncController;
    expect(controller.repairCalls, 1);
    // The dialog's confirmation carries exactly what it showed.
    expect(controller.lastRepairConfirmation?.serverId, 7);
    expect(controller.lastRepairConfirmation?.generation, 12);
    expect(controller.lastRepairConfirmation?.count, 531);
    expect(controller.lastRepairConfirmation?.fingerprint, 'fp-531');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  group('pending album details', () {
    const key = ValueKey<String>('sync-settings-pending-album-details');

    Future<void> pumpWithState(
      WidgetTester tester,
      LibrarySyncState state,
    ) async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        state: state,
        settle: !state.isRunning,
      );
      await _openDetails(tester);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      });
    }

    testWidgets('reports the idle hydration backlog', (tester) async {
      await pumpWithState(
        tester,
        LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          lastSyncedAt: DateTime(2026, 10, 7, 8),
          pendingHydrationCount: 3,
        ),
      );

      expect(find.byKey(key), findsOneWidget);
      expect(
        find.text(
          "3 albums' track lists haven't been fetched yet. They load when "
          'you open them or during upcoming checks.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('blames incomplete server details when they remain', (
      tester,
    ) async {
      await pumpWithState(
        tester,
        LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          lastSyncedAt: DateTime(2026, 10, 7, 8),
          pendingHydrationCount: 1,
          onlyIncompleteAlbumDetails: true,
        ),
      );

      expect(find.byKey(key), findsOneWidget);
      expect(
        find.textContaining('A server rescan usually fixes this.'),
        findsOneWidget,
      );
      expect(
        find.textContaining("1 album's track list couldn't be loaded"),
        findsOneWidget,
      );
    });

    testWidgets('stays hidden without a backlog', (tester) async {
      await pumpWithState(
        tester,
        LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          lastSyncedAt: DateTime(2026, 10, 7, 8),
          pendingHydrationCount: 0,
        ),
      );

      expect(find.byKey(key), findsNothing);
    });

    testWidgets('stays hidden while a sync runs', (tester) async {
      await pumpWithState(
        tester,
        const LibrarySyncState(
          status: LibrarySyncStatus.running,
          stage: LibrarySyncStage.fetchingSongs,
          pendingHydrationCount: 3,
        ),
      );

      expect(find.byKey(key), findsNothing);
    });
  });

  group('redesigned page', () {
    void phone(WidgetTester tester, [Size size = const Size(390, 844)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }

    _FakeLibrarySyncController controllerOf(WidgetTester tester) =>
        ProviderScope.containerOf(
              tester.element(find.byType(SyncSettingsScreen)),
            ).read(librarySyncControllerProvider.notifier)
            as _FakeLibrarySyncController;

    testWidgets('idle: hero, Automatic Sync and Library; details stay shut', (
      tester,
    ) async {
      phone(tester, const Size(390, 1100));
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        state: LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          lastSyncedAt: DateTime(2026, 2, 20, 9, 41),
          lastCheckedAt: DateTime(2026, 2, 20, 9, 41),
          nextAutomaticCheckAt: DateTime(2026, 2, 20, 10, 41),
        ),
      );

      expect(find.text('Last sync succeeded'), findsOneWidget);
      expect(find.textContaining('Last checked'), findsOneWidget);
      expect(find.textContaining('Next check'), findsOneWidget);
      expect(find.text('Sync Library Now'), findsOneWidget);
      expect(find.text('Automatic Sync'), findsOneWidget);
      expect(find.text('Auto-Sync Interval'), findsOneWidget);
      expect(find.text('Every hour'), findsOneWidget);
      expect(
        find.text('Background Sync Only on Unmetered Networks'),
        findsOneWidget,
      );
      expect(find.text('Library'), findsOneWidget);
      expect(find.text('Repair Library'), findsOneWidget);
      expect(find.text('Sync details'), findsOneWidget);
      // Only what applies shows: no Retry, Cancel, Discard or Android row.
      for (final text in [
        'Retry',
        'Cancel',
        'Sync Using Mobile Data',
        'Discard Repair Candidate',
        'Android Background Sync',
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      // The old card chrome is gone and details start collapsed.
      expect(find.text('Current Sync Status'), findsNothing);
      expect(find.byType(Card), findsNothing);
      expect(find.text('Last Catalog Update'), findsNothing);
      expect(find.text('Starred and Playlist Headers'), findsNothing);
      await _openDetails(tester);
      expect(find.text('Last Catalog Update'), findsOneWidget);
      expect(find.text('Starred and Playlist Headers'), findsOneWidget);
      // Non-Android: no worker rows in the details either.
      expect(find.text('Last Android Attempt'), findsNothing);

      await unmount(tester);
    });

    testWidgets('the interval row opens a radio list and saves the pick', (
      tester,
    ) async {
      phone(tester);
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        state: const LibrarySyncState.idle(),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SyncSettingsScreen)),
      );
      expect(container.read(syncIntervalMinutesProvider), 60);

      await tester.tap(find.text('Auto-Sync Interval'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'How often the library syncs automatically in the background.',
        ),
        findsOneWidget,
      );
      expect(find.byType(RadioListTile<int>), findsNWidgets(7));
      expect(find.text('Every 15 minutes'), findsOneWidget);
      expect(find.text('Manual Only'), findsOneWidget);

      // Picking the current choice only closes the sheet.
      await tester.tap(find.byKey(const ValueKey<String>('sync-interval-60')));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<int>), findsNothing);
      expect(container.read(syncIntervalMinutesProvider), 60);

      await tester.tap(find.text('Auto-Sync Interval'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('sync-interval-360')));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<int>), findsNothing);
      expect(container.read(syncIntervalMinutesProvider), 360);
      expect(find.text('Every 6 hours'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('details show the automatic retry time once one is due', (
      tester,
    ) async {
      phone(tester);
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        state: LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.completed,
          errorMessage: 'HTTP 502',
          nextRetryAt: DateTime(2026, 2, 20, 12),
        ),
      );
      expect(find.text('Automatic Retry After Failure'), findsNothing);
      await _openDetails(tester);
      expect(find.text('Automatic Retry After Failure'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('the interval popover opens next to its row on desktop', (
      tester,
    ) async {
      phone(tester, const Size(1200, 900));
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        state: const LibrarySyncState.idle(),
      );
      final row = tester.getRect(
        find.byKey(const ValueKey<String>('sync-settings-interval')),
      );
      await tester.tap(find.text('Auto-Sync Interval'));
      await tester.pumpAndSettle();
      final pop = tester.getRect(find.byType(RadioListTile<int>).first);
      expect(
        pop.top,
        greaterThan(row.top),
        reason: 'below the row, not pinned to the top',
      );
      expect(find.byType(RadioListTile<int>), findsNWidgets(7));

      await unmount(tester);
    });

    testWidgets('running: Cancel replaces Sync Now and Repair is disabled', (
      tester,
    ) async {
      phone(tester);
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        controller: () => _FakeLibrarySyncController(
          stateValue: const LibrarySyncState(
            status: LibrarySyncStatus.running,
            stage: LibrarySyncStage.fetchingArtists,
          ),
        ),
        settle: false,
      );

      expect(find.text('Syncing library metadata...'), findsOneWidget);
      expect(find.text('Sync Library Now'), findsNothing);
      expect(find.text('Repairing library...'), findsOneWidget);
      await tester.tap(find.text('Repairing library...'), warnIfMissed: false);
      await tester.pump();
      expect(controllerOf(tester).repairCalls, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(controllerOf(tester).cancelCalls, 1);

      await unmount(tester);
    });

    testWidgets('failed: Retry leads, Sync Library Now stays beside it', (
      tester,
    ) async {
      phone(tester);
      var syncs = 0;
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        controller: () => _FakeLibrarySyncController(
          stateValue: LibrarySyncState(
            status: LibrarySyncStatus.failed,
            stage: LibrarySyncStage.completed,
            errorMessage: 'HTTP 502',
            lastCheckedAt: DateTime(2026, 2, 20, 9, 41),
          ),
          onSyncNow: ({required allowMeteredBroadOverride}) => syncs++,
        ),
      );

      expect(find.text('Last sync failed'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Sync Library Now'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(syncs, 1);

      await unmount(tester);
    });

    testWidgets('deletion pending: a card with Review, plus the Discard row', (
      tester,
    ) async {
      phone(tester);
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        controller: () => _FakeLibrarySyncController(
          stateValue: const LibrarySyncState(
            status: LibrarySyncStatus.partial,
            stage: LibrarySyncStage.validatingCandidate,
            candidateGeneration: 12,
            candidateStatus: 'awaitingDeletionConfirmation',
            deletionCandidateCount: 42,
            deletionCandidateFingerprint: 'fp-42',
          ),
        ),
        server: _defaultServer.copyWith(id: 7),
      );

      expect(find.text('Sync paused with work remaining'), findsOneWidget);
      expect(find.byType(StatusCard), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(StatusCard),
          matching: find.textContaining('42 items the server no longer has'),
        ),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Discard Repair Candidate'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Discard Repair Candidate'), findsOneWidget);
      // The card carries the message; the details do not repeat it.
      await _openDetails(tester);
      expect(
        find.textContaining('42 items the server no longer has'),
        findsOneWidget,
      );
      expect(find.textContaining('Prepared library update'), findsNothing);

      // Review is the Repair flow's own confirmation.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
      await tester.pump();
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm Library Repair'), findsOneWidget);
      await tester.tap(find.text('Apply Library Repair'));
      await tester.pumpAndSettle();
      expect(controllerOf(tester).repairCalls, 1);
      expect(controllerOf(tester).lastRepairConfirmation?.count, 42);

      await unmount(tester);
    });

    testWidgets('wide: the glyph leads, and the four metrics share a row', (
      tester,
    ) async {
      phone(tester, const Size(1200, 900));
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        state: LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          lastSyncedAt: DateTime(2026, 2, 20, 9, 41),
          planKind: LibrarySyncPlanKind.fullRepair,
          planReason: 'catalog snapshot',
          pendingWorkCount: 3,
          lastApplyDurationMs: 1234,
          apiRequests: 128,
          lastRunBytes: 4404019,
        ),
      );

      final glyph = find.byIcon(Icons.check_circle_outline_rounded);
      expect(glyph, findsOneWidget);
      expect(
        tester.getCenter(glyph).dx,
        lessThan(tester.getTopLeft(find.text('Last sync succeeded')).dx),
      );
      expect(
        tester.getTopLeft(find.text('Last sync succeeded')).dy,
        lessThan(tester.getTopLeft(find.text('Sync Library Now')).dy),
      );
      await _openDetails(tester);
      final tops = <double>{
        for (final label in [
          'Sync Plan',
          'Pending Work',
          'Catalog Update',
          'Last Run',
        ])
          tester.getTopLeft(find.text(label)).dy,
      };
      expect(tops, hasLength(1), reason: 'one row of four');

      await unmount(tester);
    });

    testWidgets('320 wide at 2x text: every state lays out without overflow', (
      tester,
    ) async {
      phone(tester, const Size(320, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = createTestDatabase();
      addTearDown(database.close);
      await _pumpSyncSettings(
        tester,
        database,
        controller: () => _FakeLibrarySyncController(
          stateValue: const LibrarySyncState(
            status: LibrarySyncStatus.failed,
            stage: LibrarySyncStage.completed,
            errorMessage: 'HTTP 502',
            updatesAvailable: true,
            candidateStatus: 'awaitingDeletionConfirmation',
            deletionCandidateCount: 42,
            planKind: LibrarySyncPlanKind.fullRepair,
            pendingWorkCount: 3,
          ),
        ),
        policy: _meteredPolicy,
        extraOverrides: [
          androidBackgroundSyncAvailableProvider.overrideWith((_) => true),
        ],
      );
      await tester.scrollUntilVisible(
        find.text('Auto-Sync Interval'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Auto-Sync Interval'));
      await tester.pump();
      await tester.tap(find.text('Auto-Sync Interval'));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<int>), findsNWidgets(7));
      // The sheet scrolls: the last choice is reachable at 2x text.
      final last = find.byKey(const ValueKey<String>('sync-interval-720'));
      await tester.ensureVisible(last);
      await tester.pump();
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<int>), findsNothing);
      await _openDetails(tester);
      expect(tester.takeException(), isNull);

      await unmount(tester);
    });
  });

  group('Unavailable Items entry', () {
    Future<void> seed(WidgetTester tester, int pending) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 2400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final database = createTestDatabase();
      addTearDown(database.close);
      final serverId = await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: 'https://example.com',
              username: 'alice',
              apiVersion: '1.16.1',
            ),
          );
      for (var i = 0; i < pending; i++) {
        await database.librarySyncDao.recordRecoveryReview(
          serverId: serverId,
          entityType: 'song',
          oldId: 'gone-$i',
          savedTitle: 'Gone $i',
          reason: 'missingFromCatalog',
        );
      }
      await _pumpSyncSettings(
        tester,
        database,
        server: ServerConfigModel(
          id: serverId,
          url: 'https://example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        state: const LibrarySyncState.idle(),
      );
    }

    testWidgets('is not listed on Sync, even with items waiting (it is a '
        'top-level Settings entry)', (tester) async {
      await seed(tester, 2);
      expect(find.textContaining('Unavailable Items'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  }, skip: !sqliteAvailable);
}
