import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/settings/presentation/appearance_preset_controller.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/format_utils.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart'
    show coverArtCacheStorageBytes;
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class CacheSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  ConsumerState<CacheSettingsScreen> createState() =>
      _CacheSettingsScreenState();
}

class _CacheSettingsScreenState extends ConsumerState<CacheSettingsScreen> {
  /// Slider value in megabytes. null = not yet loaded from DB.
  int? _budgetMb;

  /// Cover art cache max objects. null = not yet loaded.
  int? _coverArtMax;

  /// True while a clear operation is in progress.
  bool _clearing = false;

  // Cover art storage size in bytes. null = not yet calculated.
  int? _coverArtStorageBytes;

  // Pre-cache state
  bool _isCaching = false;
  int _cachingProgress = 0;
  int _cachingTotal = 0;

  static const int _minBudgetMb = 500;
  static const int _maxBudgetMb = 10240; // 10 GB
  static const int _stepMb = 500;

  static const int _minCoverArt = 500;
  static const int _maxCoverArt = 20000;
  static const int _stepCoverArt = 500;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCurrentBudget());
  }

  Future<void> _loadCurrentBudget() async {
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    final mb = await dao.getRollingCacheBudgetMb();
    final coverArt = await dao.getCoverArtCacheMaxObjects();
    if (mounted) {
      setState(() {
        _budgetMb = mb;
        _coverArtMax = coverArt;
      });
    }
    await _loadCoverArtStorageBytes();
  }

  Future<void> _loadCoverArtStorageBytes() async {
    try {
      final total = await coverArtCacheStorageBytes();
      if (mounted) setState(() => _coverArtStorageBytes = total);
    } on Exception {
      if (mounted) setState(() => _coverArtStorageBytes = 0);
    }
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> _saveBudget(int mb) async {
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    await dao.updateRollingCacheBudgetMb(mb);

    // If the user lowered the budget, enforce immediately.
    final cacheManager = ref.read(rollingCacheManagerProvider);
    await cacheManager.enforceBudget(
      maxBytes: mb * 1024 * 1024,
      keepSongIds:
          ref.read(audioHandlerProvider)?.rollingCacheProtectedSongIds ??
          const <String>{},
    );
  }

  Future<void> _saveCoverArtMax(int maxObjects) async {
    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    await dao.updateCoverArtCacheMaxObjects(maxObjects);
    // Invalidate so the next access creates a fresh CacheManager with the new
    // limit. Safe here because the manager has been running since startup and
    // its SQLite DB is fully initialized.
    ref.invalidate(coverArtCacheManagerProvider);
  }

  Future<void> _clearRollingCache() async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showConfirmDialog(
      context,
      title: l10n.cacheSettingsClearRolling,
      message: l10n.cacheSettingsClearRollingConfirm,
      confirmLabel: l10n.cacheSettingsClearRolling,
      destructive: true,
    );
    if (!confirm || !mounted) return;

    setState(() => _clearing = true);
    try {
      await _clearCacheByType(CacheType.rolling);
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _clearCoverArtCache() async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showConfirmDialog(
      context,
      title: l10n.cacheSettingsClearCoverArt,
      message: l10n.cacheSettingsClearCoverArtConfirm,
      confirmLabel: l10n.cacheSettingsClearCoverArt,
      destructive: true,
    );
    if (!confirm || !mounted) return;

    setState(() => _clearing = true);
    try {
      await ref.read(clearCoverArtCachesProvider)();
      if (mounted) setState(() => _coverArtStorageBytes = 0);
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _deleteAllPresets() async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showConfirmDialog(
      context,
      title: l10n.cacheSettingsDeleteAllPresetsConfirmTitle,
      message: l10n.cacheSettingsDeleteAllPresetsConfirmBody,
      confirmLabel: l10n.cacheSettingsDeleteAllPresets,
      destructive: true,
    );
    if (!confirm || !mounted) return;
    setState(() => _clearing = true);
    try {
      await ref
          .read(appearanceLooksControllerProvider.notifier)
          .deleteAllPresets();
      if (mounted) {
        showAppNotice(
          context,
          message: l10n.cacheSettingsDeleteAllPresetsSuccess,
          level: AppNoticeLevel.success,
        );
      }
    } on Object {
      if (mounted) {
        showAppNotice(
          context,
          message: l10n.cacheSettingsDeleteAllPresetsFailure,
          level: AppNoticeLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _resetLibraryCache() async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showConfirmDialog(
      context,
      title: l10n.cacheSettingsResetLibraryCacheConfirmTitle,
      message: l10n.cacheSettingsResetLibraryCacheConfirmBody,
      confirmLabel: l10n.cacheSettingsResetLibraryCacheConfirmAction,
      destructive: true,
    );
    if (!confirm || !mounted) return;

    var allowMeteredBroadOverride = false;
    if (ref.read(syncNetworkPolicyProvider).isMetered) {
      final confirmed = await showConfirmDialog(
        context,
        title: l10n.cacheSettingsResetLibraryCacheMeteredConfirmTitle,
        message: l10n.cacheSettingsResetLibraryCacheMeteredConfirmBody,
        confirmLabel: l10n.cacheSettingsResetLibraryCacheMeteredConfirmAction,
      );
      if (!confirmed || !mounted) return;
      allowMeteredBroadOverride = true;
    }

    if (!mounted) return;
    context.go(
      requiredLibraryRebuildRoute(
        RequiredLibraryRebuildReason.manualCacheReset,
        allowMeteredBroadOverride: allowMeteredBroadOverride,
      ),
    );
  }

  Future<void> _clearCacheByType(CacheType type) async {
    final db = ref.read(navisDatabaseProvider);
    final cacheDao = db.cacheDao;

    // Fetch only tracks of the given type (avoids loading all tracks).
    final filtered = await cacheDao.watchCachedTracksByType(type).first;

    if (type == CacheType.permanent) {
      await ref
          .read(downloadServiceProvider)
          .removeDownloadedTracks(filtered.map((track) => track.songId));
      return;
    }

    // Delete files.
    for (final track in filtered) {
      for (final suffix in <String>['', '.part', '.mime']) {
        try {
          final file = File('${track.filePath}$suffix');
          if (file.existsSync()) file.deleteSync();
        } on FileSystemException {
          // best-effort
        }
      }
    }

    // Remove DB rows.
    if (filtered.isNotEmpty) {
      await cacheDao.deleteCachedTracksBySongIds(filtered.map((t) => t.songId));
    }
  }

  // ---------------------------------------------------------------------------
  // Pre-cache cover art
  // ---------------------------------------------------------------------------

  Future<void> _preCacheAllCoverArt() async {
    if (ref.read(subsonicApiProvider) == null) return;

    final albums = await ref
        .read(navisDatabaseProvider)
        .libraryDao
        .getAllAlbums();

    if (!mounted) return;
    final sourceFor = ref.read(sourceForProvider);
    final coverArtIds = albums
        .where((a) => a.coverArt != null && a.coverArt!.isNotEmpty)
        .map((a) => a.coverArt!)
        .toSet()
        .where((id) => sourceFor(id) != null)
        .toList(growable: false);

    if (coverArtIds.isEmpty) return;

    if (ref.read(syncNetworkPolicyProvider).isMetered) {
      final l10n = AppLocalizations.of(context)!;
      final confirmed = await showConfirmDialog(
        context,
        title: l10n.cacheSettingsPrecacheMeteredConfirmTitle,
        message: l10n.cacheSettingsPrecacheMeteredConfirmBody,
        confirmLabel: l10n.cacheSettingsPrecacheMeteredConfirmAction,
      );
      if (!confirmed || !mounted) return;
    }

    setState(() {
      _isCaching = true;
      _cachingProgress = 0;
      _cachingTotal = coverArtIds.length;
    });

    var done = 0;
    for (final id in coverArtIds) {
      if (!mounted) break;
      try {
        // Asked per cover: the owner can change while the loop runs.
        final source = ref.read(sourceForProvider)(id);
        if (source != null) {
          final url = source.api
              .getCoverArtUrl(id: source.rawId, size: 300)
              .toString();
          await ref
              .read(coverArtCacheManagerProvider)
              .downloadFile(url, key: coverArtImageCacheKey(id, 300));
        }
      } on Exception {
        // best-effort: skip failures
      }
      done++;
      if (mounted) setState(() => _cachingProgress = done);
    }

    if (mounted) {
      setState(() => _isCaching = false);
      // Refresh storage size display
      await _loadCoverArtStorageBytes();
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  Widget _clearButton(AppLocalizations l10n, VoidCallback onPressed) =>
      FilledButton.tonal(
        onPressed: onPressed,
        child: Text(l10n.cacheSettingsClearAction),
      );

  static const _rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);

  TextStyle? _mutedStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

  /// "{size} · {n} cached tracks" once the stats have loaded.
  String? _rollingSubtitle(CacheStats? stats, AppLocalizations l10n) =>
      stats == null
      ? null
      : '${formatBytes(stats.totalBytes)} · '
            '${l10n.cacheSettingsRollingTrackCount(stats.trackCount)}';

  String _budgetLabel(int mb, AppLocalizations l10n) {
    final gb = mb / 1024;
    return l10n.cacheSettingsBudgetGb(gb.toStringAsFixed(1));
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final rollingStats = ref.watch(rollingCacheStatsProvider);
    final rollingActivity = ref.watch(rollingCacheActivityProvider);
    final permanentStats = ref.watch(permanentCacheStatsProvider);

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
        title: Text(l10n.cacheSettingsTitle),
      ),
      body: _clearing
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                  Text(l10n.cacheSettingsClearing),
                ],
              ),
            )
          : Theme(
              data: desktopMode
                  ? Theme.of(context).copyWith(
                      cardTheme: const CardThemeData(
                        color: Colors.transparent,
                        elevation: 0,
                        margin: EdgeInsets.zero,
                        shadowColor: Colors.transparent,
                        surfaceTintColor: Colors.transparent,
                        shape: RoundedRectangleBorder(),
                      ),
                    )
                  : Theme.of(context),
              child: SettingsFocusScope(
                focus: widget.focus,
                opt: widget.focusOpt,
                child: SettingsPageWidth(
                  fill: settingsTwoColumns(context),
                  child: DockInsetBuilder(
                    builder: (context, dockInset) => ListView(
                      scrollCacheExtent: widget.focus != null
                          ? const ScrollCacheExtent.pixels(20000)
                          : null,

                      padding: EdgeInsets.fromLTRB(
                        desktopMode ? 8 : 0,
                        desktopMode ? 8 : 0,
                        desktopMode ? 8 : 0,
                        16 + dockInset,
                      ),
                      children: <Widget>[
                        // The hero spans the page above the columns.
                        _StorageHero(
                          streaming: rollingStats.value?.totalBytes,
                          coverArt: _coverArtStorageBytes,
                          downloads: permanentStats.value?.totalBytes,
                        ),
                        ...SettingsColumns.split(context, <Widget>[
                          // ---- Rolling cache section ----
                          SettingsSearchTarget(
                            item: SettingsSearchItem.rollingCache,
                            child: AppearanceHeading(
                              title: l10n.cacheSettingsRollingSection,
                              level: AppearanceHeadingLevel.section,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              l10n.cacheSettingsRollingDescription,
                              style: _mutedStyle(context),
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (rollingActivity.isCaching)
                            _RollingCacheActivity(activity: rollingActivity),
                          // Budget slider
                          if (_budgetMb != null)
                            SettingsSearchTarget(
                              item: SettingsSearchItem.rollingBudget,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        Expanded(
                                          child: Text(
                                            l10n.cacheSettingsRollingBudgetLabel,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Flexible(
                                          child: Align(
                                            alignment: Alignment.centerRight,
                                            child: Text(
                                              _budgetLabel(_budgetMb!, l10n),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.end,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  NavisSlider(
                                    value: _budgetMb!.toDouble(),
                                    min: _minBudgetMb.toDouble(),
                                    max: _maxBudgetMb.toDouble(),
                                    divisions:
                                        (_maxBudgetMb - _minBudgetMb) ~/
                                        _stepMb,
                                    label: _budgetLabel(_budgetMb!, l10n),
                                    onChanged: (value) {
                                      setState(() => _budgetMb = value.round());
                                    },
                                    onChangeEnd: (value) =>
                                        _saveBudget(value.round()),
                                  ),
                                ],
                              ),
                            ),
                          SettingsSearchTarget(
                            item: SettingsSearchItem.clearRolling,
                            child: _ActionRow(
                              leading: const Icon(Icons.delete_outline),
                              title: l10n.cacheSettingsClearRolling,
                              subtitle: _rollingSubtitle(
                                rollingStats.value,
                                l10n,
                              ),
                              action: _clearButton(l10n, _clearRollingCache),
                              onTap: _clearRollingCache,
                            ),
                          ),
                          const SettingsColumnBreak(),
                          // ---- Cover art cache ----
                          SettingsSearchTarget(
                            item: SettingsSearchItem.coverArtCache,
                            child: AppearanceHeading(
                              title: l10n.cacheSettingsCoverArtSection,
                              level: AppearanceHeadingLevel.section,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              l10n.cacheSettingsCoverArtDescription,
                              style: _mutedStyle(context),
                            ),
                          ),
                          if (_coverArtMax != null) ...[
                            SettingsSearchTarget(
                              item: SettingsSearchItem.coverArtUnlimited,
                              child: NavisSwitchListTile(
                                value: _coverArtMax == 0,
                                onChanged: (unlimited) async {
                                  final newMax = unlimited ? 0 : _minCoverArt;
                                  setState(() => _coverArtMax = newMax);
                                  await _saveCoverArtMax(newMax);
                                },
                                title: Text(
                                  l10n.cacheSettingsCoverArtUnlimitedLabel,
                                ),
                                subtitle: Text(
                                  l10n.cacheSettingsCoverArtUnlimitedSubtitle,
                                ),
                              ),
                            ),
                            if (_coverArtMax! > 0)
                              SettingsSearchTarget(
                                item: SettingsSearchItem.coverArtMax,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          Expanded(
                                            child: Text(
                                              l10n.cacheSettingsCoverArtMaxLabel,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Flexible(
                                            child: Align(
                                              alignment: Alignment.centerRight,
                                              child: Text(
                                                l10n.cacheSettingsCoverArtMaxValue(
                                                  _coverArtMax!,
                                                ),
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.end,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodyMedium
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    NavisSlider(
                                      value: _coverArtMax!.toDouble(),
                                      min: _minCoverArt.toDouble(),
                                      max: _maxCoverArt.toDouble(),
                                      divisions:
                                          (_maxCoverArt - _minCoverArt) ~/
                                          _stepCoverArt,
                                      label: l10n.cacheSettingsCoverArtMaxValue(
                                        _coverArtMax!,
                                      ),
                                      onChanged: (value) {
                                        setState(
                                          () => _coverArtMax = value.round(),
                                        );
                                      },
                                      onChangeEnd: (value) =>
                                          _saveCoverArtMax(value.round()),
                                    ),
                                  ],
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: Text(
                                l10n.cacheSettingsCoverArtRestart,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ),
                          ],
                          if (_isCaching)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.cacheSettingsPrecachingProgress(
                                      _cachingProgress,
                                      _cachingTotal,
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  const SizedBox(height: 4),
                                  LinearProgressIndicator(
                                    value: _cachingTotal > 0
                                        ? _cachingProgress / _cachingTotal
                                        : null,
                                  ),
                                ],
                              ),
                            ),
                          if (_coverArtMax == 0 && !_isCaching)
                            ListTile(
                              leading: const Icon(
                                Icons.download_for_offline_outlined,
                              ),
                              title: Text(l10n.cacheSettingsPrecacheTitle),
                              subtitle: Text(
                                l10n.cacheSettingsPrecacheSubtitle,
                              ),
                              onTap: _preCacheAllCoverArt,
                            ),
                          SettingsSearchTarget(
                            item: SettingsSearchItem.clearCoverArt,
                            child: _ActionRow(
                              leading: const Icon(Icons.image_outlined),
                              title: l10n.cacheSettingsClearCoverArt,
                              subtitle: _coverArtStorageBytes == null
                                  ? null
                                  : l10n.cacheSettingsCoverArtSizeLabel(
                                      formatBytes(_coverArtStorageBytes!),
                                    ),
                              action: _clearButton(l10n, _clearCoverArtCache),
                              onTap: _clearCoverArtCache,
                            ),
                          ),
                          SettingsSearchTarget(
                            item: SettingsSearchItem.resetCache,
                            child: AppearanceHeading(
                              title: l10n.cacheSettingsResetSection,
                              level: AppearanceHeadingLevel.section,
                            ),
                          ),
                          SettingsSearchTarget(
                            item: SettingsSearchItem.deletePresets,
                            child: _ActionRow(
                              tileKey: const ValueKey('deleteAllPresets'),
                              leading: Icon(
                                Icons.delete_outline,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              title: l10n.cacheSettingsDeleteAllPresets,
                              subtitle:
                                  l10n.cacheSettingsDeleteAllPresetsDescription,
                              action: _DangerButton(
                                label: l10n.commonDelete,
                                onPressed: _clearing ? null : _deleteAllPresets,
                              ),
                              onTap: _clearing ? null : _deleteAllPresets,
                            ),
                          ),
                          SettingsSearchTarget(
                            item: SettingsSearchItem.resetLibraryCache,
                            child: _ActionRow(
                              leading: Icon(
                                Icons.build_circle_outlined,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              title: l10n.cacheSettingsResetLibraryCache,
                              subtitle: l10n
                                  .cacheSettingsResetLibraryCacheDescription,
                              action: _DangerButton(
                                label: l10n.cacheSettingsResetAction,
                                onPressed: _clearing
                                    ? null
                                    : _resetLibraryCache,
                              ),
                              onTap: _clearing ? null : _resetLibraryCache,
                            ),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _RollingCacheActivity extends StatelessWidget {
  const new({required this.activity});

  final RollingCacheActivity activity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final progress = activity.progress;
    final hasProgress = progress != null && progress > 0 && progress < 1;
    final percent = ((progress ?? 0) * 100).round().clamp(0, 100);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: hasProgress ? progress : null,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            hasProgress
                ? l10n.cacheSettingsRollingCachingProgress(percent)
                : l10n.cacheSettingsRollingCaching,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Reusable widgets
// ---------------------------------------------------------------------------

/// A settings row whose action is a button at the end. Under large text the
/// button drops below the text, so the title keeps its width.
class _ActionRow extends StatelessWidget {
  const new({
    required this.leading,
    required this.title,
    required this.action,
    required this.onTap,
    this.subtitle,
    this.tileKey,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget action;
  final VoidCallback? onTap;
  final Key? tileKey;

  @override
  Widget build(BuildContext context) {
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final tile = ListTile(
      key: tileKey,
      contentPadding: _CacheSettingsScreenState._rowPadding,
      leading: leading,
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: stacked ? null : action,
      onTap: onTap,
    );
    if (!stacked) return tile;
    return Column(
      children: <Widget>[
        tile,
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 16, bottom: 8),
            child: action,
          ),
        ),
      ],
    );
  }
}

class _DangerButton extends StatelessWidget {
  const new({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: error,
        side: BorderSide(color: error),
      ),
      child: Text(label),
    );
  }
}

const double _storageGap = 2;
const double _storageMin = 8;
const _storageTrackDark = Color(0xFF2C2A2F);
const _storageTrackLight = Color(0xFFD9D4CF);
const _storageColorsDark = <Color>[
  Color(0xFF6D63FA),
  Color(0xFFFFFBE6),
  Color(0xFFC96A26),
];
const _storageColorsLight = <Color>[
  Color(0xFF1B7B70),
  Color(0xFF101C36),
  Color(0xFF96692E),
];

/// Segment widths for the storage bar, aligned with [bytes]: zero-byte parts
/// get 0 and no gap, every other part is at least [min] wide (the shortfall
/// comes off the largest part), and the widths plus a [gap] between each
/// pair of kept parts add up to [width].
@visibleForTesting
List<double> storageSegmentWidths(
  double width,
  List<int> bytes, {
  double min = _storageMin,
  double gap = _storageGap,
}) {
  final total = bytes.fold<int>(0, (a, b) => a + b);
  final kept = bytes.where((b) => b > 0).length;
  if (total == 0 || width <= 0) return List<double>.filled(bytes.length, 0);
  final room = width - gap * (kept - 1);
  if (room <= min * kept) {
    // Too narrow for the minimum: share what there is evenly.
    return [
      for (final b in bytes)
        if (b > 0) room / kept else 0.0,
    ];
  }
  final widths = [
    for (final b in bytes)
      if (b > 0) room * b / total else 0.0,
  ];
  var shortfall = 0.0;
  var largest = 0;
  for (var i = 0; i < widths.length; i++) {
    if (widths[i] > widths[largest]) largest = i;
    if (widths[i] > 0 && widths[i] < min) {
      shortfall += min - widths[i];
      widths[i] = min;
    }
  }
  widths[largest] -= shortfall;
  return widths;
}

/// What is on the device: one total, a stacked bar and a legend. The three
/// sizes come from the streaming and download stats and the cover art scan;
/// nothing is shown until all three are known, so the total never flashes a
/// partial sum.
class _StorageHero extends StatelessWidget {
  const new({
    required this.streaming,
    required this.coverArt,
    required this.downloads,
  });

  final int? streaming;
  final int? coverArt;
  final int? downloads;

  @override
  Widget build(BuildContext context) {
    final (s, c, d) = (streaming, coverArt, downloads);
    if (s == null || c == null || d == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = s + c + d;
    // Fixed hexes per brightness (owner board): the 3:1 ratios were measured
    // against these tracks, so they hold on every look, monochrome included.
    final dark = theme.brightness == Brightness.dark;
    final track = dark ? _storageTrackDark : _storageTrackLight;
    final colors = dark ? _storageColorsDark : _storageColorsLight;
    final parts = <(int, Color, String)>[
      (s, colors[0], l10n.cacheSettingsLegendStreaming(formatBytes(s))),
      (c, colors[1], l10n.cacheSettingsLegendCoverArt(formatBytes(c))),
      (d, colors[2], l10n.cacheSettingsLegendDownloads(formatBytes(d))),
    ];
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 8),
          child: Column(
            children: <Widget>[
              Icon(Icons.storage_outlined, size: 32, color: scheme.primary),
              const SizedBox(height: 8),
              Text(
                l10n.cacheSettingsHeroTitle(formatBytes(total)),
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                l10n.cacheSettingsHeroSubtitle,
                style: muted,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: NavisShapeData.of(context).xsAll,
                child: SizedBox(
                  height: 8,
                  child: ColoredBox(
                    color: track,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final widths = storageSegmentWidths(box.maxWidth, [
                          for (final part in parts) part.$1,
                        ]);
                        final kept = <int>[
                          for (var i = 0; i < parts.length; i++)
                            if (widths[i] > 0) i,
                        ];
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            for (final (n, i) in kept.indexed) ...<Widget>[
                              if (n > 0) const SizedBox(width: _storageGap),
                              SizedBox(
                                width: widths[i],
                                child: ColoredBox(
                                  key: ValueKey('storageBar$i'),
                                  color: parts[i].$2,
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 16,
                runSpacing: 4,
                children: <Widget>[
                  for (final (i, (_, color, label)) in parts.indexed)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          key: ValueKey('storageDot$i'),
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(label, style: theme.textTheme.bodySmall),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
