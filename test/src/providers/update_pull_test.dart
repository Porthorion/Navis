import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/settings/data/update_check_store.dart';
import 'package:navis/src/features/settings/data/update_install_mode.dart';
import 'package:navis/src/features/settings/data/update_repository.dart';
import 'package:navis/src/features/settings/data/update_service.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/update_delivery.dart';
import 'package:navis/src/features/settings/domain/update_info.dart';
import 'package:navis/src/features/settings/presentation/update_pull_check.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart'
    show debugDesktopRuntimeOverride;

import '../../helpers/reachability_fakes.dart';

class _Sync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async => state;
}

class _Store extends UpdateCheckStore {
  new({this.allowAutomatic = false});

  @override
  Future<bool> selectSource(String identity) async => false;

  /// Whether an unforced (automatic) check passes the throttle, so tests can
  /// observe the provider re-running without a manual request.
  final bool allowAutomatic;
  final forces = <bool>[];
  String? notifiedVersion;
  final recordedNotices = <String>[];

  @override
  Future<String?> readNotifiedVersion() async => notifiedVersion;

  @override
  Future<void> recordNotifiedVersion(String version) async {
    notifiedVersion = version;
    recordedNotices.add(version);
  }

  @override
  Future<bool> shouldCheck({bool force = false}) async {
    forces.add(force);
    return force || allowAutomatic;
  }
}

class _Repository extends UpdateRepository {
  new(this.store, this.result);
  final _Store store;
  final Completer<UpdateInfo?> result;

  @override
  Future<UpdateInfo?> checkForUpdate({
    String? updateChannel,
    bool forceCheck = false,
  }) async {
    if (!await store.shouldCheck(force: forceCheck)) return null;
    return await result.future;
  }
}

/// Build 43 is cached and its file is gone; a forced check behind [gate] finds 44.
class _PrunedRepository extends UpdateRepository {
  Completer<void>? gate;

  @override
  Future<UpdateInfo?> checkForUpdate({
    String? updateChannel,
    bool forceCheck = false,
  }) async {
    final fresh = forceCheck && gate != null;
    if (fresh) await gate!.future;
    final build = fresh ? 44 : 43;
    return UpdateInfo(
      tagName: 'v1.5.$build',
      buildNumber: build,
      htmlUrl: _update.htmlUrl,
      delivery: _update.delivery,
      downloadUrl: 'https://example.invalid/$build.apk',
      sha256: null,
      size: null,
    );
  }
}

class _GoneService extends UpdateService {
  // The host's install mode must not decide whether a download starts.
  @override
  bool canApplyUpdate(UpdateInstallMode mode) => true;

  @override
  Future<String> downloadArtifact(
    UpdateInfo info, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final request = RequestOptions(path: info.downloadUrl!);
    throw DioException.badResponse(
      statusCode: 404,
      requestOptions: request,
      response: Response<void>(requestOptions: request, statusCode: 404),
    );
  }
}

const _update = UpdateInfo(
  tagName: 'v1.5.1',
  htmlUrl: 'https://navis.porthorion.com/releases/v1.5.1',
  delivery: UpdateDelivery.selfUpdate,
  sha256: null,
  size: null,
);

void main() {
  var clock = DateTime.utc(2026, 10, 16, 12);
  for (final outcome in ['update', 'none', 'error', 'disposed']) {
    testWidgets(
      'Library pull resolves $outcome without waiting for the check',
      (tester) async {
        final result = Completer<UpdateInfo?>();
        final store = _Store();
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        Future<void>? pull;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appSettingsProvider.overrideWithValue(
                const AsyncData(AppSettingsModel.defaults()),
              ),
              librarySyncControllerProvider.overrideWith(_Sync.new),
              updateServiceProvider.overrideWithValue(UpdateService()),
              updateCheckStoreProvider.overrideWithValue(store),
              updateRepositoryProvider.overrideWithValue(
                _Repository(store, result),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AppNoticeScope(
                notifier: notices,
                child: Consumer(
                  builder: (context, ref, _) => TextButton(
                    onPressed: () => pull = triggerLibrarySyncFromPull(ref),
                    child: const Text('Pull'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pull'));
        await tester.pump();
        await pull;
        expect(result.isCompleted, isFalse);
        expect(store.forces, [true]);
        expect(notices.notice, isNull);
        if (outcome == 'disposed') await tester.pumpWidget(const SizedBox());
        if (outcome == 'error') {
          result.completeError(StateError('offline'));
        } else {
          result.complete(outcome == 'none' ? null : _update);
        }
        await tester.pump();
        await tester.pump();
        if (outcome == 'update') {
          expect(notices.notice?.message, 'Update available');
          expect(notices.notice?.level, AppNoticeLevel.info);
          expect(notices.notice?.onAction, isNotNull);
          notices.notice!.onAction!();
          await tester.pumpAndSettle();
          expect(find.text('Update Available'), findsOneWidget);
        } else {
          expect(notices.notice, isNull);
        }
        notices.dismiss();
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  test(
    'a non-sideload iOS build never runs an update check, even when forced',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final store = _Store(allowAutomatic: true);
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          updateCheckStoreProvider.overrideWithValue(store),
          updateRepositoryProvider.overrideWithValue(
            _Repository(store, Completer<UpdateInfo?>()..complete(_update)),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(updateProvider, (_, _) {});
      container.read(updateForceCheckProvider.notifier).requestForceCheck();
      expect(await container.read(updateProvider.future), isNull);
      expect(store.forces, isEmpty);
    },
  );

  testWidgets('a pruned file makes the open dialog offer the new build', (
    tester,
  ) async {
    final repository = _PrunedRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          updateRepositoryProvider.overrideWithValue(repository),
          updateServiceProvider.overrideWithValue(_GoneService()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // Like Home and About, it lists the update below the dialog.
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => checkForUpdatesNow(ref),
              child: Text(
                'Listed ${ref.watch(updateProvider).asData?.value?.tagName}',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Listed v1.5.43'));
    await tester.pumpAndSettle();
    final gate = repository.gate = Completer<void>();
    await tester.tap(find.text('Install'));
    await tester.pump();
    // Coming back to the app re-runs the automatic check meanwhile.
    ProviderScope.containerOf(
      tester.element(find.byType(AlertDialog)),
      listen: false,
    ).invalidate(updateProvider);
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('v1.5.44 '), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);
    expect(find.text('Listed v1.5.44'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Library notice shows once and again for a newer dev build', (
    tester,
  ) async {
    final store = _Store();
    final notices = AppNoticeController();
    addTearDown(notices.dispose);
    var build = 43;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          updateCheckStoreProvider.overrideWithValue(store),
          updateServiceProvider.overrideWithValue(UpdateService()),
          updateProvider.overrideWith(
            (ref) async => UpdateInfo(
              tagName: 'v1.5.0-dev',
              version: '1.5.0',
              buildNumber: build,
              htmlUrl: _update.htmlUrl,
              delivery: _update.delivery,
              sha256: null,
              size: null,
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppNoticeScope(
            notifier: notices,
            child: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => checkForUpdatesFromPull(ref, showNotice: true),
                child: const Text('Pull'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pull'));
    await tester.tap(find.text('Pull'));
    await tester.pumpAndSettle();
    expect(notices.notice?.message, 'Update available');
    expect(store.recordedNotices, ['1.5.0+43']);
    notices.dismiss();
    await tester.tap(find.text('Pull'));
    await tester.pumpAndSettle();
    expect(notices.notice, isNull);
    expect(store.recordedNotices, ['1.5.0+43']);
    build = 44;
    await tester.tap(find.text('Pull'));
    await tester.pumpAndSettle();
    expect(notices.notice?.message, 'Update available');
    expect(store.recordedNotices, ['1.5.0+43', '1.5.0+44']);
    notices.dismiss();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home pull does not record a Library notice', (tester) async {
    final store = _Store();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          updateCheckStoreProvider.overrideWithValue(store),
          updateProvider.overrideWith((ref) async => _update),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => checkForUpdatesFromPull(ref),
              child: const Text('Pull'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pull'));
    await tester.pumpAndSettle();
    expect(store.recordedNotices, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final disabled in ['master', 'updates', 'updates.automatic']) {
    testWidgets('pull respects $disabled switch', (tester) async {
      final store = _Store();
      final result = Completer<UpdateInfo?>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            integrationPolicyProvider.overrideWithValue(
              IntegrationPolicy(
                masterEnabled: disabled != 'master',
                disabledKeys: disabled == 'master' ? {} : {disabled},
                lastFmVerified: false,
                listenBrainzVerified: false,
              ),
            ),
            updateRepositoryProvider.overrideWithValue(
              _Repository(store, result),
            ),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => checkForUpdatesFromPull(ref),
                child: const Text('Pull'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Pull'));
      await tester.pump();
      expect(store.forces, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

  ProviderContainer resumeContainer({
    required AppSettingsModel settings,
    required _Store store,
  }) {
    final result = Completer<UpdateInfo?>()..complete(null);
    final container = ProviderContainer(
      overrides: [
        appSettingsProvider.overrideWithValue(AsyncData(settings)),
        nowProvider.overrideWithValue(() => clock),
        serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
        syncIntervalMinutesProvider.overrideWithValue(0),
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.checking,
            ),
          ),
        ),
        updateCheckStoreProvider.overrideWithValue(store),
        updateRepositoryProvider.overrideWithValue(_Repository(store, result)),
      ],
    );
    return container;
  }

  test('resume re-runs the automatic update check when allowed', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    clock = DateTime.utc(2026, 10, 16, 12);
    final store = _Store(allowAutomatic: true);
    final container = resumeContainer(
      settings: const AppSettingsModel.defaults(),
      store: store,
    );
    addTearDown(() async {
      container.dispose();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    container.read(librarySyncControllerProvider.notifier);
    container.listen(updateProvider, (_, _) {});
    await container.read(updateProvider.future);
    expect(store.forces, [false]);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    clock = clock.add(const Duration(seconds: 31));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await container.read(updateProvider.future);
    expect(store.forces, [false, false]);
  });

  for (final (name, desktop, seconds, refreshes) in [
    ('desktop focus regained after 30 s', true, 31, true),
    ('desktop focus regained within 30 s', true, 29, false),
    ('mobile app switcher return after 30 s', false, 31, true),
  ]) {
    test(
      '$name re-runs the update check only when away long enough (#349)',
      () async {
        final binding = TestWidgetsFlutterBinding.ensureInitialized();
        debugDesktopRuntimeOverride = desktop;
        clock = DateTime.utc(2026, 10, 16, 12);
        final store = _Store(allowAutomatic: true);
        final container = resumeContainer(
          settings: const AppSettingsModel.defaults(),
          store: store,
        );
        addTearDown(() async {
          debugDesktopRuntimeOverride = null;
          container.dispose();
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        });
        container.read(librarySyncControllerProvider.notifier);
        container.listen(updateProvider, (_, _) {});
        await container.read(updateProvider.future);
        expect(store.forces, [false]);

        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        clock = clock.add(Duration(seconds: seconds));
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await container.read(updateProvider.future);
        expect(store.forces, refreshes ? [false, false] : [false]);
        expect(container.read(librarySyncForegroundProvider), isTrue);
      },
    );
  }

  test(
    'resume skips the update check while automatic checks are off',
    () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      clock = DateTime.utc(2026, 10, 16, 12);
      final store = _Store(allowAutomatic: true);
      final container = resumeContainer(
        settings: const AppSettingsModel.defaults().copyWith(
          updateCheckEnabled: false,
        ),
        store: store,
      );
      addTearDown(() async {
        container.dispose();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      container.read(librarySyncControllerProvider.notifier);
      container.listen(updateProvider, (_, _) {});
      await container.read(updateProvider.future);
      expect(store.forces, isEmpty);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      clock = clock.add(const Duration(seconds: 31));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(store.forces, isEmpty);
    },
  );

  test('resume within 30 seconds does not re-check', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    clock = DateTime.utc(2026, 10, 16, 12);
    final store = _Store(allowAutomatic: true);
    final container = resumeContainer(
      settings: const AppSettingsModel.defaults(),
      store: store,
    );
    addTearDown(() async {
      container.dispose();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    container.read(librarySyncControllerProvider.notifier);
    container.listen(updateProvider, (_, _) {});
    await container.read(updateProvider.future);
    expect(store.forces, [false]);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    clock = clock.add(const Duration(seconds: 29));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    expect(store.forces, [false]);
  });
}
