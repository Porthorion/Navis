import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/presentation/check_for_updates_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/common_widgets/onboarding_backdrop.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/sign_out_phase_text.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';

class RequiredLibraryRebuildScreen extends ConsumerStatefulWidget {
  const new({
    required this.reason,
    this.allowMeteredBroadOverride = false,
    this.homeWarmupEligible = false,
    super.key,
  });

  final RequiredLibraryRebuildReason reason;
  final bool allowMeteredBroadOverride;
  final bool homeWarmupEligible;

  @override
  ConsumerState<RequiredLibraryRebuildScreen> createState() =>
      _RequiredLibraryRebuildScreenState();
}

class _RequiredLibraryRebuildScreenState
    extends ConsumerState<RequiredLibraryRebuildScreen> {
  bool _navigatedHome = false;
  final AppNoticeController _noticeController = AppNoticeController();

  @override
  void dispose() {
    _noticeController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.allowMeteredBroadOverride) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          ref
              .read(
                requiredLibraryRebuildControllerProvider(widget.reason)
                    .notifier,
              )
              .startUsingMobileData(),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final rebuild = ref.watch(
      requiredLibraryRebuildControllerProvider(widget.reason),
    );
    final sync = ref.watch(librarySyncControllerProvider);
    final transition = ref.watch(sessionTransitionProvider);
    final controller = ref.read(
      requiredLibraryRebuildControllerProvider(widget.reason).notifier,
    );
    final warmupEligible =
        widget.reason == RequiredLibraryRebuildReason.cacheUpgrade ||
        widget.reason == RequiredLibraryRebuildReason.initialLogin;
    final onboardingRequired = warmupEligible
        ? ref.watch(onboardingRequiredProvider)
        : false;
    if (rebuild.status == RequiredLibraryRebuildStatus.complete &&
        onboardingRequired != null &&
        !_navigatedHome) {
      _navigatedHome = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final shouldWarmHome =
              warmupEligible && onboardingRequired && widget.homeWarmupEligible;
          context.go(
            onboardingRequired
                ? (shouldWarmHome
                      ? '${AppRoutes.onboarding}?homeWarmup=1'
                      : AppRoutes.onboarding)
                : AppRoutes.home,
          );
        }
      });
    }

    // Only a run that is going has numbers, and a wait has no ring: nothing of
    // the run that ended is shown.
    // The run has ended while the rebuild still asks the server what follows.
    final running =
        sync.isRunning &&
        !rebuild.retryPending &&
        rebuild.status == RequiredLibraryRebuildStatus.syncing;
    final waiting =
        rebuild.retryPending ||
        rebuild.status == RequiredLibraryRebuildStatus.waitingForNetwork ||
        rebuild.status == RequiredLibraryRebuildStatus.waitingForMobileConsent;
    final total = running ? sync.total : null;
    final processed = running ? sync.processed : null;
    final progress = running && total != null && total > 0 && processed != null
        ? (processed / total).clamp(0.0, 1.0)
        : null;
    // Watched only during the wait, the one state it rewords. A device that
    // went offline since waits for its network, not for a password.
    final passwordRefused =
        rebuild.status == RequiredLibraryRebuildStatus.waitingForNetwork &&
        !ref.watch(
          syncNetworkPolicyProvider.select((policy) => policy.isOffline),
        ) &&
        ref.watch(
          serverReachabilityControllerProvider.select(
            (server) => server.passwordRefused,
          ),
        );
    final status = passwordRefused
        ? l10n.requiredSyncPasswordRefused
        : _statusText(l10n, rebuild, sync, transition);
    final isInitial =
        widget.reason == RequiredLibraryRebuildReason.initialLogin;

    return PopScope<void>(
      canPop: false,
      // The update check's notices (up to date / failed) need a scope here:
      // this screen sits outside the app shell's.
      child: AppNoticeScope(
        notifier: _noticeController,
        child: Scaffold(
          body: Stack(
            children: <Widget>[
              _wideBackdrop(
                SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Semantics(
                              key: const ValueKey<String>(
                                'requiredSyncProgressSemantics',
                              ),
                              liveRegion: true,
                              label: status,
                              value: total != null && processed != null
                                  ? '$processed / $total'
                                  : null,
                              child: SizedBox.square(
                                dimension: 144,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: <Widget>[
                                    if (!waiting)
                                      SizedBox.square(
                                        key: const ValueKey<String>(
                                          'requiredSyncProgressRing',
                                        ),
                                        dimension: 128,
                                        child: CircularProgressIndicator(
                                          value: progress,
                                          strokeWidth: 7,
                                        ),
                                      ),
                                    const NavisIcon(size: 132),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 32),
                            Text(
                              isInitial
                                  ? l10n.requiredSyncInitialTitle
                                  : l10n.requiredSyncRebuildTitle,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              isInitial
                                  ? l10n.requiredSyncInitialBody
                                  : l10n.requiredSyncRebuildBody,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 32),
                            Text(
                              status,
                              key: const ValueKey<String>(
                                'requiredSyncStatusText',
                              ),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (_failureDetail(l10n, rebuild)
                                case final error?) ...<Widget>[
                              const SizedBox(height: 12),
                              Text(
                                error,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ],
                            const SizedBox(height: 32),
                            if (rebuild.status ==
                                RequiredLibraryRebuildStatus
                                    .waitingForMobileConsent)
                              FilledButton(
                                key: const ValueKey<String>(
                                  'requiredSyncUseMobileData',
                                ),
                                onPressed: controller.startUsingMobileData,
                                child: Text(l10n.initialSyncUseMobileData),
                              )
                            else if (rebuild.status ==
                                    RequiredLibraryRebuildStatus.failed ||
                                rebuild.status ==
                                    RequiredLibraryRebuildStatus
                                        .waitingForNetwork ||
                                rebuild.retryPending)
                              FilledButton(
                                key: const ValueKey<String>(
                                  'requiredSyncRetry',
                                ),
                                onPressed: controller.retry,
                                child: Text(l10n.commonRetry),
                              ),
                            const SizedBox(height: 8),
                            TextButton(
                              key: const ValueKey<String>(
                                'requiredSyncSignOut',
                              ),
                              onPressed:
                                  rebuild.status ==
                                      RequiredLibraryRebuildStatus.cancelling
                                  ? null
                                  : controller.cancelAndSignOut,
                              child: Text(
                                isInitial
                                    ? l10n.requiredSyncCancelAndSignOut
                                    : l10n.requiredSyncSignOut,
                              ),
                            ),
                            const CheckForUpdatesButton(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              AppNoticeHost(controller: _noticeController, bottomOffset: 12),
            ],
          ),
        ),
      ),
    );
  }

  /// Wide windows show the quiet branded backdrop behind the page, with the
  /// content in a card at most 560 wide.
  Widget _wideBackdrop(Widget page) => LayoutBuilder(
    builder: (context, constraints) =>
        constraints.maxWidth >= kAdaptiveMediumWidth
        ? OnboardingBackdrop(child: page)
        : page,
  );

  /// The server's own explanation, or why the rebuild could not finish when
  /// that is more than "it did not complete" (which the status already says).
  String? _failureDetail(
    AppLocalizations l10n,
    RequiredLibraryRebuildState rebuild,
  ) {
    if (rebuild.status != RequiredLibraryRebuildStatus.failed) return null;
    return rebuild.errorMessage ??
        switch (rebuild.failure) {
          RequiredLibraryRebuildFailure.cacheResetFailed =>
            l10n.requiredSyncFailureCacheReset,
          RequiredLibraryRebuildFailure.cacheRenewalPending =>
            l10n.requiredSyncFailureCacheRenewal,
          RequiredLibraryRebuildFailure.signOutFailed =>
            l10n.requiredSyncFailureSignOut,
          RequiredLibraryRebuildFailure.incomplete || null => null,
        };
  }

  String _statusText(
    AppLocalizations l10n,
    RequiredLibraryRebuildState rebuild,
    LibrarySyncState sync,
    SessionTransition transition,
  ) {
    return switch (rebuild.status) {
      RequiredLibraryRebuildStatus.waitingForNetwork =>
        l10n.initialSyncWaitingForNetwork,
      RequiredLibraryRebuildStatus.waitingForMobileConsent =>
        l10n.initialSyncMobileDataRequired,
      RequiredLibraryRebuildStatus.clearingCache =>
        l10n.requiredSyncClearingCache,
      RequiredLibraryRebuildStatus.failed =>
        widget.reason == RequiredLibraryRebuildReason.initialLogin
            ? l10n.initialSyncFailed
            : l10n.requiredSyncRebuildFailed,
      RequiredLibraryRebuildStatus.cancelling =>
        transition.phaseText(l10n) ?? l10n.initialSyncCancelling,
      RequiredLibraryRebuildStatus.complete => l10n.initialSyncComplete,
      RequiredLibraryRebuildStatus.idle ||
      RequiredLibraryRebuildStatus.checkingNetwork =>
        l10n.requiredSyncStagePreparing,
      RequiredLibraryRebuildStatus.syncing when rebuild.retryPending =>
        l10n.requiredSyncWaitingToRetry,
      RequiredLibraryRebuildStatus.syncing => switch (sync.stage) {
        LibrarySyncStage.fetchingArtists => l10n.requiredSyncStageArtistIndex,
        LibrarySyncStage.fetchingSongs => l10n.requiredSyncStageSongIndex,
        LibrarySyncStage.fetchingAlbums ||
        LibrarySyncStage.persistingMetadata ||
        LibrarySyncStage.collectingCandidate => l10n.requiredSyncStageAlbums,
        LibrarySyncStage.validatingCandidate ||
        LibrarySyncStage.applyingCandidate ||
        LibrarySyncStage.cleaningCandidate ||
        LibrarySyncStage.finalizing => l10n.requiredSyncStageFinalizing,
        LibrarySyncStage.fetchingStarred ||
        LibrarySyncStage.fetchingPlaylists => l10n.requiredSyncStageSongs,
        _ => l10n.requiredSyncStagePreparing,
      },
    };
  }
}
