import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';
import 'dart:convert';

import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/player/presentation/mix_diagnostics.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/settings/data/recent_logs_report.dart';
import 'package:navis/src/features/settings/data/update_repository.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/database/daos/network_usage_dao.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/settings/domain/update_delivery.dart';
import 'package:navis/src/features/settings/domain/update_delivery_resolver.dart';
import 'package:navis/src/features/settings/domain/update_info.dart';
import 'package:navis/src/features/settings/presentation/update_dialog.dart';
import 'package:navis/src/features/settings/presentation/update_pull_check.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/utils/external_links.dart';
import 'package:navis/src/utils/network_usage_meter.dart';
import 'package:navis/src/utils/format_utils.dart';

import 'package:navis/src/utils/external_url.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// Displays app version, open-source licenses, and repository links.
class AboutScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  ConsumerState<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends ConsumerState<AboutScreen> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final updateAsync = ref.watch(updateProvider);
    // "Check now" is the user's own request, so only the master and updates
    // service switches block it; the automatic check has its own switch in
    // Integrations.
    final checksAllowed = ref.watch(
      integrationPolicyProvider.select(
        (policy) => policy.isServiceEnabled(IntegrationService.updates),
      ),
    );
    final packageInfo = ref.watch(packageInfoProvider).asData?.value;
    final version = packageInfo?.version ?? '';
    // Dev builds are stamped `--build-name=X --build-number=N` and tagged
    // `vX-dev.N` (tool/dev_release.sh); the updater compares the same number.
    final buildNumber = packageInfo?.buildNumber ?? '';
    final versionLabel =
        ref.watch(devChannelBuildProvider) && buildNumber.isNotEmpty
        ? '$version-dev.$buildNumber'
        : version;
    final showUpdateControls = updateUiAvailable;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;

    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !desktopMode && !settingsInPane(context),
        leading: desktopMode && !settingsInPane(context)
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              )
            : null,
        title: Text(l10n.aboutTitle),
      ),
      body: SettingsFocusScope(
        focus: widget.focus,
        opt: widget.focusOpt,
        child: SettingsPageWidth(
          fill: settingsTwoColumns(context),
          child: DockInsetBuilder(
            builder: (context, dockInset) => ListView(
              scrollCacheExtent: widget.focus != null
                  ? const ScrollCacheExtent.pixels(20000)
                  : null,
              padding: EdgeInsetsDirectional.fromSTEB(
                desktopMode ? 8 : 0,
                8,
                desktopMode ? 8 : 0,
                16 + dockInset,
              ),
              children: SettingsColumns.split(context, <Widget>[
                _AboutHero(
                  version: versionLabel,
                  onCopyDetails: () async {
                    final l10n = AppLocalizations.of(context)!;
                    try {
                      await ref
                          .read(playbackRecoveryServiceProvider)
                          .copyDetails();
                      if (!context.mounted) return;
                      showAppNotice(
                        context,
                        message: l10n.startupDetailsCopied,
                      );
                    } on Object {
                      if (!context.mounted) return;
                      showAppNotice(
                        context,
                        message: l10n.playbackRecoveryActionFailed,
                        level: AppNoticeLevel.error,
                      );
                    }
                  },
                  updatesVisible: showUpdateControls,
                  checksAllowed: checksAllowed,
                  update: updateAsync,
                  onCheckNow: () =>
                      checkForUpdatesNow(ref, announceUpToDate: false),
                  onInstall: updateAsync.asData?.value == null
                      ? null
                      : () => unawaited(
                          _handleUpdateAction(
                            context,
                            ref,
                            updateAsync.asData!.value!,
                          ),
                        ),
                ),
                const _AboutNavisSection(),
                const SettingsColumnBreak(),
                _buildDataUsageSection(context),
                _AboutHelp(version: version),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleUpdateAction(
    BuildContext context,
    WidgetRef ref,
    UpdateInfo info,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final updateService = ref.read(updateServiceProvider);
    if (info.delivery == UpdateDelivery.storeRedirect) {
      final launched = await updateService.openPlayStoreListing(
        fallbackUrl: info.htmlUrl,
      );
      if (!context.mounted) {
        return;
      }
      if (!launched) {
        showAppNotice(
          context,
          message: l10n.updatePlayStoreFallbackNotice,
          level: AppNoticeLevel.info,
        );
      }
      return;
    }

    if (info.downloadUrl != null) {
      await showUpdateDialog(
        context,
        info,
        updateService: updateService,
        refresh: freshUpdateCheck(context),
      );
      return;
    }

    await launchExternalHttpUrl(info.htmlUrl);
  }

  Widget _buildDataUsageSection(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final today = ref.watch(networkUsageTotalProvider(1));
    final sevenDays = ref.watch(networkUsageTotalProvider(7));
    final thirtyDays = ref.watch(networkUsageTotalProvider(30));
    final categoryTotals = ref.watch(networkUsageCategoryTotalsProvider(7));
    const rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        AppearanceHeading(
          title: l10n.aboutDataUsageTitle,
          level: AppearanceHeadingLevel.section,
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 4),
          child: Text(
            l10n.aboutDataUsageSubtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Material(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: NavisShapeData.of(context).mdAll,
            child: IntrinsicHeight(
              child: Row(
                children: <Widget>[
                  _UsageStat(
                    label: l10n.aboutDataUsageToday,
                    value: _formatUsageBytes(today),
                  ),
                  const VerticalDivider(width: 1),
                  _UsageStat(
                    label: l10n.aboutDataUsageSevenDays,
                    value: _formatUsageBytes(sevenDays),
                  ),
                  const VerticalDivider(width: 1),
                  _UsageStat(
                    label: l10n.aboutDataUsageThirtyDays,
                    value: _formatUsageBytes(thirtyDays),
                  ),
                ],
              ),
            ),
          ),
        ),
        SettingsCollapsibleGroup(
          leading: const Icon(Icons.stacked_bar_chart_outlined),
          title: l10n.aboutDataUsageBreakdown,
          // Unbuilt while closed: its loading bar never stops animating.
          buildCollapsed: false,
          child: Column(
            children: categoryTotals.when(
              data: (totals) {
                if (totals.isEmpty) {
                  return <Widget>[
                    ListTile(
                      title: Text(l10n.aboutDataUsageEmpty),
                      dense: true,
                    ),
                  ];
                }
                return totals
                    .map(
                      (total) => ListTile(
                        dense: true,
                        title: Text(_categoryLabel(l10n, total.category)),
                        subtitle: Text(
                          '${_networkTypeLabel(l10n, total.networkType)} - '
                          '${l10n.aboutDataUsageRequests(total.requestCount)}',
                        ),
                        trailing: Text(formatBytes(total.bytes)),
                      ),
                    )
                    .toList(growable: false);
              },
              loading: () => const <Widget>[
                ListTile(dense: true, title: LinearProgressIndicator()),
              ],
              error: (_, _) => <Widget>[
                ListTile(
                  dense: true,
                  title: Text(l10n.aboutDataUsageUnavailable),
                ),
              ],
            ),
          ),
        ),
        ListTile(
          contentPadding: rowPadding,
          leading: const Icon(Icons.restart_alt_outlined),
          iconColor: theme.colorScheme.error,
          textColor: theme.colorScheme.error,
          title: Text(l10n.aboutDataUsageReset),
          onTap: () => _confirmResetUsageStats(context),
        ),
      ],
    );
  }

  String _formatUsageBytes(AsyncValue<NetworkUsageTotal> value) {
    return value.when(
      data: (total) => formatBytes(total.bytes),
      loading: () => '...',
      error: (_, _) => '--',
    );
  }

  Future<void> _confirmResetUsageStats(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.aboutDataUsageResetConfirmTitle,
      message: l10n.aboutDataUsageResetConfirmMessage,
      confirmLabel: l10n.aboutDataUsageResetConfirmAction,
      cancelLabel: l10n.aboutDataUsageResetCancel,
    );
    if (!confirmed || !mounted || !context.mounted) {
      return;
    }

    try {
      await ref.read(networkUsageMeterProvider).clearAll();
    } on Object {
      if (!mounted || !context.mounted) return;
      showAppNotice(
        context,
        message: l10n.aboutDataUsageResetFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  String _categoryLabel(AppLocalizations l10n, String category) {
    if (category == NetworkUsageCategory.audioStream.key) {
      return l10n.aboutDataUsageCategoryAudioStreaming;
    }
    if (category == NetworkUsageCategory.download.key) {
      return l10n.aboutDataUsageCategoryDownloads;
    }
    if (category == NetworkUsageCategory.coverArt.key) {
      return l10n.aboutDataUsageCategoryCoverArt;
    }
    if (category == NetworkUsageCategory.librarySync.key) {
      return l10n.aboutDataUsageCategoryLibrarySync;
    }
    if (category == NetworkUsageCategory.lyrics.key) {
      return l10n.aboutDataUsageCategoryLyrics;
    }
    if (category == NetworkUsageCategory.scrobble.key) {
      return l10n.aboutDataUsageCategoryScrobbling;
    }
    if (category == NetworkUsageCategory.recommendations.key) {
      return l10n.aboutDataUsageCategoryRecommendations;
    }
    if (category == NetworkUsageCategory.updates.key) {
      return l10n.aboutDataUsageCategoryUpdates;
    }
    return l10n.aboutDataUsageCategoryOtherApi;
  }

  String _networkTypeLabel(AppLocalizations l10n, String networkType) {
    return switch (networkType) {
      'wifi' => l10n.aboutDataUsageNetworkWifi,
      'cellular' => l10n.aboutDataUsageNetworkMobile,
      'offline' => l10n.aboutDataUsageNetworkOffline,
      _ => l10n.aboutDataUsageNetworkOther,
    };
  }
}

class _UsageStat extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Semantics(
        container: true,
        label: '$label: $value',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          child: Column(
            children: <Widget>[
              Text(
                value,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Icon, name, version, and the update controls (only where the platform
/// updates itself: [updatesVisible]).
class _AboutHero extends StatelessWidget {
  const new({
    required this.version,
    required this.onCopyDetails,
    required this.updatesVisible,
    required this.checksAllowed,
    required this.update,
    required this.onCheckNow,
    required this.onInstall,
  });

  final String version;
  final VoidCallback onCopyDetails;
  final bool updatesVisible;

  /// False while Online services or update checks are off in Integrations.
  final bool checksAllowed;
  final AsyncValue<UpdateInfo?> update;
  final VoidCallback onCheckNow;
  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final note = checksAllowed ? null : l10n.updateCheckOffInIntegrations;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 8),
      child: Column(
        children: <Widget>[
          const NavisIcon(size: 96, tintWithAccent: true),
          const SizedBox(height: 12),
          Text('Navis', style: theme.textTheme.headlineMedium),
          const SizedBox(height: 4),
          GestureDetector(
            key: const ValueKey<String>('about-startup-details'),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: version));
              if (!context.mounted) return;
              showAppNotice(
                context,
                message: AppLocalizations.of(context)!.albumDetailTitleCopied,
              );
            },
            onLongPress: onCopyDetails,
            child: Text(
              '${l10n.aboutVersion} $version',
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ),
          if (updatesVisible) ...<Widget>[
            const SizedBox(height: 16),
            _UpdatePill(
              checksAllowed: checksAllowed,
              update: update,
              onCheckNow: onCheckNow,
              onInstall: onInstall,
            ),
            if (note != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                note,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// The one update control under the version: its state and its button in a
/// single pill (Check for Updates, Checking…, Up to date · Check again,
/// Update to X, Check failed · Try again). While an update is waiting a quiet
/// "Check again" stays under it.
class _UpdatePill extends StatefulWidget {
  const new({
    required this.checksAllowed,
    required this.update,
    required this.onCheckNow,
    required this.onInstall,
  });

  final bool checksAllowed;
  final AsyncValue<UpdateInfo?> update;
  final VoidCallback onCheckNow;
  final VoidCallback? onInstall;

  @override
  State<_UpdatePill> createState() => _UpdatePillState();
}

class _UpdatePillState extends State<_UpdatePill> {
  /// The person asked for a check that has not settled yet.
  bool _asked = false;

  bool get checksAllowed => widget.checksAllowed;
  AsyncValue<UpdateInfo?> get update => widget.update;
  VoidCallback? get onInstall => widget.onInstall;

  void onCheckNow() {
    setState(() => _asked = true);
    widget.onCheckNow();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    if (!update.isLoading) _asked = false;
    // The provider retries a failed check on its own timers, which also reads
    // as loading with the old error attached: that is not shown as Checking…,
    // the person's own retry is.
    final checking = update.isLoading && (!update.hasError || _asked);
    final info = update.asData?.value;
    const size = Size(0, 48);

    // Disabled while checking, with a still icon: a spinner would keep the
    // page animating for as long as the request hangs.
    Widget pill(
      String label,
      IconData icon,
      VoidCallback? onPressed, {
      ButtonStyle? style,
    }) => FilledButton.tonalIcon(
      key: const ValueKey<String>('about-check-updates'),
      onPressed: onPressed,
      style: FilledButton.styleFrom(minimumSize: size).merge(style),
      icon: Icon(icon, size: 18),
      label: Text(label, textAlign: TextAlign.center),
    );

    if (!checksAllowed) {
      return pill(l10n.updateCheckTitle, Icons.refresh, null);
    }
    if (checking) {
      return pill(l10n.updateChecking, Icons.sync, null);
    }
    if (update.hasError) {
      return pill(
        l10n.updatePillFailed,
        Icons.error_outline,
        onCheckNow,
        style: FilledButton.styleFrom(
          backgroundColor: scheme.errorContainer,
          foregroundColor: scheme.onErrorContainer,
        ),
      );
    }
    if (info != null) {
      final version =
          info.version ?? info.tagName.replaceFirst(RegExp('^v'), '');
      return Column(
        children: <Widget>[
          FilledButton.icon(
            key: const ValueKey<String>('about-update-pill'),
            onPressed: onInstall,
            style: FilledButton.styleFrom(minimumSize: size),
            icon: Icon(switch (info.delivery) {
              UpdateDelivery.storeRedirect => Icons.shop_2_outlined,
              UpdateDelivery.releasePage => Icons.open_in_new,
              _ => Icons.install_mobile,
            }, size: 18),
            label: Text(switch (info.delivery) {
              UpdateDelivery.storeRedirect => l10n.updateOpenPlayStore,
              UpdateDelivery.releasePage => l10n.updatePillDownload(version),
              _ => l10n.updatePillInstall(version),
            }, textAlign: TextAlign.center),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            key: const ValueKey<String>('about-check-updates'),
            onPressed: onCheckNow,
            style: TextButton.styleFrom(minimumSize: size),
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(l10n.updateCheckAgain),
          ),
        ],
      );
    }
    return pill(l10n.updatePillUpToDate, Icons.check, onCheckNow);
  }
}

/// Changelog, Privacy and Open-Source Licenses.
class _AboutNavisSection extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    const rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const AppearanceHeading(
          title: 'Navis',
          level: AppearanceHeadingLevel.section,
        ),
        SettingsSearchTarget(
          item: SettingsSearchItem.changelog,
          child: ListTile(
            contentPadding: rowPadding,
            leading: const Icon(Icons.history_outlined),
            title: Text(l10n.aboutChangelog),
            subtitle: Text(l10n.aboutChangelogSub),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => NavService.openChangelog(context),
          ),
        ),
        SettingsSearchTarget(
          item: SettingsSearchItem.privacy,
          child: ListTile(
            contentPadding: rowPadding,
            leading: const Icon(Icons.privacy_tip_outlined),
            title: Text(l10n.privacyTitle),
            subtitle: Text(l10n.privacySub),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => NavService.openPrivacy(context, ref),
          ),
        ),
        SettingsSearchTarget(
          item: SettingsSearchItem.licenses,
          child: ListTile(
            contentPadding: rowPadding,
            leading: const Icon(Icons.description_outlined),
            title: Text(l10n.aboutLicenses),
            subtitle: Text(l10n.aboutLicensesSub),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => NavService.openLicenses(context, ref),
          ),
        ),
      ],
    );
  }
}

/// Website, source, bug reports, support and the saved logs.
class _AboutHelp extends ConsumerWidget {
  const new({required this.version});

  final String version;

  String _playbackTraceJson(WidgetRef ref) {
    final handler = ref.read(audioHandlerProvider);
    final url = ref.read(serverConfigStateProvider).asData?.value?.url;
    return redactedDiagnosticsJson(<String, Object?>{
      'appVersion': version,
      'channel': UpdateRepository.channelFor(),
      'capturedAt': DateTime.now().toUtc().toIso8601String(),
      'playback': handler?.collectPlaybackDiagnostics(),
      'mix': mixDiagnosticsJson(ref.read),
    }, host: Uri.tryParse(url ?? '')?.host);
  }

  Future<void> _copyPlaybackTrace(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final text = _playbackTraceJson(ref);
      await Clipboard.setData(ClipboardData(text: text));
      if (!context.mounted) return;
      showAppNotice(context, message: l10n.aboutPlaybackTraceCopied);
    } on Object {
      if (!context.mounted) return;
      showAppNotice(
        context,
        message: l10n.playbackRecoveryActionFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  Future<void> _savePlaybackTrace(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final stamp = DateFormat('yyyyMMdd-HHmmss')
          .format(DateTime.now().toUtc());
      final saved = await FilePicker.saveFile(
        fileName: 'navis-playback-trace-$stamp.json',
        bytes: Uint8List.fromList(utf8.encode(_playbackTraceJson(ref))),
        mimeType: 'application/json',
      );
      if (saved == null || !context.mounted) return;
      showAppNotice(context, message: l10n.aboutPlaybackTraceSaved);
    } on Object {
      if (!context.mounted) return;
      showAppNotice(
        context,
        message: l10n.playbackRecoveryActionFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  Future<void> _saveRecentLogs(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final stamp = DateFormat('yyyyMMdd-HHmmss')
          .format(DateTime.now().toUtc());
      final text = recentLogsReport(
        version: version,
        serverUrl: ref.read(serverConfigStateProvider).asData?.value?.url,
      );
      final saved = await FilePicker.saveFile(
        fileName: 'navis-recent-logs-$stamp.txt',
        bytes: Uint8List.fromList(utf8.encode(text)),
        mimeType: 'text/plain',
      );
      if (saved == null || !context.mounted) return;
      showAppNotice(context, message: l10n.aboutRecentLogsSaved);
    } on Object {
      if (!context.mounted) return;
      showAppNotice(
        context,
        message: l10n.playbackRecoveryActionFailed,
        level: AppNoticeLevel.error,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    const rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        AppearanceHeading(
          title: l10n.aboutHelpLinksSection,
          level: AppearanceHeadingLevel.section,
        ),
        ListTile(
          contentPadding: rowPadding,
          leading: const Icon(Icons.public),
          title: Text(l10n.aboutWebsite),
          subtitle: Text(_hostOf(AppConstants.websiteUrl)),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => openExternalLink(
            context,
            Uri.parse(AppConstants.websiteUrl),
            label: _hostOf(AppConstants.websiteUrl),
          ),
        ),
        ListTile(
          contentPadding: rowPadding,
          leading: const Icon(Icons.code),
          title: Text(l10n.aboutSourceCode),
          subtitle: const Text(AppConstants.sourceCodeUrl),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => openExternalLink(
            context,
            Uri.parse(AppConstants.sourceCodeUrl),
            label: l10n.aboutSourceCode,
          ),
        ),
        SettingsSearchTarget(
          item: SettingsSearchItem.reportBug,
          child: ListTile(
            contentPadding: rowPadding,
            leading: const Icon(Icons.bug_report_outlined),
            title: Text(l10n.aboutReportBug),
            subtitle: const Text(AppConstants.issuesUrl),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => openExternalLink(
              context,
              Uri.parse(AppConstants.issuesUrl),
              label: l10n.aboutReportBug,
            ),
          ),
        ),
        ListTile(
          contentPadding: rowPadding,
          leading: const Icon(Icons.mail_outline),
          title: Text(l10n.aboutContact),
          subtitle: const Text(AppConstants.supportEmail),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => openExternalLink(
            context,
            supportEmailUri,
            label: AppConstants.supportEmail,
          ),
        ),
        SettingsSearchTarget(
          item: SettingsSearchItem.saveLogs,
          child: ListTile(
            key: const ValueKey<String>('about-save-recent-logs'),
            contentPadding: rowPadding,
            leading: const Icon(Icons.description_outlined),
            title: Text(l10n.aboutSaveRecentLogs),
            subtitle: Text(l10n.aboutSaveRecentLogsSub),
            onTap: () => unawaited(_saveRecentLogs(context, ref)),
          ),
        ),
        if (ref.watch(devChannelBuildProvider)) ...<Widget>[
          ListTile(
            key: const ValueKey<String>('about-copy-playback-trace'),
            contentPadding: rowPadding,
            leading: const Icon(Icons.content_copy_outlined),
            title: Text(l10n.aboutCopyPlaybackTrace),
            subtitle: Text(l10n.aboutCopyPlaybackTraceSub),
            onTap: () => unawaited(_copyPlaybackTrace(context, ref)),
          ),
          ListTile(
            key: const ValueKey<String>('about-save-playback-trace'),
            contentPadding: rowPadding,
            leading: const Icon(Icons.save_alt_outlined),
            title: Text(l10n.aboutSavePlaybackTrace),
            subtitle: Text(l10n.aboutSavePlaybackTraceSub),
            onTap: () => unawaited(_savePlaybackTrace(context, ref)),
          ),
        ],
      ],
    );
  }
}

String _hostOf(String url) => Uri.parse(url).host;
