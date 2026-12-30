import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_screen.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/test_database.dart';

class _StaticRequiredRebuildController
    extends RequiredLibraryRebuildController {
  new(this.initial) : super(RequiredLibraryRebuildReason.initialLogin);

  final RequiredLibraryRebuildState initial;
  int retryCalls = 0;
  int mobileCalls = 0;
  int cancelCalls = 0;

  @override
  RequiredLibraryRebuildState build() => initial;

  @override
  Future<void> retry() async => retryCalls += 1;

  @override
  Future<void> startUsingMobileData() async => mobileCalls += 1;

  @override
  Future<void> cancelAndSignOut() async => cancelCalls += 1;
}

class _StaticLibrarySyncController extends LibrarySyncController {
  new(this.initial);

  final LibrarySyncState initial;

  @override
  LibrarySyncState build() => initial;
}

/// The real controller's cancel-and-sign-out, without starting a sync run.
class _IdleRebuildController extends RequiredLibraryRebuildController {
  new() : super(RequiredLibraryRebuildReason.initialLogin);

  @override
  RequiredLibraryRebuildState build() => const RequiredLibraryRebuildState(
    status: RequiredLibraryRebuildStatus.syncing,
  );
}

class _NoRefreshServerConfig extends ServerConfigNotifier {
  @override
  Future<ServerConfigModel?> build() async => null;

  @override
  Future<void> refresh() async {}
}

/// A slow sign-out that publishes the phases like the session service does
/// and, like a teardown that could not clear the session, leaves it in place.
class _PhasedSignOut implements SignOutService {
  @override
  Future<void> get pendingSignOut async {}

  new(this._ref);

  final Ref _ref;
  final stoppingSync = Completer<void>();
  final clearingData = Completer<void>();

  @override
  Future<void> signOut({required bool wipeLocalData}) async {
    final phase = _ref.read(sessionTransitionProvider.notifier);
    phase.setTransition(SessionTransition.stoppingSync);
    await stoppingSync.future;
    phase.setTransition(SessionTransition.clearingData);
    await clearingData.future;
    phase.setTransition(SessionTransition.idle);
  }
}

/// A static wait still asks the server check why: signed out, it stays idle.
final _signedOut = serverConfigStateProvider.overrideWithValue(
  const AsyncData(null),
);

Widget _testApp({
  _StaticRequiredRebuildController? setup,
  LibrarySyncState sync = const LibrarySyncState.idle(),
  List<Override> overrides = const [],
  RequiredLibraryRebuildReason reason =
      RequiredLibraryRebuildReason.initialLogin,
}) {
  return ProviderScope(
    overrides: <Override>[
      appSettingsProvider.overrideWith(
        (ref) => Stream.value(const AppSettingsModel.defaults()),
      ),
      ...overrides,
      if (setup != null)
        requiredLibraryRebuildControllerProvider(
          RequiredLibraryRebuildReason.initialLogin,
        ).overrideWith(() => setup),
      librarySyncControllerProvider.overrideWith(
        () => _StaticLibrarySyncController(sync),
      ),
      onboardingVersionProvider.overrideWithValue(
        const AsyncData(currentOnboardingVersion),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: RequiredLibraryRebuildScreen(reason: reason),
    ),
  );
}

void main() {
  const endedRun = LibrarySyncState(
    status: LibrarySyncStatus.running,
    stage: LibrarySyncStage.fetchingSongs,
    processed: 40,
    total: 100,
  );

  testWidgets('a network wait shows nothing of the run that ended', (
    tester,
  ) async {
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.waitingForNetwork,
      ),
    );
    await tester.pumpWidget(
      _testApp(setup: setup, sync: endedRun, overrides: [_signedOut]),
    );
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    final region = tester.widget<Semantics>(
      find.byKey(const ValueKey('requiredSyncProgressSemantics')),
    );
    expect(region.properties.value, isNull);
    expect(find.textContaining('40'), findsNothing);
  });

  for (final (status, ring) in [
    (RequiredLibraryRebuildStatus.checkingNetwork, findsOneWidget),
    (RequiredLibraryRebuildStatus.clearingCache, findsOneWidget),
    (RequiredLibraryRebuildStatus.waitingForMobileConsent, findsNothing),
  ]) {
    testWidgets('${status.name} shows nothing of the run that ended', (
      tester,
    ) async {
      final setup = _StaticRequiredRebuildController(
        RequiredLibraryRebuildState(status: status),
      );
      await tester.pumpWidget(_testApp(setup: setup, sync: endedRun));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), ring);
      final region = tester.widget<Semantics>(
        find.byKey(const ValueKey('requiredSyncProgressSemantics')),
      );
      expect(region.properties.value, isNull);
    });
  }

  testWidgets('a finished run shows no numbers while the server is asked', (
    tester,
  ) async {
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.syncing,
      ),
    );
    await tester.pumpWidget(
      _testApp(
        setup: setup,
        sync: const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.completed,
          processed: 40,
          total: 100,
        ),
      ),
    );
    await tester.pump();

    final region = tester.widget<Semantics>(
      find.byKey(const ValueKey('requiredSyncProgressSemantics')),
    );
    expect(region.properties.value, isNull);
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      isNull,
    );
  });

  testWidgets('a rebuild waiting to retry can be tried at once', (
    tester,
  ) async {
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.syncing,
        retryPending: true,
      ),
    );
    await tester.pumpWidget(_testApp(setup: setup, sync: endedRun));
    await tester.pump();

    const waiting =
        'Waiting to try again. Your library will finish loading by itself.';
    expect(find.text(waiting), findsOneWidget);
    // Nothing of the ended run is left to look like work going on.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final region = tester.widget<Semantics>(
      find.byKey(const ValueKey('requiredSyncProgressSemantics')),
    );
    expect(region.properties.liveRegion, isTrue);
    expect(region.properties.label, waiting);
    expect(region.properties.value, isNull);

    await tester.tap(find.byKey(const ValueKey('requiredSyncRetry')));
    await tester.pump();
    expect(setup.retryCalls, 1);
  });

  testWidgets('first-run build offers a Check for Updates action', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        _testApp(
          setup: _StaticRequiredRebuildController(
            const RequiredLibraryRebuildState(
              status: RequiredLibraryRebuildStatus.syncing,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('checkForUpdates')),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Check for Updates shows the up-to-date notice', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        _testApp(
          setup: _StaticRequiredRebuildController(
            const RequiredLibraryRebuildState(
              status: RequiredLibraryRebuildStatus.syncing,
            ),
          ),
          overrides: [updateProvider.overrideWith((ref) async => null)],
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('checkForUpdates')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Navis is up to date.'), findsOneWidget);
      expect(find.byType(AppNoticeHost), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('cancel and sign out shows the teardown phase text', (
    tester,
  ) async {
    late _PhasedSignOut signOut;
    await tester.pumpWidget(
      _testApp(
        overrides: [
          requiredLibraryRebuildControllerProvider(
            RequiredLibraryRebuildReason.initialLogin,
          ).overrideWith(_IdleRebuildController.new),
          serverConfigProvider.overrideWith(_NoRefreshServerConfig.new),
          signOutServiceProvider.overrideWith(
            (ref) => signOut = _PhasedSignOut(ref),
          ),
        ],
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('requiredSyncSignOut')));
    await tester.pump();
    expect(find.text('Stopping sync…'), findsOneWidget);
    expect(find.text('Cancelling and signing out...'), findsNothing);

    signOut.stoppingSync.complete();
    await tester.pump();
    expect(find.text('Clearing data…'), findsOneWidget);
    expect(find.text('Stopping sync…'), findsNothing);

    // The sign-out returns with the session still in place: the screen must
    // leave the cancelling state and offer Retry.
    signOut.clearingData.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Clearing data…'), findsNothing);
    expect(find.text('Cancelling and signing out...'), findsNothing);
    expect(find.text('Your library could not be set up.'), findsOneWidget);
    expect(find.byKey(const ValueKey('requiredSyncRetry')), findsOneWidget);
  });

  testWidgets('cancelling without a published phase keeps the generic text', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(
        setup: _StaticRequiredRebuildController(
          const RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.cancelling,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Cancelling and signing out...'), findsOneWidget);
  });

  for (final offline in [false, true]) {
    testWidgets(
      offline
          ? 'offline policy shows Retry while ping is pending'
          : 'pending ping hides Retry until confirmed unreachable',
      (tester) async {
        final firstPing = Completer<String>();
        final secondPing = Completer<String>();
        var probes = 0;
        await tester.pumpWidget(
          _testApp(
            overrides: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(
                  ServerConfigModel(
                    id: 1,
                    url: 'https://example.test',
                    username: 'fixture',
                    password: 'fixture',
                    apiVersion: '1.16.1',
                  ),
                ),
              ),
              pingServerProvider.overrideWithValue(
                () => ++probes == 1 ? firstPing.future : secondPing.future,
              ),
              connectivityProvider.overrideWith((_) => const Stream.empty()),
              reachabilityQuickRetryIntervalProvider.overrideWithValue(
                const Duration(milliseconds: 1),
              ),
              syncNetworkPolicyProvider.overrideWithValue(
                resolveSyncNetworkPolicy(
                  networkType: offline ? NetworkType.offline : NetworkType.wifi,
                  nativeMetered: false,
                  backgroundSyncUnmeteredOnly: true,
                ),
              ),
            ],
          ),
        );
        await tester.pump();
        final retry = find.byKey(const ValueKey('requiredSyncRetry'));
        const offlineText =
            'Waiting for your server. This will continue by itself.';
        if (offline) {
          expect(retry, findsOneWidget);
          expect(find.text(offlineText), findsOneWidget);
        } else {
          expect(retry, findsNothing);
          expect(find.text(offlineText), findsNothing);
          expect(find.text('Preparing library'), findsOneWidget);
          expect(find.byType(CircularProgressIndicator), findsOneWidget);

          firstPing.completeError(Exception('First probe failed'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 1));
          expect(probes, 2);
          expect(retry, findsNothing);
          secondPing.completeError(Exception('Confirmed failure'));
          await tester.pump();
          await tester.pump();
          expect(retry, findsOneWidget);
          expect(find.text(offlineText), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final reason in [
    RequiredLibraryRebuildReason.initialLogin,
    RequiredLibraryRebuildReason.cacheUpgrade,
  ]) {
    testWidgets('${reason.name} says when the server refuses the password', (
      tester,
    ) async {
      // A narrow phone with large text: the longer message must still fit.
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var refused = true;
      var network = NetworkType.cellular;
      final database = createTestDatabase();
      addTearDown(database.close);
      await tester.pumpWidget(
        _testApp(
          reason: reason,
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(
                ServerConfigModel(
                  id: 1,
                  url: 'https://example.test',
                  username: 'fixture',
                  password: 'fixture',
                  apiVersion: '1.16.1',
                ),
              ),
            ),
            pingServerProvider.overrideWithValue(() async {
              if (refused) {
                throw const SubsonicAuthException(message: 'Wrong password');
              }
              return '1.16.1';
            }),
            connectivityProvider.overrideWith((_) => const Stream.empty()),
            reachabilityQuickRetryIntervalProvider.overrideWithValue(
              const Duration(milliseconds: 1),
            ),
            reachabilityRetryIntervalProvider.overrideWithValue(
              const Duration(seconds: 1),
            ),
            // Metered, so a resumed setup stops at the consent question
            // instead of starting a real sync.
            syncNetworkPolicyProvider.overrideWith(
              (_) => resolveSyncNetworkPolicy(
                networkType: network,
                nativeMetered: true,
                backgroundSyncUnmeteredOnly: true,
              ),
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      const refusedText =
          'Your server did not accept your password. If you changed it, '
          'sign out below and sign in again.';
      const waitingText =
          'Waiting for your server. This will continue by itself.';
      expect(find.text(refusedText), findsOneWidget);
      expect(find.text(waitingText), findsNothing);
      expect(find.byKey(const ValueKey('requiredSyncRetry')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // The device goes offline: that is what the setup waits for now.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(RequiredLibraryRebuildScreen)),
      );
      network = NetworkType.offline;
      container.invalidate(syncNetworkPolicyProvider);
      await tester.pump();
      expect(find.text(refusedText), findsNothing);
      expect(find.text(waitingText), findsOneWidget);
      network = NetworkType.cellular;
      container.invalidate(syncNetworkPolicyProvider);
      await tester.pump();

      // The server accepts again: the next automatic check carries on.
      refused = false;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump();
      expect(find.text(refusedText), findsNothing);
      expect(find.text(waitingText), findsNothing);
      expect(
        find.byKey(const ValueKey('requiredSyncUseMobileData')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('offline required setup offers retry and cancel-and-sign-out', (
    tester,
  ) async {
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.waitingForNetwork,
      ),
    );
    await tester.pumpWidget(_testApp(setup: setup, overrides: [_signedOut]));
    await tester.pump();

    expect(find.text('Building Your Library'), findsOneWidget);
    expect(
      find.text('Navis is preparing this server for the first time.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('requiredSyncRetry')), findsOneWidget);
    expect(find.byKey(const ValueKey('requiredSyncSignOut')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('requiredSyncRetry')));
    await tester.pump();
    expect(setup.retryCalls, 1);
    await tester.tap(find.byKey(const ValueKey('requiredSyncSignOut')));
    await tester.pump();
    expect(setup.cancelCalls, 1);
  });

  testWidgets('a failed first setup says so once, in setup wording', (
    tester,
  ) async {
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.failed,
        failure: RequiredLibraryRebuildFailure.incomplete,
      ),
    );

    await tester.pumpWidget(_testApp(setup: setup));
    await tester.pump();

    expect(find.text('Your library could not be set up.'), findsOneWidget);
    expect(find.textContaining('rebuild'), findsNothing);
    expect(find.byKey(const ValueKey('requiredSyncRetry')), findsOneWidget);
  });

  testWidgets('a failed setup shows the server explanation', (tester) async {
    await tester.pumpWidget(
      _testApp(
        setup: _StaticRequiredRebuildController(
          const RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.failed,
            failure: RequiredLibraryRebuildFailure.incomplete,
            errorMessage: 'The server is rebuilding its index.',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('The server is rebuilding its index.'), findsOneWidget);
  });

  testWidgets('a setup that could not sign out says so', (tester) async {
    await tester.pumpWidget(
      _testApp(
        setup: _StaticRequiredRebuildController(
          const RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.failed,
            failure: RequiredLibraryRebuildFailure.signOutFailed,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Signing out did not finish. Try again.'), findsOneWidget);
  });

  testWidgets('metered setup requires explicit mobile-data consent', (
    tester,
  ) async {
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.waitingForMobileConsent,
      ),
    );
    await tester.pumpWidget(_testApp(setup: setup));
    await tester.pump();

    expect(find.text('Sync Using Mobile Data'), findsOneWidget);
    expect(find.byKey(const ValueKey('requiredSyncRetry')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('requiredSyncUseMobileData')));
    await tester.pump();
    expect(setup.mobileCalls, 1);
  });

  testWidgets('required setup shows circular determinate progress and stage', (
    tester,
  ) async {
    final semanticsHandle = tester.ensureSemantics();
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.syncing,
      ),
    );
    await tester.pumpWidget(
      _testApp(
        setup: setup,
        sync: const LibrarySyncState(
          status: LibrarySyncStatus.running,
          stage: LibrarySyncStage.fetchingSongs,
          processed: 2,
          total: 4,
        ),
      ),
    );
    await tester.pump();

    final progress = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(progress.value, 0.5);
    expect(
      tester.getSize(
        find.byKey(const ValueKey<String>('requiredSyncProgressRing')),
      ),
      const Size.square(128),
    );
    // Wide windows also draw the backdrop's marks, so look inside the ring.
    expect(
      tester
          .widget<NavisIcon>(
            find.descendant(
              of: find.byKey(const ValueKey('requiredSyncProgressSemantics')),
              matching: find.byType(NavisIcon),
            ),
          )
          .size,
      132,
    );
    expect(find.text('Getting song index'), findsOneWidget);
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('requiredSyncProgressSemantics')),
    );
    expect(semantics.value, '2 / 4');
    semanticsHandle.dispose();
  });

  testWidgets('required setup uses indeterminate progress for unknown totals', (
    tester,
  ) async {
    final setup = _StaticRequiredRebuildController(
      const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.syncing,
      ),
    );
    await tester.pumpWidget(
      _testApp(
        setup: setup,
        sync: const LibrarySyncState(
          status: LibrarySyncStatus.running,
          stage: LibrarySyncStage.fetchingAlbums,
        ),
      ),
    );
    await tester.pump();

    final progress = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(progress.value, isNull);
    expect(find.text('Syncing albums'), findsOneWidget);
  });
}
