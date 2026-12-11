import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';

typedef _StatusLine = ({String text, Key? key});

class SyncSettingsScreen extends ConsumerWidget {
  const new({this.focus, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;

  /// Supported interval choices in minutes. 0 = manual only.
  static const List<int> _intervalChoices = [0, 15, 30, 60, 120, 360, 720];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final syncState = ref.watch(librarySyncControllerProvider);
    final syncPolicy = ref.watch(syncNetworkPolicyProvider);
    final backgroundUnmeteredOnly = ref.watch(
      backgroundSyncUnmeteredOnlyProvider,
    );
    final serverConfig = ref.watch(serverConfigStateProvider).asData?.value;
    final androidBackgroundState = ref
        .watch(androidBackgroundSyncStatusProvider)
        .asData
        ?.value;
    final lastCatalogUpdate =
        syncState.lastCatalogUpdatedAt ??
        syncState.lastSyncedAt ??
        serverConfig?.lastSynced ??
        androidBackgroundState?.initialCatalogUsableAt;
    final lastChecked = syncState.lastCheckedAt ?? syncState.completedAt;
    final isRunning = syncState.isRunning;
    final hasFailure =
        syncState.status == LibrarySyncStatus.failed &&
        !syncState.isSilentFailure;
    final currentInterval = ref.watch(syncIntervalMinutesProvider);
    final showUpdatesMessaging = _showUpdatesMessaging(syncState);
    final showMobileDataAction =
        syncPolicy.isMetered && showUpdatesMessaging && !isRunning;
    final awaitingDeletionConfirmation =
        syncState.candidateStatus == 'awaitingDeletionConfirmation' &&
        syncState.deletionCandidateCount > 0;
    final destructiveOperation = _lastDestructiveOperation(
      l10n,
      ref.watch(librarySyncOperationLedgerProvider).asData?.value ??
          const <LibrarySyncOperationLedgerTableData>[],
    );
    final androidBackgroundAvailable = ref.watch(
      androidBackgroundSyncAvailableProvider,
    );
    // The hero says what the sync is doing; these detail lines wait in the
    // collapsed "Sync details" group.
    final heroLines = <String>[
      if (isRunning) librarySyncLabel(l10n, syncState),
      if (hasFailure && (syncState.errorMessage?.trim().isNotEmpty ?? false))
        l10n.syncSettingsFailureDescription,
      if (showUpdatesMessaging && syncPolicy.isMetered)
        l10n.syncSettingsUpdatesAvailableMetered
      else if (showUpdatesMessaging)
        l10n.syncSettingsUpdatesAvailable,
    ];
    final leadingLines = <_StatusLine>[
      if (syncState.remainingVerificationCount > 0)
        (
          text: l10n.syncSettingsRemainingVerification(
            syncState.remainingVerificationCount,
          ),
          key: null,
        ),
      // Between runs the hydration backlog is reported here rather than in
      // Library, where it would never clear.
      if (!isRunning && (syncState.pendingHydrationCount ?? 0) > 0)
        (
          text: syncState.onlyIncompleteAlbumDetails
              ? l10n.syncSettingsIncompleteAlbumDetails(
                  syncState.pendingHydrationCount!,
                )
              : l10n.syncSettingsPendingAlbumDetails(
                  syncState.pendingHydrationCount!,
                ),
          key: const ValueKey<String>('sync-settings-pending-album-details'),
        ),
    ];
    // Desktop shows the plan and pending work in the metrics grid instead.
    final planLines = <_StatusLine>[
      if (syncState.planKind != null)
        (
          text: l10n.syncSettingsStrategy(
            _humanize(syncState.planKind!.name),
            _humanize(syncState.planReason ?? 'selected by planner'),
          ),
          key: null,
        ),
      if (syncState.pendingWorkCount > 0)
        (
          text: l10n.syncSettingsPendingWork(syncState.pendingWorkCount),
          key: null,
        ),
    ];
    final trailingLines = <_StatusLine>[
      // The deletion confirmation has its own card above.
      if (syncState.candidateStatus != null && !awaitingDeletionConfirmation)
        (
          text: l10n.syncSettingsCandidate(
            _humanize(syncState.candidateStatus!),
          ),
          key: null,
        ),
      if (syncState.carriedForwardEntityCount > 0)
        (
          text: l10n.syncSettingsCarriedForward(
            syncState.carriedForwardEntityCount,
          ),
          key: null,
        ),
      if (!desktopMode && syncState.lastApplyDurationMs != null)
        (
          text: l10n.syncSettingsApplyDuration(syncState.lastApplyDurationMs!),
          key: null,
        ),
      if (syncState.failureCategory != null &&
          // A busy category is never a visible failure (it reads 'sync' once
          // shown) and may be carried by the running state of the retry.
          syncState.failureCategory != 'databaseBusy')
        (
          text: l10n.syncSettingsDegradation(
            _humanize(syncState.failureCategory!),
          ),
          key: null,
        ),
      if (!desktopMode &&
          (syncState.apiRequests > 0 || syncState.lastRunBytes > 0))
        (
          text: l10n.syncSettingsUsage(
            syncState.apiRequests,
            formatBytes(syncState.lastRunBytes),
          ),
          key: null,
        ),
      if (syncState.canonicalizedSongCount > 0 ||
          syncState.ambiguousMatchCount > 0)
        (
          text: l10n.syncSettingsIdentitySummary(
            syncState.canonicalizedSongCount,
            syncState.ambiguousMatchCount,
          ),
          key: null,
        ),
    ];
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final androidRow = androidBackgroundAvailable && serverConfig != null;
    final lastCheckedText = lastChecked == null
        ? l10n.syncSettingsHeroNeverChecked
        : l10n.syncSettingsHeroLastChecked(
            _shortTimestamp(context, lastChecked),
          );
    final nextCheckText = currentInterval <= 0
        ? l10n.syncSettingsHeroManualOnly
        : syncState.nextAutomaticCheckAt == null
        ? l10n.syncSettingsNextAutomaticCheckScheduling
        : l10n.syncSettingsHeroNextCheck(
            _shortTimestamp(context, syncState.nextAutomaticCheckAt!),
          );
    final retry = hasFailure && !isRunning;
    final heroActions = <Widget>[
      if (isRunning)
        OutlinedButton(
          onPressed: () =>
              ref.read(librarySyncControllerProvider.notifier).cancelSync(),
          child: Text(l10n.commonCancel),
        )
      else ...<Widget>[
        if (retry)
          FilledButton(
            onPressed: () =>
                ref.read(librarySyncControllerProvider.notifier).syncNow(),
            child: Text(l10n.commonRetry),
          ),
        FilledButton.tonal(
          style: NavisColorStyleData.tonalStyleOf(context),
          onPressed: () =>
              ref.read(librarySyncControllerProvider.notifier).syncNow(),
          child: Text(l10n.syncSettingsSyncLibraryNow),
        ),
        if (showMobileDataAction)
          FilledButton.icon(
            onPressed: () => ref
                .read(librarySyncControllerProvider.notifier)
                .syncUsingMobileData(),
            icon: const Icon(Icons.signal_cellular_alt),
            label: Text(l10n.syncSettingsSyncUsingMobileData),
          ),
      ],
    ];
    const rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !desktopMode && !settingsInPane(context),
        leading: desktopMode && !settingsInPane(context)
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              )
            : null,
        title: Text(l10n.syncSettingsTitle),
      ),
      body: SettingsFocusScope(
        focus: focus,
        child: SettingsPageWidth(
          fill: settingsTwoColumns(context),
          child: DockInsetBuilder(
            builder: (context, dockInset) => ListView(
              scrollCacheExtent: focus != null
                  ? const ScrollCacheExtent.pixels(20000)
                  : null,
              padding: EdgeInsets.fromLTRB(
                desktopMode ? 8 : 0,
                8,
                desktopMode ? 8 : 0,
                16 + dockInset,
              ),
              children: SettingsColumns.split(context, <Widget>[
                // ── Status: what the sync is doing, and what to do about it
                _SyncHero(
                  lead:
                      librarySyncLead(context, syncState) ??
                      Icon(Icons.sync_rounded, size: 48, color: cs.outline),
                  title: librarySyncStatusLabel(l10n, syncState),
                  lines: heroLines,
                  quiet: '$lastCheckedText · $nextCheckText',
                  actions: heroActions,
                ),
                if (awaitingDeletionConfirmation)
                  StatusCard(
                    glyph: Icon(
                      Icons.warning_amber_rounded,
                      size: 20,
                      color: NavisTokens.of(context).quietWarningAccent,
                    ),
                    title: l10n.syncSettingsRepairDeletionConfirmationPending(
                      syncState.deletionCandidateCount,
                    ),
                    actionLabel: l10n.syncSettingsReviewAction,
                    onAction: isRunning
                        ? null
                        : () => _repairLibrary(
                            context,
                            ref,
                            syncPolicy.isMetered,
                          ),
                  ),
                if (destructiveOperation != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
                    child: MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            l10n.syncSettingsLastLibraryChangeLabel,
                            style: theme.textTheme.bodyLarge,
                          ),
                          Text(
                            destructiveOperation.summary,
                            style: _quietStyle(theme),
                          ),
                          Text(
                            _formatTimestamp(
                              context,
                              l10n,
                              destructiveOperation.occurredAt,
                            ),
                            style: _quietStyle(theme),
                          ),
                        ],
                      ),
                    ),
                  ),

                // ── Automatic Sync
                AppearanceHeading(
                  title: l10n.syncSettingsAutomaticSection,
                  level: AppearanceHeadingLevel.section,
                ),
                // A Builder: the desktop popover anchors to this row.
                Builder(
                  builder: (rowContext) => ListTile(
                    key: const ValueKey<String>('sync-settings-interval'),
                    contentPadding: rowPadding,
                    title: Text(l10n.syncSettingsIntervalLabel),
                    subtitle: Text(_intervalLabel(l10n, currentInterval)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        _chooseInterval(rowContext, ref, currentInterval),
                  ),
                ),
                SettingsSearchTarget(
                  item: SettingsSearchItem.syncMobileData,
                  child: NavisSwitchListTile(
                    contentPadding: rowPadding,
                    value: backgroundUnmeteredOnly,
                    onChanged: (enabled) async {
                      final dao = ref
                          .read(navisDatabaseProvider)
                          .appSettingsDao;
                      await dao.updateBackgroundSyncUnmeteredOnly(
                        enabled: enabled,
                      );
                    },
                    title: Text(l10n.syncSettingsBackgroundUnmeteredOnlyLabel),
                    subtitle: Text(
                      l10n.syncSettingsBackgroundUnmeteredOnlyDescription,
                    ),
                  ),
                ),
                if (androidRow)
                  ListTile(
                    key: const ValueKey<String>('sync-settings-android'),
                    contentPadding: rowPadding,
                    title: Text(l10n.syncSettingsAndroidBackgroundTitle),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          androidBackgroundState
                                      ?.androidBackgroundSyncEnabled !=
                                  true
                              ? l10n.syncSettingsAndroidBackgroundDisabled
                              : currentInterval <= 0
                              ? l10n.syncSettingsAndroidBackgroundManual
                              : l10n.syncSettingsAndroidBackgroundCadence(
                                  androidBackgroundState
                                          ?.androidRequestedIntervalMinutes ??
                                      currentInterval,
                                ),
                        ),
                        if (androidBackgroundState?.androidWorkState ==
                                'blocked' &&
                            backgroundUnmeteredOnly)
                          Text(
                            l10n.syncSettingsAndroidBackgroundWaitingUnmetered,
                          ),
                      ],
                    ),
                  ),
                const SettingsColumnBreak(),

                // ── Library
                AppearanceHeading(
                  title: l10n.syncSettingsLibrarySection,
                  level: AppearanceHeadingLevel.section,
                ),
                ListTile(
                  key: const ValueKey<String>('sync-settings-repair'),
                  contentPadding: rowPadding,
                  enabled: !isRunning,
                  title: Text(
                    isRunning
                        ? l10n.syncSettingsRepairLibraryMetadataRunning
                        : l10n.syncSettingsRepairLibraryMetadata,
                  ),
                  subtitle: Text(
                    l10n.syncSettingsRepairLibraryMetadataDescription,
                  ),
                  onTap: () =>
                      _repairLibrary(context, ref, syncPolicy.isMetered),
                ),
                if (awaitingDeletionConfirmation)
                  ListTile(
                    key: const ValueKey<String>('sync-settings-discard'),
                    contentPadding: rowPadding,
                    enabled: !isRunning,
                    textColor: cs.error,
                    title: Text(l10n.syncSettingsRepairDiscardCandidate),
                    onTap: () => _discardRepairCandidate(context, ref),
                  ),
                const SizedBox(height: 8),
                // Planner, timing and worker facts for troubleshooting.
                SettingsCollapsibleGroup(
                  leading: const Icon(Icons.tune),
                  title: l10n.syncSettingsDetailsTitle,
                  buildCollapsed: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsetsDirectional.symmetric(
                          horizontal: 16,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            ..._statusLineWidgets(context, leadingLines),
                            if (desktopMode)
                              _DesktopSyncStatusMetrics(
                                plan: syncState.planKind == null
                                    ? null
                                    : '${_humanize(syncState.planKind!.name)}\n'
                                          '${_humanize(syncState.planReason ?? 'selected by planner')}',
                                pendingWork: syncState.pendingWorkCount > 0
                                    ? l10n.syncSettingsPendingWorkValue(
                                        syncState.pendingWorkCount,
                                      )
                                    : null,
                                catalogApply:
                                    syncState.lastApplyDurationMs == null
                                    ? null
                                    : l10n.syncSettingsCatalogUpdateValue(
                                        syncState.lastApplyDurationMs!,
                                      ),
                                lastRun:
                                    syncState.apiRequests > 0 ||
                                        syncState.lastRunBytes > 0
                                    ? l10n.syncSettingsLastRunValue(
                                        syncState.apiRequests,
                                        formatBytes(syncState.lastRunBytes),
                                      )
                                    : null,
                                l10n: l10n,
                              )
                            else
                              ..._statusLineWidgets(context, planLines),
                            ..._statusLineWidgets(context, trailingLines),
                            const SizedBox(height: 4),
                          ],
                        ),
                      ),
                      if (syncState.nextRetryAt != null)
                        ListTile(
                          title: Text(l10n.syncSettingsNextRetryLabel),
                          subtitle: Text(
                            _formatTimestamp(
                              context,
                              l10n,
                              syncState.nextRetryAt,
                            ),
                          ),
                        ),
                      ListTile(
                        title: Text(l10n.syncSettingsLastCatalogUpdateLabel),
                        subtitle: Text(
                          '${_formatTimestamp(context, l10n, lastCatalogUpdate)}'
                          ' • ${_freshnessLabel(l10n, syncState.freshness)}',
                        ),
                      ),
                      ListTile(
                        title: Text(l10n.syncSettingsLastAuxiliaryUpdateLabel),
                        subtitle: Text(
                          _formatTimestamp(
                            context,
                            l10n,
                            syncState.lastAuxiliarySyncedAt,
                          ),
                        ),
                      ),
                      if (androidRow) ...<Widget>[
                        ListTile(
                          title: Text(
                            l10n.syncSettingsAndroidBackgroundLastAttempt,
                          ),
                          subtitle: Text(
                            androidBackgroundState?.androidWorkerCompletedAt ==
                                    null
                                ? l10n.syncSettingsAndroidBackgroundNoAttempt
                                : _formatTimestamp(
                                    context,
                                    l10n,
                                    androidBackgroundState!
                                        .androidWorkerCompletedAt,
                                  ),
                          ),
                        ),
                        if (androidBackgroundState?.androidWorkerResult != null)
                          ListTile(
                            title: Text(
                              l10n.syncSettingsAndroidBackgroundOutcome(
                                androidBackgroundState!.androidWorkerResult ==
                                        'deferredSetup'
                                    ? l10n.syncSettingsAndroidBackgroundDeferredSetup
                                    : _humanize(
                                        androidBackgroundState
                                            .androidWorkerResult!,
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// The quiet reading style: a value under its row title.
  TextStyle? _quietStyle(ThemeData theme) => theme.textTheme.bodyMedium
      ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

  /// "Dec 11 9:41 AM": short, for the hero's one quiet line.
  String _shortTimestamp(BuildContext context, DateTime value) {
    final material = MaterialLocalizations.of(context);
    final local = value.toLocal();
    final date = local.year == DateTime.now().year
        ? material.formatShortMonthDay(local)
        : material.formatShortDate(local);
    return '$date ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  /// Asks for the interval in a radio list; a pick saves at once.
  Future<void> _chooseInterval(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    final theme = Theme.of(context);
    final picked = await showNavisModalSheet<int>(
      context: context,
      anchorContext: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
                child: Text(
                  l10n.syncSettingsIntervalLabel,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                child: Text(
                  l10n.syncSettingsIntervalDescription,
                  style: _quietStyle(theme),
                ),
              ),
              RadioGroup<int>(
                groupValue: current,
                // Tapping the current choice just closes the sheet.
                onChanged: (value) =>
                    Navigator.pop(sheetContext, value ?? current),
                child: Column(
                  children: <Widget>[
                    for (final minutes in _intervalChoices)
                      RadioListTile<int>(
                        key: ValueKey<String>('sync-interval-$minutes'),
                        contentPadding: const EdgeInsetsDirectional.symmetric(
                          horizontal: 16,
                        ),
                        toggleable: true,
                        value: minutes,
                        title: Text(_intervalLabel(l10n, minutes)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != current) {
      await dao.updateSyncIntervalMinutes(picked);
    }
  }

  /// One small, spaced body line per status entry that applies.
  List<Widget> _statusLineWidgets(
    BuildContext context,
    List<_StatusLine> lines,
  ) {
    final style = Theme.of(context).textTheme.bodySmall;
    return <Widget>[
      for (final line in lines) ...<Widget>[
        const SizedBox(height: 8),
        Text(line.text, key: line.key, style: style),
      ],
    ];
  }

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
  }) async {
    final confirmed = await showConfirmDialog(
      context,
      title: title,
      message: body,
      confirmLabel: action,
    );
    return confirmed;
  }

  Future<void> _repairLibrary(
    BuildContext context,
    WidgetRef ref,
    bool isMetered,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final syncState = ref.read(librarySyncControllerProvider);
    // What the dialog shows is what the user confirms, once: this server's
    // hold, its generation, item count and removal set. A hold that changed
    // meanwhile asks again. The dialog opens only when that full confirmation
    // can be built; otherwise there is nothing to confirm and the press runs
    // the ordinary repair.
    final confirmation = syncState.heldDeletionConfirmation(
      ref.read(serverConfigStateProvider).asData?.value?.id,
    );
    if (confirmation != null) {
      final confirmed = await _confirm(
        context,
        title: l10n.syncSettingsRepairDeletionConfirmationTitle,
        body: l10n.syncSettingsRepairDeletionConfirmationBody(
          syncState.deletionCandidateCount,
        ),
        action: l10n.syncSettingsRepairDeletionConfirmationAction,
      );
      if (!confirmed) return;
      if (!context.mounted) {
        return;
      }
    }
    var allowMeteredBroadOverride = false;
    if (isMetered) {
      final confirmed = await _confirm(
        context,
        title: l10n.syncSettingsRepairMeteredConfirmTitle,
        body: l10n.syncSettingsRepairMeteredConfirmBody,
        action: l10n.syncSettingsRepairMeteredConfirmAction,
      );
      if (!confirmed) return;
      allowMeteredBroadOverride = true;
    }
    if (!context.mounted) return;
    // Ordinary repair runs in the background from here: the persistent status
    // card below reports progress and offers Retry/Cancel, so the user stays
    // in control and is never forced out to a blocking rebuild screen.
    unawaited(
      ref
          .read(librarySyncControllerProvider.notifier)
          .repairLibrary(
            allowMeteredBroadOverride: allowMeteredBroadOverride,
            confirmation: confirmation,
          ),
    );
  }

  Future<void> _discardRepairCandidate(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await _confirm(
      context,
      title: l10n.syncSettingsRepairDiscardCandidateTitle,
      body: l10n.syncSettingsRepairDiscardCandidateBody,
      action: l10n.syncSettingsRepairDiscardCandidate,
    );
    if (confirmed && context.mounted) {
      final discarded = await ref
          .read(librarySyncControllerProvider.notifier)
          .discardAwaitingRepairCandidate();
      if (!discarded && context.mounted) {
        // Refused: a sync owns the candidate until it ends, or the hold is
        // already gone.
        showAppNotice(
          context,
          message: l10n.syncSettingsRepairDiscardCandidateBusy,
        );
      }
    }
  }

  static bool _showUpdatesMessaging(LibrarySyncState state) {
    if (state.scanDeferred) return false;
    return state.updatesAvailable || _hasDeferredBroadWork(state);
  }

  static bool _hasDeferredBroadWork(LibrarySyncState state) {
    if (state.status != LibrarySyncStatus.deferred || state.scanDeferred) {
      return false;
    }
    final planKind = state.planKind;
    if (planKind == null) {
      return false;
    }
    return switch (planKind) {
      LibrarySyncPlanKind.catalogSnapshot ||
      LibrarySyncPlanKind.fullRepair ||
      LibrarySyncPlanKind.deltaReconcile ||
      LibrarySyncPlanKind.compatibilityAudit => true,
      _ => false,
    };
  }

  String _freshnessLabel(
    AppLocalizations l10n,
    LibrarySyncFreshness freshness,
  ) {
    return switch (freshness) {
      LibrarySyncFreshness.current => l10n.syncSettingsFreshnessCurrent,
      LibrarySyncFreshness.verificationPending =>
        l10n.syncSettingsFreshnessPending,
      LibrarySyncFreshness.repairRecommended =>
        l10n.syncSettingsFreshnessRepair,
    };
  }

  String _intervalLabel(AppLocalizations l10n, int minutes) {
    if (minutes <= 0) return l10n.syncSettingsIntervalManual;
    if (minutes < 60) return l10n.syncSettingsIntervalMinutes(minutes);
    final hours = minutes ~/ 60;
    return l10n.syncSettingsIntervalHours(hours);
  }

  String _formatTimestamp(
    BuildContext context,
    AppLocalizations l10n,
    DateTime? value,
  ) {
    if (value == null) {
      return l10n.syncSettingsNeverSynced;
    }
    final material = MaterialLocalizations.of(context);
    // Sync deadlines can be UTC (the scheduler's own values); always show
    // the device's local time.
    final local = value.toLocal();
    return '${material.formatFullDate(local)} '
        '${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  String _humanize(String value) {
    return value
        .replaceAllMapped(
          RegExp('([a-z0-9])([A-Z])'),
          (match) => '${match.group(1)} ${match.group(2)}',
        )
        .replaceAll('_', ' ')
        .toLowerCase();
  }

  _DestructiveOperation? _lastDestructiveOperation(
    AppLocalizations l10n,
    List<LibrarySyncOperationLedgerTableData> operations,
  ) {
    for (final operation in operations) {
      final removed = _removedCounts(operation.detailsJson);
      if (removed == null || removed.total == 0) {
        continue;
      }
      final summary = switch (operation.operation) {
        'catalogPromotion' => l10n.syncSettingsCatalogPromotionRemovalSummary(
          removed.artists,
          removed.albums,
          removed.songs,
        ),
        'starredReconciliation' =>
          l10n.syncSettingsStarredReconciliationRemovalSummary(
            removed.artists,
            removed.albums,
            removed.songs,
          ),
        _ => null,
      };
      if (summary != null) {
        return _DestructiveOperation(
          summary: summary,
          occurredAt: operation.occurredAt,
        );
      }
    }
    return null;
  }

  _OperationCounts? _removedCounts(String detailsJson) {
    try {
      final decoded = jsonDecode(detailsJson);
      if (decoded is! Map<String, Object?>) {
        return null;
      }
      final removed = decoded['removed'];
      if (removed is! Map<String, Object?>) {
        return null;
      }
      return _OperationCounts(
        artists: _asCount(removed['artists']),
        albums: _asCount(removed['albums']),
        songs: _asCount(removed['songs']),
      );
    } on FormatException {
      return null;
    }
  }

  int _asCount(Object? value) {
    if (value is int) {
      return value < 0 ? 0 : value;
    }
    if (value is num) {
      return value < 0 ? 0 : value.toInt();
    }
    if (value is String) {
      return int.tryParse(value) ?? 0;
    }
    return 0;
  }
}

class _DesktopSyncStatusMetrics extends StatelessWidget {
  const new({
    required this.l10n,
    this.plan,
    this.pendingWork,
    this.catalogApply,
    this.lastRun,
  });

  final AppLocalizations l10n;
  final String? plan;
  final String? pendingWork;
  final String? catalogApply;
  final String? lastRun;

  @override
  Widget build(BuildContext context) {
    final metrics = <({String label, String value})>[
      if (plan != null) (label: l10n.syncSettingsPlanLabel, value: plan!),
      if (pendingWork != null)
        (label: l10n.syncSettingsPendingWorkLabel, value: pendingWork!),
      if (catalogApply != null)
        (label: l10n.syncSettingsCatalogUpdateLabel, value: catalogApply!),
      if (lastRun != null)
        (label: l10n.syncSettingsLastRunLabel, value: lastRun!),
    ];
    if (metrics.isEmpty) {
      return const SizedBox.shrink();
    }

    final textTheme = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columnCount = constraints.maxWidth >= 560 ? 4 : 2;
          const gap = 24.0;
          final itemWidth =
              (constraints.maxWidth - gap * (columnCount - 1)) / columnCount;
          return Wrap(
            spacing: gap,
            runSpacing: 16,
            children: metrics
                .map(
                  (metric) => SizedBox(
                    width: itemWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          metric.label,
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(metric.value, style: textTheme.bodyMedium),
                      ],
                    ),
                  ),
                )
                .toList(growable: false),
          );
        },
      ),
    );
  }
}

class _DestructiveOperation {
  const new({required this.summary, required this.occurredAt});

  final String summary;
  final DateTime occurredAt;
}

class _OperationCounts {
  const new({required this.artists, required this.albums, required this.songs});

  final int artists;
  final int albums;
  final int songs;

  int get total => artists + albums + songs;
}

/// The page's opening: the sync's glyph, state in words, one quiet line of
/// timing and the actions that apply. Centred on a phone; glyph at the start
/// with everything left-aligned once the column is wide.
class _SyncHero extends StatelessWidget {
  const new({
    required this.lead,
    required this.title,
    required this.lines,
    required this.quiet,
    required this.actions,
  });

  final Widget lead;
  final String title;
  final List<String> lines;
  final String quiet;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 480;
        final align = wide
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center;
        final textAlign = wide ? TextAlign.start : TextAlign.center;
        final text = Column(
          crossAxisAlignment: align,
          children: <Widget>[
            Text(
              title,
              textAlign: textAlign,
              style: theme.textTheme.titleMedium,
            ),
            for (final line in lines) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                line,
                textAlign: textAlign,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              quiet,
              textAlign: textAlign,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: wide ? WrapAlignment.start : WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: actions,
            ),
          ],
        );
        return Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 8),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(width: 64, child: Center(child: lead)),
                    const SizedBox(width: 16),
                    Expanded(child: text),
                  ],
                )
              : Column(
                  children: <Widget>[lead, const SizedBox(height: 12), text],
                ),
        );
      },
    );
  }
}
