import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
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
import 'package:navis/src/theme/navis_color_style_data.dart';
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

/// Whether the window lists the sync's steps: only where artists and albums
/// are really in, the song details stage of a full sync. A refresh of one
/// playlist or album runs through the same stage, so the mode decides.
bool librarySyncShowsSteps(LibrarySyncState s) =>
    s.isRunning &&
    s.metadataReady &&
    s.stage == LibrarySyncStage.fetchingSongs &&
    s.mode != null &&
    s.mode != LibrarySyncMode.incremental;

/// Whole minutes of song details left, or null when there is no honest figure.
int? librarySyncMinutesLeft(LibrarySyncState s) {
  if (librarySyncProgress(s) == null) return null;
  final rate = s.hydrationThroughputAlbumsPerSecond;
  final remaining = s.pendingHydrationCount ?? s.total! - (s.processed ?? 0);
  if (rate == null || !rate.isFinite || rate <= 0 || remaining <= 0) {
    return null;
  }
  final minutes = remaining / rate / 60;
  return minutes.isFinite ? minutes.ceil() : null;
}

/// The time left in words, or null when there is no honest figure.
String? librarySyncTimeLeft(AppLocalizations l10n, LibrarySyncState s) {
  final minutes = librarySyncMinutesLeft(s);
  if (minutes == null) return null;
  return minutes < 60
      ? l10n.librarySyncMinutesLeft(minutes)
      : l10n.librarySyncHoursLeft((minutes / 60).ceil());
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
Widget? librarySyncLead(
  BuildContext context,
  LibrarySyncState sync, {
  double ringSize = 64,
}) {
  final theme = Theme.of(context);
  if (sync.isRunning) {
    return librarySyncRing(context, librarySyncProgress(sync), size: ringSize);
  }
  if (sync.status == LibrarySyncStatus.failed && !sync.isSilentFailure) {
    return librarySyncErrorGlyph(context);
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

/// The progress ring with its percent inside; spins without a [progress].
Widget librarySyncRing(
  BuildContext context,
  double? progress, {
  double size = 64,
}) {
  final theme = Theme.of(context);
  return SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      children: <Widget>[
        SizedBox.square(
          dimension: size,
          child: LibrarySyncSpinner(size: size, stroke: 4, value: progress),
        ),
        if (progress != null)
          // Large text shrinks to stay inside the ring.
          SizedBox(
            width: size - 14,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${(progress * 100).round()}%',
                style: theme.textTheme.labelLarge,
              ),
            ),
          ),
      ],
    ),
  );
}

Widget librarySyncErrorGlyph(BuildContext context) => Icon(
  Icons.error_outline_rounded,
  size: 48,
  color: NavisTokens.of(context).quietWarningAccent,
);

/// The header's lead: one 56 dp box for the ring and the glyphs, so the title
/// keeps its place when a run ends. The ring's stroke paints 2 dp outside its
/// own 52, which a scroll view would otherwise clip.
Widget librarySyncLeadBox(Widget child, {Key? key}) => SizedBox.square(
  key: key,
  dimension: LibrarySyncHeader.leadSize,
  child: Center(child: child),
);

/// The live body of the sync details: running, failed, or the last result.
class LibrarySyncDetails extends ConsumerWidget {
  const new({super.key});

  static const Key cancelKey = ValueKey<String>('library-sync-status-cancel');
  static const Key retryKey = ValueKey<String>('library-sync-details-retry');
  static const Key headerKey = ValueKey<String>('library-sync-details-header');
  static const double _maxHeight = 392;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(librarySyncControllerProvider);
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final failed =
        sync.status == LibrarySyncStatus.failed && !sync.isSilentFailure;
    final String title;
    String? detail;
    String? note;
    // The settings press closes this surface itself: NavService dismisses
    // every popup route before it navigates.
    final settings = (
      key: null as Key?,
      label: l10n.syncSettingsTitle,
      filled: false,
      onPressed: () =>
          NavService.openSettingsPage(context, ref, SettingsPage.sync),
    );
    var actions = <LibrarySyncAction>[settings];
    var lead = librarySyncLead(context, sync, ringSize: 52);
    if (lead != null) lead = librarySyncLeadBox(lead);
    if (sync.isRunning) {
      title = l10n.librarySyncDetailsTitle;
      // Stages without a short label of their own would repeat the title.
      final stage = _stageLabel(sync.stage, l10n);
      detail =
          librarySyncTimeLeft(l10n, sync) ??
          (stage == l10n.librarySyncRunning ? null : stage);
      note = l10n.librarySyncKeepOpen;
      actions = <LibrarySyncAction>[
        (
          key: cancelKey,
          label: l10n.commonCancel,
          filled: false,
          onPressed: ref
              .read(librarySyncControllerProvider.notifier)
              .cancelSync,
        ),
        settings,
      ];
    } else if (failed) {
      title = l10n.syncSettingsStatusFailed;
      detail = sync.errorMessage ?? l10n.librarySyncFailureFallback;
      note = l10n.librarySyncDownloadsStillPlay;
      actions = <LibrarySyncAction>[
        (
          key: retryKey,
          label: l10n.commonRetry,
          filled: true,
          onPressed: () => triggerLibrarySyncFromPull(ref),
        ),
        settings,
      ];
    } else if (sync.status != LibrarySyncStatus.succeeded) {
      // Cancelled, idle, partial, a silent failure (database busy): no news
      // to report, so a neutral status line and the settings.
      title = librarySyncStatusLabel(l10n, sync);
    } else {
      title = l10n.syncSettingsStatusSucceeded;
      // A check can succeed and leave its changes for later (mobile data).
      // Sync Settings says nothing about them while the server still scans.
      detail =
          !sync.updatesAvailable &&
              sync.freshness != LibrarySyncFreshness.repairRecommended
          ? l10n.librarySyncUpToDate
          : sync.updatesAvailable && !sync.scanDeferred
          ? l10n.syncSettingsUpdatesAvailable
          : null;
    }
    final steps = librarySyncShowsSteps(sync);
    // One outer size for every phase (SY1): the sheet's own 9/16 of the window
    // height, capped so a tall desktop window does not stretch a 360 dp card.
    // A home indicator adds to the cap, so the steps still fit above it. The
    // header sits at the top; a long error or large text scrolls, with the
    // actions pinned below so they never scroll away.
    final height = math.min(
      MediaQuery.sizeOf(context).height * 9 / 16,
      _maxHeight + MediaQuery.paddingOf(context).bottom,
    );
    return SizedBox(
      height: height,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      LibrarySyncHeader(
                        key: headerKey,
                        lead: lead,
                        title: title,
                        detail: detail,
                        detailStyle: muted,
                      ),
                      if (steps) ...<Widget>[
                        const SizedBox(height: 16),
                        ...librarySyncSteps(context, l10n, sync),
                      ],
                      if (note != null) ...<Widget>[
                        SizedBox(height: steps ? 8 : 20),
                        Text(note, style: muted),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              LibrarySyncActions(actions),
            ],
          ),
        ),
      ),
    );
  }
}

/// Artists and albums are in; song details run; liked items and playlists
/// follow once the catalog run is over.
List<Widget> librarySyncSteps(
  BuildContext context,
  AppLocalizations l10n,
  LibrarySyncState sync,
) {
  final colors = Theme.of(context).colorScheme;
  final check = Icon(Icons.check_rounded, size: 18, color: colors.primary);
  final total = sync.total;
  return <Widget>[
    _SyncStep(l10n.librarySyncStepArtists, l10n.librarySyncStepDone, check),
    _SyncStep(l10n.librarySyncStepAlbums, l10n.librarySyncStepDone, check),
    _SyncStep(
      l10n.librarySyncStepSongDetails,
      l10n.librarySyncStepRunning,
      const LibrarySyncSpinner(size: 16, stroke: 2),
      count: sync.fastPathActive
          ? l10n.librarySyncStepSongsFound(sync.songIndexEntriesScanned)
          : total == null || total == 0
          ? null
          : l10n.librarySyncStepAlbumsOf(sync.processed ?? 0, total),
    ),
    _SyncStep(
      l10n.librarySyncStepLikedAndPlaylists,
      l10n.librarySyncStepWaiting,
      Icon(Icons.circle, size: 8, color: colors.outlineVariant),
      labelColor: colors.onSurfaceVariant,
    ),
  ];
}

/// The lead and the two lines beside it, or under it when they would be
/// squeezed (a narrow phone with large text).
class LibrarySyncHeader extends StatelessWidget {
  const new({
    required this.lead,
    required this.title,
    required this.detail,
    required this.detailStyle,
    this.detailKey,
    super.key,
  });

  static const double leadSize = 56;

  final Widget? lead;
  final String title;
  final String? detail;
  final TextStyle? detailStyle;
  final Key? detailKey;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        if (detail != null) Text(detail!, key: detailKey, style: detailStyle),
      ],
    );
    final lead = this.lead;
    if (lead == null) return text;
    final minTextWidth = MediaQuery.textScalerOf(context).scale(160);
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth - leadSize - 16 < minTextWidth
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[lead, const SizedBox(height: 12), text],
            )
          : Row(
              children: <Widget>[
                lead,
                const SizedBox(width: 16),
                Expanded(child: text),
              ],
            ),
    );
  }
}

/// One line of the step list: a mark, the step and its count. A screen reader
/// hears it as one item with its [state].
class _SyncStep extends StatelessWidget {
  const new(this.label, this.state, this.mark, {this.count, this.labelColor});

  final String label;
  final String state;
  final Widget mark;
  final String? count;
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Semantics(
        value: state,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 20,
                child: ExcludeSemantics(child: Center(child: mark)),
              ),
              const SizedBox(width: 12),
              Expanded(
                // The count drops under its step when both do not fit.
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  children: <Widget>[
                    Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: labelColor,
                      ),
                    ),
                    if (count != null)
                      Text(
                        count!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef LibrarySyncAction = ({
  Key? key,
  String label,
  bool filled,
  VoidCallback? onPressed,
});

/// One button takes the full width; two share it equally, and stack when a
/// label does not fit its half.
///
/// After a press, and when the buttons change (by key), presses are ignored for
/// a moment: the second press of a double tap would land on what took the
/// button's place, such as Sign Out where Retry was. The place can move with
/// the same buttons, when the page above them shrinks. Nothing looks disabled.
class LibrarySyncActions extends StatefulWidget {
  const new(this.actions, {super.key});

  final List<LibrarySyncAction> actions;

  @override
  State<LibrarySyncActions> createState() => _LibrarySyncActionsState();
}

class _LibrarySyncActionsState extends State<LibrarySyncActions> {
  static const double _gap = 10;
  static const double _padding = 12;
  static const Duration _settle = Duration(milliseconds: 500);

  /// The last accepted press or change of buttons; null before the first.
  DateTime? _armedAt;

  @override
  void didUpdateWidget(LibrarySyncActions old) {
    super.didUpdateWidget(old);
    if (!listEquals(
      <Key?>[for (final action in old.actions) action.key],
      <Key?>[for (final action in widget.actions) action.key],
    )) {
      _armedAt = clock.now();
    }
  }

  void _press(VoidCallback onPressed) {
    final now = clock.now();
    final armedAt = _armedAt;
    if (armedAt != null) {
      // A clock set back gives a negative time, which must not block.
      final since = now.difference(armedAt);
      if (!since.isNegative && since < _settle) return;
    }
    _armedAt = now;
    onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.actions;
    final style = FilledButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: _padding, vertical: 8),
      // Desktop density would shrink the 48.
      visualDensity: VisualDensity.standard,
    );
    // A faint ink fill, so Retry stands out and the shape still shows on OLED
    // black; the theme's tonal fill is close to white.
    final colors = Theme.of(context).colorScheme;
    final quiet = FilledButton.styleFrom(
      backgroundColor: colors.onSurface.withValues(alpha: 0.1),
      foregroundColor: colors.onSurface,
    ).merge(style);
    // The app's solid action: on Light, its white fill needs the edge.
    final solid = style.merge(NavisColorStyleData.playStyleOf(context));
    final buttons = <Widget>[
      for (final action in actions)
        FilledButton(
          key: action.key,
          style: action.filled ? solid : quiet,
          onPressed: switch (action.onPressed) {
            null => null,
            final onPressed => () => _press(onPressed),
          },
          child: Text(action.label, textAlign: TextAlign.center),
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final half = (box.maxWidth - _gap) / 2;
        bool fits(LibrarySyncAction action) {
          final painter = TextPainter(
            text: TextSpan(
              text: action.label,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final width = painter.width;
          painter.dispose();
          return width + _padding * 2 <= half;
        }

        if (buttons.length == 2 && actions.every(fits)) {
          return Row(
            children: <Widget>[
              Expanded(child: buttons.first),
              const SizedBox(width: _gap),
              Expanded(child: buttons.last),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final (index, button) in buttons.indexed) ...<Widget>[
              if (index > 0) const SizedBox(height: 8),
              button,
            ],
          ],
        );
      },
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
