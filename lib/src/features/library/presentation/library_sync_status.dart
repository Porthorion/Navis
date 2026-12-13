import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// The share of a running sync that is done, or null when it has no honest
/// one. Metadata stages use different units (artists, catalog pages,
/// candidate validation), so only durable song hydration is determinate.
double? librarySyncProgress(LibrarySyncState s) {
  final total = s.total;
  final durableHydration =
      s.metadataReady &&
      s.stage == LibrarySyncStage.fetchingSongs &&
      !s.fastPathActive;
  if (!durableHydration || total == null || total == 0) return null;
  return ((s.processed ?? 0) / total).clamp(0.0, 1.0);
}

/// What a running sync is doing, in words.
String librarySyncLabel(AppLocalizations l10n, LibrarySyncState s) {
  final total = s.total;
  final processed = s.processed ?? 0;
  if (s.metadataReady && s.stage == LibrarySyncStage.fetchingSongs) {
    if (s.fastPathActive) {
      return l10n.librarySyncScanningSongIndex(s.songIndexEntriesScanned);
    }
    if (total == null || total == 0) return l10n.librarySyncHydratingUnknown;
    final pending = s.pendingHydrationCount ?? 0;
    final throughput = s.hydrationThroughputAlbumsPerSecond;
    if (throughput != null && throughput > 0) {
      return l10n.librarySyncHydratingProgressWithRate(
        processed,
        total,
        pending,
        throughput.toStringAsFixed(1),
      );
    }
    return l10n.librarySyncHydratingProgress(processed, total, pending);
  }
  if (total == null) {
    return l10n.librarySyncRunningStage(_stageLabel(s.stage, l10n));
  }
  return l10n.librarySyncRunningWithProgress(processed, total);
}

/// The sync's state in words: a running label, the last result, or why idle.
String librarySyncStatusLabel(AppLocalizations l10n, LibrarySyncState state) {
  // A silent lock timeout is waiting for its retry, not failed.
  if (state.isSilentFailure) return l10n.syncSettingsStatusDeferred;
  return switch (state.status) {
    LibrarySyncStatus.running => l10n.librarySyncRunning,
    LibrarySyncStatus.succeeded => l10n.syncSettingsStatusSucceeded,
    LibrarySyncStatus.partial => l10n.syncSettingsStatusPartial,
    LibrarySyncStatus.failed => l10n.syncSettingsStatusFailed,
    LibrarySyncStatus.skipped => l10n.syncSettingsStatusIdle,
    LibrarySyncStatus.deferred => l10n.syncSettingsStatusDeferred,
    LibrarySyncStatus.cancelled => l10n.syncSettingsStatusCancelled,
    LibrarySyncStatus.idle => l10n.syncSettingsStatusIdle,
  };
}

String _stageLabel(LibrarySyncStage stage, AppLocalizations l10n) {
  return switch (stage) {
    LibrarySyncStage.preparing => l10n.librarySyncStagePreparing,
    LibrarySyncStage.fetchingArtists => l10n.librarySyncStageArtists,
    LibrarySyncStage.fetchingAlbums => l10n.librarySyncStageAlbums,
    LibrarySyncStage.persistingMetadata => l10n.librarySyncStagePersisting,
    LibrarySyncStage.fetchingSongs => l10n.librarySyncStageSongs,
    LibrarySyncStage.fetchingStarred => l10n.librarySyncStageStarred,
    LibrarySyncStage.fetchingPlaylists => l10n.librarySyncStagePlaylists,
    LibrarySyncStage.finalizing => l10n.librarySyncStageFinalizing,
    _ => l10n.librarySyncRunning,
  };
}

/// A failure the user closed: the run it belongs to. A later failure is a new
/// run, so it shows again.
typedef DismissedSyncFailure = ({int? runAttemptId, DateTime? completedAt});

class LibrarySyncDismissedFailure extends Notifier<DismissedSyncFailure?> {
  @override
  DismissedSyncFailure? build() => null;

  void dismiss(LibrarySyncState failed) => state = (
    runAttemptId: failed.runAttemptId,
    completedAt: failed.completedAt,
  );
}

final librarySyncDismissedFailureProvider =
    NotifierProvider<LibrarySyncDismissedFailure, DismissedSyncFailure?>(
      LibrarySyncDismissedFailure.new,
    );

/// A spinner (or a static glyph under Reduce Motion) of [size] dp.
class LibrarySyncSpinner extends StatelessWidget {
  const new({required this.size, required this.stroke, this.value, super.key});

  final double size;
  final double stroke;
  final double? value;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    if (value == null && MotionPolicy.of(context).reduceMotion) {
      return Icon(Icons.sync_rounded, size: size, color: primary);
    }
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        value: value,
        strokeWidth: stroke,
        color: primary,
        backgroundColor: primary.withValues(alpha: 0.16),
      ),
    );
  }
}

/// Opens the live sync details: a bottom sheet on phones, a window-centred
/// popover on wide windows.
Future<void> showLibrarySyncDetails(BuildContext context) =>
    showNavisModalSheet<void>(
      context: context,
      anchorContext: context,
      backgroundColor: miniDockFill(context),
      popoverCentred: true,
      builder: (_) => const LibrarySyncDetails(),
    );

/// The small sync indicator for a page header: a ring while a sync runs, a
/// warning glyph after a failure, nothing otherwise (a finished sync shows
/// nothing). Tapping it opens [showLibrarySyncDetails].
class LibrarySyncRing extends ConsumerWidget {
  const new({this.hideOnDesktopShell = false, super.key});

  /// Hide inside the desktop shell, whose sidebar row shows the same state.
  final bool hideOnDesktopShell;

  static const Key buttonKey = ValueKey<String>('library-sync-ring');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(librarySyncControllerProvider);
    final failed =
        sync.status == LibrarySyncStatus.failed && !sync.isSilentFailure;
    if (!sync.isRunning && !failed) return const SizedBox.shrink();
    if (hideOnDesktopShell &&
        resolveAdaptiveContextFor(context).desktopRuntime) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context)!;
    return IconButton(
      key: buttonKey,
      tooltip: failed
          ? l10n.syncSettingsStatusFailed
          : librarySyncLabel(l10n, sync),
      onPressed: () => showLibrarySyncDetails(context),
      style: IconButton.styleFrom(fixedSize: const Size.square(48)),
      icon: failed
          ? Icon(
              Icons.error_outline_rounded,
              size: 24,
              color: NavisTokens.of(context).quietWarningAccent,
            )
          : LibrarySyncSpinner(
              size: 26,
              stroke: 2.5,
              value: librarySyncProgress(sync),
            ),
    );
  }
}

/// The glyph a sync summary leads with: the progress ring while a sync runs,
/// the warning after a failure, the check after success. Null when there is
/// no news to report (idle, paused, deferred, cancelled).
Widget? librarySyncLead(BuildContext context, LibrarySyncState sync) {
  final theme = Theme.of(context);
  if (sync.isRunning) {
    final progress = librarySyncProgress(sync);
    return SizedBox.square(
      dimension: 64,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          SizedBox.square(
            dimension: 64,
            child: LibrarySyncSpinner(size: 64, stroke: 4, value: progress),
          ),
          if (progress != null)
            Text(
              '${(progress * 100).round()}%',
              style: theme.textTheme.labelLarge,
            ),
        ],
      ),
    );
  }
  if (sync.status == LibrarySyncStatus.failed && !sync.isSilentFailure) {
    return Icon(
      Icons.error_outline_rounded,
      size: 48,
      color: NavisTokens.of(context).quietWarningAccent,
    );
  }
  if (sync.status == LibrarySyncStatus.succeeded) {
    return Icon(
      Icons.check_circle_outline_rounded,
      size: 48,
      color: theme.colorScheme.primary,
    );
  }
  return null;
}

/// The live body of the sync details: running, failed, or the last result.
class LibrarySyncDetails extends ConsumerWidget {
  const new({super.key});

  static const Key cancelKey = ValueKey<String>('library-sync-status-cancel');
  static const Key retryKey = ValueKey<String>('library-sync-details-retry');
  static const double _maxHeight = 440;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(librarySyncControllerProvider);
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final failed =
        sync.status == LibrarySyncStatus.failed && !sync.isSilentFailure;
    final lead = librarySyncLead(context, sync);
    final String title;
    String? detail;
    final List<Widget> actions;
    // The settings press closes this surface itself: NavService dismisses
    // every popup route before it navigates.
    final settings = TextButton(
      onPressed: () =>
          NavService.openSettingsPage(context, ref, SettingsPage.sync),
      child: Text(l10n.syncSettingsTitle),
    );
    if (sync.isRunning) {
      title = l10n.librarySyncRunning;
      detail = librarySyncLabel(l10n, sync);
      actions = <Widget>[
        TextButton(
          key: cancelKey,
          onPressed: ref
              .read(librarySyncControllerProvider.notifier)
              .cancelSync,
          child: Text(l10n.commonCancel),
        ),
        settings,
      ];
    } else if (failed) {
      title = l10n.syncSettingsStatusFailed;
      detail = sync.errorMessage ?? l10n.librarySyncFailureFallback;
      actions = <Widget>[
        FilledButton(
          key: retryKey,
          onPressed: () => triggerLibrarySyncFromPull(ref),
          child: Text(l10n.commonRetry),
        ),
        settings,
      ];
    } else if (sync.status != LibrarySyncStatus.succeeded) {
      // Cancelled, idle, partial, a silent failure (database busy): no news
      // to report, so a neutral status line and the settings.
      title = librarySyncStatusLabel(l10n, sync);
      actions = <Widget>[settings];
    } else {
      title = l10n.syncSettingsStatusSucceeded;
      actions = <Widget>[settings];
    }
    // One outer size for every phase (SY1): the sheet's own 9/16 of the window
    // height, capped so a tall desktop window does not stretch a 360 dp card.
    // The 260-330 dp states sit centred in it; a long error or large text
    // scrolls inside, with the actions pinned below so they never scroll away.
    final height = math.min(
      MediaQuery.sizeOf(context).height * 9 / 16,
      _maxHeight,
    );
    return SizedBox(
      height: height,
      child: SafeArea(
        child: Column(
          children: <Widget>[
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(0, box.maxHeight - 24),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        if (lead != null) ...<Widget>[
                          lead,
                          const SizedBox(height: 16),
                        ],
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium,
                        ),
                        if (detail != null) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            detail,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The failed-sync notice, a quiet dismissible card. It renders for a failed,
/// non-silent sync the user has not closed; every mounted instance shares the
/// dismissal.
class LibrarySyncFailedCard extends ConsumerWidget {
  const new({super.key});

  static const Key bannerKey = ValueKey<String>('library-sync-status-banner');
  static const Key retryKey = ValueKey<String>('library-sync-status-retry');
  static const Key dismissKey = ValueKey<String>('library-sync-status-dismiss');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(librarySyncControllerProvider);
    final dismissed = ref.watch(librarySyncDismissedFailureProvider);
    if (sync.status != LibrarySyncStatus.failed ||
        sync.isSilentFailure ||
        dismissed ==
            (runAttemptId: sync.runAttemptId, completedAt: sync.completedAt)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context)!;
    return StatusCard(
      key: bannerKey,
      glyph: Icon(
        Icons.error_outline_rounded,
        size: 24,
        color: NavisTokens.of(context).quietWarningAccent,
      ),
      title: l10n.syncSettingsStatusFailed,
      detail: sync.errorMessage ?? l10n.librarySyncFailureFallback,
      actionLabel: l10n.commonRetry,
      actionKey: retryKey,
      onAction: () => triggerLibrarySyncFromPull(ref),
      dismissKey: dismissKey,
      onDismiss: () =>
          ref.read(librarySyncDismissedFailureProvider.notifier).dismiss(sync),
    );
  }
}
