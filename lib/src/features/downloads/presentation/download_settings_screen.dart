import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/downloads/presentation/custom_download_folder_controller.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/downloads/data/download_service.dart'
    show expectedDownloadBytes;
import 'package:navis/src/features/downloads/domain/download_preferences.dart';
import 'package:navis/src/features/downloads/presentation/download_missing_section.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/downloads/data/android_saf_storage.dart';
import 'package:navis/src/features/downloads/presentation/download_reconciliation_screen.dart';
import 'package:navis/src/features/downloads/presentation/manual_download_matching_provider.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// iOS keeps permanent downloads in the app's Documents folder, which the
/// Files app shows. There is no folder to choose (no security-scoped
/// bookmarks), so the settings show a note instead of the custom-folder
/// controls.
final downloadsInFilesAppProvider = Provider<bool>((ref) => Platform.isIOS);

/// Settings > Downloads: usage and the way into the manager, quality,
/// automatic downloads, the advanced group and Remove All Downloads.
class DownloadSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  ConsumerState<DownloadSettingsScreen> createState() =>
      _DownloadSettingsScreenState();
}

class _DownloadSettingsScreenState
    extends ConsumerState<DownloadSettingsScreen> {
  bool _clearing = false;

  /// Only picks the busy text: manual import registers files in place.
  bool _importingManual = false;

  bool get _supportsCustomDownloadFolderSelection =>
      Platform.isAndroid ||
      Platform.isLinux ||
      Platform.isMacOS ||
      Platform.isWindows;

  Future<bool> _confirmCellularAutoDownload() async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showConfirmDialog(
      context,
      title: l10n.cacheSettingsAutoDownloadCellularWarningTitle,
      message: l10n.cacheSettingsAutoDownloadCellularWarning,
      confirmLabel: l10n.cacheSettingsAutoDownloadCellularWarningContinue,
    );
    return confirm;
  }

  Future<void> _updateWifiOnlyDownloads(bool enabled) async {
    if (!enabled && ref.read(autoDownloadStarredOnWifiProvider)) {
      final confirmed = await _confirmCellularAutoDownload();
      if (!confirmed || !mounted) {
        return;
      }
    }
    await ref
        .read(navisDatabaseProvider)
        .appSettingsDao
        .updateWifiOnlyDownloads(enabled: enabled);
  }

  /// True while a confirmation is loading or open; further taps are ignored.
  bool _confirmingAutoDownloadLiked = false;

  Future<void> _updateAutoDownloadLiked(bool enabled) async {
    if (_confirmingAutoDownloadLiked) return;
    final db = ref.read(navisDatabaseProvider);
    if (enabled) {
      _confirmingAutoDownloadLiked = true;
      try {
        if (!await _confirmAutoDownloadLiked(db)) return;
      } finally {
        _confirmingAutoDownloadLiked = false;
      }
      if (!mounted) return;
    }
    await db.appSettingsDao.updateAutoDownloadStarredOnWifi(enabled: enabled);
  }

  /// Asks before Auto-Download Liked queues the liked library, with the song
  /// count and an estimated size and, off Wi-Fi-only, the mobile-data warning
  /// in the same dialog. With nothing to download only the warning (when it
  /// applies) is asked, as before.
  Future<bool> _confirmAutoDownloadLiked(NavisDatabase db) async {
    final List<SongsTableData> candidates;
    final String? quality;
    try {
      // The quality and format the dispatcher uses off mobile data.
      final saved =
          (await db.appSettingsDao.getDownloadQualityPreference()).savedChoice;
      quality = saved?.quality;
      final liked = await db.libraryDao.getLikedDownloadCandidates();
      final cached = await db.cacheDao.getCachedTracksForSongIds(
        liked.map((song) => song.id),
      );
      // A download is skipped whatever its quality, as the automatic
      // download skips it.
      candidates = liked
          .where((song) {
            final track = cached[song.id];
            return track == null ||
                track.cacheType != CacheType.permanent ||
                track.downloadStatus != DownloadStatus.complete;
          })
          .toList(growable: false);
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Auto-Download Liked candidates failed to load. $error\n$stackTrace',
      );
      if (!mounted) return false;
      return ref.read(wifiOnlyDownloadsProvider) ||
          await _confirmCellularAutoDownload();
    }
    if (!mounted) return false;
    if (candidates.isEmpty) {
      return ref.read(wifiOnlyDownloadsProvider) ||
          await _confirmCellularAutoDownload();
    }
    final bytes = candidates.fold<int>(
      0,
      (sum, song) => sum + expectedDownloadBytes(song, quality),
    );
    final l10n = AppLocalizations.of(context)!;
    final cellularWarning = !ref.read(wifiOnlyDownloadsProvider)
        ? '\n\n${l10n.cacheSettingsAutoDownloadCellularWarning}'
        : '';
    final summary = bytes > 0
        ? l10n.downloadsAutoDownloadLikedConfirmMessage(formatBytes(bytes))
        : l10n.downloadsAutoDownloadLikedConfirmMessageNoSize;
    return await showConfirmDialog(
      context,
      title: l10n.downloadsAutoDownloadLikedConfirmTitle(candidates.length),
      message: '$summary$cellularWarning',
      confirmLabel: l10n.downloadsAutoDownloadLikedConfirmAction,
      confirmKey: const ValueKey<String>('downloadsAutoDownloadLikedConfirm'),
    );
  }

  Future<void> _clearDownloads() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      // Read before asking: a download that finishes meanwhile stays.
      final cacheDao = ref.read(navisDatabaseProvider).cacheDao;
      Future<List<String>> downloads() async => [
        for (final track in await cacheDao.getCachedTracks())
          if (track.cacheType == CacheType.permanent) track.songId,
      ];
      final songIds = await downloads();
      if (!mounted) return;
      final removed = await confirmAndRemoveDownloads(
        context,
        ref,
        songIds,
        title: l10n.cacheSettingsClearPermanent,
        message: l10n.cacheSettingsClearPermanentConfirm,
        confirmLabel: l10n.cacheSettingsClearPermanent,
        onConfirmed: () {
          if (mounted) setState(() => _clearing = true);
        },
      );
      if (!removed) return;
      // One that finished meanwhile was not asked about, so it is still here.
      final left = (await downloads()).length;
      if (left > 0 && mounted) {
        showAppNotice(
          context,
          message: l10n.downloadsRemoveKept(left),
          level: AppNoticeLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _rescanCustomDownloadFolder() async {
    try {
      final result = await ref
          .read(customDownloadFolderControllerProvider.notifier)
          .rescan();
      if (result == null || !mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!
            .downloadsRescanImported(result.importedCount),
        level: AppNoticeLevel.success,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.warning('Download folder rescan failed. $error\n$stackTrace');
      if (mounted) {
        showAppNotice(
          context,
          message: AppLocalizations.of(context)!.downloadsScanError,
          level: AppNoticeLevel.error,
        );
      }
    }
  }

  Future<void> _openManualMatching() async {
    final matching = ref.read(manualDownloadMatchingProvider);
    final preview = matching.preview;
    if (preview == null || !matching.needsManualMatching) return;
    final manualSongIds = await Navigator.of(context).push<Map<String, String>>(
      MaterialPageRoute<Map<String, String>>(
        builder: (_) => DownloadReconciliationScreen(
          preview: preview,
          automaticallyImported: matching.automaticallyImported,
          pendingPaths: matching.pendingPaths,
        ),
      ),
    );
    if (manualSongIds == null || manualSongIds.isEmpty || !mounted) return;
    // Read before the await: `ref` throws once this tab is disposed, but the
    // import still commits and its entries must leave the pending list.
    final folder = ref.read(customDownloadFolderControllerProvider.notifier);
    final matchingNotifier = ref.read(manualDownloadMatchingProvider.notifier);
    _importingManual = true;
    try {
      await folder.importManual(preview, manualSongIds);
      matchingNotifier.markImported(manualSongIds.keys);
    } on Object catch (error, stackTrace) {
      AppLogger.warning('Manual download import failed. $error\n$stackTrace');
      if (mounted) {
        showAppNotice(
          context,
          message: AppLocalizations.of(context)!.downloadsScanError,
          level: AppNoticeLevel.error,
        );
      }
    } finally {
      _importingManual = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final stats = ref.watch(permanentCacheStatsProvider).asData?.value;
    final inFilesApp = ref.watch(downloadsInFilesAppProvider);
    final customFolderEnabled =
        !inFilesApp && ref.watch(customDownloadFolderEnabledProvider);
    final customFolderPath = ref.watch(customDownloadFolderPathProvider);
    final manualMatching = ref.watch(manualDownloadMatchingProvider);
    final updatingFolder = ref
        .watch(customDownloadFolderControllerProvider)
        .busy;
    final folderProblem = ref
        .watch(downloadFolderProblemProvider)
        .asData
        ?.value;
    const rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);

    final Widget body;
    if (_clearing || updatingFolder) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              !updatingFolder
                  ? l10n.downloadsRemoving
                  : _importingManual
                  ? l10n.downloadsImporting
                  : l10n.downloadsCustomFolderUpdating,
            ),
          ],
        ),
      );
    } else {
      final advanced = <Widget>[
        const SettingsSearchTarget(
          item: SettingsSearchItem.concurrentDownloads,
          child: _ConcurrentDownloadsTile(),
        ),
        if (inFilesApp)
          SettingsSearchTarget(
            item: SettingsSearchItem.customFolder,
            child: ListTile(
              key: const ValueKey<String>('downloadsFilesAppTile'),
              contentPadding: rowPadding,
              leading: const Icon(Icons.folder_outlined),
              title: Text(l10n.downloadsFilesAppTitle),
              subtitle: Text(l10n.downloadsFilesAppSubtitle),
            ),
          )
        else
          SettingsSearchTarget(
            item: SettingsSearchItem.customFolder,
            child: NavisSwitchListTile(
              key: const ValueKey<String>('downloadsCustomFolderSwitch'),
              contentPadding: rowPadding,
              title: Text(l10n.downloadsCustomFolderTitle),
              subtitle:
                  _supportsCustomDownloadFolderSelection &&
                      customFolderEnabled &&
                      customFolderPath != null
                  ? _CustomFolderLabel(path: customFolderPath)
                  : Text(
                      _supportsCustomDownloadFolderSelection
                          ? l10n.downloadsCustomFolderSubtitle
                          : l10n.downloadsCustomFolderUnsupported,
                    ),
              value: customFolderEnabled,
              onChanged: _supportsCustomDownloadFolderSelection
                  ? (enabled) =>
                        toggleCustomDownloadFolder(context, ref, enabled)
                  : null,
            ),
          ),
        if (_supportsCustomDownloadFolderSelection && customFolderEnabled) ...[
          SettingsSearchTarget(
            item: SettingsSearchItem.chooseFolder,
            child: ListTile(
              contentPadding: rowPadding,
              leading: const Icon(Icons.folder_open_outlined),
              title: Text(l10n.downloadsCustomFolderChooseAction),
              subtitle: _CustomFolderLabel(path: customFolderPath),
              onTap: () => pickCustomDownloadFolder(context, ref),
            ),
          ),
          SettingsSearchTarget(
            item: SettingsSearchItem.rescanDownloads,
            child: ListTile(
              contentPadding: rowPadding,
              leading: const Icon(Icons.manage_search_outlined),
              title: Text(l10n.downloadsRescanTitle),
              subtitle: Text(l10n.downloadsRescanSubtitle),
              onTap: _rescanCustomDownloadFolder,
            ),
          ),
          SettingsSearchTarget(
            item: SettingsSearchItem.manualMatching,
            child: ListTile(
              contentPadding: rowPadding,
              enabled: manualMatching.needsManualMatching,
              leading: const Icon(Icons.rule_folder_outlined),
              title: Text(l10n.downloadsManualMatchingTitle),
              subtitle: Text(
                manualMatching.needsManualMatching
                    ? l10n.downloadsManualMatchingPending(
                        manualMatching.pendingCount,
                      )
                    : l10n.downloadsManualMatchingNone,
              ),
              trailing: _ManualMatchingCount(
                count: manualMatching.pendingCount,
                enabled: manualMatching.needsManualMatching,
              ),
              onTap: manualMatching.needsManualMatching
                  ? _openManualMatching
                  : null,
            ),
          ),
        ],
        const DownloadMissingSection(),
      ];
      body = SettingsPageWidth(
        fill: settingsTwoColumns(context),
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            scrollCacheExtent: widget.focus != null
                ? const ScrollCacheExtent.pixels(20000)
                : null,
            padding: EdgeInsets.fromLTRB(
              desktopMode ? 8 : 0,
              8,
              desktopMode ? 8 : 0,
              16 + dockInset,
            ),
            children: SettingsColumns.split(context, <Widget>[
              if (folderProblem != null)
                DownloadFolderHoldBanner(problem: folderProblem),
              // ── Usage, and the way into the Queue and Downloaded lists
              ListTile(
                key: const ValueKey<String>('downloadsStorageCard'),
                contentPadding: rowPadding,
                leading: const Icon(Icons.download_done_outlined),
                title: Text(
                  stats == null
                      ? l10n.commonLoading
                      : l10n.downloadsSettingsUsageTitle(
                          formatBytes(stats.totalBytes),
                        ),
                ),
                subtitle: stats == null
                    ? null
                    : Text(
                        l10n.cacheSettingsPermanentTrackCount(stats.trackCount),
                      ),
                trailing: FilledButton.tonal(
                  key: const ValueKey<String>('downloadsOpenManagerButton'),
                  onPressed: () =>
                      NavService.openDownloadsManager(context, ref),
                  child: Text(l10n.downloadsSettingsOpen),
                ),
              ),
              AppearanceHeading(
                title: l10n.downloadsSettingsQualitySection,
                level: AppearanceHeadingLevel.section,
              ),
              const _DownloadQualitySettings(),
              AppearanceHeading(
                title: l10n.downloadsSettingsAutomaticSection,
                level: AppearanceHeadingLevel.section,
              ),
              SettingsSearchTarget(
                item: SettingsSearchItem.autoDownloadLiked,
                child: NavisSwitchListTile(
                  key: const ValueKey<String>(
                    'downloadsAutoDownloadLikedSwitch',
                  ),
                  contentPadding: rowPadding,
                  title: Text(l10n.cacheSettingsAutoDownloadStarred),
                  subtitle: Text(l10n.cacheSettingsAutoDownloadStarredSub),
                  value: ref.watch(autoDownloadStarredOnWifiProvider),
                  onChanged: _updateAutoDownloadLiked,
                ),
              ),
              if (!isDesktopRuntime)
                SettingsSearchTarget(
                  item: SettingsSearchItem.wifiOnlyDownloads,
                  child: NavisSwitchListTile(
                    contentPadding: rowPadding,
                    title: Text(l10n.cacheSettingsWifiOnlyDownloads),
                    subtitle: Text(l10n.cacheSettingsWifiOnlyDownloadsSub),
                    value: ref.watch(wifiOnlyDownloadsProvider),
                    onChanged: _updateWifiOnlyDownloads,
                  ),
                ),
              const SettingsColumnBreak(),
              const SizedBox(height: 8),
              SettingsSearchTarget(
                item: SettingsSearchItem.downloadsAdvanced,
                child: SettingsCollapsibleGroup(
                  key: const ValueKey<String>('downloadsAdvancedGroup'),
                  leading: const Icon(Icons.tune),
                  title: l10n.downloadsSettingsAdvancedTitle,
                  buildCollapsed: false,
                  // The folder controls are what a held folder needs; a search
                  // hit on one of the group's rows opens it too.
                  initiallyExpanded:
                      customFolderEnabled ||
                      folderProblem != null ||
                      widget.focus?.parent ==
                          SettingsSearchItem.downloadsAdvanced,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: advanced,
                  ),
                ),
              ),
              // ── Remove All Downloads, in its own box
              SettingsSearchTarget(
                item: SettingsSearchItem.removeAllDownloads,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                  child: DecoratedBox(
                    key: const ValueKey<String>('downloadsRemoveAllBox'),
                    decoration: BoxDecoration(
                      color: cs.error.withValues(alpha: 0.08),
                      border: Border.all(
                        color: cs.error.withValues(alpha: 0.4),
                      ),
                      borderRadius: NavisShapeData.of(context).lgAll,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            l10n.cacheSettingsClearPermanent,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: cs.error,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            l10n.downloadsSettingsRemoveAllBody(
                              formatBytes(stats?.totalBytes ?? 0),
                            ),
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            key: const ValueKey<String>(
                              'downloadsRemoveAllButton',
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: cs.error,
                              foregroundColor: cs.onError,
                            ),
                            onPressed: _clearDownloads,
                            icon: const Icon(Icons.delete_outline),
                            label: Text(l10n.downloadsSettingsRemoveAllAction),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
    }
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
        title: Text(l10n.downloadsTitle),
      ),
      body: SettingsFocusScope(
        focus: widget.focus,
        opt: widget.focusOpt,
        child: body,
      ),
    );
  }
}

/// The saved download quality and the transcode format, each a value row that
/// opens a radio list.
class _DownloadQualitySettings extends ConsumerWidget {
  const new();

  static const String _ask = 'ask';
  static const String _original = 'original';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final preference =
        ref.watch(downloadQualityPreferenceProvider).asData?.value ??
        const DownloadQualityPreference();
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    final selected = switch (preference.mode) {
      DownloadQualityMode.ask => _ask,
      DownloadQualityMode.original => _original,
      DownloadQualityMode.transcode => '${preference.bitRate}',
    };
    final original = preference.mode == DownloadQualityMode.original;
    return Column(
      children: <Widget>[
        SettingsChoiceRow<String>(
          searchItem: SettingsSearchItem.downloadQuality,
          key: const ValueKey<String>('downloadQualityMode'),
          keyPrefix: 'download-quality',
          title: l10n.downloadsSettingsQualityLabel,
          current: selected,
          choices: <SettingsChoice<String>>[
            SettingsChoice<String>(_ask, l10n.downloadsSettingsQualityAsk),
            SettingsChoice<String>(_original, l10n.downloadQualityOriginal),
            for (final kbps in kDownloadBitRateOptions)
              SettingsChoice<String>(
                '$kbps',
                downloadQualityLabel(
                  l10n,
                  DownloadQualityChoice(
                    quality: '$kbps',
                    format: preference.format,
                  ),
                ),
              ),
          ],
          onChanged: (value) {
            unawaited(switch (value) {
              _ask => dao.updateDownloadQuality(mode: DownloadQualityMode.ask),
              _original => dao.updateDownloadQuality(
                mode: DownloadQualityMode.original,
              ),
              _ => dao.updateDownloadQuality(
                mode: DownloadQualityMode.transcode,
                bitRate: int.parse(value),
              ),
            });
            // Choosing here answers the one-time question too.
            unawaited(dao.updateDownloadQualityPrompted(prompted: true));
          },
        ),
        // Original quality is never transcoded, so the format does not apply.
        SettingsChoiceRow<String>(
          searchItem: SettingsSearchItem.downloadFormat,
          key: const ValueKey<String>('downloadFormat'),
          keyPrefix: 'download-format',
          title: l10n.downloadsSettingsFormatLabel,
          enabled: !original,
          current: preference.format,
          choices: <SettingsChoice<String>>[
            for (final format in kDownloadFormatOptions)
              SettingsChoice<String>(format, downloadFormatLabel(format)),
          ],
          onChanged: (value) => unawaited(dao.updateDownloadFormat(value)),
        ),
      ],
    );
  }
}

/// How many downloads transfer at once.
class _ConcurrentDownloadsTile extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_ConcurrentDownloadsTile> createState() =>
      _ConcurrentDownloadsTileState();
}

class _ConcurrentDownloadsTileState
    extends ConsumerState<_ConcurrentDownloadsTile> {
  /// The value while the slider is dragged; null shows the saved value.
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final saved =
        ref.watch(maxConcurrentDownloadsProvider).asData?.value ??
        kDefaultConcurrentDownloads;
    final value = _dragValue ?? saved.toDouble();
    final count = value.round();
    final description = l10n.downloadsSettingsConcurrentValue(count);
    return ListTile(
      key: const ValueKey<String>('downloadsConcurrentTile'),
      title: Text(l10n.downloadsSettingsConcurrentTitle),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            isDesktopRuntime
                ? description
                : l10n.downloadsSettingsConcurrentCellular(description),
          ),
          NavisSlider(
            sliderKey: const ValueKey<String>('downloadsConcurrentSlider'),
            min: 1,
            max: kMaxConcurrentDownloads.toDouble(),
            divisions: kMaxConcurrentDownloads - 1,
            value: value,
            label: '$count',
            onChanged: (next) => setState(() => _dragValue = next),
            onChangeEnd: (next) {
              setState(() => _dragValue = null);
              unawaited(
                ref
                    .read(downloadServiceProvider)
                    .setMaxConcurrentDownloads(next.round()),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// A tree URI is intentionally opaque. Android users see the provider's
/// folder name, while desktop platforms retain the useful filesystem path.
/// Names of SAF folders already looked up, so rebuilding the Downloads
/// settings does not query the folder's provider again.
final Map<String, Future<AndroidSafTree>> _safFolderDetails =
    <String, Future<AndroidSafTree>>{};

class _CustomFolderLabel extends StatelessWidget {
  const new({required this.path});

  final String? path;

  @override
  Widget build(BuildContext context) {
    final value = path;
    if (!Platform.isAndroid ||
        value == null ||
        !value.startsWith('content://')) {
      return Text(value ?? '');
    }
    return FutureBuilder<AndroidSafTree>(
      future: _safFolderDetails[value] ??= const AndroidSafStorage()
          .inspectTree(value)
          .catchError((Object error) {
            // Look the folder up again next time instead of caching a failure.
            unawaited(_safFolderDetails.remove(value));
            Error.throwWithStackTrace(error, StackTrace.current);
          }),
      builder: (context, snapshot) => Text(
        snapshot.data?.displayName ??
            AppLocalizations.of(context)!.downloadsCustomFolderSelected,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

class _ManualMatchingCount extends StatelessWidget {
  const new({required this.count, required this.enabled});

  final int count;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: enabled
            ? colorStyle.tonalControlFill(colors)
            : colors.surfaceContainerHighest,
        borderRadius: NavisShapeData.of(context).controlAll,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          '$count',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: enabled
                ? colorStyle.onTonalControlFill(colors)
                : colors.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
